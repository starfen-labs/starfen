//! Tailscale's forward to this server, if the owner lets Starfen keep it. It never touches one
//! that it didn't set, sets none where one is, and tells whoever asks how it is right now.

use std::{
    ffi::OsString,
    io::ErrorKind,
    path::{Path, PathBuf},
    process::Stdio,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::Duration,
};

use anyhow::Result;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::{
    process::Command,
    time::{Instant, sleep, timeout},
};
use tracing::{info, warn};

use crate::{
    config::{load, save},
    objects::Invalid,
};

/// Whether the owner wants this, in the folder that holds everything Starfen keeps.
const FILE: &str = "tailscale.json";

/// The port that Tailscale answers at for other devices: the one HTTPS has by itself.
const PORT: &str = "443";

/// How long `tailscale` may take to say how things are, and to change something.
const ASK: Duration = Duration::from_secs(4);
const CHANGE: Duration = Duration::from_secs(10);

/// Tailscale may start after Starfen does, so the forward is tried again this often, and this
/// many times: for ten minutes.
const AGAIN: Duration = Duration::from_secs(30);
const TRIES: usize = 20;

/// For how long what Tailscale said counts. After that, whoever asks has it asked again.
const FRESH: Duration = Duration::from_secs(3);
/// How long an answer waits for that, before it says what's known.
const WAIT: Duration = Duration::from_millis(400);

/// Where the command is on a Mac, if it's nowhere a shell would look.
const MAC_APP: &str = "/Applications/Tailscale.app/Contents/MacOS/Tailscale";

const HTTPS_OFF: &str = "HTTPS isn't switched on for your tailnet, and other devices reach Starfen \
                         over HTTPS only. Switch on 'HTTPS Certificates' at \
                         https://login.tailscale.com/admin/dns, then try again.";

/// Where it leads is not said: that's another program's business, and this is also read by
/// clients that only look at settings.
const TAKEN: &str = "Something else is behind this computer's HTTPS address in Tailscale, and \
                     Starfen leaves that alone. `tailscale serve status` shows what it is. Once \
                     the address is free: starfen tailscale on";

const PUBLIC: &str = "This computer's HTTPS address in Tailscale is open to the whole internet \
                      (Funnel). Starfen is for your own devices, so it doesn't use an address \
                      like that. Switch Funnel off for it, then: starfen tailscale on";

const UNREADABLE: &str = "Tailscale's answer can't be read.";

const OFF: &str = "Tailscale is off, so your devices can't reach it.";
const SIGNED_OUT: &str = "Tailscale is signed out, so your devices can't reach it.";
const MISSING: &str = "Tailscale isn't on this computer yet.";

/// Why the forward isn't there, in words for the owner, and what would help: `open` Tailscale, or
/// `get` it. Without one, the words say what to do.
#[derive(Debug)]
struct Why {
    words: String,
    fix: Option<&'static str>,
}

impl Why {
    fn open(words: &str) -> Self {
        Self {
            words: words.to_owned(),
            fix: Some("open"),
        }
    }
}

impl From<String> for Why {
    fn from(words: String) -> Self {
        Self { words, fix: None }
    }
}

impl From<&str> for Why {
    fn from(words: &str) -> Self {
        words.to_owned().into()
    }
}

const STOPPING: &str = "Starfen is stopping.";

#[derive(Default, Deserialize, Serialize)]
#[serde(default)]
struct Settings {
    on: bool,
    /// The forward that Starfen set itself and didn't take away yet. It's kept, so that one which
    /// outlived the server is still known as its own when it starts again.
    #[serde(skip_serializing_if = "Option::is_none")]
    set: Option<Route>,
}

/// A forward that Starfen set.
#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
struct Route {
    /// This computer's name in the tailnet at that time.
    at: String,
    /// Where it leads: the server's own address at that time.
    to: String,
}

#[derive(Default)]
struct State {
    on: bool,
    set: Option<Route>,
    /// Where other devices reach the server, once the forward is set.
    address: Option<String>,
    /// Why it isn't set, in words for the owner, and what would help.
    problem: Option<String>,
    fix: Option<&'static str>,
    /// When Tailscale was last asked how it is.
    asked: Option<Instant>,
    /// The server stops. Nothing is set from here on.
    closed: bool,
}

