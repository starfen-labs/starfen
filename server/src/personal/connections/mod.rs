//! Services that the user connected, such as a calendar. Each brings tools as one more scope,
//! over MCP, so Starfen knows none of them. Those that are switched on stay connected.

mod mcp;
mod place;

use std::{
    path::PathBuf,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::{Duration, Instant},
};

use anyhow::Result;
use futures_util::future::join_all;
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};
use tokio::{
    sync::{Notify, watch},
    task::JoinHandle,
    time::{sleep, timeout},
};
use tracing::{error, info, warn};

use crate::config::{load, save};
use crate::objects::Invalid;
use mcp::{Line, Offer, Session, Trouble};
use place::Place;

/// What the scope of a service begins with, so that it's never one of Starfen's own.
const PREFIX: &str = "mcp_";

/// How many letters a model can write for a tool. Some providers take the scope and the tool
/// together.
const LONGEST: usize = 64;

/// How many seconds to wait before another try. Each time it's longer.
const PAUSES: [u64; 5] = [1, 5, 30, 2 * 60, 10 * 60];

/// If it was there for this long, it's fine to come back soon.
const STEADY: Duration = Duration::from_secs(60);

/// How long a call waits for a service that's just coming back.
const PATIENCE: Duration = Duration::from_secs(20);

pub struct Connections {
    path: PathBuf,
    all: Mutex<Vec<Arc<Connection>>>,
    changed: watch::Sender<()>,
}

pub struct Connection {
    /// This is also its scope.
    pub id: String,
    pub name: String,
    /// What the user wrote down about it.
    entry: Value,
    place: Result<Place, String>,
    is_on: bool,
    state: watch::Sender<State>,
    /// Try now, and not only later.
    hurry: Notify,
    leave: Notify,
    task: Mutex<Option<JoinHandle<()>>>,
}

#[derive(Clone, Default)]
pub struct State {
    status: Status,
    line: Option<Line>,
    /// These stay while it's gone for a moment, or switched off.
    pub tools: Arc<[Known]>,
    /// What the service calls itself, and what a model should know about it.
    pub about: String,
    pub guide: String,
}

/// A tool under a name that every model can write.
pub struct Known {
    pub id: String,
    pub offer: Offer,
}

#[derive(Clone, Debug, Default, PartialEq)]
enum Status {
    #[default]
    Disabled,
    Pending,
    Connected,
    Locked,
    Failed(String),
}

/// The file that other apps have too.
#[derive(Default, Deserialize, Serialize)]
struct Written {
    #[serde(rename = "mcpServers", default)]
    services: Map<String, Value>,
    #[serde(flatten)]
    rest: Map<String, Value>,
}

impl Connections {
    pub fn new(path: PathBuf, changed: watch::Sender<()>) -> Self {
        Self {
            path,
            all: Mutex::default(),
            changed,
        }
    }

    /// What clients can know about them.
    pub fn list(&self) -> Vec<Value> {
        self.all().iter().map(|one| one.show()).collect()
    }

    pub fn all(&self) -> Vec<Arc<Connection>> {
        lock(&self.all).clone()
    }

    /// Wait for a service that's just coming, such as after Starfen began. Anything else is there.
    pub async fn wait_for(&self, scope: &str) -> Result<(), String> {
        match self.all().into_iter().find(|one| one.id == scope) {
            Some(one) => one.line().await.map(drop),
            None => Ok(()),
        }
    }

