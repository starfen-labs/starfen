//! Pairing: a new device sends a one-time code, and a person allows it after seeing the same four
//! digits on both sides. Only then is there a key to fetch. Nothing is kept in a file.

use subtle::ConstantTimeEq;

use super::{code, scope::Scopes};

/// For how many seconds a code is good.
pub const OFFER: i64 = 5 * 60;
/// One that was allowed beforehand has to be used at once.
pub const TRUSTED: i64 = 60;
/// At least this long to decide, after a device asked.
const DECIDE: i64 = 60;
/// How long the device has to fetch its key, once it's allowed.
const FETCH: i64 = 60;
/// How long a pairing that came to nothing is still known, so that whoever waits learns of it.
const KEEP: i64 = 5 * 60;
/// How many can be going on at once.
const MOST: usize = 16;

#[derive(Clone, Debug)]
pub struct Pairing {
    pub id: String,
    /// Only the hash of the code.
    code: [u8; 32],
    /// The address that the new device is to come through.
    pub address: String,
    /// Allowed beforehand, by the owner. Only for a program on the server's own computer.
    pub trusted: bool,
    /// The key that asked for the code. Without one, the owner did.
    pub made_by: Option<String>,
    /// What the new device will be able to do.
    pub scopes: Scopes,
    pub created_at: i64,
    pub expires_at: i64,
    pub step: Step,
}

#[derive(Clone, Debug)]
pub enum Step {
    /// Nobody sent the code yet.
    Waiting,
    /// A device sent it, and waits for someone to allow it.
    Claimed(Asking),
    /// Allowed, by this key or by the owner. The device can fetch its key.
    Approved(Asking, Option<String>),
    Denied(Asking),
}

/// The device that sent the code.
#[derive(Clone, Debug)]
pub struct Asking {
    /// Only the hash of what the device shows to fetch its key.
    claim: [u8; 32],
    /// What it calls itself. Nothing proves that.
    pub name: String,
    pub platform: String,
    /// Of the key pair it keeps to itself. Its key will work with nothing else. A browser on the
    /// local network can't keep one, so its key works by itself.
    pub thumbprint: Option<String>,
    /// The network address it came from, if a proxy told.
    pub source: Option<String>,
    /// The digits that it shows too.
    pub check: String,
}

/// What a device says about itself when it sends a code.
pub struct Device<'a> {
    pub name: &'a str,
    pub platform: &'a str,
    pub thumbprint: Option<&'a str>,
    pub source: Option<&'a str>,
}

/// What a device gets for a code.
pub struct Claim {
    /// What it shows to fetch its key.
    pub claim: String,
    /// Nothing to compare if it was allowed beforehand.
    pub check: Option<String>,
    pub expires_at: i64,
}

/// What a device finds when it comes for its key.
pub enum Found {
    /// Nobody decided yet.
    Wait,
    /// It's allowed. The pairing is over with this.
    Allowed(Box<Pairing>),
    Denied,
    /// There's no such pairing, or not anymore.
    Gone,
}

impl Pairing {
    /// `waiting`, `claimed`, `approved`, `denied` or `expired`.
    pub fn status(&self, now: i64) -> &'static str {
        match self.step {
            Step::Denied(_) => "denied",
            _ if now >= self.expires_at => "expired",
            Step::Waiting => "waiting",
            Step::Claimed(_) => "claimed",
            Step::Approved(..) => "approved",
        }
    }

    pub fn asking(&self) -> Option<&Asking> {
        match &self.step {
            Step::Waiting => None,
            Step::Claimed(asking) | Step::Approved(asking, _) | Step::Denied(asking) => {
                Some(asking)
            }
        }
    }
}

#[derive(Default)]
pub struct Pairings(Vec<Pairing>);

impl Pairings {
    /// A new code for a device that comes through `address`, and will be able to do what
    /// `scopes` say. `None` if too many are going on.
    pub fn offer(
        &mut self,
        address: &str,
        trusted: bool,
        made_by: Option<&str>,
        scopes: Scopes,
        now: i64,
    ) -> Option<(Pairing, String)> {
        self.0.retain(|pairing| now < pairing.expires_at + KEEP);
        if self.0.len() >= MOST {
            return None;
        }
        let code = code::new_code();
        let pairing = Pairing {
            id: crate::objects::new_id("pair"),
            code: code::hash(&code),
            address: address.to_owned(),
            trusted,
            made_by: made_by.map(str::to_owned),
            scopes,
            created_at: now,
            expires_at: now + if trusted { TRUSTED } else { OFFER },
            step: Step::Waiting,
        };
        self.0.push(pairing.clone());
        Some((pairing, code))
    }