/// What's behind Tailscale's HTTPS port on this computer, under its own name.
#[derive(Debug, PartialEq)]
enum Holder {
    Nobody,
    /// A forward and nothing else, and where it leads.
    Forward(String),
    /// Anything else: files, text, more than one path, bare TCP, or what a terminal keeps there
    /// for as long as it runs.
    Other,
    /// It's open to the whole internet.
    Public,
}

pub struct Tailscale {
    file: PathBuf,
    /// Where the server listens, such as `http://127.0.0.1:7827`.
    here: String,
    /// The command to use, if not the one that's installed.
    command: Option<OsString>,
    state: Mutex<State>,
    /// One change at a time.
    busy: tokio::sync::Mutex<()>,
}

impl Tailscale {
    /// `home` is the folder that holds everything Starfen keeps, and `here` is where the server
    /// listens. `command` is for a `tailscale` that's somewhere unusual.
    pub fn open(home: &Path, here: &str, command: Option<OsString>) -> Result<Arc<Self>> {
        let file = home.join(FILE);
        let settings: Settings = load(&file)?;
        let state = State {
            on: settings.on,
            set: settings.set,
            ..State::default()
        };
        Ok(Arc::new(Self {
            file,
            here: here.trim_end_matches('/').to_owned(),
            command: command.filter(|command| !command.is_empty()),
            state: Mutex::new(state),
            busy: tokio::sync::Mutex::default(),
        }))
    }

    /// What the owner decided, and how it is right now, for clients: where devices reach the
    /// server, or why they don't, with what would help: `open` Tailscale, or `get` it.
    pub fn show(&self) -> Value {
        let state = self.state();
        json!({
            "on": state.on,
            "address": state.address,
            "problem": state.problem,
            "fix": state.fix,
        })
    }

    /// Where other devices reach the server, if Starfen keeps the forward and it's set.
    pub fn address(&self) -> Option<String> {
        self.state().address.clone()
    }

    /// What a patch wants, as in RFC 7396: `{ "on": true }`. One that says nothing wants nothing.
    /// Nothing changes yet.
    pub fn check(&self, patch: &Value) -> Result<Option<bool>, Invalid> {
        let invalid = || {
            Invalid::new(
                "tailscale",
                "'tailscale' is an object with 'on': true or false.",
            )
        };
        let patch = patch.as_object().ok_or_else(invalid)?;
        if patch.keys().any(|name| name != "on") {
            return Err(invalid());
        }
        let on = patch.get("on").map(|on| on.as_bool().ok_or_else(invalid));
        on.transpose()
    }

    /// Switch it on or off, from now on. On is what the owner wants: if the forward can't be set
    /// yet, it says why, and sets it once that's out of the way. Off takes away what Starfen set.
    pub async fn turn(&self, on: bool) -> Result<(), Invalid> {
        let invalid = |why: String| Invalid::new("tailscale", why);
        let _busy = self.busy.lock().await;
        if self.state().closed {
            return Err(invalid(STOPPING.into()));
        }
        let kept = self.keep(|settings| settings.on = on);
        kept.map_err(|error| invalid(format!("{error:#}.")))?;
        if on {
            let found = self.set().await;
            self.note(found);
            return Ok(());
        }
        let left = self.unset().await.err().map(|why| {
            let why = why.words;
            format!(
                "Starfen couldn't take Tailscale's forward away. {why} To do it yourself: \
                 tailscale serve --https={PORT} --set-path=/ off"
            )
        });
        info!("Starfen leaves Tailscale's forward alone from now on");
        let mut state = self.state();
        (state.address, state.problem, state.fix) = (None, left, None);
        Ok(())
    }

    /// Ask Tailscale again how it is, unless that was done a moment ago, and set the forward if
    /// it's wanted and gone. An answer that needs this waits a moment for it, and no longer.
    pub async fn look(self: &Arc<Self>) {
        if !self.is_due() {
            return;
        }
        let this = self.clone();
        let asking = tokio::spawn(async move {
            // Someone is at it already: that's enough.
            let Ok(_busy) = this.busy.try_lock() else {
                return;
            };
            if this.is_due() {
                let found = this.set().await;
                this.note(found);
            }
        });
        let _ = timeout(WAIT, asking).await;
    }

    /// Ask Tailscale how it is right now, whenever it was asked last, and wait for all of it.
    pub async fn ask(&self) {
        let _busy = self.busy.lock().await;
        let is_wanted = {
            let state = self.state();
            state.on && !state.closed
        };
        if is_wanted {
            let found = self.set().await;
            self.note(found);
        }
    }

