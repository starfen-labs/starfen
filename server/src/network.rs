//! The local network: whether devices on it reach this server directly, over plain HTTP. That's
//! off until the owner says so, and then it counts on the networks they said it on.

use std::{
    ffi::OsString,
    fs,
    net::{Ipv4Addr, SocketAddr, SocketAddrV4, UdpSocket},
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::Duration,
};

use anyhow::Result;
use futures_util::future::BoxFuture;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::{
    sync::watch,
    time::{Instant, sleep, timeout},
};
use tracing::{info, warn};

use crate::{
    config::{load, save},
    objects::Invalid,
};

/// Whether the owner wants this and on which networks, in the folder with all that Starfen keeps.
const FILE: &str = "network.json";

/// For how long what was seen of the network counts. After that, whoever asks has it seen again.
const FRESH: Duration = Duration::from_secs(3);
/// How long an answer waits for a look that's under way, before it says what's known.
const WAIT: Duration = Duration::from_millis(400);
/// How long switching it on waits for the server to listen there.
const SETTLE: Duration = Duration::from_secs(2);
/// While it's on: how often the address is compared with the last one, which costs nothing, and
/// how often all of it is seen again on a network that isn't let in.
const WATCH: Duration = Duration::from_secs(5);
const AWAY: Duration = Duration::from_secs(30);
/// How many networks are remembered. The oldest goes first.
const MOST: usize = 32;

const NOWHERE: &str = "This computer isn't on a local network right now.";
const UNKNOWN: &str = "Starfen can't tell which network this is yet, so it lets nobody in here. \
                       Try again in a moment.";
const STOPPING: &str = "Starfen is stopping.";

#[derive(Default, Deserialize, Serialize)]
#[serde(default)]
struct Settings {
    on: bool,
    /// The networks that the owner said yes on, each by what tells it from others.
    allowed: Vec<String>,
}

/// Where this computer is right now.
#[derive(Clone, Debug, PartialEq)]
pub struct Place {
    /// Its own address there, with the port that the server listens at.
    pub address: SocketAddrV4,
    /// What tells this network from others: its router. `None` if nothing does.
    pub network: Option<String>,
}

/// Tells where this computer is. The system does, and in tests something that stands in for it.
pub trait Probe: Send + Sync {
    /// Its address on the local network. Nothing is sent for this, so it can be asked often.
    fn address(&self) -> Option<Ipv4Addr>;
    /// The address, and which network that is.
    fn look(&self) -> BoxFuture<'_, Option<Place>>;
}

pub struct Network {
    file: PathBuf,
    probe: Box<dyn Probe>,
    state: Mutex<State>,
    /// Where the server is to listen: only on a network that the owner lets in.
    door: watch::Sender<Option<SocketAddrV4>>,
    /// Counts up when the listener says how that went, and when the switch moves.
    told: watch::Sender<u64>,
    /// One look or change at a time.
    busy: tokio::sync::Mutex<()>,
}

#[derive(Default)]
struct State {
    on: bool,
    allowed: Vec<String>,
    place: Option<Place>,
    looked: Option<Instant>,
    /// Where the server listens right now.
    open: Option<SocketAddrV4>,
    /// Why it doesn't listen where it should.
    problem: Option<String>,
    /// The server stops. Nothing opens from here on.
    closed: bool,
}

impl Network {
    /// `home` is the folder that holds everything Starfen keeps.
    pub fn open(home: &Path, probe: Box<dyn Probe>) -> Result<Arc<Self>> {
        let file = home.join(FILE);
        let settings: Settings = load(&file)?;
        let state = State {
            on: settings.on,
            allowed: settings.allowed,
            ..State::default()
        };
        Ok(Arc::new(Self {
            file,
            probe,
            state: Mutex::new(state),
            door: watch::Sender::new(None),
            told: watch::Sender::new(0),
            busy: tokio::sync::Mutex::default(),
        }))
    }

    /// Where to listen, as it changes. `None` closes it, and ends what came in through it.
    pub fn door(&self) -> watch::Receiver<Option<SocketAddrV4>> {
        self.door.subscribe()
    }

