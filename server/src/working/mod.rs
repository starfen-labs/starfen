//! Working Agents: programs such as Claude Code and Codex that are already on this computer,
//! with their own memory and settings. Starfen runs them and passes messages on, as any [`Agent`].

pub mod agent;
pub mod agents;
mod given;
mod live;
mod machine;
mod places;
mod request;
mod session;
pub mod uploads;
mod writer;

pub use given::{End, Given, Report, Work};
pub use live::{Follower, Live};
pub use machine::{Machine, follow_zone};
use places::Links;
pub use places::{Area, Opened, Places};
pub use request::Request;
pub use session::Standing;
pub use uploads::Uploads;

use std::{
    collections::HashMap,
    env, fs,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::Duration,
};

use anyhow::{Context, Result};
use futures_util::future::join_all;
use serde_json::{Map, Value, json};
use tokio::time::timeout;

use crate::{
    config::{load, save},
    objects::{Conversation, Invalid, Item, Metadata, choose_zone, host_zone},
    store::Store,
};
use agent::{About, Agent, Model, Past, Permissions, Setup};
use live::Responses;
use request::Input;
use session::Session;

/// What the user decided about this computer, in the folder that holds everything Starfen keeps.
const MACHINE: &str = "machine.json";

/// How long an agent may take to say which models it has. First, it has to start.
const WAIT: Duration = Duration::from_secs(20);

pub struct Working {
    agents: Vec<Arc<dyn Agent>>,
    store: Arc<Store>,
    /// Holds everything that Starfen keeps.
    home: PathBuf,
    machine: Mutex<Machine>,
    responses: Responses,
    /// By the IDs of their conversations.
    sessions: Mutex<HashMap<String, Arc<Session>>>,
    /// What a browser can load files from, by their keys.
    links: Mutex<Links>,
    /// What the user gave agents.
    uploads: Uploads,
}

impl Working {
    /// `home` is the folder that holds everything Starfen keeps.
    pub fn load(agents: Vec<Arc<dyn Agent>>, store: Arc<Store>, home: &Path) -> Result<Self> {
        let machine: Machine = load(&home.join(MACHINE))?;
        choose_zone(machine.zone());
        let uploads = Uploads::new(home, store.clone());
        // Computers see it from the start, also before the user gives agents anything.
        fs::create_dir_all(uploads.folder())?;
        Ok(Self {
            agents,
            uploads,
            store,
            home: home.into(),
            machine: Mutex::new(machine),
            responses: Responses::default(),
            sessions: Mutex::default(),
            links: Mutex::default(),
        })
    }

