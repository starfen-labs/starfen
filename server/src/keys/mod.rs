//! Who may use the server. Every device and script has a key of its own, kept only as a hash. A
//! device's key needs a proof from a key pair it never gives away; a script's works alone.

mod code;
mod guard;
mod pairing;
mod proof;
pub mod scope;

pub use pairing::{Asking, Pairing, Step};
pub use scope::{Beyond, Scopes};

use std::{
    collections::HashMap,
    net::{Ipv4Addr, SocketAddrV4},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::Duration,
};

use anyhow::Result;
use subtle::ConstantTimeEq;
use tokio::{sync::watch, time::timeout};
use tracing::{info, warn};

use crate::{
    objects::{Invalid, now},
    store::{Key, Store},
};
use guard::Guard;
use pairing::{Device, Found, Pairings};
use proof::Asked;

/// A key that nobody used for this long ends by itself: 30 days.
pub const IDLE: i64 = 30 * 24 * 60 * 60;
/// How often to write down that a key was used, at most.
const NOTE: i64 = 60;
/// How often to look for keys that ended.
const TIDY: i64 = 60 * 60;
/// How many used proofs of one key pair to remember at most, so none is used twice. Each device
/// has its own count, so none can use up what the others need.
const PROOFS: usize = 20_000;
const PROOFS_NEW: usize = 64;
/// How long the name of a device can be, and what it runs on.
const NAME: usize = 64;
const PLATFORM: usize = 32;

pub struct Keys {
    store: Arc<Store>,
    server: Server,
    /// Where the server is on its own computer, such as `http://127.0.0.1:7827`.
    here: String,
    state: Mutex<State>,
    /// Counts up when a key goes or a pairing moves on, so that whoever waits looks again.
    moved: watch::Sender<u64>,
}

#[derive(Default)]
struct State {
    pairings: Pairings,
    /// Wrong tries with keys, and those with codes and claims. They're counted apart, so that a
    /// client with a key from long ago doesn't keep new devices from pairing.
    wrong_keys: Guard,
    wrong_codes: Guard,
    /// Used proofs, and until when each could come again. Those of paired devices and of devices
    /// that ask for a key are kept apart, so a device that sent a lot can still pair again at once.
    proofs: Used,
    proofs_new: Used,
    tidied: i64,
}

/// By key pair, and then by the name of the proof.
type Used = HashMap<String, HashMap<String, i64>>;

/// What this server is called by, whatever its address is.
pub struct Server {
    pub id: String,
    /// The name of the computer.
    pub name: String,
}

/// Who a request is from: the owner, or a key with what it may do.
#[derive(Clone, Debug)]
pub struct Caller {
    /// Its key. The owner, on the server's own computer, needs none.
    pub key: Option<String>,
    pub scopes: Scopes,
}

impl Caller {
    /// Whoever runs the server. They may do everything.
    pub fn owner() -> Self {
        Self {
            key: None,
            scopes: Scopes::all(),
        }
    }
}

/// What a request shows to be let in.
pub struct Shown<'a> {
    pub key: Option<&'a str>,
    pub proof: Option<&'a str>,
    pub sent: Sent<'a>,
}

/// What the server sees of a request, whoever sent it.
#[derive(Clone, Copy)]
pub struct Sent<'a> {
    pub method: &'a str,
    /// The whole address, without what comes after `?`, such as `https://mac.example.ts.net/v1/models`.
    pub url: &'a str,
    /// The network address it came from, as far as a proxy told. Everything on this computer
    /// is one place.
    pub place: &'a str,
    /// It came from the local network, over plain HTTP.
    pub plain: bool,
}