    /// The listener says how it went at an address: it listens there, or why it can't.
    pub fn listening(&self, at: SocketAddrV4, how: Result<(), String>) {
        let mut state = self.state();
        if *self.door.borrow() != Some(at) {
            return;
        }
        match how {
            Ok(()) => {
                info!("devices on the local network reach Starfen at http://{at}");
                (state.open, state.problem) = (Some(at), None);
            }
            Err(why) => {
                warn!("Starfen can't listen on the local network: {why}");
                (state.open, state.problem) = (None, Some(why));
            }
        }
        drop(state);
        self.told.send_modify(|count| *count += 1);
    }

    /// What a patch wants, as in RFC 7396: `{ "on": true }`. One that says nothing wants nothing.
    /// Nothing changes yet.
    pub fn check(&self, patch: &Value) -> Result<Option<bool>, Invalid> {
        let invalid = || {
            Invalid::new(
                "network",
                "'network' is an object with 'on': true or false.",
            )
        };
        let patch = patch.as_object().ok_or_else(invalid)?;
        if patch.keys().any(|name| name != "on") {
            return Err(invalid());
        }
        let on = patch.get("on").map(|on| on.as_bool().ok_or_else(invalid));
        on.transpose()
    }

    /// Switch it on for the network that this computer is on, which the others it was on for
    /// outlive. Or switch it off, which forgets them all.
    pub async fn turn(&self, on: bool) -> Result<(), Invalid> {
        let invalid = |why: &str| Invalid::new("network", why);
        let _busy = self.busy.lock().await;
        if self.state().closed {
            return Err(invalid(STOPPING));
        }
        let place = if on { self.probe.look().await } else { None };
        let network = match (on, &place) {
            (false, _) => None,
            (true, None) => return Err(invalid(NOWHERE)),
            (true, Some(place)) => Some(place.network.clone().ok_or_else(|| invalid(UNKNOWN))?),
        };
        let kept = self.keep(|settings| {
            settings.on = on;
            match &network {
                Some(network) => {
                    settings.allowed.retain(|known| known != network);
                    settings.allowed.push(network.clone());
                    let extra = settings.allowed.len().saturating_sub(MOST);
                    settings.allowed.drain(..extra);
                }
                None => settings.allowed.clear(),
            }
        });
        kept.map_err(|error| invalid(&format!("{error:#}.")))?;
        let mut told = self.told.subscribe();
        {
            let mut state = self.state();
            if on {
                (state.place, state.looked) = (place, Some(Instant::now()));
            }
            self.settle(&mut state);
        }
        self.told.send_modify(|count| *count += 1);
        if on {
            // The answer says where devices reach it, so it waits for the server to listen there.
            let settled = async { while !self.is_settled() && told.changed().await.is_ok() {} };
            let _ = timeout(SETTLE, settled).await;
        } else {
            info!("devices on the local network no longer reach Starfen directly");
        }
        Ok(())
    }

    /// See again where this computer is, unless that was done a moment ago. An answer that needs
    /// it waits a moment for that, and no longer.
    pub async fn look(self: &Arc<Self>) {
        if self.is_fresh() {
            return;
        }
        let this = self.clone();
        let looking = tokio::spawn(async move { this.see(false).await });
        let _ = timeout(WAIT, looking).await;
    }

    /// Where devices on the local network reach the server right now, if they do.
    pub fn address(&self) -> Option<String> {
        self.state().open.map(|at| format!("http://{at}"))
    }

    /// Whether a request that came in at this address is from a network that the owner lets in,
    /// seen just now. If it is, the address that it's known by.
    pub async fn lets_in(&self, at: SocketAddr) -> Option<String> {
        if !self.is_fresh() {
            self.see(true).await;
        }
        let state = self.state();
        let open = state.open.filter(|open| SocketAddr::V4(*open) == at)?;
        let is_fresh = state.looked.is_some_and(|at| at.elapsed() < 2 * FRESH);
        is_fresh.then(|| format!("http://{open}"))
    }