    pub fn get(&self, id: &str) -> Option<&Pairing> {
        self.0.iter().find(|pairing| pairing.id == id)
    }

    /// Whether a device may come through this address right now. One that was denied still
    /// comes, to hear of it.
    pub fn expects(&self, address: &str, now: i64) -> bool {
        let mut all = self.0.iter();
        all.any(|pairing| pairing.address == address && now < pairing.expires_at)
    }

    /// A device sends a code, at the address it came through. Only the first one gets anything
    /// for it, and every other answer is the same, whatever was wrong.
    pub fn claim(&mut self, code: &str, address: &str, device: &Device, now: i64) -> Option<Claim> {
        let hash = code::hash(code);
        let mut all = self.0.iter_mut();
        let pairing = all.find(|pairing| bool::from(pairing.code.ct_eq(&hash)))?;
        if now >= pairing.expires_at || pairing.address != address {
            return None;
        }
        let check = match &pairing.step {
            Step::Waiting => code::new_check(),
            // The same device asks again, because the answer never reached it. Without a key pair
            // nothing shows that it's the same one, so the first is the only one.
            Step::Claimed(asking)
                if device.thumbprint.is_some()
                    && asking.thumbprint.as_deref() == device.thumbprint =>
            {
                asking.check.clone()
            }
            _ => return None,
        };
        let claim = format!("sfc_{}", code::random(52));
        let asking = Asking {
            claim: code::hash(&claim),
            name: device.name.to_owned(),
            platform: device.platform.to_owned(),
            thumbprint: device.thumbprint.map(str::to_owned),
            source: device.source.map(str::to_owned),
            check,
        };
        let check = (!pairing.trusted).then(|| asking.check.clone());
        if pairing.trusted {
            pairing.expires_at = pairing.expires_at.min(now + FETCH);
            pairing.step = Step::Approved(asking, None);
        } else {
            pairing.expires_at = pairing.expires_at.max(now + DECIDE);
            pairing.step = Step::Claimed(asking);
        }
        Some(Claim {
            claim,
            check,
            expires_at: pairing.expires_at,
        })
    }

    /// Someone allows the device that asked. `None` if there's nothing to allow: no such pairing,
    /// no device yet, or it's over.
    pub fn allow(&mut self, id: &str, by: Option<&str>, now: i64) -> Option<&Pairing> {
        let pairing = self.0.iter_mut().find(|pairing| pairing.id == id)?;
        if now >= pairing.expires_at {
            return None;
        }
        match &pairing.step {
            Step::Claimed(asking) => {
                pairing.step = Step::Approved(asking.clone(), by.map(str::to_owned));
                pairing.expires_at = now + FETCH;
            }
            // Saying it twice is fine.
            Step::Approved(..) => {}
            Step::Waiting | Step::Denied(_) => return None,
        }
        Some(pairing)
    }

    /// Someone says no, or takes the code back. `false` if there's no such pairing.
    pub fn deny(&mut self, id: &str) -> bool {
        let Some(at) = self.0.iter().position(|pairing| pairing.id == id) else {
            return false;
        };
        match self.0[at].step.clone() {
            Step::Waiting => drop(self.0.remove(at)),
            // The device that waits should hear of it.
            Step::Claimed(asking) | Step::Approved(asking, _) | Step::Denied(asking) => {
                self.0[at].step = Step::Denied(asking);
            }
        }
        true
    }

    /// The codes that these keys asked for go, and so does what they allowed but nobody fetched.
    pub fn forget(&mut self, keys: &[String]) {
        let is_theirs = |pairing: &Pairing| {
            let allowed_by = match &pairing.step {
                Step::Approved(_, by) => by.as_ref(),
                _ => None,
            };
            let is_one = |key: Option<&String>| key.is_some_and(|key| keys.contains(key));
            is_one(pairing.made_by.as_ref()) || is_one(allowed_by)
        };
        self.0.retain(|pairing| !is_theirs(pairing));
    }