    /// Those that there are to use.
    pub fn agents(&self) -> Vec<&'static About> {
        let here = self.agents.iter().filter(|agent| self.is_here(agent));
        here.map(|agent| agent.about()).collect()
    }

    /// Whether this computer has it, and the user didn't switch it off.
    fn is_here(&self, agent: &Arc<dyn Agent>) -> bool {
        let is_on = !agent.is_program() || self.machine().rules(agent.about().id).on;
        is_on && agent.is_installed()
    }

    /// All that Starfen can run and isn't a part of it, whether this computer has them or not.
    fn programs(&self) -> impl Iterator<Item = &Arc<dyn Agent>> {
        self.agents.iter().filter(|agent| agent.is_program())
    }

    /// What the user decided about this computer.
    pub fn machine(&self) -> Machine {
        self.decisions().clone()
    }

    fn decisions(&self) -> MutexGuard<'_, Machine> {
        self.machine.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// The same for clients, with what there is to decide about.
    pub fn show_machine(&self) -> Value {
        let machine = self.machine();
        let agents = self.programs().map(|agent| {
            let about = agent.about();
            let mut shown = json!(machine.rules(about.id));
            shown["name"] = json!(about.name);
            shown["installed"] = json!(agent.is_installed());
            shown["modes"] = json!(about.permissions);
            (about.id.to_owned(), shown)
        });
        json!({
            "object": "machine",
            "agents": agents.collect::<Map<_, _>>(),
            "others": agents::others(),
            "folders": machine.folders,
            "at_once": machine.at_once,
            "shared": machine.shared,
            "blocked": self.blocked(),
            "home": env::home_dir(),
            "time_zone": machine.time_zone,
            "host_time_zone": host_zone(),
        })
    }

    /// Whether [`Self::change_machine`] would take this. Nothing changes.
    pub fn check_machine(&self, patch: Value) -> Result<(), Invalid> {
        let agents: Vec<_> = self.programs().map(|agent| agent.about()).collect();
        self.decisions().patch(patch, &agents).map(drop)
    }

    /// Change what's in `patch`, and leave the rest, as in RFC 7396.
    pub fn change_machine(&self, patch: Value) -> Result<()> {
        let agents: Vec<_> = self.programs().map(|agent| agent.about()).collect();
        let mut machine = self.decisions();
        let new = machine.patch(patch, &agents)?;
        save(&self.home.join(MACHINE), &new)?;
        choose_zone(new.zone());
        *machine = new.clone();
        drop(machine);
        // One that's switched off now doesn't go on with anything.
        let is_off = |session: &Session| !new.rules(session.about().id).on;
        let mut sessions = self.sessions();
        let gone: Vec<_> = sessions.extract_if(|_, one| is_off(one)).collect();
        drop(sessions);
        tokio::spawn(async move { join_all(gone.iter().map(|(_, one)| one.close())).await });
        Ok(())
    }

    /// The models that an agent can use now. New ones come and old ones go, so this always asks.
    pub async fn models(&self, agent: &str) -> Result<Vec<Model>, Invalid> {
        let agent = self.agent("model", agent)?;
        let why = match timeout(WAIT, agent.models()).await {
            Ok(Ok(models)) => return Ok(models),
            Ok(Err(error)) => format!("{error:#}"),
            Err(_) => String::new(),
        };
        let name = agent.about().name;
        let message = format!("{name} didn't say which models it has. {why}");
        Err(Invalid::new("include", message.trim()))
    }

    /// The files that the user gave agents.
    pub fn uploads(&self) -> &Uploads {
        &self.uploads
    }

    /// Holds a folder for each conversation that didn't come with one.
    fn workspaces_folder(&self) -> PathBuf {
        self.home.join("workspaces")
    }

    /// The folders an agent worked in before and that are still there, newest first.
    pub async fn workspaces(&self, agent: &str) -> Vec<PathBuf> {
        let Ok(agent) = self.agent("model", agent) else {
            return Vec::new();
        };
        let mut folders = agent.workspaces().await;
        let places = ["/tmp", "/var", "/private"]; // For temporary files.
        let is_temporary = |folder: &Path| places.iter().any(|place| folder.starts_with(place));
        folders.retain(|folder| folder.is_dir() && !is_temporary(folder));
        folders
    }

    /// The sessions an agent had in a folder, newest first.
    pub async fn sessions_in(&self, agent: &str, workspace: &str) -> Vec<Past> {
        match self.agent("model", agent) {
            Ok(agent) => agent.sessions(expand(workspace)).await,
            Err(_) => Vec::new(),
        }
    }

    /// Whether the agent of a conversation could work there, and change to that now.
    pub fn check(&self, conversation: &Conversation) -> Result<()> {
        let metadata = &conversation.metadata;
        if let Some(name) = metadata.get("agent") {
            self.agent("metadata", name)?;
            let setup = self.setup(conversation)?;
            let session = self.sessions().get(&conversation.id).cloned();
            session.map_or(Ok(()), |session| session.check_change(&setup))?;
            let folders = metadata.get("folders").unwrap_or_default();
            folders.lines().try_for_each(|one| folder(one).map(drop))?;
        }
        Ok(())
    }

    /// Have the agent of a conversation running, so that it's ready for a message. Nothing happens
    /// if the conversation has no agent.
    pub fn open(&self, conversation: &Conversation) -> Result<()> {
        match self.session(conversation)? {
            Some(session) => session.wake(self.setup(conversation)?),
            None => Ok(()),
        }
    }

    /// Ask the agent of a conversation how much of the user's plan is used up. That takes it a
    /// moment. From then on, it's in the view.
    pub async fn ask_quota(&self, conversation: &Conversation) -> Result<()> {
        match self.session(conversation)? {
            Some(session) => session.ask_quota(self.setup(conversation)?).await,
            None => Ok(()),
        }
    }

    /// The files that the agent of a conversation changed since a message. With `undo`, it also
    /// puts them back the way they were.
    pub async fn changes(
        &self,
        conversation: &Conversation,
        message: &str,
        undo: bool,
    ) -> Result<Vec<String>> {
        let Some(session) = self.session(conversation)? else {
            return Ok(Vec::new());
        };
        let setup = self.setup(conversation)?;
        let files = session.undo(setup.clone(), message, true).await?;
        if undo {
            session.undo(setup, message, false).await?;
        }
        Ok(files)
    }

    /// Have the agent forget something the user said, and everything after it. It goes on in a
    /// copy of its session, so nothing is lost. `None` if the user didn't say that.
    pub async fn go_back(
        &self,
        conversation: &Conversation,
        message: &str,
    ) -> Result<Option<Conversation>> {
        let history = self.history(conversation).await?;
        let mut said = history.iter().filter(|item| item.role() == Some("user"));
        let is_first = said.next().is_some_and(|item| item.id() == message);
        if !is_first && !said.any(|item| item.id() == message) {
            return Ok(None);
        }
        if let Some(session) = self.session(conversation)? {
            session.check_is_idle()?;
            session.check_is_done_behind()?;
        }
        let changed = self.store.change_metadata(&conversation.id, |metadata| {
            metadata.set("fork", Some("true"));
            metadata.set("rewind", Some(message));
            if is_first {
                metadata.set("title", None::<String>);
            }
        })?;
        if let Some(conversation) = &changed {
            self.open(conversation)?;
        }
        Ok(changed)
    }

    /// Stop one thing that the agent of a conversation does, in the background or not. `false` if it
    /// doesn't do that.
    pub fn stop_task(&self, conversation: &Conversation, task: &str) -> Result<bool> {
        let session = self.session(conversation)?;
        Ok(session.is_some_and(|session| session.stop_task(task)))
    }

    /// Let a call of the agent go on in the background. `false` if that's not possible.
    pub fn let_go(&self, conversation: &Conversation, call: &str) -> Result<bool> {
        let session = self.session(conversation)?;
        Ok(session.is_some_and(|session| session.let_go(call)))
    }

    /// Begin a response to what the user said.
    pub fn respond(&self, request: &Request) -> Result<Arc<Live>> {
        let agent = self.agent("model", &request.model)?.about();
        if request.is_aside
            && let Some(conversation) = self.conversation_of(request, agent)?
        {
            let (question, before) = request.read_aside()?;
            let session = self.session(&conversation)?.ok_or_else(|| {
                let message = "Nothing was said in this conversation yet.";
                Invalid::new("conversation", message)
            })?;
            return session.ask_aside(self.setup(&conversation)?, question, before);
        }
        let input = request.read(&self.uploads)?;
        let conversation = self.conversation(request, agent, &input)?;
        let session = self.session(&conversation)?.context("it has an agent")?;
        let mut setup = self.setup(&conversation)?;
        if request.effort.is_some() {
            setup.effort.clone_from(&request.effort); // Only this time.
        }
        session.respond(request, input, setup)
    }

    /// One of the last hour. Those are all that Starfen remembers.
    pub fn response(&self, id: &str) -> Option<Arc<Live>> {
        self.responses.get(id)
    }

    /// The client that waited for a response is gone, so the agent can stop working on it.
    pub fn leave(&self, response: &Live) {
        if let Some(session) = self.sessions().get(&response.conversation) {
            session.leave(&response.id);
        }
    }

    /// Tell the agent to stop working on a response, if it still is, and wait until it did.
    pub async fn cancel(&self, response: &Live) {
        let session = self.sessions().get(&response.conversation).cloned();
        if let Some(session) = session {
            session.stop(&response.id);
            session.stopped().await;
        }
    }

    pub async fn forget(&self, response: &Live) {
        self.cancel(response).await;
        self.responses.remove(&response.id);
    }

    /// What the agent of a conversation is doing. `with_info` adds what it tells about itself, and
    /// the folders it works in. `None` if the conversation has no agent.
    pub fn view(&self, conversation: &Conversation, with_info: bool) -> Option<Value> {
        let session = self.session(conversation).ok()??;
        let mut view = session.view(with_info);
        if with_info && let Ok(setup) = self.setup(conversation) {
            view["workspace"] = json!(setup.workspace);
            // That every agent has the files that the user gives agents is no news to the user.
            let given = self.uploads.folder();
            let folders: Vec<_> = setup.folders.iter().filter(|one| *one != given).collect();
            view["folders"] = json!(folders);
        }
        Some(view)
    }

    /// What was said in a conversation, oldest first, as the agent remembers it.
    pub async fn history(&self, conversation: &Conversation) -> Result<Vec<Item>> {
        let metadata = &conversation.metadata;
        let (Some(name), Some(session)) = (metadata.get("agent"), metadata.get("session")) else {
            return Ok(Vec::new());
        };
        let agent = self.agent("metadata", name)?;
        let until = metadata.get("rewind").map(str::to_owned);
        agent.history(session.into(), until).await
    }

    /// Send away the agent of a conversation.
    pub async fn close(&self, conversation: &str) {
        let session = self.sessions().remove(conversation);
        if let Some(session) = session {
            session.close().await;
        }
    }

    /// Once a conversation is deleted, nobody needs the folder it got, unless there's something in
    /// it.
    pub fn tidy(&self, conversation: &str) {
        let _ = fs::remove_dir(self.workspaces_folder().join(conversation));
    }

    pub async fn close_all(&self) {
        let sessions: Vec<_> = self.sessions().drain().collect();
        join_all(sessions.iter().map(|(_, session)| session.close())).await;
    }

    fn agent(&self, param: &'static str, name: &str) -> Result<&Arc<dyn Agent>, Invalid> {
        let mut agents = self.agents.iter();
        let agent = agents.find(|agent| agent.about().id == name && agent.is_installed());
        let message = match agent {
            Some(agent) if self.is_here(agent) => return Ok(agent),
            Some(_) => format!("'{name}' is switched off on this computer."),
            None => format!("There is no agent called '{name}' on this computer."),
        };
        Err(Invalid::new(param, message).with_code("model_not_found"))
    }

    fn session(&self, conversation: &Conversation) -> Result<Option<Arc<Session>>> {
        let Some(name) = conversation.metadata.get("agent") else {
            return Ok(None);
        };
        let agent = self.agent("metadata", name)?;
        let mut sessions = self.sessions();
        let session = sessions.entry(conversation.id.clone()).or_insert_with(|| {
            let (store, responses) = (self.store.clone(), self.responses.clone());
            Session::new(&conversation.id, agent.clone(), store, responses)
        });
        Ok(Some(session.clone()))
    }

    /// The conversation that a request goes on with, if it isn't a new one. It must be the agent's.
    fn conversation_of(&self, request: &Request, agent: &About) -> Result<Option<Conversation>> {
        let conversation = match (&request.conversation, &request.previous) {
            (None, None) => return Ok(None),
            (Some(id), _) => self.find("conversation", id)?,
            (None, Some(previous)) => {
                let response = self.responses.get(previous);
                let response = response.ok_or_else(|| {
                    let message = format!("No response found with id '{previous}'.");
                    Invalid::new("previous_response_id", message)
                })?;
                self.find("previous_response_id", &response.conversation)?
            }
        };
        match conversation.metadata.get("agent") {
            Some(owner) if owner == agent.id => {}
            Some(owner) => {
                let message = format!("This conversation belongs to {owner}.");
                return Err(Invalid::new("model", message).into());
            }
            None if self.store.has_items(&conversation.id)? => {
                let message = format!(
                    "{} can't read what's already in this conversation.",
                    agent.name
                );
                return Err(Invalid::new("conversation", message).into());
            }
            None => {}
        }
        Ok(Some(conversation))
    }

    /// The conversation a request belongs to, or a new one.
    fn conversation(
        &self,
        request: &Request,
        agent: &About,
        input: &Input,
    ) -> Result<Conversation> {
        let mut conversation = match self.conversation_of(request, agent)? {
            Some(conversation) => conversation,
            None => {
                let conversation = Conversation::new(Metadata::default());
                self.store.add_conversation(&conversation, &[])?;
                conversation
            }
        };
        // Commands say little about what comes next.
        let title = match input {
            Input::Message(message) if !message.text.starts_with('/') => {
                message.text.trim().lines().next()
            }
            _ => None,
        };
        let title = title.map(|line| line.chars().take(80).collect::<String>());
        let is_new = conversation.metadata.get("agent").is_none();
        let machine = self.machine();
        self.store.change_metadata(&conversation.id, |metadata| {
            metadata.set("agent", Some(agent.id));
            if is_new {
                machine.begin(metadata);
            }
            if metadata.get("title").is_none() {
                metadata.set("title", title);
            }
            conversation.metadata = metadata.clone();
        })?;
        Ok(conversation)
    }

    fn find(&self, param: &'static str, id: &str) -> Result<Conversation> {
        let message = || Invalid::new(param, format!("No conversation found with id '{id}'."));
        Ok(self.store.conversation(id)?.ok_or_else(message)?)
    }

    /// How an agent should be set up, according to the metadata of its conversation.
    fn setup(&self, conversation: &Conversation) -> Result<Setup> {
        let metadata = &conversation.metadata;
        let invalid = |message: String| Err(Invalid::new("metadata", message).into());
        let workspace = match metadata.get("workspace") {
            None => {
                let folder = self.workspaces_folder().join(&conversation.id);
                fs::create_dir_all(&folder)
                    .with_context(|| format!("can't create {}", folder.display()))?;
                folder
            }
            Some(path) => folder(path)?,
        };
        // One that's gone by now is no reason to stop. Each agent also has the files that the user
        // gives agents, as if it worked there.
        let folders = metadata.get("folders").unwrap_or_default().lines();
        let mut folders: Vec<_> = folders.filter_map(|one| folder(one).ok()).collect();
        let given = self.uploads.folder().to_owned();
        if !folders.contains(&given) {
            folders.push(given);
        }
        let wanted = metadata.get("permissions");
        let wanted = wanted.unwrap_or(Permissions::default().id());
        // Each agent has some of them.
        let agent = metadata.get("agent").unwrap_or_default();
        let modes = self.agent("metadata", agent)?.about().permissions;
        let Some(mode) = modes.iter().find(|mode| mode.id.id() == wanted) else {
            let known: Vec<_> = modes.iter().map(|mode| mode.id.id()).collect();
            return invalid(format!(
                "'permissions' must be one of {}.",
                known.join(", ")
            ));
        };
        Ok(Setup {
            conversation: conversation.id.clone(),
            workspace,
            folders,
            permissions: mode.id,
            model: metadata.get("model").map(str::to_owned),
            effort: metadata.get("effort").map(str::to_owned),
            session: metadata.get("session").map(str::to_owned),
            fork: metadata.get("fork").is_some(),
            rewind: metadata.get("rewind").map(str::to_owned),
            title: metadata.get("title").map(str::to_owned),
        })
    }

    fn sessions(&self) -> MutexGuard<'_, HashMap<String, Arc<Session>>> {
        self.sessions.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// A folder that has to be there.
fn folder(path: &str) -> Result<PathBuf, Invalid> {
    let folder = expand(path);
    if folder.is_absolute() && folder.is_dir() {
        return Ok(folder);
    }
    let message = format!("There is no folder '{path}' on this computer.");
    Err(Invalid::new("metadata", message))
}

/// A path that may start with `~/`.
fn expand(path: &str) -> PathBuf {
    match path.strip_prefix("~/") {
        Some(rest) => env::home_dir().unwrap_or_default().join(rest),
        None => path.into(),
    }
}