    /// `on` is what the owner wants. `address` is where devices reach it now, `here` where they
    /// would on this network, and `paused` says that it's on, but not for this one.
    pub fn show(&self) -> Value {
        let state = self.state();
        let here = state.place.as_ref();
        let is_let_in = |place: &&Place| self.is_let_in(&state, place);
        let is_known = here.is_some_and(|place| place.network.is_some());
        let unknown = (state.on && here.is_some() && !is_known).then(|| UNKNOWN.to_owned());
        json!({
            "on": state.on,
            "address": state.open.map(|at| format!("http://{at}")),
            "here": here.map(|place| format!("http://{}", place.address)),
            "paused": state.on && is_known && here.filter(is_let_in).is_none(),
            "problem": state.problem.clone().filter(|_| state.on).or(unknown),
        })
    }

    /// When the server starts. While it's on, this notices that the computer moved to another
    /// network, also when nobody asks: to close there, and to open again when it's back.
    pub fn start(self: &Arc<Self>) {
        let this = self.clone();
        tokio::spawn(async move {
            let mut told = this.told.subscribe();
            loop {
                let (is_on, is_closed) = {
                    let state = this.state();
                    (state.on, state.closed)
                };
                if is_closed {
                    return;
                }
                if !is_on {
                    // Nothing runs until the owner switches it on.
                    if told.changed().await.is_err() {
                        return;
                    }
                    continue;
                }
                if this.has_moved() {
                    this.see(false).await;
                }
                sleep(WATCH).await;
            }
        });
    }

    /// When the server stops: nothing comes in from the local network anymore.
    pub fn close(&self) {
        let mut state = self.state();
        state.closed = true;
        self.settle(&mut state);
        drop(state);
        self.told.send_modify(|count| *count += 1);
    }

    /// Whether another look is due without anyone asking: the address is another one, or this
    /// network isn't let in and was last seen a while ago.
    fn has_moved(&self) -> bool {
        let now = self.probe.address();
        let state = self.state();
        let Some(looked) = state.looked else {
            return true;
        };
        let last = state.place.as_ref().map(|place| *place.address.ip());
        now != last || (state.open.is_none() && looked.elapsed() >= AWAY)
    }

    /// See where this computer is, and listen there or not. `sure` waits for a look that someone
    /// else began. Without it, that one is enough.
    async fn see(&self, sure: bool) {
        let _busy = if sure {
            self.busy.lock().await
        } else {
            match self.busy.try_lock() {
                Ok(busy) => busy,
                Err(_) => return,
            }
        };
        if self.is_fresh() {
            return;
        }
        let place = self.probe.look().await;
        let mut state = self.state();
        (state.place, state.looked) = (place, Some(Instant::now()));
        self.settle(&mut state);
    }

    /// Listen where the owner lets devices in, and nowhere else.
    fn settle(&self, state: &mut State) {
        let here = state.place.as_ref();
        let wanted = here.filter(|place| self.is_let_in(state, place));
        let wanted = wanted.map(|place| place.address);
        let is_new = self.door.send_if_modified(|door| {
            let is_new = *door != wanted;
            *door = wanted;
            is_new
        });
        if is_new {
            (state.open, state.problem) = (None, None);
        } else if wanted.is_some() && state.problem.take().is_some() {
            // It couldn't listen there the last time. Whatever was in the way may be gone.
            self.door.send_modify(|_| {});
        }
    }

    fn is_let_in(&self, state: &State, place: &Place) -> bool {
        let is_allowed = |network: &String| state.allowed.contains(network);
        state.on && !state.closed && place.network.as_ref().is_some_and(is_allowed)
    }

    fn is_fresh(&self) -> bool {
        let state = self.state();
        state.looked.is_some_and(|at| at.elapsed() < FRESH)
    }

    /// Whether the listener said how it went with what's wanted now.
    fn is_settled(&self) -> bool {
        let state = self.state();
        state.open == *self.door.borrow() || state.problem.is_some()
    }

