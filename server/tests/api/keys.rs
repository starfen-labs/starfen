//! Who gets in: keys, pairing, and what's kept out before anyone looks for a key.

use std::{
    sync::{
        LazyLock,
        atomic::{AtomicU64, Ordering},
    },
    time::Duration,
};

use aws_lc_rs::{
    rand::SystemRandom,
    signature::{ECDSA_P256_SHA256_FIXED_SIGNING, EcdsaKeyPair, KeyPair},
};
use axum::http::{HeaderMap, StatusCode};
use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD as BASE64};
use scenarios::scenario;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use starfen::objects::now;
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    time::timeout,
};

use crate::{
    computers::turn_on,
    personal::ready,
    server::{HERE, Server, id, tailscale_in},
};

/// Where other devices reach the server: a name that something in front of it answers to.
pub fn there() -> &'static str {
    static ADDRESS: LazyLock<String> = LazyLock::new(|| scenario().fill("https://{owner.mac}"));
    &ADDRESS
}

/// That name alone.
pub fn host() -> &'static str {
    &scenario()["owner.mac"]
}
const PHONE: &str = "100.64.0.7";
const CLAIM: &str = "/v1/pairings/claim";
const COLLECT: &str = "/v1/pairings/claim/key";

/// A device with a key pair that it never gives away, as an app has one.
pub struct Device {
    pair: EcdsaKeyPair,
}

impl Device {
    pub fn new() -> Self {
        let pair = EcdsaKeyPair::generate(&ECDSA_P256_SHA256_FIXED_SIGNING).unwrap();
        Self { pair }
    }

    /// A proof that this request is its own. Each one is good once.
    pub fn prove(&self, method: &str, url: &str, key: Option<&str>) -> String {
        static COUNT: AtomicU64 = AtomicU64::new(0);
        let point = self.pair.public_key().as_ref();
        let (x, y) = (BASE64.encode(&point[1..33]), BASE64.encode(&point[33..]));
        let jwk = json!({ "kty": "EC", "crv": "P-256", "x": x, "y": y });
        let head = json!({ "typ": "dpop+jwt", "alg": "ES256", "jwk": jwk });
        let name = format!("request-{}", COUNT.fetch_add(1, Ordering::Relaxed));
        let mut said = json!({ "jti": name, "htm": method, "htu": url, "iat": now() });
        if let Some(key) = key {
            said["ath"] = json!(BASE64.encode(Sha256::digest(key)));
        }
        let text = format!(
            "{}.{}",
            BASE64.encode(head.to_string()),
            BASE64.encode(said.to_string())
        );
        let signature = self.pair.sign(&SystemRandom::new(), text.as_bytes());
        format!("{text}.{}", BASE64.encode(signature.unwrap()))
    }
}

/// What a request looks like when it comes by this address. From elsewhere, Tailscale passes it
/// on, and says how it came and from where.
fn through(address: &str) -> Vec<(&'static str, &'static str)> {
    if address == HERE {
        return vec![("host", "127.0.0.1:7827")];
    }
    vec![
        ("host", host()),
        ("x-forwarded-proto", "https"),
        ("x-forwarded-for", PHONE),
    ]
}

/// Ask the way a device does: with a proof for this request, and its key if it has one.
pub async fn ask(
    server: &Server,
    device: &Device,
    address: &str,
    (method, path): (&str, &str),
    key: Option<&str>,
    body: Option<Value>,
) -> (StatusCode, HeaderMap, Value) {
    let proof = device.prove(method, &format!("{address}{path}"), key);
    let auth = key.map(|key| format!("DPoP {key}"));
    let mut headers = through(address);
    headers.push(("dpop", &proof));
    if let Some(auth) = &auth {
        headers.push(("authorization", auth));
    }
    server.call(method, path, &headers, body).await
}

/// The owner makes a code for a device at this address. Returns the pairing, with the code.
async fn offer(server: &Server, address: &str) -> Value {
    let wanted = json!({ "address": address });
    let (status, offer) = server
        .owner("POST", "/v1/pairings", &[], Some(wanted))
        .await;
    assert_eq!(status, StatusCode::OK, "{offer}");
    offer
}