    /// Write down new services, or other places for those with the same name. They can come with
    /// what other apps have around them. Returns their IDs.
    pub fn add(&self, mut new: Value) -> Result<Vec<String>> {
        let invalid = |message: String| Invalid::new("mcpServers", message);
        for around in ["mcpServers", "servers"] {
            if new[around].is_object() {
                new = new[around].take();
            }
        }
        let Value::Object(new) = new else {
            return Err(invalid("This must be an object.".into()).into());
        };
        if new.is_empty() {
            return Err(invalid("There's no service in it.".into()).into());
        }
        let mut written: Written = load(&self.path)?;
        let mut ids = Vec::new();
        for (name, entry) in new {
            if name.trim().is_empty() || name.chars().count() > LONGEST {
                let message = format!("A service needs a name of up to {LONGEST} letters.");
                return Err(invalid(message).into());
            }
            if !entry.is_object() {
                let message = format!("'{name}' has to be an object with a 'command' or a 'url'.");
                return Err(invalid(message).into());
            }
            Place::read(&entry).map_err(|problem| invalid(format!("{name}: {problem}")))?;
            let id = id_of(&name);
            let mut others = written.services.keys().filter(|other| **other != name);
            if let Some(other) = others.find(|other| id_of(other) == id) {
                let message = format!("'{name}' is too close to '{other}'. Choose another name.");
                return Err(invalid(message).into());
            }
            written.services.insert(name, entry);
            ids.push(id);
        }
        save(&self.path, &written)?;
        Ok(ids)
    }

    /// Forget a service. `false` if there is no such thing.
    pub fn remove(&self, id: &str) -> Result<bool> {
        let mut written: Written = load(&self.path)?;
        let known = written.services.len();
        written.services.retain(|name, _| id_of(name) != id);
        let is_gone = written.services.len() < known;
        if is_gone {
            save(&self.path, &written)?;
        }
        Ok(is_gone)
    }

    /// Connect everything that's written down and switched on, and nothing else.
    pub fn keep(&self, is_on: impl Fn(&str) -> bool) {
        let written: Written = match load(&self.path) {
            Ok(written) => written,
            Err(error) => return error!("the services stay as they are: {error:#}"),
        };
        let mut all = lock(&self.all);
        let mut before = std::mem::take(&mut *all);
        for (name, entry) in written.services {
            let id = id_of(&name);
            if all.iter().any(|one| one.id == id) {
                warn!("{name} isn't connected, because another service has the same name");
                continue;
            }
            let is_on = is_on(&id);
            let old = before.iter().position(|one| one.id == id);
            let old = old.map(|at| before.swap_remove(at));
            all.push(match old {
                Some(old) if (&old.name, &old.entry, old.is_on) == (&name, &entry, is_on) => old,
                old => Connection::begin(id, name, entry, is_on, old, self.changed.clone()),
            });
        }
        drop(all);
        for one in before {
            tokio::spawn(async move { one.end().await });
        }
    }

    /// Say goodbye to all of them.
    pub async fn close_all(&self) {
        let all = std::mem::take(&mut *lock(&self.all));
        let _ = timeout(PATIENCE, join_all(all.iter().map(|one| one.end()))).await;
    }
}

impl Connection {
    /// `old` had the same ID. It has to be gone before this one comes.
    fn begin(
        id: String,
        name: String,
        entry: Value,
        is_on: bool,
        old: Option<Arc<Self>>,
        changed: watch::Sender<()>,
    ) -> Arc<Self> {
        let place = Place::read(&entry);
        let known = old.as_ref().filter(|old| old.entry == entry);
        let known = known.map(|old| old.state());
        let status = match &place {
            _ if !is_on => Status::Disabled,
            Ok(_) => Status::Pending,
            Err(problem) => Status::Failed(problem.clone()),
        };
        let connection = Arc::new(Self {
            id,
            name,
            entry,
            place,
            is_on,
            state: watch::Sender::new(State {
                status,
                line: None,
                ..known.unwrap_or_default()
            }),
            hurry: Notify::new(),
            leave: Notify::new(),
            task: Mutex::default(),
        });
        let this = connection.clone();
        let task = tokio::spawn(async move {
            if let Some(old) = old {
                old.end().await;
            }
            if let Ok(place) = this.place.as_ref()
                && this.is_on
            {
                this.hold(place, &changed).await;
            }
        });
        *lock(&connection.task) = Some(task);
        connection
    }

    /// Returns once it's gone.
    async fn end(&self) {
        self.leave.notify_one();
        let task = lock(&self.task).take();
        if let Some(task) = task {
            let _ = task.await;
        }
    }