    /// Change what's kept: in the file first, so that what counts here also does after a restart.
    fn keep(&self, change: impl FnOnce(&mut Settings)) -> Result<()> {
        let mut state = self.state();
        let mut settings = Settings {
            on: state.on,
            allowed: state.allowed.clone(),
        };
        change(&mut settings);
        save(&self.file, &settings)?;
        (state.on, state.allowed) = (settings.on, settings.allowed);
        Ok(())
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// What tells where this computer is: the system, or the file that `STARFEN_NETWORK` names, for a
/// computer whose network Starfen can't see. `port` is where the server listens.
pub fn probe(port: u16, file: Option<OsString>) -> Box<dyn Probe> {
    match file.filter(|file| !file.is_empty()) {
        Some(file) => Box::new(Written(file.into())),
        None => Box::new(System { port }),
    }
}

/// A file that says it in one line: the address with its port, and a name for the network.
struct Written(PathBuf);

impl Written {
    fn read(&self) -> Option<Place> {
        let text = fs::read_to_string(&self.0).ok()?;
        let mut words = text.split_whitespace();
        let address = words.next()?.parse().ok()?;
        let network = words.next().map(str::to_owned);
        Some(Place { address, network })
    }
}

impl Probe for Written {
    fn address(&self) -> Option<Ipv4Addr> {
        self.read().map(|place| *place.address.ip())
    }

    fn look(&self) -> BoxFuture<'_, Option<Place>> {
        Box::pin(async { self.read() })
    }
}

struct System {
    port: u16,
}

impl Probe for System {
    fn address(&self) -> Option<Ipv4Addr> {
        own_address()
    }

    fn look(&self) -> BoxFuture<'_, Option<Place>> {
        Box::pin(async {
            let own = own_address()?;
            let address = SocketAddrV4::new(own, self.port);
            let network = router(own).await;
            Some(Place { address, network })
        })
    }
}

/// This computer's address on the network that leads out, if that's a private one. A socket that
/// would send there knows it, and nothing is sent.
fn own_address() -> Option<Ipv4Addr> {
    let socket = UdpSocket::bind((Ipv4Addr::UNSPECIFIED, 0)).ok()?;
    socket.connect((Ipv4Addr::new(192, 0, 2, 1), 9)).ok()?;
    match socket.local_addr().ok()? {
        SocketAddr::V4(own) if own.ip().is_private() => Some(*own.ip()),
        _ => None,
    }
}

/// The router that leads out, by its address and its card's: networks often share the first, never
/// the second. The settings say both, as `arp` tells only Apple's programs since macOS 27.
#[cfg(target_os = "macos")]
async fn router(own: Ipv4Addr) -> Option<String> {
    let first = setting("State:/Network/Global/IPv4").await?;
    let service = said(&first, "PrimaryService")?;
    let service = setting(&format!("State:/Network/Service/{service}/IPv4")).await?;
    router_said(&service, own)
}

#[cfg(target_os = "linux")]
async fn router(_own: Ipv4Addr) -> Option<String> {
    let routes = tokio::fs::read_to_string("/proc/net/route").await.ok()?;
    let gateway = gateway_listed(&routes)?;
    let known = tokio::fs::read_to_string("/proc/net/arp").await.ok()?;
    Some(format!("{gateway} {}", card_listed(&known, gateway)?))
}

#[cfg(not(any(target_os = "macos", target_os = "linux")))]
async fn router(_own: Ipv4Addr) -> Option<String> {
    None
}

/// What the system's settings hold under a name, as `scutil` prints it, if it answers soon.
#[cfg(target_os = "macos")]
async fn setting(name: &str) -> Option<String> {
    use tokio::io::AsyncWriteExt;
    let mut program = tokio::process::Command::new("/usr/sbin/scutil")
        .stdin(std::process::Stdio::piped())
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::null())
        .kill_on_drop(true)
        .spawn()
        .ok()?;
    let mut input = program.stdin.take()?;
    let answer = async {
        input.write_all(format!("show {name}\n").as_bytes()).await?;
        drop(input);
        program.wait_with_output().await
    };
    let output = timeout(Duration::from_secs(2), answer).await.ok()?.ok()?;
    let printed = String::from_utf8_lossy(&output.stdout).into_owned();
    output.status.success().then_some(printed)
}