    /// Whether it's time to ask: only while the owner wants the forward, and the last answer is old.
    fn is_due(&self) -> bool {
        let state = self.state();
        let is_fresh = state.asked.is_some_and(|at| at.elapsed() < FRESH);
        state.on && !state.closed && !is_fresh
    }

    /// Keep what Tailscale said just now: where devices reach the server, or why they don't.
    fn note(&self, found: Result<String, Why>) {
        let mut state = self.state();
        state.asked = Some(Instant::now());
        if !state.on || state.closed {
            return;
        }
        match found {
            Ok(address) => {
                if state.address.as_ref() != Some(&address) {
                    info!("other devices reach Starfen at {address}, through Tailscale");
                }
                (state.address, state.problem, state.fix) = (Some(address), None, None);
            }
            Err(why) => {
                if state.problem.as_ref() != Some(&why.words) {
                    warn!("Tailscale's forward isn't set: {}", why.words);
                }
                (state.address, state.problem, state.fix) = (None, Some(why.words), why.fix);
            }
        }
    }

    /// When the server starts: set the forward, if the owner wants Starfen to keep it. Tailscale
    /// may not be ready yet, so this goes on trying for a while.
    pub fn start(self: &Arc<Self>) {
        if !self.state().on {
            return;
        }
        let this = self.clone();
        tokio::spawn(async move {
            for _ in 0..TRIES {
                let busy = this.busy.lock().await;
                let is_wanted = {
                    let state = this.state();
                    state.on && !state.closed
                };
                if !is_wanted {
                    return;
                }
                let found = this.set().await;
                let is_set = found.is_ok();
                this.note(found);
                if is_set {
                    return;
                }
                drop(busy);
                sleep(AGAIN).await;
            }
            // From here on it's set when someone asks how it is.
            warn!("Tailscale's forward still isn't set");
        });
    }

    /// When the server stops: take away what Starfen set, so that nothing else on its port gets
    /// what other devices send. Nothing sets it again after this, whatever is still under way.
    pub async fn close(&self) {
        self.state().closed = true;
        let closing = async {
            // Whoever is setting it right now finishes first.
            let _busy = self.busy.lock().await;
            self.unset().await
        };
        match timeout(2 * (ASK + CHANGE), closing).await {
            Ok(Ok(())) => {}
            Ok(Err(why)) => warn!("Tailscale's forward stays: {}", why.words),
            Err(_) => warn!("Tailscale's forward stays: it didn't answer in time"),
        }
        self.state().address = None;
    }

    /// Have Tailscale pass other devices on to this server. Returns where they reach it, or why
    /// that didn't work, in words for the owner.
    async fn set(&self) -> Result<String, Why> {
        let name = self.name().await?;
        match self.holder(&name).await? {
            // It's there: Starfen's own, or one that the owner made by hand.
            Holder::Forward(to) if self.is_here(&to) => {}
            Holder::Nobody => self.put(&name).await?,
            // What Starfen set when it had another port, and couldn't take away when it ended.
            Holder::Forward(to) if self.is_own(&name, &to) => {
                self.remove().await?;
                self.remember(None);
                if self.holder(&name).await? != Holder::Nobody {
                    return Err(TAKEN.into());
                }
                self.put(&name).await?;
            }
            Holder::Forward(_) | Holder::Other => return Err(TAKEN.into()),
            Holder::Public => return Err(PUBLIC.into()),
        }
        Ok(format!("https://{name}"))
    }

    /// This computer's name in the tailnet, if Tailscale can pass devices on to it over HTTPS.
    async fn name(&self) -> Result<String, Why> {
        let status = self.run(&["status", "--json"], ASK).await?;
        let status: Value = serde_json::from_str(&status).map_err(|_| UNREADABLE)?;
        // Tailscale's own words for how it is. Anything but running means that nothing gets through.
        match status["BackendState"].as_str() {
            None | Some("Running") => {}
            Some("NeedsLogin") => return Err(Why::open(SIGNED_OUT)),
            Some("Starting") => return Err("Tailscale is starting.".into()),
            Some(_) => return Err(Why::open(OFF)),
        }
        let me = &status["Self"];
        let name = me["DNSName"].as_str().unwrap_or_default();
        let name = name.trim().trim_end_matches('.').to_ascii_lowercase();
        if name.is_empty() {
            let why = "Tailscale gave this computer no name. That takes MagicDNS, at \
                       https://login.tailscale.com/admin/dns.";
            return Err(why.into());
        }
        // Older versions don't say what the tailnet allows. Then the command itself shows it.
        let has_names = |names: &Vec<Value>| !names.is_empty();
        let has_certificates = status["CertDomains"].as_array().is_some_and(has_names);
        let may = me["CapMap"].as_object();
        if !has_certificates && may.is_some_and(|may| !may.contains_key("https")) {
            return Err(HTTPS_OFF.into());
        }
        Ok(name)
    }

