//! A proof that a request comes from the device its key was given to (DPoP, RFC 9449): it signs
//! the method, the address, the time, and the key with a key pair that never leaves it.

use aws_lc_rs::signature::{ECDSA_P256_SHA256_FIXED, UnparsedPublicKey};
use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD as BASE64};
use serde::Deserialize;
use sha2::{Digest, Sha256};

/// How far the clock of a device may be off, in seconds. T3 Code allows the same.
pub const SKEW: i64 = 300;

/// No proof is nearly this long.
const LONGEST: usize = 4096;

/// What a proof has to be about.
pub struct Asked<'a> {
    pub method: &'a str,
    /// The address without what comes after `?`, as the client wrote it.
    pub url: &'a str,
    /// The key that came with it. There's none yet when a device asks for one.
    pub key: Option<&'a str>,
}

/// What a good proof tells.
#[derive(Debug)]
pub struct Proof {
    /// Which key pair signed it, as in RFC 7638.
    pub thumbprint: String,
    /// Its own name. Nobody can use a proof twice, because the server remembers these.
    pub id: String,
    /// When the device made it, in Unix seconds.
    pub at: i64,
}

#[derive(Deserialize)]
struct Head {
    typ: String,
    alg: String,
    jwk: Jwk,
}

#[derive(Deserialize)]
struct Jwk {
    kty: String,
    crv: String,
    x: String,
    y: String,
    /// The private half. It has no place here.
    d: Option<serde_json::Value>,
}

#[derive(Deserialize)]
struct Said {
    jti: String,
    htm: String,
    htu: String,
    iat: i64,
    ath: Option<String>,
}

/// Why a proof isn't good, in words for whoever writes a client.
pub type Flaw = &'static str;

pub fn check(proof: &str, asked: &Asked, now: i64) -> Result<Proof, Flaw> {
    if proof.len() > LONGEST {
        return Err("The proof is too long.");
    }
    let parts: Vec<_> = proof.split('.').collect();
    let [head, said, signature] = parts[..] else {
        return Err("The proof isn't a signed token of three parts.");
    };
    let unreadable = "A part of the proof can't be read.";
    let open = |part: &str| BASE64.decode(part).map_err(|_| unreadable);
    let head: Head = serde_json::from_slice(&open(head)?).map_err(|_| unreadable)?;
    if head.typ != "dpop+jwt" || head.alg != "ES256" {
        return Err("The proof has the type 'dpop+jwt' and is signed with ES256.");
    }
    let key = &head.jwk;
    if key.kty != "EC" || key.crv != "P-256" || key.d.is_some() {
        return Err("The proof carries the public half of a P-256 key, and nothing else.");
    }
    let (x, y) = (open(&key.x)?, open(&key.y)?);
    if x.len() != 32 || y.len() != 32 {
        return Err("The key in the proof isn't a point on P-256.");
    }
    // Only now is anything in it worth looking at.
    let point = [&[4], &x[..], &y[..]].concat();
    let signed = &proof[..proof.len() - signature.len() - 1];
    UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, point)
        .verify(signed.as_bytes(), &open(signature)?)
        .map_err(|_| "The signature of the proof doesn't fit its key.")?;

    let said: Said = serde_json::from_slice(&open(said)?).map_err(|_| unreadable)?;
    if said.htm != asked.method {
        return Err("The proof is for another method.");
    }
    if !is_same_address(&said.htu, asked.url) {
        return Err("The proof is for another address.");
    }
    if now.abs_diff(said.iat) > SKEW.unsigned_abs() {
        return Err("The proof is from another time. Is the clock of this device right?");
    }
    if !(8..=128).contains(&said.jti.len()) {
        return Err("The proof needs a name of its own, 'jti', of 8 to 128 letters.");
    }
    let sent = asked.key.map(|key| BASE64.encode(Sha256::digest(key)));
    if sent.is_some() && sent != said.ath {
        return Err("The proof is for another key.");
    }
    Ok(Proof {
        thumbprint: thumbprint(&x, &y),
        id: said.jti,
        at: said.iat,
    })
}