    /// Keep it connected until it should end.
    async fn hold(&self, place: &Place, changed: &watch::Sender<()>) {
        let set = |status: Status, line: Option<Line>| {
            self.state.send_modify(|state| {
                state.status = status;
                state.line = line;
            });
            changed.send_replace(());
        };
        let (mut failures, mut last) = (0, None);
        loop {
            let opened = tokio::select! {
                biased;
                () = self.leave.notified() => return,
                opened = Session::open(place) => opened,
            };
            let trouble = match opened {
                Ok(mut session) => {
                    let since = Instant::now();
                    let trouble = tokio::select! {
                        trouble = self.follow(&mut session, &set) => Some(trouble),
                        () = self.leave.notified() => None,
                    };
                    let words = session.close().await;
                    if since.elapsed() >= STEADY {
                        failures = 0;
                    }
                    match trouble {
                        None => return,
                        Some(Trouble::Failed(_)) if !words.is_empty() => Trouble::Failed(words),
                        Some(trouble) => trouble,
                    }
                }
                Err(trouble) => trouble,
            };
            let is_locked = trouble == Trouble::Locked;
            let status = match trouble {
                Trouble::Locked => Status::Locked,
                Trouble::Failed(problem) => Status::Failed(problem),
            };
            if last.as_ref() != Some(&status) {
                info!("{} isn't connected: {}", self.name, status.word());
            }
            last = Some(status.clone());
            set(status, None);
            let pause = async {
                match is_locked {
                    // Without another key, nothing changes.
                    true => std::future::pending().await,
                    false => sleep(Duration::from_secs(PAUSES[failures])).await,
                }
            };
            tokio::select! {
                () = pause => {}
                () = self.hurry.notified() => {}
                () = self.leave.notified() => return,
            }
            failures = (failures + 1).min(PAUSES.len() - 1);
            set(Status::Pending, None);
        }
    }

    /// Know what it can do. Returns once it's gone, with the reason.
    async fn follow(&self, session: &mut Session, set: &impl Fn(Status, Option<Line>)) -> Trouble {
        loop {
            let tools = match session.tools().await {
                Ok(tools) => tools,
                Err(trouble) => return trouble,
            };
            info!("{} is connected, with {} tools", self.name, tools.len());
            let (about, guide) = session.about();
            self.state.send_modify(|state| {
                state.tools = known(&self.id, tools);
                (state.about, state.guide) = (about, guide);
            });
            set(Status::Connected, Some(session.line()));
            if !session.news().await {
                return Trouble::Failed("It's gone.".into());
            }
        }
    }

    pub fn state(&self) -> State {
        self.state.borrow().clone()
    }

    /// What makes it this service, and not another one with the same name.
    pub fn identity(&self) -> String {
        self.place.as_ref().map(Place::identity).unwrap_or_default()
    }

    /// Use a tool. If that doesn't work, it's never tried again here, because a part of it may be
    /// done.
    pub async fn call(&self, tool: &str, input: &Value) -> Result<String, String> {
        let line = self.line().await?;
        let tools = self.state().tools;
        let tool = tools.iter().find(|known| known.id == tool);
        let tool = tool.ok_or("It doesn't have this tool any more.")?;
        line.call(&tool.offer.name, input).await
    }

    /// The way to it. If it's gone for now, this tries again at once, and waits a little.
    async fn line(&self) -> Result<Line, String> {
        let mut state = self.state.subscribe();
        if state.borrow().line.is_none() {
            self.hurry.notify_one();
            let another_try = async {
                let _ = state.wait_for(|now| now.status == Status::Pending).await;
                let _ = state.wait_for(|now| now.status != Status::Pending).await;
            };
            let _ = timeout(PATIENCE, another_try).await;
        }
        let State { line, status, .. } = self.state();
        line.ok_or_else(|| {
            let reason = status.problem().unwrap_or_default();
            format!("{} isn't connected now. {reason}", self.name)
        })
    }