/// Why someone isn't let in.
#[derive(Debug)]
pub enum Refusal {
    NoKey,
    /// Never known, removed, or not used for too long. Nobody is told which.
    WrongKey,
    /// The one token that all clients shared, before there was pairing.
    OldKey,
    /// The proof of the device is missing or wrong, and this is what's wrong with it.
    Proof(&'static str),
    /// The key is good, but not the way it came: it only counts the way it was paired.
    Way(&'static str),
    /// Never given, used already, too old, or meant for another address. Nobody is told which.
    WrongCode,
    /// The owner said no.
    Denied,
    /// This pairing is over, or there never was one.
    Gone,
    /// Too many wrong tries. That many seconds until the next one counts.
    Wait(i64),
    Failed(anyhow::Error),
}

impl From<anyhow::Error> for Refusal {
    fn from(error: anyhow::Error) -> Self {
        Self::Failed(error)
    }
}

/// A code for a new device, and all the ways to hand it over.
pub struct Offer {
    pub pairing: Pairing,
    /// The way people read it, such as `K7QF-3MXA-9TBD-W2HP`.
    pub code: String,
    /// The same as an address. The code comes after `#`, so no server and no log ever sees it.
    pub link: String,
}

/// What a device gets for a code.
pub struct Claim {
    /// What it shows to fetch its key.
    pub claim: String,
    /// The digits to compare. None if it was allowed beforehand.
    pub check: Option<String>,
    pub expires_at: i64,
}

impl Keys {
    /// `here` is where the server is on its own computer, such as `http://127.0.0.1:7827`.
    pub fn open(store: Arc<Store>, here: impl Into<String>) -> Result<Arc<Self>> {
        let name = rustix::system::uname()
            .nodename()
            .to_string_lossy()
            .into_owned();
        let name = name.strip_suffix(".local").unwrap_or(&name);
        let server = Server {
            id: store.server_id()?,
            name: tidy(name, NAME).unwrap_or_else(|| "Starfen".into()),
        };
        let keys = Self {
            store,
            server,
            here: here.into(),
            state: Mutex::default(),
            moved: watch::Sender::new(0),
        };
        keys.tidy(&mut keys.state(), now())?;
        Ok(Arc::new(keys))
    }

    pub fn server(&self) -> &Server {
        &self.server
    }

    /// Where the server is on its own computer.
    pub fn here(&self) -> &str {
        &self.here
    }

    /// Which key a request comes with, if it's a good one, and what that key may do.
    pub fn check(&self, shown: &Shown) -> Result<Caller, Refusal> {
        self.check_at(shown, now())
    }

    fn check_at(&self, shown: &Shown, now: i64) -> Result<Caller, Refusal> {
        let Some(sent) = shown.key else {
            return Err(Refusal::NoKey);
        };
        self.tidy(&mut self.state(), now)?;
        // The one token from before isn't a guess, so it doesn't count as one.
        if code::is_from_before(sent) {
            return Err(Refusal::OldKey);
        }
        let key = code::read_key(sent).map(|(id, secret)| (self.store.key(&id), secret));
        let key = match key {
            Some((Ok(Some(key)), secret)) => {
                let is_right = bool::from(key.hash.ct_eq(&code::hash(secret)));
                (is_right && !is_idle(&key, now)).then_some(key)
            }
            Some((Err(error), _)) => return Err(error.into()),
            Some((Ok(None), _)) | None => None,
        };
        let Some(key) = key else {
            // A good key always gets in, so nobody can lock the owner out by guessing. A wrong one
            // counts, and after too many of them the answer says to wait, as it does for codes.
            let (mut state, place) = (self.state(), shown.sent.place);
            return Err(match state.wrong_keys.wait(place, now) {
                Some(wait) => Refusal::Wait(wait),
                None => {
                    state.wrong_keys.wrong(place, now);
                    Refusal::WrongKey
                }
            });
        };
        // From here on the key is right, so nothing is being guessed, and what's wrong is told as
        // it is. A key goes the way it was paired: what the local network could read stays there.
        let is_near = key.address.as_deref().is_some_and(is_plain);
        if is_near != shown.sent.plain {
            return Err(Refusal::Way(if is_near { NEAR_ONLY } else { NEVER_NEAR }));
        }
        // Only the device itself can make a good proof.
        if let Some(thumbprint) = &key.thumbprint {
            let Some(proof) = shown.proof else {
                let flaw =
                    "This key only works with a proof from its device, in the 'DPoP' header.";
                return Err(Refusal::Proof(flaw));
            };
            let asked = Asked {
                method: shown.sent.method,
                url: shown.sent.url,
                key: Some(sent),
            };
            // The signature is checked before anyone else has to wait for this.
            let told = proof::check(proof, &asked, now).map_err(Refusal::Proof)?;
            if told.thumbprint != *thumbprint {
                return Err(Refusal::Proof("The proof is from another device."));
            }
            let used = self.state().use_proof(told, now);
            used.map_err(Refusal::Proof)?;
        }
        if now - key.used_at >= NOTE {
            self.store.use_key(&key.id, now)?;
        }
        Ok(Caller {
            scopes: Scopes::stored(&key.scopes),
            key: Some(key.id),
        })
    }

    /// All keys, the oldest first.
    pub fn list(&self) -> Result<Vec<Key>> {
        self.tidy(&mut self.state(), now())?;
        self.store.keys()
    }

    pub fn find(&self, id: &str) -> Result<Option<Key>> {
        Ok(self.store.key(id)?.filter(|key| !is_idle(key, now())))
    }

    /// A key for a script, shown only this once. `address` is where the script reaches the server
    /// from another computer: from then on, the server answers there. `scopes` is what it may do.
    pub fn make(&self, name: &str, address: Option<&str>, scopes: Scopes) -> Result<(Key, String)> {
        let Some(name) = tidy(name, NAME) else {
            return Err(Invalid::new(
                "name",
                "A key needs a name, so you know later what it's for.",
            )
            .into());
        };
        let address = address.map(|address| self.tidy_address(address));
        let new = New {
            name,
            platform: "script".into(),
            thumbprint: None,
            address: address.transpose()?.filter(|address| *address != self.here),
            source: None,
            added_by: None,
            scopes,
        };
        let made = self.add(new, now())?;
        info!(
            "made the key {} for a script, with {}",
            made.0.id,
            new_scopes(&made.0)
        );
        Ok(made)
    }

    /// Take a key away, with every key that it let in, and theirs. What they have open ends.
    /// Returns all that went. That's nothing if there's no such key.
    pub fn remove(&self, id: &str) -> Result<Vec<String>> {
        // All in one go: a device that fetches its key at this moment is either among those that
        // go, or its pairing is forgotten before it gets one.
        let mut state = self.state();
        let all = self.store.keys()?;
        if !all.iter().any(|key| key.id == id) {
            return Ok(Vec::new());
        }
        let mut gone = vec![id.to_owned()];
        loop {
            let is_new = |key: &&Key| {
                let by = key.added_by.as_ref();
                by.is_some_and(|by| gone.contains(by)) && !gone.contains(&key.id)
            };
            let more: Vec<_> = all
                .iter()
                .filter(is_new)
                .map(|key| key.id.clone())
                .collect();
            if more.is_empty() {
                break;
            }
            gone.extend(more);
        }
        self.store.delete_keys(&gone)?;
        state.pairings.forget(&gone);
        drop(state);
        info!("removed {}", gone.join(", "));
        self.moved.send_modify(|count| *count += 1);
        Ok(gone)
    }

    /// Ends when this key isn't good anymore.
    pub async fn gone(&self, id: &str) {
        let mut moved = self.moved.subscribe();
        while matches!(self.store.key(id), Ok(Some(_))) {
            if moved.changed().await.is_err() {
                return;
            }
        }
    }

    /// Whether devices may reach the server by this address: one of them was paired there, or
    /// is about to be.
    pub fn knows(&self, address: &str) -> bool {
        let now = now();
        if self.state().pairings.expects(address, now) {
            return true;
        }
        let keys = self.store.keys().unwrap_or_default();
        let mut live = keys.iter().filter(|key| !is_idle(key, now));
        live.any(|key| key.address.as_deref() == Some(address))
    }

    /// A code for a new device, asked for `by` someone `from` an address. Only the owner can allow
    /// one beforehand. Without `scopes`, it may do what the asker may, and never more.
    pub fn offer(
        &self,
        address: Option<&str>,
        from: &str,
        by: &Caller,
        trusted: bool,
        scopes: Option<Scopes>,
    ) -> Result<Offer> {
        let address = match address {
            Some(address) => self.tidy_address(address)?,
            None if from != self.here || trusted => from.to_owned(),
            // On the computer itself: where devices came through before.
            None => self.last_address()?.unwrap_or_else(|| self.here.clone()),
        };
        if trusted && (address != self.here || by.key.is_some()) {
            let message =
                "Only the owner can allow a device beforehand, and only on this computer.";
            return Err(Invalid::new("trusted", message).into());
        }
        let scopes = scopes.unwrap_or_else(|| by.scopes.clone());
        if !by.scopes.cover(&scopes) {
            return Err(Beyond(scopes).into());
        }
        let by = by.key.as_deref();
        let offered = self
            .state()
            .pairings
            .offer(&address, trusted, by, scopes, now());
        let Some((pairing, code)) = offered else {
            return Err(Invalid::new(
                "pairing",
                "Too many pairings are going on. Wait for one to end.",
            )
            .into());
        };
        let link = format!("{address}/#pair={}", code.to_ascii_uppercase());
        Ok(Offer {
            pairing,
            code: code::show_code(&code),
            link,
        })
    }

    pub fn pairing(&self, id: &str) -> Option<Pairing> {
        self.state().pairings.get(id).cloned()
    }

    /// The pairing as soon as a device asked, or after that many seconds, or when it's over.
    pub async fn watch(&self, id: &str, seconds: u64) -> Option<Pairing> {
        let mut moved = self.moved.subscribe();
        let wait = async {
            loop {
                let pairing = self.pairing(id)?;
                let now = now();
                if pairing.status(now) != "waiting" {
                    return Some(pairing);
                }
                // It can also end by itself.
                let left = Duration::from_secs((pairing.expires_at - now).max(1).cast_unsigned());
                let _ = timeout(left, moved.changed()).await;
            }
        };
        match timeout(Duration::from_secs(seconds), wait).await {
            Ok(pairing) => pairing,
            Err(_) => self.pairing(id),
        }
    }

    /// A new device sends a code, at `address`, with a proof made with its own key pair.
    pub fn claim(
        &self,
        sent: Sent,
        address: &str,
        proof: Option<&str>,
        code: &str,
        name: &str,
        platform: &str,
    ) -> Result<Claim, Refusal> {
        let now = now();
        // Nobody may go on guessing codes, so here a wrong try keeps everyone from that place out.
        self.may_try(sent.place, now)?;
        let told = prove(sent, proof, now)?;
        let mut state = self.state();
        // Once more, now that nobody else is in between.
        if let Some(wait) = state.wrong_codes.wait(sent.place, now) {
            return Err(Refusal::Wait(wait));
        }
        let thumbprint = told.as_ref().map(|told| told.thumbprint.clone());
        let used = told.map(|told| state.use_new_proof(told, now));
        used.transpose().map_err(Refusal::Proof)?;
        let device = Device {
            name: &tidy(name, NAME).unwrap_or_else(|| "A device".into()),
            platform: &tidy(platform, PLATFORM).unwrap_or_else(|| "unknown".into()),
            thumbprint: thumbprint.as_deref(),
            source: (sent.place != LOCAL).then_some(sent.place),
        };
        let code = code::read_code(code);
        let claim = code.and_then(|code| state.pairings.claim(&code, address, &device, now));
        let Some(claim) = claim else {
            state.wrong_codes.wrong(sent.place, now);
            return Err(Refusal::WrongCode);
        };
        self.moved.send_modify(|count| *count += 1);
        Ok(Claim {
            claim: claim.claim,
            check: claim.check,
            expires_at: claim.expires_at,
        })
    }

    /// Someone allows the device that asked: the owner, or whoever has a key. `None` if there's
    /// nothing to allow. Nobody lets a device do more than they may themselves.
    pub fn allow(&self, id: &str, by: &Caller) -> Result<Option<Pairing>> {
        let mut state = self.state();
        let Some(pairing) = state.pairings.get(id) else {
            return Ok(None);
        };
        if !by.scopes.cover(&pairing.scopes) {
            return Err(Beyond(pairing.scopes.clone()).into());
        }
        let allowed = state.pairings.allow(id, by.key.as_deref(), now()).cloned();
        drop(state);
        if allowed.is_some() {
            self.moved.send_modify(|count| *count += 1);
        }
        Ok(allowed)
    }

    /// Someone says no, or takes the code back. `false` if there's no such pairing.
    pub fn deny(&self, id: &str) -> bool {
        let denied = self.state().pairings.deny(id);
        self.moved.send_modify(|count| *count += 1);
        denied
    }

    /// The device comes for its key, and waits up to that many seconds for someone to allow it.
    /// `None` if nobody did yet. The key is in the answer once, and nowhere after that.
    pub async fn collect(
        &self,
        sent: Sent<'_>,
        proof: Option<&str>,
        claim: &str,
        seconds: u64,
    ) -> Result<Option<(Key, String)>, Refusal> {
        let mut moved = self.moved.subscribe();
        let now = now();
        self.may_try(sent.place, now)?;
        let told = prove(sent, proof, now)?;
        let thumbprint = told.as_ref().map(|told| told.thumbprint.clone());
        let used = told.map(|told| self.state().use_new_proof(told, now));
        used.transpose().map_err(Refusal::Proof)?;
        let look = async {
            loop {
                match self.fetch(sent, claim, thumbprint.as_deref())? {
                    Some(made) => return Ok(Some(made)),
                    None => drop(moved.changed().await),
                }
            }
        };
        match timeout(Duration::from_secs(seconds), look).await {
            Ok(found) => found,
            Err(_) => Ok(None),
        }
    }

    /// Whether this place may try a code or a claim now.
    fn may_try(&self, place: &str, now: i64) -> Result<(), Refusal> {
        match self.state().wrong_codes.wait(place, now) {
            Some(wait) => Err(Refusal::Wait(wait)),
            None => Ok(()),
        }
    }

    /// The key for a claim once someone allowed it, `None` until then. The pairing ends and the key
    /// begins in one go, so taking away the key that allowed it always takes this one along.
    fn fetch(
        &self,
        sent: Sent,
        claim: &str,
        thumbprint: Option<&str>,
    ) -> Result<Option<(Key, String)>, Refusal> {
        let (mut state, now) = (self.state(), now());
        let pairing = match state.pairings.collect(claim, thumbprint, now) {
            Found::Wait => return Ok(None),
            Found::Denied => return Err(Refusal::Denied),
            Found::Gone => {
                state.wrong_codes.wrong(sent.place, now);
                return Err(Refusal::Gone);
            }
            Found::Allowed(pairing) => pairing,
        };
        let Step::Approved(asking, by) = pairing.step else {
            return Err(Refusal::Gone);
        };
        let new = New {
            name: asking.name,
            platform: asking.platform,
            thumbprint: asking.thumbprint,
            address: Some(pairing.address),
            source: asking.source,
            added_by: by,
            scopes: pairing.scopes,
        };
        let (key, shown) = self.add(new, now)?;
        drop(state);
        info!(
            "paired '{}' as {}, with {}",
            key.name,
            key.id,
            new_scopes(&key)
        );
        self.moved.send_modify(|count| *count += 1);
        Ok(Some((key, shown)))
    }

    fn add(&self, new: New, now: i64) -> Result<(Key, String)> {
        loop {
            let (id, shown) = code::new_key();
            let (_, secret) = code::read_key(&shown).expect("it's written like a key");
            let key = Key {
                id,
                hash: code::hash(secret).to_vec(),
                name: new.name.clone(),
                platform: new.platform.clone(),
                thumbprint: new.thumbprint.clone(),
                address: new.address.clone(),
                source: new.source.clone(),
                added_by: new.added_by.clone(),
                created_at: now,
                used_at: now,
                scopes: new.scopes.written(),
            };
            // Another key has this ID once in a very long time.
            if self.store.add_key(&key)? {
                return Ok((key, shown));
            }
        }
    }

    /// An address the way the server compares it, if it's one that devices may come through.
    fn tidy_address(&self, address: &str) -> Result<String, Invalid> {
        let address = address.trim().trim_end_matches('/');
        if address == self.here {
            return Ok(address.to_owned());
        }
        if is_plain(address) {
            return Ok(address.strip_suffix(":80").unwrap_or(address).to_owned());
        }
        let here = &self.here;
        let Some(host) = address.strip_prefix("https://") else {
            let message = format!(
                "Other devices reach Starfen over HTTPS, so their address begins with 'https://', \
                 or at this computer's own address on a local network. On this computer, it's \
                 {here}."
            );
            return Err(Invalid::new("address", message));
        };
        let host = host.to_ascii_lowercase();
        let host = host.strip_suffix(":443").unwrap_or(&host);
        let (name, port) = match host.split_once(':') {
            Some((name, port)) => (name, Some(port)),
            None => (host, None),
        };
        let is_name = !name.is_empty()
            && name.len() <= 253
            && name
                .bytes()
                .all(|letter| letter.is_ascii_alphanumeric() || b"-.".contains(&letter))
            && !["localhost", "127.0.0.1"].contains(&name);
        let is_port = port.is_none_or(|port| port.parse::<u16>().is_ok_and(|port| port > 0));
        if !is_name || !is_port {
            let message = format!(
                "The address is 'https://' and a name, such as https://mac.example.ts.net. On \
                 this computer, it's {here}."
            );
            return Err(Invalid::new("address", message));
        }
        Ok(format!("https://{host}"))
    }

    /// Where the newest device came through, if not on this computer. The local network isn't
    /// offered by this: it's only good while the owner lets it in, and whoever asks knows that.
    fn last_address(&self) -> Result<Option<String>> {
        let keys = self.store.keys()?;
        let mut addresses = keys.iter().rev().filter_map(|key| key.address.as_ref());
        Ok(addresses
            .find(|address| **address != self.here && !is_plain(address))
            .cloned())
    }

    /// Now and then, let go of keys that nobody used for too long, and of old proofs.
    fn tidy(&self, state: &mut State, now: i64) -> Result<()> {
        if now - state.tidied < TIDY {
            return Ok(());
        }
        state.tidied = now;
        for used in [&mut state.proofs, &mut state.proofs_new] {
            used.retain(|_, used| {
                used.retain(|_, until| now < *until);
                !used.is_empty()
            });
        }
        let keys = self.store.keys()?;
        let idle = keys.iter().filter(|key| is_idle(key, now));
        let idle: Vec<_> = idle.map(|key| key.id.clone()).collect();
        if !idle.is_empty() {
            warn!("nobody used {} for 30 days, so it ended", idle.join(", "));
            self.store.delete_keys(&idle)?;
            self.moved.send_modify(|count| *count += 1);
        }
        Ok(())
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// What everything on the server's own computer counts as, when wrong tries are counted.
pub const LOCAL: &str = "this computer";

const NEVER_NEAR: &str = "This key was paired over HTTPS, so it doesn't count on the local \
                          network. Pair this device again at the address it uses here.";
const NEAR_ONLY: &str = "This key was paired on the local network, and only counts there.";

/// Whether devices come through this address unencrypted, on a local network: `http://` and a
/// private address, such as `http://192.168.1.23:7827`.
pub fn is_plain(address: &str) -> bool {
    let Some(host) = address.strip_prefix("http://") else {
        return false;
    };
    let own = match host.parse::<SocketAddrV4>() {
        Ok(own) => (own.port() > 0).then(|| *own.ip()),
        Err(_) => host.parse::<Ipv4Addr>().ok(),
    };
    own.is_some_and(|own| own.is_private())
}

/// What goes into a new key.
struct New {
    name: String,
    platform: String,
    thumbprint: Option<String>,
    address: Option<String>,
    source: Option<String>,
    added_by: Option<String>,
    scopes: Scopes,
}

/// What a new key may do, for the log.
fn new_scopes(key: &Key) -> String {
    key.scopes.join(" ")
}

/// What a device without a key signed, whether or not it was used before. `None` for a browser
/// on the local network, which can't keep a key pair there: its key will work by itself.
fn prove(sent: Sent, proof: Option<&str>, now: i64) -> Result<Option<proof::Proof>, Refusal> {
    let Some(proof) = proof else {
        if sent.plain {
            return Ok(None);
        }
        let flaw = "A device proves itself with its own key pair, in the 'DPoP' header.";
        return Err(Refusal::Proof(flaw));
    };
    let asked = Asked {
        method: sent.method,
        url: sent.url,
        key: None,
    };
    proof::check(proof, &asked, now)
        .map(Some)
        .map_err(Refusal::Proof)
}

impl State {
    /// A proof counts once. This is for one that came with a key.
    fn use_proof(&mut self, proof: proof::Proof, now: i64) -> Result<(), proof::Flaw> {
        once(&mut self.proofs, proof, now, PROOFS)
    }

    /// The same for a device that asks for a key.
    fn use_new_proof(&mut self, proof: proof::Proof, now: i64) -> Result<(), proof::Flaw> {
        once(&mut self.proofs_new, proof, now, PROOFS_NEW)
    }
}

/// Remember a proof, unless it was used before. `most` is how many of one key pair are remembered
/// at a time.
fn once(used: &mut Used, proof: proof::Proof, now: i64, most: usize) -> Result<(), proof::Flaw> {
    let used = used.entry(proof.thumbprint).or_default();
    if used.len() >= most {
        used.retain(|_, until| now < *until);
    }
    if used.len() >= most {
        return Err("Too many requests at once. Try again in a moment.");
    }
    // After this, its time is too far off anyway.
    let until = proof.at + proof::SKEW + 1;
    match used.insert(proof.id, until) {
        Some(until) if now < until => {
            Err("This proof was used before. Every request needs a new one.")
        }
        _ => Ok(()),
    }
}

fn is_idle(key: &Key, now: i64) -> bool {
    now - key.used_at >= IDLE
}

/// A name that's fit to show: nothing in it that a screen wouldn't, and not too long. `None` if
/// nothing is left.
fn tidy(name: &str, most: usize) -> Option<String> {
    // Also not what turns a line around or hides in it: someone reads this before allowing it.
    let is_hidden = |letter: char| matches!(letter, '\u{200B}'..='\u{200F}' | '\u{202A}'..='\u{202E}' | '\u{2060}'..='\u{206F}' | '\u{FEFF}');
    let is_shown = |letter: &char| !letter.is_control() && !is_hidden(*letter);
    let name: String = name.chars().filter(is_shown).collect();
    let name: String = name.trim().chars().take(most).collect();
    let name = name.trim();
    (!name.is_empty()).then(|| name.to_owned())
}

#[cfg(test)]
mod tests {
    use std::{sync::LazyLock, time::Instant};

    use scenarios::scenario;
    use tempfile::TempDir;

    use super::{proof::tests::Device, *};

    const HERE: &str = "http://127.0.0.1:7827";

    /// Where the user's devices reach the server.
    fn there() -> &'static str {
        static ADDRESS: LazyLock<String> = LazyLock::new(|| scenario().fill("https://{owner.mac}"));
        &ADDRESS
    }

    const PHONE: &str = "100.64.0.7";

    fn open() -> (Arc<Keys>, TempDir) {
        let dir = tempfile::tempdir().unwrap();
        let store = Arc::new(Store::open(&dir.path().join("starfen.db")).unwrap());
        (Keys::open(store, HERE).unwrap(), dir)
    }

    fn sent<'a>(method: &'a str, url: &'a str, place: &'a str) -> Sent<'a> {
        Sent {
            method,
            url,
            place,
            plain: false,
        }
    }

    /// The same from the local network, where this computer is at [`NEAR`].
    fn near<'a>(method: &'a str, url: &'a str, place: &'a str) -> Sent<'a> {
        Sent {
            plain: true,
            ..sent(method, url, place)
        }
    }

    const NEAR: &str = "http://192.168.1.23:7827";
    const TABLET: &str = "192.168.1.40";

    /// Whoever has this key, or the owner. Either may do everything.
    fn who(key: Option<&str>) -> Caller {
        Caller {
            key: key.map(str::to_owned),
            scopes: Scopes::all(),
        }
    }

    /// Pair a device at `address`, with the owner allowing it.
    async fn pair(keys: &Keys, device: &Device, address: &str, by: Option<&str>) -> (Key, String) {
        let offer = keys
            .offer(Some(address), HERE, &who(by), false, None)
            .unwrap();
        let (claim_at, key_at) = (
            format!("{address}/v1/pairings/claim"),
            format!("{address}/v1/pairings/claim/key"),
        );
        let proof = device.prove("POST", &claim_at, None, now());
        let claim = keys.claim(
            sent("POST", &claim_at, PHONE),
            address,
            Some(&proof),
            &offer.code,
            "iPhone",
            "iOS",
        );
        let claim = claim.unwrap();
        assert_eq!(claim.check.as_ref().unwrap().len(), 4);
        let asking = keys.pairing(&offer.pairing.id).unwrap();
        assert_eq!(asking.asking().unwrap().check, claim.check.unwrap());

        let proof = device.prove("POST", &key_at, None, now());
        let early = keys
            .collect(sent("POST", &key_at, PHONE), Some(&proof), &claim.claim, 0)
            .await;
        assert!(early.unwrap().is_none());
        assert!(keys.allow(&offer.pairing.id, &who(by)).unwrap().is_some());
        let proof = device.prove("POST", &key_at, None, now());
        let got = keys
            .collect(sent("POST", &key_at, PHONE), Some(&proof), &claim.claim, 0)
            .await;
        got.unwrap().unwrap()
    }

    fn check(
        keys: &Keys,
        device: Option<&Device>,
        key: &str,
        url: &str,
        at: i64,
    ) -> Result<String, Refusal> {
        let proof = device.map(|device| device.prove("GET", url, Some(key), at));
        let shown = Shown {
            key: Some(key),
            proof: proof.as_deref(),
            sent: sent("GET", url, PHONE),
        };
        let caller = keys.check_at(&shown, at)?;
        Ok(caller.key.expect("it came with one"))
    }

    #[tokio::test]
    async fn a_paired_device_gets_in_with_its_key_and_its_proof() {
        let (keys, _dir) = open();
        let phone = Device::new();
        let (key, shown) = pair(&keys, &phone, there(), None).await;
        assert_eq!(key.name, "iPhone");
        assert_eq!(key.address.as_deref(), Some(there()));
        assert_eq!(key.source.as_deref(), Some(PHONE));
        assert_eq!(key.thumbprint, Some(phone.thumbprint()));
        assert!(key.added_by.is_none());
        assert!(keys.knows(there()) && !keys.knows(&scenario().fill("https://{hosts.elsewhere}")));

        // Only a hash of it is kept.
        let kept = keys.store.key(&key.id).unwrap().unwrap();
        assert_eq!(kept.hash.len(), 32);
        assert!(
            !shown
                .as_bytes()
                .windows(32)
                .any(|part| part == &kept.hash[..])
        );

        let url = format!("{}/v1/models", there());
        let now = now();
        assert_eq!(
            check(&keys, Some(&phone), &shown, &url, now).unwrap(),
            key.id
        );
        // The key alone opens nothing, and neither does it with the proof of another device.
        assert!(
            matches!(check(&keys, None, &shown, &url, now), Err(Refusal::Proof(flaw)) if flaw.contains("DPoP"))
        );
        let thief = Device::new();
        assert!(
            matches!(check(&keys, Some(&thief), &shown, &url, now), Err(Refusal::Proof(flaw)) if flaw.contains("another device"))
        );
        // A proof counts once, for one request.
        let proof = phone.prove("GET", &url, Some(&shown), now);
        let once = Shown {
            key: Some(&shown),
            proof: Some(&proof),
            sent: sent("GET", &url, PHONE),
        };
        assert!(keys.check_at(&once, now).is_ok());
        assert!(
            matches!(keys.check_at(&once, now), Err(Refusal::Proof(flaw)) if flaw.contains("used before"))
        );
        let elsewhere = Shown {
            sent: sent("POST", &url, PHONE),
            ..once
        };
        assert!(
            matches!(keys.check_at(&elsewhere, now), Err(Refusal::Proof(flaw)) if flaw.contains("another method"))
        );
    }

    #[tokio::test]
    async fn a_wrong_key_gets_nowhere_and_guessing_has_to_wait() {
        let (keys, _dir) = open();
        let (script, shown) = keys
            .make("  Backup\u{7} \u{202E}script ", None, Scopes::all())
            .unwrap();
        assert_eq!(script.name, "Backup script");
        assert_eq!(script.platform, "script");
        assert!(script.thumbprint.is_none() && script.address.is_none());
        assert!(keys.make(" \n ", None, Scopes::all()).is_err());
        let url = format!("{HERE}/v1/models");
        let now = now();
        assert_eq!(check(&keys, None, &shown, &url, now).unwrap(), script.id);

        let nothing = Shown {
            key: None,
            proof: None,
            sent: sent("GET", &url, PHONE),
        };
        assert!(matches!(keys.check_at(&nothing, now), Err(Refusal::NoKey)));
        let old = format!("sf-{}", "0f".repeat(32));
        assert!(matches!(
            check(&keys, None, &old, &url, now),
            Err(Refusal::OldKey)
        ));
        let (_, other) = code::new_key();
        let same_name = format!("{}{}", &shown[..17], &other[17..]);
        for (nth, wrong) in ["", "sf-test", &other, &same_name].into_iter().enumerate() {
            assert!(
                matches!(check(&keys, None, wrong, &url, now), Err(Refusal::WrongKey)),
                "wrong key {nth}"
            );
        }
        // The token from before is no guess. A client that still has it can send it as often as
        // it likes, and holds nobody up.
        for _ in 0..30 {
            assert!(matches!(
                check(&keys, None, &old, &url, now),
                Err(Refusal::OldKey)
            ));
        }
        // So that was 4 wrong tries from one place. After 10 in a minute, the answer is to wait.
        for _ in 0..6 {
            assert!(matches!(
                check(&keys, None, &other, &url, now),
                Err(Refusal::WrongKey)
            ));
        }
        assert!(matches!(
            check(&keys, None, &other, &url, now + 1),
            Err(Refusal::Wait(59))
        ));
        // The right key still gets in, and a new device from the same place still pairs: wrong
        // keys and wrong codes are counted apart.
        assert!(check(&keys, None, &shown, &url, now + 1).is_ok());
        pair(&keys, &Device::new(), there(), None).await;
        // After a while, guessing gets the plain answer again.
        assert!(matches!(
            check(&keys, None, &other, &url, now + 61),
            Err(Refusal::WrongKey)
        ));
    }

    #[tokio::test]
    async fn a_script_elsewhere_says_where_it_reaches_the_server() {
        let (keys, _dir) = open();
        assert!(!keys.knows(there()));
        let (script, _) = keys
            .make(
                "Backup",
                Some(&format!(
                    " https://{}:443/ ",
                    scenario()["owner.mac"].to_uppercase()
                )),
                Scopes::all(),
            )
            .unwrap();
        assert_eq!(script.address.as_deref(), Some(there()));
        // Until then nothing was let in there. Now the server answers at that address.
        assert!(keys.knows(there()));
        keys.remove(&script.id).unwrap();
        assert!(!keys.knows(there()));

        // Only over HTTPS. The server's own address needs no saying.
        assert!(
            keys.make(
                "Backup",
                Some(&scenario().fill("http://{owner.mac}")),
                Scopes::all()
            )
            .is_err()
        );
        let (here, _) = keys.make("Backup", Some(HERE), Scopes::all()).unwrap();
        assert!(here.address.is_none());
    }

    #[tokio::test]
    async fn one_device_cannot_use_up_what_the_others_need() {
        let (keys, _dir) = open();
        let (phone, tablet) = (Device::new(), Device::new());
        let (_, phone_key) = pair(&keys, &phone, there(), None).await;
        let (_, tablet_key) = pair(&keys, &tablet, there(), None).await;
        let url = format!("{}/v1/models", there());
        let now = now();

        // The phone sends as many requests as the server remembers of one device.
        let fill = |name: &str| {
            let mut state = keys.state();
            for count in 0..PROOFS {
                let made_up = proof::Proof {
                    thumbprint: phone.thumbprint(),
                    id: format!("{name}-{count}"),
                    at: now,
                };
                let _ = state.use_proof(made_up, now);
            }
        };
        fill("made-up");
        let full = check(&keys, Some(&phone), &phone_key, &url, now);
        assert!(matches!(full, Err(Refusal::Proof(flaw)) if flaw.contains("Too many")));
        // That's the phone's own trouble, and it passes.
        assert!(check(&keys, Some(&tablet), &tablet_key, &url, now).is_ok());
        let later = now + proof::SKEW + 2;
        assert!(check(&keys, Some(&phone), &phone_key, &url, later).is_ok());
        // Nor does it keep the phone from pairing again, if its key was taken away meanwhile.
        fill("more");
        let phone_id = code::read_key(&phone_key).unwrap().0;
        assert_eq!(keys.remove(&phone_id).unwrap(), [phone_id]);
        pair(&keys, &phone, there(), None).await;

        // A device that isn't let in yet gets far less. It can send its code again, but not
        // without end.
        let newcomer = Device::new();
        let offer = keys
            .offer(Some(there()), HERE, &who(None), false, None)
            .unwrap();
        let claim_at = format!("{}/v1/pairings/claim", there());
        let claim = |device: &Device| {
            let proof = device.prove("POST", &claim_at, None, now);
            let sent = sent("POST", &claim_at, PHONE);
            keys.claim(sent, there(), Some(&proof), &offer.code, "Tablet", "iPadOS")
        };
        for _ in 0..PROOFS_NEW {
            assert!(claim(&newcomer).is_ok());
        }
        assert!(matches!(claim(&newcomer), Err(Refusal::Proof(flaw)) if flaw.contains("Too many")));
        // Nobody else is held up by that.
        assert!(check(&keys, Some(&tablet), &tablet_key, &url, now).is_ok());
    }

    #[tokio::test(flavor = "multi_thread", worker_threads = 2)]
    async fn a_key_that_goes_while_its_guest_fetches_a_key_takes_that_one_along() {
        let (keys, _dir) = open();
        let handle = tokio::runtime::Handle::current();
        let claim_at = format!("{}/v1/pairings/claim", there());
        let key_at = format!("{}/v1/pairings/claim/key", there());
        // Not more rounds than wrong tries may come from everywhere in a minute: a guest that
        // comes too late counts as one.
        for round in 0..75 {
            // The host lets a guest in, and is taken away while the guest fetches its key: a
            // little later each time, so that it also happens in the middle of that.
            let (host, guest) = (Device::new(), Device::new());
            let (host_key, _) = pair(&keys, &host, there(), None).await;
            let by = Some(&*host_key.id);
            let offer = keys
                .offer(Some(there()), there(), &who(by), false, None)
                .unwrap();
            let place = format!("100.64.1.{round}");
            let proof = guest.prove("POST", &claim_at, None, now());
            let asked = sent("POST", &claim_at, &place);
            let claim = keys.claim(asked, there(), Some(&proof), &offer.code, "Guest", "iOS");
            let claim = claim.unwrap().claim;
            assert!(keys.allow(&offer.pairing.id, &who(by)).unwrap().is_some());

            let start = Arc::new(std::sync::Barrier::new(2));
            let fetching = std::thread::spawn({
                let (keys, start, handle) = (keys.clone(), start.clone(), handle.clone());
                let (key_at, proof) = (key_at.clone(), guest.prove("POST", &key_at, None, now()));
                move || {
                    start.wait();
                    let asked = sent("POST", &key_at, &place);
                    let got = handle.block_on(keys.collect(asked, Some(&proof), &claim, 0));
                    got.ok().flatten()
                }
            });
            let removing = std::thread::spawn({
                let (keys, start, id) = (keys.clone(), start.clone(), host_key.id.clone());
                move || {
                    start.wait();
                    let (began, later) = (Instant::now(), Duration::from_micros(round * 2));
                    while began.elapsed() < later {
                        std::hint::spin_loop();
                    }
                    keys.remove(&id).unwrap()
                }
            });
            let (fetched, removed) = (fetching.join().unwrap(), removing.join().unwrap());
            // Either the guest was in time, and went with its host, or it got nothing.
            let left = keys.list().unwrap();
            let is_alone = left.iter().all(|key| key.added_by.is_none());
            assert!(is_alone, "round {round}: {left:?}");
            if let Some((guest_key, _)) = fetched {
                assert!(removed.contains(&guest_key.id), "round {round}");
            }
        }
    }

    #[tokio::test]
    async fn a_key_that_is_removed_takes_along_what_it_let_in() {
        let (keys, _dir) = open();
        let (mac, phone, watch, tablet) =
            (Device::new(), Device::new(), Device::new(), Device::new());
        let (mac_key, mac_shown) = pair(&keys, &mac, there(), None).await;
        let (phone_key, _) = pair(&keys, &phone, there(), Some(&mac_key.id)).await;
        let (watch_key, _) = pair(&keys, &watch, there(), Some(&phone_key.id)).await;
        let (tablet_key, tablet_shown) = pair(&keys, &tablet, there(), None).await;
        assert_eq!(phone_key.added_by.as_ref(), Some(&mac_key.id));
        assert_eq!(keys.list().unwrap().len(), 4);

        // Whoever waits for a key to go hears of it.
        let waiting = tokio::spawn({
            let (keys, id) = (keys.clone(), watch_key.id.clone());
            async move { keys.gone(&id).await }
        });
        let pending = keys
            .offer(
                Some(there()),
                there(),
                &who(Some(&phone_key.id)),
                false,
                None,
            )
            .unwrap();
        tokio::task::yield_now().await;
        assert!(!waiting.is_finished());

        let gone = keys.remove(&mac_key.id).unwrap();
        assert_eq!(gone, [mac_key.id.clone(), phone_key.id, watch_key.id]);
        waiting.await.unwrap();
        assert!(
            keys.pairing(&pending.pairing.id).is_none(),
            "its codes go too"
        );
        let url = format!("{}/v1/models", there());
        assert!(matches!(
            check(&keys, Some(&mac), &mac_shown, &url, now()),
            Err(Refusal::WrongKey)
        ));
        assert_eq!(
            check(&keys, Some(&tablet), &tablet_shown, &url, now()).unwrap(),
            tablet_key.id
        );
        assert!(keys.remove(&mac_key.id).unwrap().is_empty());
        assert!(keys.knows(there()));
        keys.remove(&tablet_key.id).unwrap();
        assert!(!keys.knows(there()), "nobody comes through there anymore");
    }

    #[tokio::test]
    async fn a_key_that_nobody_uses_ends_by_itself() {
        let (keys, _dir) = open();
        let (script, shown) = keys.make("Monthly", None, Scopes::all()).unwrap();
        let url = format!("{HERE}/v1/models");
        let start = script.created_at;
        // Using it keeps it.
        assert!(check(&keys, None, &shown, &url, start + IDLE - 1).is_ok());
        assert!(check(&keys, None, &shown, &url, start + 2 * IDLE - 2).is_ok());
        let used = keys.store.key(&script.id).unwrap().unwrap().used_at;
        assert_eq!(used, start + 2 * IDLE - 2);
        assert!(matches!(
            check(&keys, None, &shown, &url, used + IDLE),
            Err(Refusal::WrongKey)
        ));
        // And then it's not in the list either.
        assert!(keys.store.key(&script.id).unwrap().is_none());
    }

    #[tokio::test]
    async fn a_code_is_not_for_guessing() {
        let (keys, _dir) = open();
        let phone = Device::new();
        let offer = keys
            .offer(Some(there()), HERE, &who(None), false, None)
            .unwrap();
        assert_eq!(
            offer.link,
            format!("{}/#pair={}", there(), offer.code.replace('-', ""))
        );
        let url = format!("{}/v1/pairings/claim", there());
        let claim = |code: &str, place| {
            let proof = phone.prove("POST", &url, None, now());
            keys.claim(
                sent("POST", &url, place),
                there(),
                Some(&proof),
                code,
                "iPhone",
                "iOS",
            )
        };
        // Without a proof, nothing counts, because nothing was tried.
        let unproven = keys.claim(
            sent("POST", &url, PHONE),
            there(),
            None,
            &offer.code,
            "iPhone",
            "iOS",
        );
        assert!(matches!(unproven, Err(Refusal::Proof(_))));
        for _ in 0..10 {
            assert!(matches!(
                claim("0000-0000-0000-0000", PHONE),
                Err(Refusal::WrongCode)
            ));
        }
        // Now even the right code has to wait, from there. From elsewhere it's still good.
        assert!(matches!(claim(&offer.code, PHONE), Err(Refusal::Wait(_))));
        assert!(claim(&offer.code, "100.64.0.8").is_ok());
    }

    /// Pair a device on the local network, with the owner allowing it. Without a key pair of its
    /// own, it's a browser there.
    async fn pair_near(keys: &Keys, device: Option<&Device>) -> (Key, String) {
        let offer = keys.offer(Some(NEAR), HERE, &who(None), false, None);
        let offer = offer.unwrap();
        let (claim_at, key_at) = (
            format!("{NEAR}/v1/pairings/claim"),
            format!("{NEAR}/v1/pairings/claim/key"),
        );
        let proof = |at: &str| device.map(|device| device.prove("POST", at, None, now()));
        let claim = keys.claim(
            near("POST", &claim_at, TABLET),
            NEAR,
            proof(&claim_at).as_deref(),
            &offer.code,
            "Tablet",
            "browser",
        );
        let claim = claim.unwrap();
        assert!(keys.allow(&offer.pairing.id, &who(None)).unwrap().is_some());
        let proof = proof(&key_at);
        let got = keys.collect(
            near("POST", &key_at, TABLET),
            proof.as_deref(),
            &claim.claim,
            0,
        );
        got.await.unwrap().unwrap()
    }

    #[tokio::test]
    async fn a_key_only_counts_the_way_it_was_paired() {
        let (keys, _dir) = open();
        let ask = |key: &str, proof: Option<&str>, sent: Sent| {
            let shown = Shown {
                key: Some(key),
                proof,
                sent,
            };
            keys.check(&shown).map(|caller| caller.key.unwrap())
        };
        let (far, near_at) = (
            format!("{}/v1/models", there()),
            format!("{NEAR}/v1/models"),
        );

        // Paired over HTTPS: it never starts to cross the local network, even with a good proof.
        let phone = Device::new();
        let (key, shown) = pair(&keys, &phone, there(), None).await;
        let proof = phone.prove("GET", &near_at, Some(&shown), now());
        let refused = ask(&shown, Some(&proof), near("GET", &near_at, TABLET));
        assert!(matches!(refused, Err(Refusal::Way(_))), "{refused:?}");
        let proof = phone.prove("GET", &far, Some(&shown), now());
        assert_eq!(
            ask(&shown, Some(&proof), sent("GET", &far, PHONE)).unwrap(),
            key.id
        );

        // Paired there by an app, which keeps a key pair to itself: only there, and with a proof.
        let app = Device::new();
        let (key, shown) = pair_near(&keys, Some(&app)).await;
        assert_eq!(key.address.as_deref(), Some(NEAR));
        assert_eq!(key.thumbprint, Some(app.thumbprint()));
        let proof = app.prove("GET", &near_at, Some(&shown), now());
        assert_eq!(
            ask(&shown, Some(&proof), near("GET", &near_at, TABLET)).unwrap(),
            key.id
        );
        let unproven = ask(&shown, None, near("GET", &near_at, TABLET));
        assert!(matches!(unproven, Err(Refusal::Proof(_))), "{unproven:?}");
        let proof = app.prove("GET", &far, Some(&shown), now());
        let refused = ask(&shown, Some(&proof), sent("GET", &far, PHONE));
        assert!(matches!(refused, Err(Refusal::Way(_))), "{refused:?}");

        // Paired there by a browser, which can't keep one: its key works by itself, and only there.
        let (key, shown) = pair_near(&keys, None).await;
        assert_eq!(
            (key.address.as_deref(), &key.thumbprint),
            (Some(NEAR), &None)
        );
        assert_eq!(
            ask(&shown, None, near("GET", &near_at, TABLET)).unwrap(),
            key.id
        );
        for elsewhere in [sent("GET", &far, PHONE), sent("GET", HERE, LOCAL)] {
            let refused = ask(&shown, None, elsewhere);
            assert!(matches!(refused, Err(Refusal::Way(_))), "{refused:?}");
        }
        // The local network isn't where the next device is sent by itself.
        let offer = keys.offer(None, HERE, &who(None), false, None).unwrap();
        assert_eq!(offer.pairing.address, there());

        // Everywhere else, a device without a key pair still gets no key.
        let offer = keys
            .offer(Some(there()), HERE, &who(None), false, None)
            .unwrap();
        let claim_at = format!("{}/v1/pairings/claim", there());
        let unproven = keys.claim(
            sent("POST", &claim_at, PHONE),
            there(),
            None,
            &offer.code,
            "Tablet",
            "browser",
        );
        assert!(matches!(unproven, Err(Refusal::Proof(_))));
    }

    #[tokio::test]
    async fn only_addresses_that_can_be_trusted_are_taken() {
        let (keys, _dir) = open();
        let address = |address: &str| {
            keys.offer(Some(address), HERE, &who(None), false, None)
                .map(|offer| offer.pairing.address)
        };
        assert_eq!(
            address(&format!(
                "https://{}/",
                scenario()["owner.mac"].to_uppercase()
            ))
            .unwrap(),
            there()
        );
        assert_eq!(
            address(&scenario().fill("https://{owner.mac}:443")).unwrap(),
            there()
        );
        assert_eq!(
            address(&scenario().fill("https://{owner.mac}:8443")).unwrap(),
            scenario().fill("https://{owner.mac}:8443")
        );
        assert_eq!(address(HERE).unwrap(), HERE);
        // This computer's own address on a local network, which nothing encrypts.
        assert_eq!(address(&format!("{NEAR}/")).unwrap(), NEAR);
        assert_eq!(address("http://10.0.0.5:80").unwrap(), "http://10.0.0.5");
        for wrong in [
            "http://203.0.113.9:7827",
            "http://100.64.0.7:7827",
            "http://192.168.1.23:7827/starfen",
            "http://192.168.1.23:0",
            "http://192.168.1:7827",
            scenario().fill("http://{owner.mac}").as_str(),
            &scenario()["owner.mac"],
            "https://",
            scenario().fill("https://{owner.mac}/starfen").as_str(),
            scenario().fill("https://{owner.name}@{owner.mac}").as_str(),
            scenario().fill("https://{owner.mac}:0").as_str(),
            "https://localhost",
            "https://127.0.0.1:7827",
            "http://127.0.0.1:9999",
            "http://localhost:7827",
        ] {
            let error = address(wrong).unwrap_err().to_string();
            assert!(error.contains(HERE), "{wrong}: {error}");
        }

        // Without an address, it's where the one who asks came through, or where the last device did.
        let from = |from: &str| {
            keys.offer(None, from, &who(None), false, None)
                .unwrap()
                .pairing
                .address
        };
        assert_eq!(from(HERE), HERE);
        assert_eq!(from(there()), there());
        pair(&keys, &Device::new(), there(), None).await;
        assert_eq!(from(HERE), there());

        // Only the owner allows beforehand, and only on this computer.
        assert!(keys.offer(None, HERE, &who(None), true, None).is_ok());
        assert!(
            keys.offer(None, HERE, &who(Some("key_a")), true, None)
                .is_err()
        );
        assert!(
            keys.offer(Some(there()), HERE, &who(None), true, None)
                .is_err()
        );
        assert!(keys.offer(None, there(), &who(None), true, None).is_err());
    }

    #[tokio::test]
    async fn whoever_waits_hears_when_a_device_asks() {
        let (keys, _dir) = open();
        let offer = keys.offer(None, HERE, &who(None), true, None).unwrap();
        let id = offer.pairing.id.clone();
        assert_eq!(keys.watch(&id, 0).await.unwrap().status(now()), "waiting");
        assert!(keys.watch("pair_none", 5).await.is_none());
        let watching = tokio::spawn({
            let (keys, id) = (keys.clone(), id.clone());
            async move { keys.watch(&id, 30).await }
        });
        tokio::task::yield_now().await;

        let phone = Device::new();
        let url = format!("{HERE}/v1/pairings/claim");
        let proof = phone.prove("POST", &url, None, now());
        let claim = keys.claim(
            sent("POST", &url, LOCAL),
            HERE,
            Some(&proof),
            &offer.code,
            "Chrome",
            "web",
        );
        let claim = claim.unwrap();
        assert!(claim.check.is_none(), "it was allowed beforehand");
        assert_eq!(watching.await.unwrap().unwrap().status(now()), "approved");

        let url = format!("{HERE}/v1/pairings/claim/key");
        let proof = phone.prove("POST", &url, None, now());
        let got = keys
            .collect(sent("POST", &url, LOCAL), Some(&proof), &claim.claim, 5)
            .await;
        let (key, _) = got.unwrap().unwrap();
        assert_eq!((&*key.name, &*key.platform), ("Chrome", "web"));
        assert_eq!(key.address.as_deref(), Some(HERE));
        assert!(key.source.is_none());

        // The one who is denied hears of it too, while it waits.
        let offer = keys
            .offer(Some(there()), HERE, &who(None), false, None)
            .unwrap();
        let url = format!("{}/v1/pairings/claim", there());
        let proof = phone.prove("POST", &url, None, now());
        let claim = keys.claim(
            sent("POST", &url, PHONE),
            there(),
            Some(&proof),
            &offer.code,
            "",
            "",
        );
        let claim = claim.unwrap();
        let asking = keys.pairing(&offer.pairing.id).unwrap();
        assert_eq!(asking.asking().unwrap().name, "A device");
        let waiting = tokio::spawn({
            let keys = keys.clone();
            async move {
                let url = format!("{}/v1/pairings/claim/key", there());
                let proof = phone.prove("POST", &url, None, now());
                keys.collect(sent("POST", &url, PHONE), Some(&proof), &claim.claim, 30)
                    .await
            }
        });
        tokio::task::yield_now().await;
        assert!(keys.deny(&offer.pairing.id));
        assert!(matches!(waiting.await.unwrap(), Err(Refusal::Denied)));
    }
}