/// A value in what `scutil` prints: `Router : 192.168.1.1`.
#[cfg(any(target_os = "macos", test))]
fn said<'a>(printed: &'a str, name: &str) -> Option<&'a str> {
    let mut pairs = printed.lines().filter_map(|line| line.split_once(" : "));
    pairs.find_map(|(key, value)| (key.trim() == name).then(|| value.trim()))
}

/// The router of the network where this computer has the address `own`, as a Mac's settings have
/// it. A VPN may have given that address, and then no router tells where this is.
#[cfg(any(target_os = "macos", test))]
fn router_said(service: &str, own: Ipv4Addr) -> Option<String> {
    let (_, addresses) = service.split_once("Addresses : <array> {")?;
    let (addresses, _) = addresses.split_once('}')?;
    let mut addresses = addresses.lines().filter_map(|line| line.split_once(" : "));
    let is_there = addresses.any(|(_, one)| one.trim().parse() == Ok(own));
    let gateway: Ipv4Addr = said(service, "Router")?.parse().ok()?;
    let seen: Ipv4Addr = said(service, "ARPResolvedIPAddress")?.parse().ok()?;
    let card = card(said(service, "ARPResolvedHardwareAddress")?)?;
    let is_sure = is_there && gateway.is_private() && seen == gateway;
    is_sure.then(|| format!("{gateway} {card}"))
}

/// The router in Linux's list of routes: the line that leads everywhere. It writes an address as
/// one number, in the order that the bytes have in memory.
#[cfg(any(target_os = "linux", test))]
fn gateway_listed(routes: &str) -> Option<Ipv4Addr> {
    let gateway = routes.lines().skip(1).find_map(|line| {
        let mut columns = line.split_whitespace().skip(1);
        let (to, gateway) = (columns.next()?, columns.next()?);
        (to == "00000000").then(|| u32::from_str_radix(gateway, 16).ok())?
    })?;
    let gateway = Ipv4Addr::from(gateway.to_ne_bytes());
    gateway.is_private().then_some(gateway)
}

/// The card of an address in Linux's list of neighbours: the fourth column.
#[cfg(any(target_os = "linux", test))]
fn card_listed(known: &str, of: Ipv4Addr) -> Option<String> {
    let of = of.to_string();
    known.lines().skip(1).find_map(|line| {
        let mut columns = line.split_whitespace();
        (columns.next()? == of).then(|| card(columns.nth(2)?))?
    })
}