    /// Set the forward where nothing is, and write down that it's Starfen's own.
    async fn put(&self, name: &str) -> Result<(), Why> {
        if self.state().closed {
            return Err(STOPPING.into());
        }
        let https = format!("--https={PORT}");
        self.run(&["serve", "--bg", &https, &self.here], CHANGE)
            .await?;
        match self.holder(name).await? {
            Holder::Forward(to) if self.is_here(&to) => {
                let at = name.to_owned();
                self.remember(Some(Route { at, to }));
                Ok(())
            }
            // Without HTTPS in the tailnet, the command can end well and set nothing.
            _ => Err(format!("Tailscale took the command, but set nothing. {HTTPS_OFF}").into()),
        }
    }

    /// Take away what Starfen set, if it's still as it was set. Anything else stays: also a
    /// forward to this server that the owner made by hand.
    async fn unset(&self) -> Result<(), Why> {
        let Some(route) = self.state().set.clone() else {
            return Ok(());
        };
        if let Holder::Forward(to) = self.holder(&route.at).await?
            && same(&to, &route.to)
        {
            self.remove().await?;
            if self.holder(&route.at).await? == Holder::Forward(to) {
                return Err("Tailscale took the command, but the forward is still there.".into());
            }
        }
        // It's gone, or the owner made something else of it since: not Starfen's anymore.
        self.remember(None);
        Ok(())
    }

    /// Take the route away that was just seen to be Starfen's. With its path, only that one goes.
    /// Without, everything on the port would.
    async fn remove(&self) -> Result<(), Why> {
        let https = format!("--https={PORT}");
        let off = ["serve", &https, "--set-path=/", "off"];
        if let Err(why) = self.run(&off, CHANGE).await {
            // Some versions ask whether one is sure, and here is nobody to say so.
            let sure = ["serve", "--yes", &https, "--set-path=/", "off"];
            self.run(&sure, CHANGE).await.map_err(|_| why)?;
        }
        Ok(())
    }

    /// What Tailscale's HTTPS port leads to on this computer, under this name.
    async fn holder(&self, name: &str) -> Result<Holder, Why> {
        let status = self.run(&["serve", "status", "--json"], ASK).await?;
        // With nothing set, it's `{}`, `null`, or nothing at all. Anything else that can't be
        // read is no reason to think that the address is free.
        let status: Value = match status.trim() {
            "" => Value::Null,
            status => serde_json::from_str(status).map_err(|_| UNREADABLE)?,
        };
        if !(status.is_null() || status.is_object()) {
            return Err(UNREADABLE.into());
        }
        let site = format!("{name}:{PORT}");
        // What's set to stay, and what terminals keep for as long as they run.
        let terminals = status["Foreground"].as_object();
        let terminals = terminals.into_iter().flat_map(|all| all.values());
        let mut holder = at(&status, &site);
        for kept in terminals.map(|kept| at(kept, &site)) {
            holder = match (holder, kept) {
                (holder, Holder::Nobody) => holder,
                (Holder::Public, _) | (_, Holder::Public) => Holder::Public,
                _ => Holder::Other,
            };
        }
        Ok(holder)
    }

    fn is_here(&self, to: &str) -> bool {
        same(to, &self.here)
    }

    /// Whether Starfen set this forward itself.
    fn is_own(&self, name: &str, to: &str) -> bool {
        let set = &self.state().set;
        set.as_ref()
            .is_some_and(|route| route.at == name && same(&route.to, to))
    }

    /// Write down which forward is Starfen's own, or that none is.
    fn remember(&self, route: Option<Route>) {
        let kept = self.keep(|settings| settings.set = route.clone());
        if let Err(error) = kept {
            // It's still known until the server stops, and that's when it counts.
            warn!("can't write down Tailscale's forward: {error:#}");
            self.state().set = route;
        }
    }