    /// A device comes for its key, with what it got for the code, and the key pair it sent it with.
    pub fn collect(&mut self, claim: &str, thumbprint: Option<&str>, now: i64) -> Found {
        let hash = code::hash(claim);
        let is_this = |pairing: &Pairing| {
            let asking = pairing.asking();
            asking.is_some_and(|asking| {
                bool::from(asking.claim.ct_eq(&hash)) && asking.thumbprint.as_deref() == thumbprint
            })
        };
        let Some(at) = self.0.iter().position(is_this) else {
            return Found::Gone;
        };
        match self.0[at].step {
            Step::Denied(_) => {
                self.0.remove(at);
                Found::Denied
            }
            _ if now >= self.0[at].expires_at => Found::Gone,
            Step::Approved(..) => Found::Allowed(Box::new(self.0.remove(at))),
            Step::Waiting | Step::Claimed(_) => Found::Wait,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const HERE: &str = "http://127.0.0.1:7827";
    const THERE: &str = "https://mac.example.ts.net";
    const NEAR: &str = "http://192.168.1.23:7827";

    fn phone() -> Device<'static> {
        Device {
            name: "iPhone",
            platform: "iOS",
            thumbprint: Some("phone"),
            source: Some("100.64.0.7"),
        }
    }

    fn other() -> Device<'static> {
        Device {
            thumbprint: Some("other"),
            ..phone()
        }
    }

    #[test]
    fn a_device_without_a_key_pair_sends_its_code_once() {
        let mut all = Pairings::default();
        let offered = all.offer(NEAR, false, None, Scopes::all(), 1000);
        let (pairing, code) = offered.unwrap();
        let browser = Device {
            thumbprint: None,
            ..phone()
        };
        let claim = all.claim(&code, NEAR, &browser, 1001).unwrap();
        // Nothing shows that a second one is the same device, so it gets nothing.
        assert!(all.claim(&code, NEAR, &browser, 1002).is_none());
        assert!(all.claim(&code, NEAR, &phone(), 1002).is_none());
        assert!(matches!(
            all.collect(&claim.claim, Some("phone"), 1003),
            Found::Gone
        ));
        assert!(matches!(all.collect(&claim.claim, None, 1003), Found::Wait));
        all.allow(&pairing.id, None, 1004).unwrap();
        let Found::Allowed(done) = all.collect(&claim.claim, None, 1005) else {
            panic!("it was allowed");
        };
        assert!(done.asking().unwrap().thumbprint.is_none());
    }

    #[test]
    fn a_device_is_let_in_after_someone_allows_it() {
        let mut all = Pairings::default();
        let (pairing, code) = all
            .offer(THERE, false, Some("key_mac"), Scopes::all(), 1000)
            .unwrap();
        assert_eq!(pairing.status(1000), "waiting");
        assert_eq!(pairing.expires_at, 1000 + OFFER);
        assert!(all.expects(THERE, 1000) && !all.expects(HERE, 1000));
        assert!(all.allow(&pairing.id, None, 1000).is_none(), "nobody asked");

        let claim = all.claim(&code, THERE, &phone(), 1010).unwrap();
        let check = claim.check.unwrap();
        let seen = all.get(&pairing.id).unwrap();
        assert_eq!(seen.status(1010), "claimed");
        let asking = seen.asking().unwrap();
        assert_eq!((&*asking.name, &*asking.platform), ("iPhone", "iOS"));
        assert_eq!(asking.check, check);
        assert!(matches!(
            all.collect(&claim.claim, Some("phone"), 1011),
            Found::Wait
        ));

        let allowed = all.allow(&pairing.id, Some("key_mac"), 1020).unwrap();
        assert_eq!(allowed.status(1020), "approved");
        assert_eq!(allowed.expires_at, 1020 + FETCH);
        assert!(all.allow(&pairing.id, Some("key_mac"), 1021).is_some());
        // Not with another key pair, and not with something made up.
        assert!(matches!(
            all.collect(&claim.claim, Some("other"), 1021),
            Found::Gone
        ));
        assert!(matches!(
            all.collect("sfc_made-up", Some("phone"), 1021),
            Found::Gone
        ));
        let Found::Allowed(done) = all.collect(&claim.claim, Some("phone"), 1022) else {
            panic!("the device was allowed");
        };
        assert!(matches!(done.step, Step::Approved(_, Some(ref by)) if by == "key_mac"));
        // Only once.
        assert!(matches!(
            all.collect(&claim.claim, Some("phone"), 1023),
            Found::Gone
        ));
        assert!(all.get(&pairing.id).is_none());
        assert!(!all.expects(THERE, 1023));
    }