/// A network card's address, written one way. None that's still unknown counts: that's all zeros.
#[cfg(any(target_os = "macos", target_os = "linux", test))]
fn card(written: &str) -> Option<String> {
    let parts: Vec<_> = written.split(':').collect();
    let numbers = parts.iter().map(|part| u8::from_str_radix(part, 16));
    let numbers: Vec<u8> = numbers.collect::<Result<_, _>>().ok()?;
    let is_card = numbers.len() == 6 && numbers.iter().any(|number| *number != 0);
    let written = numbers.iter().map(|number| format!("{number:02x}"));
    is_card.then(|| written.collect::<Vec<_>>().join(":"))
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicUsize, Ordering};

    use super::*;

    /// Stands in for the system: the test says where the computer is, and counts the looks.
    #[derive(Default)]
    struct Stand {
        place: Mutex<Option<Place>>,
        looks: AtomicUsize,
    }

    impl Probe for Arc<Stand> {
        fn address(&self) -> Option<Ipv4Addr> {
            let place = self.place.lock().unwrap();
            place.as_ref().map(|place| *place.address.ip())
        }

        fn look(&self) -> BoxFuture<'_, Option<Place>> {
            self.looks.fetch_add(1, Ordering::Relaxed);
            let place = self.place.lock().unwrap().clone();
            Box::pin(async { place })
        }
    }

    const HOME: &str = "192.168.1.1 a4:5e:60:0c:01:9f";
    const CAFE: &str = "192.168.1.1 00:11:22:33:44:55";

    fn at(address: &str, network: Option<&str>) -> Option<Place> {
        Some(Place {
            address: address.parse().unwrap(),
            network: network.map(str::to_owned),
        })
    }

    struct Fixture {
        dir: tempfile::TempDir,
        stand: Arc<Stand>,
    }

    impl Fixture {
        fn new() -> Self {
            Self {
                dir: tempfile::tempdir().unwrap(),
                stand: Arc::default(),
            }
        }

        fn open(&self) -> Arc<Network> {
            let network = Network::open(self.dir.path(), Box::new(self.stand.clone())).unwrap();
            // Stands in for the listener: it listens wherever it's told to.
            let (mut door, this) = (network.door(), network.clone());
            tokio::spawn(async move {
                loop {
                    let wanted = *door.borrow_and_update();
                    if let Some(at) = wanted {
                        this.listening(at, Ok(()));
                    }
                    if door.changed().await.is_err() {
                        return;
                    }
                }
            });
            network
        }

        fn moves(&self, place: Option<Place>) {
            *self.stand.place.lock().unwrap() = place;
        }
    }

    #[tokio::test(start_paused = true)]
    async fn it_is_off_until_the_owner_says_so_and_then_only_on_that_network() {
        let fixture = Fixture::new();
        fixture.moves(at("192.168.1.23:7827", Some(HOME)));
        let network = fixture.open();
        network.look().await;
        let shown = network.show();
        assert_eq!(shown["on"], false);
        assert_eq!(shown["address"], Value::Null);
        // Where it would be, so that whoever asks the owner can say it.
        assert_eq!(shown["here"], "http://192.168.1.23:7827");
        assert!(network.address().is_none() && network.door().borrow().is_none());

        network.turn(true).await.unwrap();
        let shown = network.show();
        assert_eq!(shown["on"], true);
        assert_eq!(shown["address"], "http://192.168.1.23:7827");
        assert_eq!(
            (&shown["paused"], &shown["problem"]),
            (&json!(false), &Value::Null)
        );
        let local: SocketAddr = "192.168.1.23:7827".parse().unwrap();
        assert_eq!(
            network.lets_in(local).await.unwrap(),
            "http://192.168.1.23:7827"
        );
        assert!(
            network
                .lets_in("192.168.1.24:7827".parse().unwrap())
                .await
                .is_none()
        );

        // Another network, with the very same addresses: nobody gets in there, and it says so.
        fixture.moves(at("192.168.1.23:7827", Some(CAFE)));
        sleep(2 * FRESH).await;
        assert!(network.lets_in(local).await.is_none());
        let shown = network.show();
        assert_eq!(
            (&shown["on"], &shown["paused"]),
            (&json!(true), &json!(true))
        );
        assert_eq!(shown["address"], Value::Null);
        assert!(network.door().borrow().is_none());

        // The owner says yes here too, and both count from then on.
        network.turn(true).await.unwrap();
        assert_eq!(network.show()["address"], "http://192.168.1.23:7827");
        fixture.moves(at("192.168.1.40:7827", Some(HOME)));
        sleep(2 * FRESH).await;
        network.look().await;
        assert_eq!(network.show()["address"], "http://192.168.1.40:7827");

        // It's kept, and off forgets every network.
        drop(network);
        let network = fixture.open();
        network.look().await;
        assert_eq!(network.show()["address"], "http://192.168.1.40:7827");
        network.turn(false).await.unwrap();
        let shown = network.show();
        assert_eq!(
            (&shown["on"], &shown["address"]),
            (&json!(false), &Value::Null)
        );
        assert!(
            network
                .lets_in("192.168.1.40:7827".parse().unwrap())
                .await
                .is_none()
        );
        let kept = fs::read_to_string(fixture.dir.path().join(FILE)).unwrap();
        let kept: Value = serde_json::from_str(&kept).unwrap();
        assert_eq!(kept, json!({ "on": false, "allowed": [] }));
    }

    #[tokio::test(start_paused = true)]
    async fn it_only_opens_where_it_can_tell_the_network() {
        let fixture = Fixture::new();
        let network = fixture.open();
        // Nowhere: there's nothing to switch on.
        let nowhere = network.turn(true).await.unwrap_err();
        assert_eq!(nowhere.message, NOWHERE);
        assert_eq!(network.show()["on"], false);
        // A network without a router that could tell it from others.
        fixture.moves(at("10.0.0.5:7827", None));
        let unknown = network.turn(true).await.unwrap_err();
        assert_eq!(unknown.message, UNKNOWN);
        assert_eq!(network.show()["on"], false);

        fixture.moves(at("10.0.0.5:7827", Some(HOME)));
        network.turn(true).await.unwrap();
        assert_eq!(network.show()["address"], "http://10.0.0.5:7827");
        // Later it can't be told anymore: closed, and the reason is there to read.
        fixture.moves(at("10.0.0.5:7827", None));
        sleep(2 * FRESH).await;
        network.look().await;
        let shown = network.show();
        assert_eq!(
            (&shown["address"], &shown["paused"]),
            (&Value::Null, &json!(false))
        );
        assert_eq!(shown["problem"], UNKNOWN);
        // And with no network at all, there's nothing to say but that.
        fixture.moves(None);
        sleep(2 * FRESH).await;
        network.look().await;
        let shown = network.show();
        assert_eq!(
            (&shown["here"], &shown["problem"]),
            (&Value::Null, &Value::Null)
        );
    }

    #[tokio::test(start_paused = true)]
    async fn it_looks_when_someone_asks_and_follows_the_computer_while_it_is_on() {
        let fixture = Fixture::new();
        fixture.moves(at("192.168.1.23:7827", Some(HOME)));
        let network = fixture.open();
        network.start();
        // Off: nothing looks by itself, however long it takes.
        sleep(10 * AWAY).await;
        assert_eq!(fixture.stand.looks.load(Ordering::Relaxed), 0);
        // Many ask at once, and it's seen once.
        for _ in 0..5 {
            network.look().await;
        }
        assert_eq!(fixture.stand.looks.load(Ordering::Relaxed), 1);

        network.turn(true).await.unwrap();
        let looks = fixture.stand.looks.load(Ordering::Relaxed);
        // On and at home: the address is compared, and nothing else is asked.
        sleep(10 * AWAY).await;
        assert_eq!(fixture.stand.looks.load(Ordering::Relaxed), looks);
        // The computer leaves, and nobody asks: it closes by itself.
        fixture.moves(at("172.20.10.4:7827", Some(CAFE)));
        sleep(2 * WATCH).await;
        assert!(network.door().borrow().is_none());
        assert_eq!(network.show()["paused"], true);
        // Back home, at another address than before: open again, by itself.
        fixture.moves(at("192.168.1.31:7827", Some(HOME)));
        sleep(2 * WATCH).await;
        assert_eq!(network.address().unwrap(), "http://192.168.1.31:7827");

        // Once the server stops, nothing opens.
        network.close();
        assert!(network.door().borrow().is_none() && network.address().is_none());
        assert_eq!(network.turn(true).await.unwrap_err().message, STOPPING);
    }

    #[tokio::test(start_paused = true)]
    async fn it_says_why_it_cannot_listen_and_tries_again() {
        let fixture = Fixture::new();
        fixture.moves(at("192.168.1.23:7827", Some(HOME)));
        let network = Network::open(fixture.dir.path(), Box::new(fixture.stand.clone())).unwrap();
        // This listener finds the port taken, the first time.
        let (mut door, this) = (network.door(), network.clone());
        tokio::spawn(async move {
            let mut tries = 0;
            loop {
                if let Some(at) = *door.borrow_and_update() {
                    tries += 1;
                    let how = if tries == 1 {
                        Err("The port is taken.".to_owned())
                    } else {
                        Ok(())
                    };
                    this.listening(at, how);
                }
                if door.changed().await.is_err() {
                    return;
                }
            }
        });
        network.turn(true).await.unwrap();
        let shown = network.show();
        assert_eq!(
            (&shown["on"], &shown["address"]),
            (&json!(true), &Value::Null)
        );
        assert_eq!(shown["problem"], "The port is taken.");
        // The next look has it tried again.
        sleep(2 * FRESH).await;
        network.look().await;
        sleep(Duration::from_millis(10)).await;
        let shown = network.show();
        assert_eq!(shown["address"], "http://192.168.1.23:7827");
        assert_eq!(shown["problem"], Value::Null);
    }

    #[test]
    fn a_patch_says_on_or_off() {
        let dir = tempfile::tempdir().unwrap();
        let network = Network::open(dir.path(), Box::new(Arc::<Stand>::default())).unwrap();
        assert_eq!(network.check(&json!({ "on": true })).unwrap(), Some(true));
        assert_eq!(network.check(&json!({})).unwrap(), None);
        for wrong in [
            json!(true),
            json!({ "on": "yes" }),
            json!({ "allowed": [] }),
        ] {
            assert!(network.check(&wrong).is_err(), "{wrong}");
        }
    }

    #[test]
    fn it_reads_what_the_systems_say_about_the_router() {
        let service = "<dictionary> {
  ARPResolvedHardwareAddress : a4:5e:60:c:1:9f
  ARPResolvedIPAddress : 192.168.1.1
  Addresses : <array> {
    0 : 192.168.1.23
  }
  InterfaceName : en0
  Router : 192.168.1.1
}
";
        let own = Ipv4Addr::new(192, 168, 1, 23);
        assert_eq!(router_said(service, own).unwrap(), HOME);
        assert_eq!(said(service, "InterfaceName"), Some("en0"));
        // The address is a VPN's, and this is the network below it.
        assert_eq!(router_said(service, Ipv4Addr::new(172, 16, 0, 2)), None);
        // Each is a way in which nothing sure is known.
        for (known, other) in [
            (
                "ARPResolvedIPAddress : 192.168.1.1",
                "ARPResolvedIPAddress : 192.168.1.2",
            ),
            ("a4:5e:60:c:1:9f", "<redacted>"),
            ("a4:5e:60:c:1:9f", "0:0:0:0:0:0"),
            ("192.168.1.1\n", "100.64.0.1\n"),
            ("  Router :", "  Other :"),
        ] {
            let changed = service.replace(known, other);
            assert_ne!(changed, service);
            assert_eq!(router_said(&changed, own), None, "{other}");
        }
        assert_eq!(router_said("  No such key\n", own), None);

        let routes = "Iface\tDestination\tGateway \tFlags\tRefCnt\tUse\tMetric\tMask\n\
                      wlan0\t0001A8C0\t00000000\t0001\t0\t0\t600\t00FFFFFF\n\
                      wlan0\t00000000\t0101A8C0\t0003\t0\t0\t600\t00000000\n";
        let gateway = Ipv4Addr::from(u32::from_str_radix("0101A8C0", 16).unwrap().to_ne_bytes());
        assert_eq!(gateway_listed(routes), Some(gateway));
        let known = format!(
            "IP address       HW type     Flags       HW address            Mask     Device\n\
             192.168.1.7      0x1         0x2         00:11:22:33:44:55     *        wlan0\n\
             {gateway}      0x1         0x2         A4:5E:60:0C:01:9F     *        wlan0\n"
        );
        assert_eq!(card_listed(&known, gateway).unwrap(), "a4:5e:60:0c:01:9f");
        assert_eq!(card_listed(&known, Ipv4Addr::new(192, 168, 1, 9)), None);
        assert_eq!(card("00:00:00:00:00:00"), None);
        assert_eq!(card("a4:5e:60"), None);
    }

    #[test]
    fn a_file_can_say_where_the_computer_is() {
        let dir = tempfile::tempdir().unwrap();
        let file = dir.path().join("where");
        let probe = Written(file.clone());
        assert_eq!(probe.read(), None);
        fs::write(&file, "127.0.0.1:7999 home\n").unwrap();
        assert_eq!(probe.read(), at("127.0.0.1:7999", Some("home")));
        assert_eq!(probe.address(), Some(Ipv4Addr::LOCALHOST));
        fs::write(&file, "127.0.0.1:7999").unwrap();
        assert_eq!(probe.read(), at("127.0.0.1:7999", None));
    }
}