    /// Change what's kept: in the file first, so that what counts here also does after a restart.
    fn keep(&self, change: impl FnOnce(&mut Settings)) -> Result<()> {
        let mut state = self.state();
        let mut settings = Settings {
            on: state.on,
            set: state.set.clone(),
        };
        change(&mut settings);
        save(&self.file, &settings)?;
        (state.on, state.set) = (settings.on, settings.set);
        Ok(())
    }

    /// Runs `tailscale`. Returns what it printed, or why it failed, in words for the owner. Its own
    /// complaints are never passed on: they can have names and keys in them.
    async fn run(&self, words: &[&str], wait: Duration) -> Result<String, Why> {
        let ask = |program: &OsString| {
            let mut command = Command::new(program);
            command.args(words).stdin(Stdio::null()).kill_on_drop(true);
            command.output()
        };
        let asked = match &self.command {
            Some(command) => timeout(wait, ask(command)).await,
            None => match timeout(wait, ask(&"tailscale".into())).await {
                // A Mac that has the app, but no command where a shell would look.
                Ok(Err(error)) if error.kind() == ErrorKind::NotFound => {
                    timeout(wait, ask(&MAC_APP.into())).await
                }
                asked => asked,
            },
        };
        let output = match asked {
            Ok(Ok(output)) => output,
            Ok(Err(error)) if error.kind() == ErrorKind::NotFound => {
                let fix = Some("get");
                let words = MISSING.to_owned();
                return Err(Why { words, fix });
            }
            Ok(Err(error)) => return Err(format!("Tailscale can't be run: {error}.").into()),
            Err(_) => return Err("Tailscale didn't answer.".into()),
        };
        if output.status.success() {
            return Ok(String::from_utf8_lossy(&output.stdout).into_owned());
        }
        let said = String::from_utf8_lossy(&output.stderr).to_lowercase();
        let means = |any: &[&str]| any.iter().any(|words| said.contains(words));
        Err(if means(&["logged out", "not logged in", "needs login"]) {
            Why::open(SIGNED_OUT)
        } else if means(&[
            "doesn't appear to be running",
            "is stopped",
            "failed to connect",
        ]) {
            Why::open(OFF)
        } else if means(&[
            "permission denied",
            "access denied",
            "must be root",
            "not permitted",
        ]) {
            "Tailscale doesn't let this user change it. Once, on this computer: sudo tailscale \
             set --operator=$USER"
                .into()
        } else {
            let words = words.join(" ");
            format!("Tailscale said no. To see why, run it yourself: tailscale {words}").into()
        })
    }

    fn state(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// What one list of Tailscale's has at a site, such as `mac.example.ts.net:443`.
fn at(config: &Value, site: &str) -> Holder {
    if named(&config["AllowFunnel"], site).is_some_and(|open| open.as_bool() == Some(true)) {
        return Holder::Public;
    }
    // Bare TCP, or TLS that ends here for something else.
    let port = &config["TCP"][PORT];
    let leads = |how: &str| port[how].as_str().is_some_and(|to| !to.is_empty());
    if leads("TCPForward") || leads("TerminateTLS") {
        return Holder::Other;
    }
    let handlers = named(&config["Web"], site).and_then(|site| site["Handlers"].as_object());
    let Some(handlers) = handlers.filter(|handlers| !handlers.is_empty()) else {
        return Holder::Nobody;
    };
    // With more than the one path, another program would be at the same address. That one could
    // use what Starfen's page keeps in a browser.
    match (handlers.len(), handlers.get("/").map(|root| &root["Proxy"])) {
        (1, Some(Value::String(to))) => Holder::Forward(to.clone()),
        _ => Holder::Other,
    }
}

/// What a list has under a name, however that's written.
fn named<'a>(all: &'a Value, name: &str) -> Option<&'a Value> {
    let mut all = all.as_object()?.iter();
    let found = all.find(|(known, _)| known.eq_ignore_ascii_case(name));
    found.map(|(_, it)| it)
}

/// Whether two forwards lead to the same place. Tailscale writes a bare port as `127.0.0.1`, and
/// someone who set one themselves may have written `localhost`.
fn same(one: &str, other: &str) -> bool {
    let plain = |to: &str| {
        let to = to.trim_end_matches('/');
        to.replacen("://localhost:", "://127.0.0.1:", 1)
    };
    plain(one) == plain(other)
}