    #[test]
    fn a_code_works_once_and_only_where_it_was_meant_for() {
        let mut all = Pairings::default();
        let (pairing, code) = all.offer(THERE, false, None, Scopes::all(), 1000).unwrap();
        assert!(
            all.claim(&code, HERE, &phone(), 1001).is_none(),
            "another address"
        );
        assert!(
            all.claim("0000000000000000", THERE, &phone(), 1001)
                .is_none()
        );
        let first = all.claim(&code, THERE, &other(), 1002).unwrap();

        // Someone was faster. The second device gets nothing, and neither a third.
        assert!(all.claim(&code, THERE, &phone(), 1003).is_none());
        // But the first may ask again, if the answer never reached it. Then the old one is void.
        let again = all.claim(&code, THERE, &other(), 1004).unwrap();
        assert_eq!(again.check, first.check);
        assert!(matches!(
            all.collect(&first.claim, Some("other"), 1005),
            Found::Gone
        ));
        assert!(matches!(
            all.collect(&again.claim, Some("other"), 1005),
            Found::Wait
        ));

        // The owner sees a device that isn't theirs, and says no.
        assert!(all.deny(&pairing.id));
        assert_eq!(all.get(&pairing.id).unwrap().status(1006), "denied");
        assert!(all.allow(&pairing.id, None, 1006).is_none());
        assert!(all.claim(&code, THERE, &other(), 1006).is_none());
        // The device still gets through to hear of it, once.
        assert!(all.expects(THERE, 1006));
        assert!(matches!(
            all.collect(&again.claim, Some("other"), 1007),
            Found::Denied
        ));
        assert!(matches!(
            all.collect(&again.claim, Some("other"), 1008),
            Found::Gone
        ));
        assert!(!all.expects(THERE, 1008));
        assert!(!all.deny("pair_none"));
    }

    #[test]
    fn nothing_waits_forever() {
        let mut all = Pairings::default();
        let (pairing, code) = all.offer(THERE, false, None, Scopes::all(), 1000).unwrap();
        assert!(
            all.claim(&code, THERE, &phone(), 1000 + OFFER).is_none(),
            "too late"
        );
        assert_eq!(
            all.get(&pairing.id).unwrap().status(1000 + OFFER),
            "expired"
        );

        // A device that asks at the last moment still leaves time to decide.
        let (pairing, code) = all.offer(THERE, false, None, Scopes::all(), 2000).unwrap();
        let claim = all.claim(&code, THERE, &phone(), 2000 + OFFER - 1).unwrap();
        assert_eq!(claim.expires_at, 2000 + OFFER - 1 + DECIDE);
        let late = claim.expires_at;
        assert!(all.allow(&pairing.id, None, late).is_none());
        assert!(matches!(
            all.collect(&claim.claim, Some("phone"), late),
            Found::Gone
        ));

        // And an allowed device has to come for its key soon.
        let (pairing, code) = all.offer(THERE, false, None, Scopes::all(), 3000).unwrap();
        let claim = all.claim(&code, THERE, &phone(), 3001).unwrap();
        all.allow(&pairing.id, None, 3002).unwrap();
        assert!(matches!(
            all.collect(&claim.claim, Some("phone"), 3002 + FETCH),
            Found::Gone
        ));

        // What's over is forgotten after a while, and only so many go on at once.
        for _ in 0..MOST {
            all.offer(THERE, false, None, Scopes::all(), 9000);
        }
        assert_eq!(all.0.len(), MOST);
        assert!(all.offer(THERE, false, None, Scopes::all(), 9001).is_none());
        assert!(
            all.offer(THERE, false, None, Scopes::all(), 9000 + OFFER + KEEP)
                .is_some()
        );
        assert_eq!(all.0.len(), 1);
    }

    #[test]
    fn a_trusted_code_needs_nobody_to_allow_it() {
        let mut all = Pairings::default();
        let (pairing, code) = all.offer(HERE, true, None, Scopes::all(), 1000).unwrap();
        assert_eq!(pairing.expires_at, 1000 + TRUSTED);
        assert!(
            all.claim(&code, THERE, &phone(), 1001).is_none(),
            "only on this computer"
        );
        let claim = all.claim(&code, HERE, &phone(), 1001).unwrap();
        assert!(claim.check.is_none());
        assert!(matches!(
            all.collect(&claim.claim, Some("phone"), 1002),
            Found::Allowed(_)
        ));

        // Taking a code back before anyone used it leaves nothing.
        let (pairing, code) = all.offer(HERE, true, None, Scopes::all(), 2000).unwrap();
        assert!(all.deny(&pairing.id));
        assert!(all.get(&pairing.id).is_none());
        assert!(all.claim(&code, HERE, &phone(), 2001).is_none());
    }
}