/// The name of a key pair, as in RFC 7638: the hash of its public half, written one certain way.
fn thumbprint(x: &[u8], y: &[u8]) -> String {
    let (x, y) = (BASE64.encode(x), BASE64.encode(y));
    let written = format!(r#"{{"crv":"P-256","kty":"EC","x":"{x}","y":"{y}"}}"#);
    BASE64.encode(Sha256::digest(written))
}

/// Whether a client means the address that the server sees. Large and small letters are the same
/// in a name, and so is a port that would be used anyway.
fn is_same_address(theirs: &str, ours: &str) -> bool {
    let tidy = |address: &str| {
        let address = address.split(['?', '#']).next().unwrap_or_default();
        let (scheme, rest) = address.split_once("://")?;
        let (host, path) = match rest.find('/') {
            Some(at) => rest.split_at(at),
            None => (rest, "/"),
        };
        let scheme = scheme.to_ascii_lowercase();
        let usual = if scheme == "https" { ":443" } else { ":80" };
        let host = host.to_ascii_lowercase();
        let host = host.strip_suffix(usual).unwrap_or(&host).to_owned();
        Some((scheme, host, path.to_owned()))
    };
    let (theirs, ours) = (tidy(theirs), tidy(ours));
    theirs.is_some() && theirs == ours
}

#[cfg(test)]
pub mod tests {
    use std::sync::LazyLock;

    use aws_lc_rs::{
        rand::SystemRandom,
        signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair, KeyPair},
    };
    use scenarios::scenario;
    use serde_json::{Value, json};

    use super::*;

    /// A device, as far as the server can tell.
    pub struct Device {
        pair: EcdsaKeyPair,
    }

    impl Device {
        pub fn new() -> Self {
            let pair = EcdsaKeyPair::generate(&ECDSA_P256_SHA256_FIXED_SIGNING).unwrap();
            Self { pair }
        }

        fn jwk(&self) -> Value {
            let point = self.pair.public_key().as_ref();
            let (x, y) = (BASE64.encode(&point[1..33]), BASE64.encode(&point[33..]));
            json!({ "kty": "EC", "crv": "P-256", "x": x, "y": y })
        }

        pub fn thumbprint(&self) -> String {
            let point = self.pair.public_key().as_ref();
            thumbprint(&point[1..33], &point[33..])
        }

        /// Sign whatever it's told to, right or wrong.
        pub fn sign(&self, head: &Value, said: &Value) -> String {
            let text = format!(
                "{}.{}",
                BASE64.encode(head.to_string()),
                BASE64.encode(said.to_string())
            );
            let signature = self.pair.sign(&SystemRandom::new(), text.as_bytes());
            format!("{text}.{}", BASE64.encode(signature.unwrap()))
        }

        /// A proof as a client makes it.
        pub fn prove(&self, method: &str, url: &str, key: Option<&str>, at: i64) -> String {
            let head = json!({ "typ": "dpop+jwt", "alg": "ES256", "jwk": self.jwk() });
            let mut said = json!({ "jti": crate::keys::code::random(16), "htm": method, "htu": url, "iat": at });
            if let Some(key) = key {
                said["ath"] = json!(BASE64.encode(Sha256::digest(key)));
            }
            self.sign(&head, &said)
        }
    }

    /// Where a device asks for the models.
    fn url() -> &'static str {
        static ADDRESS: LazyLock<String> =
            LazyLock::new(|| scenario().fill("https://{owner.mac}/v1/models"));
        &ADDRESS
    }

    fn asked(key: Option<&'static str>) -> Asked<'static> {
        Asked {
            method: "GET",
            url: url(),
            key,
        }
    }

    #[test]
    fn a_proof_tells_which_device_asks() {
        let device = Device::new();
        let proof = device.prove("GET", url(), Some("sfk_a_b"), 1000);
        let told = check(&proof, &asked(Some("sfk_a_b")), 1000).unwrap();
        assert_eq!(told.thumbprint, device.thumbprint());
        assert_eq!(told.at, 1000);
        assert_eq!(told.id.len(), 16);
        assert_ne!(Device::new().thumbprint(), device.thumbprint());

        // The clock of a device may be off a little, and its address may be written another way.
        for now in [1000 - SKEW, 1000 + SKEW] {
            assert!(check(&proof, &asked(Some("sfk_a_b")), now).is_ok());
        }
        for url in [
            &format!(
                "HTTPS://{}:443/v1/models",
                scenario()["owner.mac"].to_uppercase()
            ),
            &format!("{}?limit=5", url()),
        ] {
            let proof = device.prove("GET", url, None, 1000);
            assert!(check(&proof, &asked(None), 1000).is_ok(), "{url}");
        }
    }

    #[test]
    fn a_proof_for_something_else_is_no_proof() {
        let device = Device::new();
        let key = Some("sfk_a_b");
        let flaw = |proof: &str, now| check(proof, &asked(key), now).unwrap_err();

        let good = device.prove("GET", url(), key, 1000);
        assert!(flaw(&good, 1000 + SKEW + 1).contains("another time"));
        assert!(flaw(&good, 1000 - SKEW - 1).contains("another time"));
        // Times that no clock shows are only wrong, and nothing more.
        for at in [i64::MIN, i64::MAX] {
            assert!(flaw(&device.prove("GET", url(), key, at), 1000).contains("another time"));
        }
        assert!(flaw(&device.prove("POST", url(), key, 1000), 1000).contains("another method"));
        assert!(
            flaw(&device.prove("GET", url(), Some("sfk_c_d"), 1000), 1000).contains("another key")
        );
        assert!(flaw(&device.prove("GET", url(), None, 1000), 1000).contains("another key"));
        for url in [
            scenario().fill("https://{owner.mac}/v1/keys").as_str(),
            scenario().fill("http://{owner.mac}/v1/models").as_str(),
            scenario()
                .fill("https://{hosts.elsewhere}/v1/models")
                .as_str(),
            scenario()
                .fill("https://{owner.mac}:8443/v1/models")
                .as_str(),
            scenario().fill("https://{owner.mac}/v1/Models").as_str(),
            "/v1/models",
        ] {
            let proof = device.prove("GET", url, key, 1000);
            assert!(flaw(&proof, 1000).contains("another address"), "{url}");
        }

        // Signed by someone else, or changed after it was signed.
        let (head, rest) = good.split_once('.').unwrap();
        let other = Device::new().prove("GET", url(), key, 1000);
        let swapped = format!("{}.{rest}", other.split_once('.').unwrap().0);
        assert!(flaw(&swapped, 1000).contains("doesn't fit"));
        let (said, signature) = rest.split_once('.').unwrap();
        let later = json!({ "jti": "0123456789abcdef", "htm": "GET", "htu": url(), "iat": 2000 });
        let changed = format!("{head}.{}.{signature}", BASE64.encode(later.to_string()));
        assert!(flaw(&changed, 2000).contains("doesn't fit"));
        assert!(flaw(&format!("{head}.{said}."), 1000).contains("doesn't fit"));
        assert!(flaw(&format!("{head}.{said}"), 1000).contains("three parts"));
        assert!(flaw(&"a".repeat(LONGEST + 1), 1000).contains("too long"));
        assert!(flaw("a.b.c", 1000).contains("can't be read"));
    }

    #[test]
    fn a_proof_has_the_right_kind_of_key() {
        let device = Device::new();
        let said = json!({ "jti": "0123456789abcdef", "htm": "GET", "htu": url(), "iat": 1000 });
        let flaw = |head: Value| {
            let proof = device.sign(&head, &said);
            check(&proof, &asked(None), 1000).unwrap_err()
        };
        let jwk = device.jwk();
        let with = |name: &str, value: Value| {
            let mut jwk = jwk.clone();
            jwk[name] = value;
            jwk
        };
        let head =
            |typ: &str, alg: &str, jwk: &Value| json!({ "typ": typ, "alg": alg, "jwk": jwk });

        assert!(flaw(head("jwt", "ES256", &jwk)).contains("dpop+jwt"));
        assert!(flaw(head("dpop+jwt", "none", &jwk)).contains("ES256"));
        assert!(flaw(head("dpop+jwt", "HS256", &jwk)).contains("ES256"));
        assert!(flaw(head("dpop+jwt", "ES256", &with("crv", json!("P-384")))).contains("P-256"));
        assert!(flaw(head("dpop+jwt", "ES256", &with("kty", json!("RSA")))).contains("P-256"));
        assert!(
            flaw(head("dpop+jwt", "ES256", &with("d", json!("secret")))).contains("nothing else")
        );
        assert!(flaw(head("dpop+jwt", "ES256", &with("x", json!("AAAA")))).contains("point"));
        assert!(flaw(json!({ "typ": "dpop+jwt", "alg": "ES256" })).contains("can't be read"));

        let short = json!({ "jti": "short", "htm": "GET", "htu": url(), "iat": 1000 });
        let proof = device.sign(&head("dpop+jwt", "ES256", &jwk), &short);
        assert!(
            check(&proof, &asked(None), 1000)
                .unwrap_err()
                .contains("jti")
        );
    }

    /// Figure 13 of RFC 9449: a request that someone else signed, with the key and the thumbprint
    /// that the standard gives for it.
    #[test]
    fn the_example_of_the_standard_is_a_good_proof() {
        let proof = "eyJ0eXAiOiJkcG9wK2p3dCIsImFsZyI6IkVTMjU2IiwiandrIjp7Imt0eSI6Ik\
                     VDIiwieCI6Imw4dEZyaHgtMzR0VjNoUklDUkRZOXpDa0RscEJoRjQyVVFVZldWQVdCR\
                     nMiLCJ5IjoiOVZFNGpmX09rX282NHpiVFRsY3VOSmFqSG10NnY5VERWclUwQ2R2R1JE\
                     QSIsImNydiI6IlAtMjU2In19.eyJqdGkiOiJlMWozVl9iS2ljOC1MQUVCIiwiaHRtIj\
                     oiR0VUIiwiaHR1IjoiaHR0cHM6Ly9yZXNvdXJjZS5leGFtcGxlLm9yZy9wcm90ZWN0Z\
                     WRyZXNvdXJjZSIsImlhdCI6MTU2MjI2MjYxOCwiYXRoIjoiZlVIeU8ycjJaM0RaNTNF\
                     c05yV0JiMHhXWG9hTnk1OUlpS0NBcWtzbVFFbyJ9.2oW9RP35yRqzhrtNP86L-Ey71E\
                     OptxRimPPToA1plemAgR6pxHF8y6-yqyVnmcw6Fy1dqd-jfxSYoMxhAJpLjA";
        let asked = Asked {
            method: "GET",
            url: "https://resource.example.org/protectedresource",
            key: Some("Kz~8mXK1EalYznwH-LC-1fBAo.4Ljp~zsPE_NeO.gxU"),
        };
        let told = check(proof, &asked, 1_562_262_618).unwrap();
        assert_eq!(
            told.thumbprint,
            "0ZcOCORZNYy-DWpqq30jZyJGHTN0d2HglBV3uiguA4I"
        );
        assert_eq!(told.id, "e1j3V_bKic8-LAEB");
        assert_eq!(told.at, 1_562_262_618);
    }
}