    fn show(&self) -> Value {
        let state = self.state();
        let mut shown = json!({
            "id": self.id,
            "object": "connection",
            "name": self.name,
            "status": state.status.word(),
            "problem": state.status.problem(),
            "about": state.about,
            "tools": state.tools.len(),
        });
        if let Ok(place) = &self.place {
            let (kind, place) = place.show();
            shown[kind] = json!(place);
        }
        shown
    }

    /// The same for the list that all agents have.
    pub fn word(&self) -> &'static str {
        self.state.borrow().status.word()
    }
}

impl Status {
    fn word(&self) -> &'static str {
        match self {
            Self::Disabled => "disabled",
            Self::Pending => "pending",
            Self::Connected => "connected",
            Self::Locked => "needs-auth",
            Self::Failed(_) => "failed",
        }
    }

    fn problem(&self) -> Option<String> {
        match self {
            Self::Locked => Some(
                "It wants to know who you are. If it has keys, put one into its headers. Starfen \
                 can't sign in there yet."
                    .into(),
            ),
            Self::Failed(problem) => Some(problem.clone()),
            _ => None,
        }
    }
}

/// The scope of a service.
fn id_of(name: &str) -> String {
    let plain = |letter: char| match letter.is_ascii_alphanumeric() {
        true => letter.to_ascii_lowercase(),
        false => '_',
    };
    let name_in_ascii: String = name.chars().map(plain).collect();
    let words = name_in_ascii.split('_').filter(|word| !word.is_empty());
    let id: String = words
        .collect::<Vec<_>>()
        .join("_")
        .chars()
        .take(24)
        .collect();
    match id.trim_end_matches('_') {
        "" => format!("{PREFIX}{}", mark(name)),
        id => format!("{PREFIX}{id}"),
    }
}

/// The service that a scope is, if it's not one of Starfen's own.
pub fn service(scope: &str) -> Option<&str> {
    scope.strip_prefix(PREFIX)
}

/// Give each tool a name that every model can write.
fn known(scope: &str, offers: Vec<Offer>) -> Arc<[Known]> {
    let most = LONGEST - scope.len() - "__".len();
    let mut all: Vec<Known> = Vec::with_capacity(offers.len());
    for offer in offers {
        let plain = |letter: char| match letter.is_ascii_alphanumeric() || "_-".contains(letter) {
            true => letter,
            false => '_',
        };
        let mut id: String = offer.name.chars().map(plain).collect();
        if id.is_empty() || id.len() > most || all.iter().any(|known| known.id == id) {
            let mark = mark(&offer.name);
            id.truncate(most - mark.len() - 1);
            id = format!("{id}_{mark}");
        }
        all.push(Known { id, offer });
    }
    all.into()
}

/// A few letters that tell one name from another.
fn mark(name: &str) -> String {
    let digest = Sha256::digest(name);
    digest[..3]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

fn lock<T>(place: &Mutex<T>) -> MutexGuard<'_, T> {
    place.lock().unwrap_or_else(PoisonError::into_inner)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_name_becomes_one_that_a_model_can_write() {
        assert_eq!(id_of("files"), "mcp_files");
        assert_eq!(id_of("My  Files (2)"), "mcp_my_files_2");
        assert_eq!(id_of("a__b"), "mcp_a_b");
        assert_ne!(id_of("📅"), id_of("📬"));

        let offer = |name: &str| Offer {
            name: name.into(),
            title: None,
            about: String::new(),
            input: json!({}),
            only_looks: false,
        };
        let long = "x".repeat(90);
        let names = ["read-file", "a.b", "a/b", &long, &format!("{long}y")];
        let known = known("mcp_files", names.map(offer).into());
        let mut ids: Vec<_> = known.iter().map(|one| one.id.clone()).collect();
        assert_eq!(ids[..2], ["read-file", "a_b"]);
        assert!(
            ids.iter()
                .all(|id| "mcp_files__".len() + id.len() <= LONGEST)
        );
        ids.sort_unstable();
        ids.dedup();
        assert_eq!(ids.len(), names.len());
    }
}