/// A device sends a code. Returns what it got for it.
pub async fn claim(server: &Server, device: &Device, address: &str, code: &Value) -> Value {
    let claiming = json!({ "code": code, "name": "My iPhone", "platform": "iOS" });
    let (status, _, claim) = ask(
        server,
        device,
        address,
        ("POST", CLAIM),
        None,
        Some(claiming),
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{claim}");
    claim
}

/// A device comes for its key.
pub async fn collect(
    server: &Server,
    device: &Device,
    address: &str,
    claim: &Value,
) -> (StatusCode, Value) {
    let collecting = json!({ "claim": claim["claim"] });
    let (status, _, got) = ask(
        server,
        device,
        address,
        ("POST", COLLECT),
        None,
        Some(collecting),
    )
    .await;
    (status, got)
}

/// All of it: the owner makes a code, the device sends it, the owner allows it. Returns the key.
pub async fn pair(server: &Server, device: &Device, address: &str) -> Value {
    let offer = offer(server, address).await;
    let claim = claim(server, device, address, &offer["code"]).await;
    let approve = format!("/v1/pairings/{}/approve", id(&offer));
    let (status, approved) = server.owner("POST", &approve, &[], None).await;
    assert_eq!(status, StatusCode::OK, "{approved}");
    let (status, key) = collect(server, device, address, &claim).await;
    assert_eq!(status, StatusCode::OK, "{key}");
    key
}

/// Ask for the models with this as the key, and nothing else.
async fn with_key(server: &Server, key: &str) -> (StatusCode, HeaderMap, Value) {
    let auth = format!("Bearer {key}");
    let headers = [("authorization", &*auth)];
    server.call("GET", "/v1/models", &headers, None).await
}

/// Ask for the models from elsewhere, with exactly this key and this proof.
async fn send(server: &Server, auth: &str, proof: &str) -> (StatusCode, HeaderMap, Value) {
    let mut headers: Vec<(&str, &str)> = through(there());
    headers.extend([("authorization", auth), ("dpop", proof)]);
    server.call("GET", "/v1/models", &headers, None).await
}

fn refused(answer: &(StatusCode, HeaderMap, Value)) -> (StatusCode, &str) {
    (
        answer.0,
        answer.2["error"]["code"].as_str().unwrap_or_default(),
    )
}

fn message(body: &Value) -> &str {
    body["error"]["message"].as_str().unwrap_or_default()
}

#[tokio::test]
async fn nothing_answers_without_a_key() {
    let server = Server::start();
    for path in ["/v1/models", "/v1/conversations", "/v1/keys", "/made-up"] {
        let (status, headers, body) = server.call("GET", path, &[], None).await;
        assert_eq!(status, StatusCode::UNAUTHORIZED, "{path}");
        assert_eq!(body["error"]["code"], "invalid_api_key");
        assert!(message(&body).contains("starfen pair"), "{body}");
        assert_eq!(headers["www-authenticate"], r#"DPoP algs="ES256""#);
    }

    // The page has nothing to hide, and neither has what it brings along. A phone asks for the
    // touch icon and the manifest when the page goes onto its home screen, without a key.
    let (status, _, page) = server.file("GET", "/", &[]).await;
    assert_eq!(status, StatusCode::OK);
    for (path, kind, begins) in [
        ("/favicon.svg", "image/svg+xml", "<svg"),
        ("/favicon.ico", "image/x-icon", "\0\0\u{1}\0"),
        ("/apple-touch-icon.png", "image/png", "\u{fffd}PNG"),
        ("/manifest.webmanifest", "application/manifest+json", "{"),
    ] {
        let (status, headers, body) = server.file("GET", path, &[]).await;
        assert_eq!(status, StatusCode::OK, "{path}");
        assert_eq!(headers["content-type"], kind);
        assert!(body.starts_with(begins), "{path}");
        assert!(page.contains(&format!(r#"href="{path}""#)), "{path}");
        let (status, ..) = server.file("POST", path, &[]).await;
        assert_eq!(status, StatusCode::METHOD_NOT_ALLOWED, "{path}");
    }
    // All of the site is in the app, so a browser's bars don't come back, and it begins at the page.
    let (_, _, manifest) = server.file("GET", "/manifest.webmanifest", &[]).await;
    let manifest: Value = serde_json::from_str(&manifest).unwrap();
    let opens = [
        &manifest["scope"],
        &manifest["start_url"],
        &manifest["display"],
    ];
    assert_eq!(opens, [&json!("/"), &json!("/"), &json!("standalone")]);

    // The right name with the wrong secret, a key that never was, and what isn't one at all.
    let last = if server.key.ends_with('0') { "1" } else { "0" };
    let near = format!("{}{last}", &server.key[..server.key.len() - 1]);
    let made_up = format!("sfk_{}_{}", "0".repeat(12), "0".repeat(52));
    let old = format!("sf-{}", "0f".repeat(32));
    for (nth, key) in ["", "sf-test", &near, &made_up, &server.key[..40]]
        .into_iter()
        .enumerate()
    {
        let answer = with_key(&server, key).await;
        assert_eq!(
            refused(&answer),
            (StatusCode::UNAUTHORIZED, "invalid_api_key"),
            "wrong key {nth}"
        );
        let asks = answer.1["www-authenticate"].to_str().unwrap();
        assert_eq!(asks, r#"DPoP error="invalid_token", algs="ES256""#);
    }
    // The one token that everything shared before is told what happened to it.
    let answer = with_key(&server, &old).await;
    assert_eq!(
        refused(&answer),
        (StatusCode::UNAUTHORIZED, "invalid_api_key")
    );
    assert!(
        message(&answer.2).contains("no longer works"),
        "{}",
        answer.2
    );

    // It's no guess, so a client that still has it holds nobody up, however often it asks.
    for _ in 0..30 {
        assert_eq!(with_key(&server, &old).await.0, StatusCode::UNAUTHORIZED);
    }

    // Guessing gets slow: after 10 wrong tries in a minute, the answer is to wait.
    for _ in 0..5 {
        assert_eq!(
            with_key(&server, &made_up).await.0,
            StatusCode::UNAUTHORIZED
        );
    }
    for _ in 0..3 {
        let answer = with_key(&server, &made_up).await;
        assert_eq!(
            refused(&answer),
            (StatusCode::TOO_MANY_REQUESTS, "rate_limit_exceeded")
        );
        let wait: i64 = answer.1["retry-after"].to_str().unwrap().parse().unwrap();
        assert!((1..=60).contains(&wait), "{wait}");
    }
    // That never keeps out who has a key, written either way.
    assert_eq!(server.get("/v1/models").await.0, StatusCode::OK);
    let auth = format!("DPoP {}", server.key);
    let answer = server
        .call("GET", "/v1/models", &[("authorization", &auth)], None)
        .await;
    assert_eq!(answer.0, StatusCode::OK);
    // Nor a new device from the same place: wrong keys and wrong codes are counted apart.
    let offer = offer(&server, HERE).await;
    claim(&server, &Device::new(), HERE, &offer["code"]).await;
}

#[tokio::test]
async fn the_owner_needs_no_key_and_makes_those_for_scripts() {
    let server = Server::start();
    let (status, models) = server.owner("GET", "/v1/models", &[], None).await;
    assert_eq!(status, StatusCode::OK, "{models}");
    // Nothing may stand in front of the owner's socket and pass on what others say.
    for passed in [
        ("x-forwarded-for", PHONE),
        ("x-forwarded-proto", "https"),
        ("x-forwarded-host", host()),
        ("forwarded", "for=100.64.0.7"),
        ("via", "1.1 proxy"),
    ] {
        let (status, body) = server.owner("GET", "/v1/models", &[passed], None).await;
        assert_eq!(status, StatusCode::FORBIDDEN, "{passed:?} {body}");
    }

    // A key for a script is as good as its owner, wherever it is. So only the owner makes one.
    let wanted = json!({ "name": "Backup" });
    let (status, body) = server.post("/v1/keys", wanted.clone()).await;
    assert_eq!(status, StatusCode::FORBIDDEN, "{body}");
    let (status, made) = server.owner("POST", "/v1/keys", &[], Some(wanted)).await;
    assert_eq!(status, StatusCode::OK, "{made}");
    let key = made["key"].as_str().unwrap();
    assert!(key.starts_with("sfk_") && key.len() == 69, "{key}");
    assert_eq!(made["id"], format!("key_{}", &key[4..16]));
    assert_eq!(
        (
            &made["object"],
            &made["kind"],
            &made["name"],
            &made["platform"]
        ),
        (
            &json!("key"),
            &json!("script"),
            &json!("Backup"),
            &json!("script")
        )
    );
    let unnamed = json!({ "name": " " });
    let (status, _) = server.owner("POST", "/v1/keys", &[], Some(unnamed)).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    // A script on another computer says where it reaches this server. Before that, the server
    // doesn't answer at a name that no device was paired at, whoever asks.
    let from_there = async |key: &Value| {
        let auth = format!("Bearer {}", key.as_str().unwrap());
        let mut headers = through(there());
        headers.push(("authorization", &auth));
        server.call("GET", "/v1/models", &headers, None).await.0
    };
    assert_eq!(
        from_there(&made["key"]).await,
        StatusCode::MISDIRECTED_REQUEST
    );
    let wanted =
        json!({ "name": "Far", "address": format!(" https://{}:443/ ", host().to_uppercase()) });
    let (status, far) = server.owner("POST", "/v1/keys", &[], Some(wanted)).await;
    assert_eq!((status, &far["address"]), (StatusCode::OK, &json!(there())));
    assert_eq!(from_there(&far["key"]).await, StatusCode::OK);
    for wrong in [format!("http://{}", host()).as_str(), host(), "https://"] {
        let wanted = json!({ "name": "Far", "address": wrong });
        let (status, body) = server.owner("POST", "/v1/keys", &[], Some(wanted)).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{wrong}: {body}");
    }
    // When it goes, that name is nothing to this server again.
    let (status, _) = server.delete(&format!("/v1/keys/{}", id(&far))).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(
        from_there(&made["key"]).await,
        StatusCode::MISDIRECTED_REQUEST
    );

    // It's never shown again. The list says who is let in, and which of them asks.
    let (_, list) = server.get("/v1/keys").await;
    assert!(!list.to_string().contains("sfk_"), "{list}");
    let list = list["data"].as_array().unwrap();
    let names: Vec<_> = list
        .iter()
        .map(|key| (&key["name"], &key["current"]))
        .collect();
    assert_eq!(
        names,
        [
            (&json!("Tests"), &json!(true)),
            (&json!("Backup"), &json!(false))
        ]
    );
    let (used, ends) = (&list[1]["last_used_at"], &list[1]["expires_at"]);
    assert_eq!(
        ends.as_i64().unwrap() - used.as_i64().unwrap(),
        30 * 24 * 60 * 60
    );

    // A key can take itself away. Then it opens nothing.
    let auth = format!("Bearer {key}");
    let with = [("authorization", &*auth)];
    assert_eq!(
        server.call("GET", "/v1/models", &with, None).await.0,
        StatusCode::OK
    );
    let (status, _, gone) = server.call("DELETE", "/v1/keys/current", &with, None).await;
    assert_eq!(status, StatusCode::OK, "{gone}");
    assert_eq!((&gone["id"], &gone["deleted"]), (&made["id"], &json!(true)));
    let answer = server.call("GET", "/v1/models", &with, None).await;
    assert_eq!(
        refused(&answer),
        (StatusCode::UNAUTHORIZED, "invalid_api_key")
    );
    let (status, _) = server.delete(&format!("/v1/keys/{}", id(&made))).await;
    assert_eq!(status, StatusCode::NOT_FOUND);

    // The owner has none to take away, but takes away any other.
    let (status, _) = server.owner("DELETE", "/v1/keys/current", &[], None).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    let own = format!("/v1/keys/{}", id(&list[0]));
    let (status, gone) = server.owner("DELETE", &own, &[], None).await;
    assert_eq!((status, &gone["deleted"]), (StatusCode::OK, &json!(true)));
    assert_eq!(server.get("/v1/models").await.0, StatusCode::UNAUTHORIZED);
    let (_, list) = server.owner("GET", "/v1/keys", &[], None).await;
    assert_eq!(list["data"], json!([]));
}

#[tokio::test]
async fn a_new_device_pairs_and_then_proves_itself_each_time() {
    let server = Server::start();
    let phone = Device::new();
    let afar = through(there());

    // Before any device is paired there, the server doesn't go by that name at all.
    let (status, _, body) = server.call("GET", "/v1/models", &afar, None).await;
    assert_eq!(status, StatusCode::MISDIRECTED_REQUEST, "{body}");
    assert!(message(&body).contains(&format!("starfen pair --at {}", there())));

    let offer = offer(&server, &format!("https://{}/", host().to_uppercase())).await;
    assert_eq!(
        (&offer["status"], &offer["address"], &offer["trusted"]),
        (&json!("waiting"), &json!(there()), &json!(false))
    );
    let code = offer["code"].as_str().unwrap();
    assert_eq!(code.len(), 19, "{code}");
    let link = format!("{}/#pair={}", there(), code.replace('-', ""));
    assert_eq!(offer["link"], link);
    assert!(offer["qr"].as_str().unwrap().starts_with("<svg "));
    let lasts = offer["expires_at"].as_i64().unwrap() - offer["created_at"].as_i64().unwrap();
    assert_eq!(lasts, 300);
    // The code is in that one answer, and nowhere after it.
    let path = format!("/v1/pairings/{}", id(&offer));
    let (_, shown) = server.owner("GET", &path, &[], None).await;
    assert_eq!(shown["status"], "waiting");
    assert!(shown["code"].is_null() && shown["link"].is_null() && shown["device"].is_null());

    // Now the name is known. It still takes a key, or that code.
    let (status, ..) = server.call("GET", "/v1/models", &afar, None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    // The code only works where it was made for, and people type it their own way.
    let claiming = json!({ "code": code, "name": "My iPhone", "platform": "iOS" });
    let elsewhere = ask(&server, &phone, HERE, ("POST", CLAIM), None, Some(claiming)).await;
    assert_eq!(
        refused(&elsewhere),
        (StatusCode::FORBIDDEN, "invalid_pairing_code")
    );
    let typed = json!(code.to_lowercase().replace('-', " "));
    let got = claim(&server, &phone, there(), &typed).await;
    let check = got["check"].as_str().unwrap();
    assert!(
        check.len() == 4 && check.bytes().all(|digit| digit.is_ascii_digit()),
        "{check}"
    );
    assert!(got["claim"].as_str().unwrap().starts_with("sfc_"));

    // Whoever allows it sees what asks, from where, that its key will be bound to its key pair,
    // and the same number.
    let (_, asked) = server
        .owner("GET", &format!("{path}?wait=20"), &[], None)
        .await;
    assert_eq!(asked["status"], "claimed");
    let device = json!({ "name": "My iPhone", "platform": "iOS", "from": PHONE, "bound": true });
    assert_eq!(
        (&asked["device"], &asked["check"]),
        (&device, &json!(check))
    );

    // Until then the device waits. After that it gets its key, once.
    let (status, waiting) = collect(&server, &phone, there(), &got).await;
    assert_eq!(
        (status, &waiting["status"]),
        (StatusCode::ACCEPTED, &json!("claimed"))
    );
    let (status, approved) = server
        .owner("POST", &format!("{path}/approve"), &[], None)
        .await;
    assert_eq!(
        (status, &approved["status"]),
        (StatusCode::OK, &json!("approved"))
    );
    let (status, paired) = collect(&server, &phone, there(), &got).await;
    assert_eq!(status, StatusCode::OK, "{paired}");
    let key = paired["key"].as_str().unwrap();
    assert!(key.starts_with("sfk_"), "{key}");
    assert_eq!(
        (
            &paired["kind"],
            &paired["name"],
            &paired["address"],
            &paired["from"]
        ),
        (
            &json!("device"),
            &json!("My iPhone"),
            &json!(there()),
            &json!(PHONE)
        )
    );
    assert!(
        paired["added_by"].is_null() && paired["current"] == true,
        "{paired}"
    );
    assert!(paired["server"]["id"].as_str().unwrap().starts_with("srv_"));
    assert!(paired["server"]["name"].is_string());
    let (status, again) = collect(&server, &phone, there(), &got).await;
    assert_eq!(
        (status, &again["error"]["code"]),
        (StatusCode::GONE, &json!("pairing_expired"))
    );
    let (status, _) = server.owner("GET", &path, &[], None).await;
    assert_eq!(status, StatusCode::NOT_FOUND);

    // From now on, each request comes with the key and a proof made for it.
    let models = ("GET", "/v1/models");
    let answer = ask(&server, &phone, there(), models, Some(key), None).await;
    assert_eq!(answer.0, StatusCode::OK, "{}", answer.2);
    assert_eq!(answer.1["strict-transport-security"], "max-age=31536000");
    // The key alone opens nothing: not without a proof, and not with one from another device.
    let auth = format!("DPoP {key}");
    let with_key = [&afar[..], &[("authorization", &*auth)]].concat();
    let answer = server.call("GET", "/v1/models", &with_key, None).await;
    assert_eq!(
        refused(&answer),
        (StatusCode::UNAUTHORIZED, "invalid_dpop_proof")
    );
    let asks = answer.1["www-authenticate"].to_str().unwrap();
    assert_eq!(asks, r#"DPoP error="invalid_dpop_proof", algs="ES256""#);
    let thief = Device::new();
    let answer = ask(&server, &thief, there(), models, Some(key), None).await;
    assert_eq!(
        refused(&answer),
        (StatusCode::UNAUTHORIZED, "invalid_dpop_proof")
    );
    assert!(
        message(&answer.2).contains("another device"),
        "{}",
        answer.2
    );

    // A proof is for one request: this method, this address, this key, and once.
    let url = format!("{}/v1/models", there());
    let proof = phone.prove("GET", &url, Some(key));
    assert_eq!(send(&server, &auth, &proof).await.0, StatusCode::OK);
    let twice = send(&server, &auth, &proof).await;
    assert_eq!(
        refused(&twice),
        (StatusCode::UNAUTHORIZED, "invalid_dpop_proof")
    );
    assert!(message(&twice.2).contains("used before"), "{}", twice.2);
    for proof in [
        phone.prove("POST", &url, Some(key)),
        phone.prove("GET", &format!("{}/v1/keys", there()), Some(key)),
        phone.prove("GET", &format!("{HERE}/v1/models"), Some(key)),
        phone.prove("GET", &url, Some(&server.key)),
        phone.prove("GET", &url, None),
    ] {
        let answer = send(&server, &auth, &proof).await;
        assert_eq!(
            refused(&answer),
            (StatusCode::UNAUTHORIZED, "invalid_dpop_proof")
        );
    }
    // None of that counted as guessing, because the key was right.
    for _ in 0..12 {
        let answer = send(&server, &auth, "not.a.proof").await;
        assert_eq!(
            refused(&answer),
            (StatusCode::UNAUTHORIZED, "invalid_dpop_proof")
        );
    }
    // What's after `?` isn't part of it, and either word for the key will do.
    let (proof, bearer) = (phone.prove("GET", &url, Some(key)), format!("Bearer {key}"));
    let headers = [&afar[..], &[("authorization", &*bearer), ("dpop", &*proof)]].concat();
    let (status, ..) = server
        .call("GET", "/v1/models?limit=1", &headers, None)
        .await;
    assert_eq!(status, StatusCode::OK);
    // Two proofs at once are none.
    let proof = phone.prove("GET", &url, Some(key));
    let headers = [
        &afar[..],
        &[
            ("authorization", &*auth),
            ("dpop", &*proof),
            ("dpop", &*proof),
        ],
    ]
    .concat();
    let answer = server.call("GET", "/v1/models", &headers, None).await;
    assert_eq!(
        refused(&answer),
        (StatusCode::UNAUTHORIZED, "invalid_dpop_proof")
    );

    // A browser can't add headers to a WebSocket, so there both come as protocols.
    let proof = phone.prove("GET", &url, Some(key));
    let named = format!("binary, openai-insecure-api-key.{key}, starfen-dpop.{proof}");
    let headers = [&afar[..], &[("sec-websocket-protocol", &*named)]].concat();
    let (status, ..) = server.call("GET", "/v1/models", &headers, None).await;
    assert_eq!(status, StatusCode::OK);

    // The list shows it, to itself as the one that asks.
    let (_, _, list) = ask(
        &server,
        &phone,
        there(),
        ("GET", "/v1/keys"),
        Some(key),
        None,
    )
    .await;
    let list = list["data"].as_array().unwrap();
    assert_eq!(list.len(), 2, "{list:?}");
    assert_eq!(
        (&list[1]["id"], &list[1]["current"]),
        (&paired["id"], &json!(true))
    );
    assert_eq!(
        (&list[1]["kind"], &list[0]["kind"]),
        (&json!("device"), &json!("script"))
    );
    assert!(list[1]["key"].is_null());
}

#[tokio::test]
async fn a_code_lets_one_device_in_and_only_if_someone_allows_it() {
    let server = Server::start();
    let (phone, other) = (Device::new(), Device::new());
    let first = offer(&server, there()).await;
    let path = format!("/v1/pairings/{}", id(&first));

    // There's nothing to allow before a device asked.
    let (status, body) = server
        .owner("POST", &format!("{path}/approve"), &[], None)
        .await;
    assert_eq!(status, StatusCode::CONFLICT, "{body}");
    let (status, _) = server
        .owner("POST", "/v1/pairings/pair_none/approve", &[], None)
        .await;
    assert_eq!(status, StatusCode::NOT_FOUND);

    // A device proves which key pair it has when it sends the code, or nothing is looked at.
    let claiming = json!({ "code": first["code"], "name": "My iPhone", "platform": "iOS" });
    let afar = through(there());
    let unproven = server
        .call("POST", CLAIM, &afar, Some(claiming.clone()))
        .await;
    assert_eq!(
        refused(&unproven),
        (StatusCode::UNAUTHORIZED, "invalid_dpop_proof")
    );
    let stale = [&afar[..], &[("dpop", "a.b.c")]].concat();
    let unproven = server
        .call("POST", CLAIM, &stale, Some(claiming.clone()))
        .await;
    assert_eq!(
        refused(&unproven),
        (StatusCode::UNAUTHORIZED, "invalid_dpop_proof")
    );

    // The first device that sends it is the only one. Asking again gets it the same number.
    let got = claim(&server, &phone, there(), &first["code"]).await;
    let late = ask(
        &server,
        &other,
        there(),
        ("POST", CLAIM),
        None,
        Some(claiming.clone()),
    )
    .await;
    assert_eq!(
        refused(&late),
        (StatusCode::FORBIDDEN, "invalid_pairing_code")
    );
    let again = claim(&server, &phone, there(), &first["code"]).await;
    assert_eq!(again["check"], got["check"]);
    assert_ne!(again["claim"], got["claim"]);
    // What it got is only good with its own key pair, and only the newest of it.
    let (status, stolen) = collect(&server, &other, there(), &again).await;
    assert_eq!(
        (status, &stolen["error"]["code"]),
        (StatusCode::GONE, &json!("pairing_expired"))
    );
    let (status, outdated) = collect(&server, &phone, there(), &got).await;
    assert_eq!(
        (status, &outdated["error"]["code"]),
        (StatusCode::GONE, &json!("pairing_expired"))
    );

    // Someone says no. The device hears of it, and the code is worth nothing after that.
    let (status, denied) = server.owner("DELETE", &path, &[], None).await;
    assert_eq!((status, &denied["deleted"]), (StatusCode::OK, &json!(true)));
    let (_, shown) = server.owner("GET", &path, &[], None).await;
    assert_eq!(shown["status"], "denied");
    let (status, _) = server
        .owner("POST", &format!("{path}/approve"), &[], None)
        .await;
    assert_eq!(status, StatusCode::CONFLICT);
    let used = ask(
        &server,
        &phone,
        there(),
        ("POST", CLAIM),
        None,
        Some(claiming.clone()),
    )
    .await;
    assert_eq!(
        refused(&used),
        (StatusCode::FORBIDDEN, "invalid_pairing_code")
    );
    let (status, body) = collect(&server, &phone, there(), &again).await;
    assert_eq!(
        (status, &body["error"]["code"]),
        (StatusCode::FORBIDDEN, &json!("pairing_denied"))
    );
    // That was all there was at this address, so the server doesn't go by it anymore.
    let used = ask(
        &server,
        &phone,
        there(),
        ("POST", CLAIM),
        None,
        Some(claiming),
    )
    .await;
    assert_eq!(used.0, StatusCode::MISDIRECTED_REQUEST);
    let (_, list) = server.get("/v1/keys").await;
    assert_eq!(list["data"].as_array().unwrap().len(), 1, "nobody got in");

    // A code that's taken back before anyone used it is just gone.
    let second = offer(&server, there()).await;
    let path = format!("/v1/pairings/{}", id(&second));
    assert_eq!(
        server.owner("DELETE", &path, &[], None).await.0,
        StatusCode::OK
    );
    assert_eq!(
        server.owner("GET", &path, &[], None).await.0,
        StatusCode::NOT_FOUND
    );
    assert_eq!(
        server.owner("DELETE", &path, &[], None).await.0,
        StatusCode::NOT_FOUND
    );
}

#[tokio::test]
async fn codes_are_not_for_guessing() {
    let server = Server::start();
    let phone = Device::new();
    let good = offer(&server, there()).await;
    let guess = |code: &str, from: &'static str| {
        let claiming = json!({ "code": code, "name": "My iPhone", "platform": "iOS" });
        let proof = phone.prove("POST", &format!("{}{CLAIM}", there()), None);
        let server = &server;
        async move {
            let headers = [
                ("host", host()),
                ("x-forwarded-proto", "https"),
                ("x-forwarded-for", from),
                ("dpop", &proof),
            ];
            server.call("POST", CLAIM, &headers, Some(claiming)).await
        }
    };
    for _ in 0..10 {
        let answer = guess("0000-0000-0000-0000", PHONE).await;
        assert_eq!(
            refused(&answer),
            (StatusCode::FORBIDDEN, "invalid_pairing_code")
        );
    }
    // After 10 wrong ones, that place has to wait, even with the right code.
    let code = good["code"].as_str().unwrap();
    let answer = guess(code, PHONE).await;
    assert_eq!(
        refused(&answer),
        (StatusCode::TOO_MANY_REQUESTS, "rate_limit_exceeded")
    );
    assert!(answer.1.contains_key("retry-after"));
    // The same goes for whoever comes for a key with something made up.
    let made_up = json!({ "claim": format!("sfc_{}", "0".repeat(52)) });
    let answer = ask(
        &server,
        &phone,
        there(),
        ("POST", COLLECT),
        None,
        Some(made_up),
    )
    .await;
    assert_eq!(
        refused(&answer),
        (StatusCode::TOO_MANY_REQUESTS, "rate_limit_exceeded")
    );
    // A device elsewhere isn't held up by that.
    let answer = guess(code, "100.64.0.8").await;
    assert_eq!(answer.0, StatusCode::OK, "{}", answer.2);

    // Only so many codes are open at once.
    for _ in 0..15 {
        offer(&server, there()).await;
    }
    let wanted = json!({ "address": there() });
    let (status, body) = server
        .owner("POST", "/v1/pairings", &[], Some(wanted))
        .await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
}

#[tokio::test]
async fn a_paired_device_lets_another_in_and_takes_it_along_when_it_goes() {
    let server = Server::start();
    let (mac, phone) = (Device::new(), Device::new());
    let mac_key = pair(&server, &mac, there()).await;
    let key = mac_key["key"].as_str().unwrap();

    // It asks for a code where it is itself. Allowing beforehand is the owner's alone.
    let pairings = ("POST", "/v1/pairings");
    let trusted = json!({ "trusted": true });
    let answer = ask(&server, &mac, there(), pairings, Some(key), Some(trusted)).await;
    assert_eq!(answer.0, StatusCode::BAD_REQUEST, "{}", answer.2);
    let plain = json!({ "address": format!("http://{}", host()) });
    let answer = ask(&server, &mac, there(), pairings, Some(key), Some(plain)).await;
    assert_eq!(answer.0, StatusCode::BAD_REQUEST, "{}", answer.2);
    assert!(message(&answer.2).contains("HTTPS"), "{}", answer.2);
    let (status, _, offer) =
        ask(&server, &mac, there(), pairings, Some(key), Some(json!({}))).await;
    assert_eq!(
        (status, &offer["address"]),
        (StatusCode::OK, &json!(there())),
        "{offer}"
    );

    let got = claim(&server, &phone, there(), &offer["code"]).await;
    let path = format!("/v1/pairings/{}", id(&offer));
    let approve = format!("{path}/approve");
    let (status, _, asked) = ask(&server, &mac, there(), ("GET", &path), Some(key), None).await;
    assert_eq!((status, &asked["check"]), (StatusCode::OK, &got["check"]));
    let (status, ..) = ask(&server, &mac, there(), ("POST", &approve), Some(key), None).await;
    assert_eq!(status, StatusCode::OK);
    let (status, phone_key) = collect(&server, &phone, there(), &got).await;
    assert_eq!(status, StatusCode::OK, "{phone_key}");
    assert_eq!(phone_key["added_by"], mac_key["id"]);
    let models = ("GET", "/v1/models");
    let theirs = phone_key["key"].as_str().unwrap();
    let answer = ask(&server, &phone, there(), models, Some(theirs), None).await;
    assert_eq!(answer.0, StatusCode::OK);

    // What it let in goes with it. What the owner let in stays.
    let tablet = Device::new();
    let tablet_key = pair(&server, &tablet, there()).await;
    let remove = format!("/v1/keys/{}", id(&mac_key));
    let (status, gone) = server.owner("DELETE", &remove, &[], None).await;
    assert_eq!(status, StatusCode::OK, "{gone}");
    assert_eq!(gone["also"], json!([phone_key["id"]]));
    for (device, key) in [(&mac, key), (&phone, theirs)] {
        let answer = ask(&server, device, there(), models, Some(key), None).await;
        assert_eq!(
            refused(&answer),
            (StatusCode::UNAUTHORIZED, "invalid_api_key")
        );
    }
    let own = tablet_key["key"].as_str().unwrap();
    let answer = ask(&server, &tablet, there(), models, Some(own), None).await;
    assert_eq!(answer.0, StatusCode::OK);

    // With the last device that came by that name, the name goes too. So a device that finds
    // itself at a name the server doesn't go by anymore pairs again, like one with a wrong key.
    let current = ("DELETE", "/v1/keys/current");
    let (status, ..) = ask(&server, &tablet, there(), current, Some(own), None).await;
    assert_eq!(status, StatusCode::OK);
    let answer = ask(&server, &tablet, there(), models, Some(own), None).await;
    assert_eq!(answer.0, StatusCode::MISDIRECTED_REQUEST);
    assert!(
        message(&answer.2).contains("starfen pair --at"),
        "{}",
        answer.2
    );
}

#[tokio::test]
async fn a_program_on_the_same_computer_needs_nobody_to_allow_it() {
    let server = Server::start();
    let browser = Device::new();
    let trusted = json!({ "trusted": true });
    // Only the owner can say so, and only for this computer.
    let (status, body) = server.post("/v1/pairings", trusted.clone()).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
    let elsewhere = json!({ "trusted": true, "address": there() });
    let (status, _) = server
        .owner("POST", "/v1/pairings", &[], Some(elsewhere))
        .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    let (status, offer) = server
        .owner("POST", "/v1/pairings", &[], Some(trusted))
        .await;
    assert_eq!(status, StatusCode::OK, "{offer}");
    assert_eq!(
        (&offer["address"], &offer["trusted"]),
        (&json!(HERE), &json!(true))
    );
    assert!(
        offer["link"]
            .as_str()
            .unwrap()
            .starts_with("http://127.0.0.1:7827/#pair=")
    );
    let lasts = offer["expires_at"].as_i64().unwrap() - offer["created_at"].as_i64().unwrap();
    assert_eq!(lasts, 60);

    // It doesn't work from elsewhere, though the code is right.
    let claiming = json!({ "code": offer["code"], "name": "Chrome", "platform": "web" });
    let far = ask(
        &server,
        &browser,
        there(),
        ("POST", CLAIM),
        None,
        Some(claiming.clone()),
    )
    .await;
    assert_eq!(far.0, StatusCode::MISDIRECTED_REQUEST);
    let (status, _, got) = ask(
        &server,
        &browser,
        HERE,
        ("POST", CLAIM),
        None,
        Some(claiming),
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{got}");
    assert!(got["check"].is_null(), "there's nothing to compare");
    let (status, key) = collect(&server, &browser, HERE, &got).await;
    assert_eq!(status, StatusCode::OK, "{key}");
    assert_eq!(
        (&key["name"], &key["address"]),
        (&json!("Chrome"), &json!(HERE))
    );
    assert!(key["from"].is_null() && key["added_by"].is_null());

    // Its key is bound to it like any other.
    let secret = key["key"].as_str().unwrap();
    let models = ("GET", "/v1/models");
    let answer = ask(&server, &browser, HERE, models, Some(secret), None).await;
    assert_eq!(answer.0, StatusCode::OK);
    assert!(!answer.1.contains_key("strict-transport-security"));
    let auth = format!("Bearer {secret}");
    let answer = server
        .call("GET", "/v1/models", &[("authorization", &auth)], None)
        .await;
    assert_eq!(
        refused(&answer),
        (StatusCode::UNAUTHORIZED, "invalid_dpop_proof")
    );
}

#[tokio::test]
async fn what_could_only_be_a_trick_is_kept_out_before_any_key() {
    let server = Server::start();
    pair(&server, &Device::new(), there()).await;
    let auth = server.auth();
    let get = |headers: Vec<(&'static str, &'static str)>| {
        let server = &server;
        async move {
            let headers = [&headers[..], &[auth]].concat();
            server.call("GET", "/v1/models", &headers, None).await
        }
    };
    assert_eq!(get(through(there())).await.0, StatusCode::OK);
    assert_eq!(
        get(vec![("host", "localhost:7827")]).await.0,
        StatusCode::OK
    );

    // The public internet, through Tailscale Funnel.
    let mut funnel = through(there());
    funnel.push(("tailscale-funnel-request", "?1"));
    let answer = get(funnel).await;
    assert_eq!(answer.0, StatusCode::FORBIDDEN);
    assert!(message(&answer.2).contains("Funnel"), "{}", answer.2);
    // Another device without HTTPS: someone on the way could read along.
    for plain in [
        vec![("host", host())],
        vec![("host", host()), ("x-forwarded-proto", "http")],
        vec![("host", "100.64.0.1:7827")],
        // The sender wrote the first one itself. What the proxy adds comes last.
        vec![
            ("host", host()),
            ("x-forwarded-proto", "https"),
            ("x-forwarded-proto", "http"),
        ],
        vec![("host", host()), ("x-forwarded-proto", "https, http")],
    ] {
        let answer = get(plain.clone()).await;
        assert_eq!(answer.0, StatusCode::FORBIDDEN, "{plain:?}");
        assert!(
            message(&answer.2).contains("tailscale serve --bg --https=443"),
            "{}",
            answer.2
        );
        assert!(!answer.1.contains_key("strict-transport-security"));
    }
    // A name that someone points at this computer, so that a browser takes their page for it.
    let other = vec![
        ("host", &scenario()["hosts.evil"]),
        ("x-forwarded-proto", "https"),
    ];
    assert_eq!(get(other).await.0, StatusCode::MISDIRECTED_REQUEST);
    let port = vec![
        ("host", &*format!("{}:8443", host()).leak()),
        ("x-forwarded-proto", "https"),
    ];
    assert_eq!(get(port).await.0, StatusCode::MISDIRECTED_REQUEST);

    // Another page in the user's browser. Only Starfen's own page asks, where it was opened.
    let evil: &'static str = scenario().fill("https://{hosts.evil}").leak();
    let plain: &'static str = format!("http://{}", host()).leak();
    for (address, page, expected) in [
        (HERE, "http://127.0.0.1:7827", StatusCode::OK),
        (there(), there(), StatusCode::OK),
        (HERE, evil, StatusCode::FORBIDDEN),
        (HERE, "http://localhost:7827", StatusCode::FORBIDDEN),
        (HERE, "http://127.0.0.1:3000", StatusCode::FORBIDDEN),
        (HERE, "null", StatusCode::FORBIDDEN),
        (there(), plain, StatusCode::FORBIDDEN),
        (there(), "http://127.0.0.1:7827", StatusCode::FORBIDDEN),
    ] {
        let mut headers = through(address);
        headers.push(("origin", page));
        assert_eq!(get(headers).await.0, expected, "{page} asks {address}");
    }
    // Pages that agents wrote are at `localhost`, and never the app, whatever they send.
    let own = vec![
        ("host", "localhost:7827"),
        ("origin", "http://localhost:7827"),
    ];
    assert_eq!(get(own).await.0, StatusCode::FORBIDDEN);
    // What a proxy passed on comes from elsewhere. It can't ask for this computer by the name
    // that only programs on it use, where plain HTTP is enough and a code needs nobody's Allow.
    for passed in [
        ("x-forwarded-for", PHONE),
        ("x-forwarded-proto", "https"),
        ("x-forwarded-host", "127.0.0.1:7827"),
        ("x-real-ip", PHONE),
        ("forwarded", "for=100.64.0.7"),
        ("via", "1.1 proxy"),
    ] {
        for host in ["127.0.0.1:7827", "localhost:7827"] {
            let answer = get(vec![("host", host), passed]).await;
            assert_eq!(answer.0, StatusCode::FORBIDDEN, "{host} {passed:?}");
            assert!(message(&answer.2).contains("passed on"), "{}", answer.2);
        }
    }
    // Those checks come first, so they tell nothing about keys.
    let headers = [
        ("host", &scenario()["hosts.evil"]),
        ("x-forwarded-proto", "https"),
    ];
    let (status, ..) = server.call("GET", "/v1/models", &headers, None).await;
    assert_eq!(status, StatusCode::MISDIRECTED_REQUEST);
    let evil = scenario().fill("https://{hosts.evil}");
    let headers = [("origin", evil.as_str())];
    let (status, ..) = server
        .call("POST", CLAIM, &headers, Some(json!({ "code": "x" })))
        .await;
    assert_eq!(status, StatusCode::FORBIDDEN);

    // Where a request comes from is what the proxy saw. What the sender says about itself comes
    // before that, in the same header or in one of its own, and counts for nothing.
    for said in [
        vec![("x-forwarded-for", "203.0.113.5, 100.64.0.7")],
        vec![
            ("x-forwarded-for", "203.0.113.5"),
            ("x-forwarded-for", PHONE),
        ],
    ] {
        let offer = offer(&server, there()).await;
        let proof = Device::new().prove("POST", &format!("{}{CLAIM}", there()), None);
        let mut headers = vec![
            ("host", host()),
            ("x-forwarded-proto", "https"),
            ("dpop", &*proof),
        ];
        headers.extend(said);
        let claiming = json!({ "code": offer["code"], "name": "My iPhone", "platform": "iOS" });
        let (status, _, body) = server.call("POST", CLAIM, &headers, Some(claiming)).await;
        assert_eq!(status, StatusCode::OK, "{body}");
        let pairing = format!("/v1/pairings/{}", id(&offer));
        let (_, asking) = server.owner("GET", &pairing, &[], None).await;
        assert_eq!(asking["device"]["from"], PHONE, "{asking}");
    }

    // A place is a network address. Whatever else a proxy says counts as one place, so nobody
    // gets more tries by making up where they are.
    let wrong = format!("Bearer sfk_{}_{}", "0".repeat(12), "0".repeat(52));
    for count in 0..14 {
        let place = format!("made-up-{count}");
        let headers = [
            ("host", host()),
            ("x-forwarded-proto", "https"),
            ("x-forwarded-for", &*place),
            ("authorization", &*wrong),
        ];
        let (status, ..) = server.call("GET", "/v1/models", &headers, None).await;
        let expected = if count < 10 {
            StatusCode::UNAUTHORIZED
        } else {
            StatusCode::TOO_MANY_REQUESTS
        };
        assert_eq!(status, expected, "try {count}");
    }
    // A device at a real one isn't held up by that.
    let mut headers = through(there());
    headers.push(("authorization", &wrong));
    let (status, ..) = server.call("GET", "/v1/models", &headers, None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn taking_a_key_away_ends_what_it_reads_along() {
    let server = Server::start();
    let (_, made) = server
        .owner("POST", "/v1/keys", &[], Some(json!({ "name": "Other" })))
        .await;
    let background = json!({ "background": true });
    let mut events = server.ask_and_follow("wait", background).await;
    let response = events.next().await.unwrap()["response"].clone();
    events.until("response.output_text.delta").await;

    // Another key going changes nothing for this one.
    let other = format!("/v1/keys/{}", id(&made));
    assert_eq!(
        server.owner("DELETE", &other, &[], None).await.0,
        StatusCode::OK
    );
    let still = timeout(Duration::from_millis(300), events.next()).await;
    assert!(still.is_err(), "{still:?}");

    let (_, list) = server.owner("GET", "/v1/keys", &[], None).await;
    let own = format!("/v1/keys/{}", id(&list["data"][0]));
    assert_eq!(
        server.owner("DELETE", &own, &[], None).await.0,
        StatusCode::OK
    );
    let rest = timeout(Duration::from_secs(5), events.rest()).await;
    assert_eq!(rest.expect("the stream ends"), [] as [Value; 0]);

    // The agent works on. Only nobody with that key hears of it anymore.
    let path = format!("/v1/responses/{}", id(&response));
    let (_, going) = server.owner("GET", &path, &[], None).await;
    assert_eq!(going["status"], "in_progress");
    let (status, _) = server
        .owner("POST", &format!("{path}/cancel"), &[], None)
        .await;
    assert_eq!(status, StatusCode::OK);
}

#[tokio::test]
async fn taking_a_key_away_ends_what_it_watches() {
    let (_openai, server) = ready().await;
    let (_screen, path) = turn_on(&server).await;
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let port = listener.local_addr().unwrap().port();
    let router = server.network();
    tokio::spawn(async move { axum::serve(listener, router).await });

    let (_, made) = server
        .owner("POST", "/v1/keys", &[], Some(json!({ "name": "Viewer" })))
        .await;
    let watch = |key: String| async move {
        let mut stream = TcpStream::connect(("127.0.0.1", port)).await.unwrap();
        let request = format!(
            "GET {path}/screen HTTP/1.1\r\nHost: 127.0.0.1:{port}\r\nConnection: Upgrade\r\n\
             Upgrade: websocket\r\nSec-WebSocket-Version: 13\r\n\
             Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\
             Sec-WebSocket-Protocol: binary, openai-insecure-api-key.{key}\r\n\r\n"
        );
        stream.write_all(request.as_bytes()).await.unwrap();
        let mut answer = vec![0; 4096];
        let read = stream.read(&mut answer).await.unwrap();
        (
            stream,
            String::from_utf8_lossy(&answer[..read]).into_owned(),
        )
    };
    let (_, answer) = watch.clone()("sfk_000000000000_wrong".into()).await;
    assert!(answer.starts_with("HTTP/1.1 401"), "{answer}");
    let (mut stream, answer) = watch(made["key"].as_str().unwrap().into()).await;
    assert!(answer.starts_with("HTTP/1.1 101"), "{answer}");
    assert!(
        answer
            .to_lowercase()
            .contains("sec-websocket-protocol: binary"),
        "{answer}"
    );

    /// Read until the other side hangs up.
    async fn ended(stream: &mut TcpStream) {
        let mut more = vec![0; 4096];
        while stream.read(&mut more).await.is_ok_and(|read| read > 0) {}
    }
    let open = timeout(Duration::from_millis(300), ended(&mut stream)).await;
    assert!(open.is_err(), "it watches as long as it may");
    let remove = format!("/v1/keys/{}", id(&made));
    assert_eq!(
        server.owner("DELETE", &remove, &[], None).await.0,
        StatusCode::OK
    );
    let closed = timeout(Duration::from_secs(5), ended(&mut stream)).await;
    assert!(closed.is_ok(), "the screen goes dark");
}

#[tokio::test]
async fn starfen_keeps_the_forward_that_brings_devices_to_it() {
    use std::fs;

    let server = Server::start();
    let route = server.dir.path().join("route");
    let turn = async |patch: Value| server.owner("POST", "/v1/machine", &[], Some(patch)).await;
    let off = json!({ "on": false, "address": null, "problem": null, "fix": null });
    let (_, machine) = server.get("/v1/machine").await;
    assert_eq!(machine["tailscale"], off);

    // Without Tailscale on this computer, what the owner wants is kept, and it says what's
    // missing and what would help.
    let (status, machine) = turn(json!({ "tailscale": { "on": true } })).await;
    assert_eq!(status, StatusCode::OK, "{machine}");
    let missing = "Tailscale isn't on this computer yet.";
    let wanted = json!({ "on": true, "address": null, "problem": missing, "fix": "get" });
    assert_eq!(machine["tailscale"], wanted);
    let (_, machine) = turn(json!({ "tailscale": { "on": false } })).await;
    assert_eq!(machine["tailscale"], off);

    tailscale_in(server.dir.path());
    // Nor does Tailscale change if something else in the request is wrong.
    for wrong in [
        json!({ "tailscale": { "on": true }, "at_once": "many" }),
        json!({ "tailscale": { "on": true }, "computers": { "made_up": 1 } }),
        json!({ "tailscale": { "on": "yes" } }),
        json!({ "tailscale": true }),
    ] {
        let (status, body) = turn(wrong.clone()).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{wrong}: {body}");
        assert!(!route.exists(), "{wrong}");
    }

    // With it, the forward leads to where the server listens.
    let (status, machine) = turn(json!({ "tailscale": { "on": true }, "at_once": 2 })).await;
    assert_eq!(status, StatusCode::OK, "{machine}");
    let on = json!({ "on": true, "address": there(), "problem": null, "fix": null });
    assert_eq!(
        (&machine["tailscale"], &machine["at_once"]),
        (&on, &json!(2))
    );
    assert_eq!(fs::read_to_string(&route).unwrap().trim(), HERE);
    // The other settings go on working, and say nothing about this one. Nor does a request that
    // names it and says nothing.
    for same in [json!({ "at_once": 3 }), json!({ "tailscale": {} })] {
        let (_, machine) = turn(same).await;
        assert_eq!(
            (&machine["tailscale"], &machine["at_once"]),
            (&on, &json!(3))
        );
        assert_eq!(fs::read_to_string(&route).unwrap().trim(), HERE);
    }

    // So the owner needn't say where a new device reaches the server.
    let (status, offered) = server
        .owner("POST", "/v1/pairings", &[], Some(json!({})))
        .await;
    assert_eq!(status, StatusCode::OK, "{offered}");
    assert_eq!(offered["address"], there());
    assert!(
        offered["link"].as_str().unwrap().starts_with(there()),
        "{offered}"
    );
    let phone = Device::new();
    let claimed = claim(&server, &phone, there(), &offered["code"]).await;
    let approve = format!("/v1/pairings/{}/approve", id(&offered));
    server.owner("POST", &approve, &[], None).await;
    let (status, key) = collect(&server, &phone, there(), &claimed).await;
    assert_eq!((status, &key["address"]), (StatusCode::OK, &json!(there())));
    // A browser on this computer still pairs with this computer, and an address that's given
    // counts.
    let here = json!({ "trusted": true });
    let (_, offered) = server.owner("POST", "/v1/pairings", &[], Some(here)).await;
    assert_eq!(offered["address"], HERE);
    let elsewhere = json!({ "address": scenario().fill("https://{hosts.domain}") });
    let (_, offered) = server
        .owner("POST", "/v1/pairings", &[], Some(elsewhere))
        .await;
    assert_eq!(
        offered["address"],
        scenario().fill("https://{hosts.domain}")
    );

    // Off again: the forward goes.
    let (status, machine) = turn(json!({ "tailscale": { "on": false } })).await;
    assert_eq!((status, &machine["tailscale"]), (StatusCode::OK, &off));
    assert!(!route.exists());
}
