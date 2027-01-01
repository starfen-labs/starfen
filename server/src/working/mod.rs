//! Working Agents: programs such as Claude Code and Codex that are already on this computer,
//! with their own memory and settings. Starfen runs them and passes messages on, as any [`Agent`].

pub mod agent;
pub mod agents;
mod around;
mod given;
mod live;
mod machine;
mod places;
mod request;
mod session;
mod trash;
pub mod uploads;
mod workspaces;
mod writer;

pub use around::{Found, from_home};
pub use given::{End, Given, Report, Work};
pub use live::{Follower, Live};
pub use machine::{Machine, follow_zone};
use places::Links;
pub use places::{Area, Opened, Places};
pub use request::Request;
pub use session::{Doing, Standing};
pub use trash::Trash;
pub use uploads::Uploads;
pub use workspaces::Workspace;
use workspaces::Workspaces;

use std::{
    cmp::Reverse,
    collections::HashMap,
    env, fs,
    hash::{BuildHasher, RandomState},
    iter, mem,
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
    objects::{Conversation, Decision, Invalid, Item, Metadata, choose_zone, host_zone},
    store::{Listing, Page, Store},
};
use agent::{
    About, Agent, At, Elsewhere, Helped, Model, Past, Permissions, Quota, Setup, Task, Told,
};
use live::Responses;
use request::Input;
use session::Session;

/// What the user decided about this computer, in the folder that holds everything Starfen keeps.
const MACHINE: &str = "machine.json";

/// How long an agent may take to tell something about itself. First, it has to start.
const WAIT: Duration = Duration::from_secs(20);

/// For how many seconds after its conversation was deleted an agent may still write down the end of a
/// session. What happens later is someone who goes on with it.
const LAST_WORDS: i64 = 60;

pub struct Working {
    agents: Vec<Arc<dyn Agent>>,
    store: Arc<Store>,
    /// Holds everything that Starfen keeps.
    home: PathBuf,
    /// The user's home folder.
    user: PathBuf,
    machine: Mutex<Machine>,
    responses: Responses,
    /// By the IDs of their conversations.
    sessions: Mutex<HashMap<String, Arc<Session>>>,
    /// What a browser can load files from, by their keys.
    links: Mutex<Links>,
    /// What the user gave agents.
    uploads: Uploads,
    /// The folders of conversations that came without one.
    workspaces: Workspaces,
    /// Another one each time that Starfen begins.
    hasher: RandomState,
}

impl Working {
    /// `home` is the folder that holds everything Starfen keeps, and `user` the user's own.
    pub fn load(
        agents: Vec<Arc<dyn Agent>>,
        store: Arc<Store>,
        home: &Path,
        user: &Path,
        trash: Trash,
    ) -> Result<Self> {
        let machine: Machine = load(&home.join(MACHINE))?;
        choose_zone(machine.zone());
        let uploads = Uploads::new(home, store.clone());
        // Computers see it from the start, also before the user gives agents anything.
        fs::create_dir_all(uploads.folder())?;
        Ok(Self {
            agents,
            uploads,
            workspaces: Workspaces::load(home, trash)?,
            store,
            home: home.into(),
            user: user.into(),
            machine: Mutex::new(machine),
            responses: Responses::default(),
            sessions: Mutex::default(),
            links: Mutex::default(),
            hasher: RandomState::new(),
        })
    }

    /// Those that there are to use.
    pub fn agents(&self) -> Vec<&'static About> {
        let here = self.agents.iter().filter(|agent| self.is_here(agent));
        here.map(|agent| agent.about()).collect()
    }

    /// Whether this computer has it, and the user didn't switch it off.
    fn is_here(&self, agent: &Arc<dyn Agent>) -> bool {
        self.is_on(agent) && agent.is_installed()
    }

    fn is_on(&self, agent: &Arc<dyn Agent>) -> bool {
        !agent.is_program() || self.decisions().rules(agent.about().id).on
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
            "workspaces": machine.workspaces,
            "shared": machine.shared,
            "home": self.user,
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
        let models = told(agent.models()).await;
        models.map_err(|why| silence(agent, "which models it has", &why))
    }

    /// How much of the user's plan an agent has used up by now, outside of any conversation.
    pub async fn quota(&self, agent: &str) -> Result<Quota, Invalid> {
        let agent = self.agent("model", agent)?;
        let quota = told(agent.quota()).await;
        quota.map_err(|why| silence(agent, "how much of your plan is used up", &why))
    }

    /// The files that the user gave agents.
    pub fn uploads(&self) -> &Uploads {
        &self.uploads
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

    /// The sessions an agent had in a folder, newest first. Those that the user deleted here are only
    /// there if something happened in them since.
    pub async fn sessions_in(&self, agent: &str, workspace: &str) -> Result<Vec<Past>> {
        let Ok(agent) = self.agent("model", agent) else {
            return Ok(Vec::new());
        };
        let mut found = agent.sessions(expand(workspace)).await;
        let deleted = self.store.deleted_sessions(agent.about().id)?;
        found.retain(|one| {
            let deleted_at = deleted.get(&one.id);
            deleted_at.is_none_or(|at| one.updated_at > at + LAST_WORDS)
        });
        Ok(found)
    }

    /// The sessions that people have open with agents outside of Starfen, each with the ID of its
    /// agent. The one where something happened last comes first.
    pub async fn elsewhere(&self) -> Vec<(&'static str, Elsewhere)> {
        let here = self.agents.iter().filter(|agent| self.is_here(agent));
        let looks = here.map(|agent| async { (agent.about().id, agent.elsewhere().await) });
        let found = join_all(looks).await.into_iter();
        let found = found.flat_map(|(agent, open)| open.into_iter().map(move |open| (agent, open)));
        let mut found: Vec<_> = found.collect();
        found.sort_by_key(|(_, open)| Reverse((open.session.updated_at, open.since)));
        found
    }

    /// A page of what was said up to now in one of those. `None` if what it begins after isn't there.
    pub async fn look_on(
        &self,
        agent: &str,
        open: &Elsewhere,
        page: Page,
    ) -> Result<Option<Listing<Item>>> {
        let agent = self.agent("model", agent)?;
        let session = open.session.id.clone();
        match open.at {
            At::Rest => agent.page(session, page).await,
            At::Work | At::Question => agent.so_far(session, page).await,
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
            let mut folders = folders.lines();
            folders.try_for_each(|one| self.folder(one).map(drop))?;
        }
        Ok(())
    }

    /// Have the agent of a conversation running, so that it's ready for a message. Nothing happens
    /// if the conversation has no agent, or its folder is in the Trash. Only a message gets it back.
    pub fn open(&self, conversation: &Conversation) -> Result<()> {
        match self.session(conversation)? {
            Some(session) if !self.is_away(conversation)? => {
                session.wake(self.ready(conversation)?)
            }
            _ => Ok(()),
        }
    }

    /// Whether the folder of a conversation is in the Trash.
    fn is_away(&self, conversation: &Conversation) -> Result<bool> {
        let folder = self.setup(conversation)?.workspace;
        Ok(self.workspaces.away_since(&folder).is_some())
    }

    /// Tell the agent of a conversation what the user calls that now, so that its own list of
    /// sessions says the same. It has to run to hear that.
    pub fn rename(&self, conversation: &Conversation) -> Result<()> {
        let title = conversation.metadata.get("title").map(str::trim);
        if let Some(title) = title.filter(|title| !title.is_empty())
            && let Some(session) = self.session(conversation)?
        {
            session.rename(title);
        }
        Ok(())
    }

    /// Ask the agent of a conversation how much of the user's plan is used up. That takes it a
    /// moment. From then on, it's in the view.
    pub async fn ask_quota(&self, conversation: &Conversation) -> Result<()> {
        match self.session(conversation)? {
            Some(session) if !self.is_away(conversation)? => {
                session.ask_quota(self.ready(conversation)?).await
            }
            _ => Ok(()),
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
        if !undo && self.is_away(conversation)? {
            return Ok(Vec::new());
        }
        let setup = self.ready(conversation)?;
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
        let is_first = self.look_back(conversation, |items, is_all| {
            let mut said = items.filter(|item| item.role() == Some("user"));
            said.find(|item| item.id() == message)?;
            let is_first = said.next().is_none();
            (is_all || !is_first).then_some(is_first)
        });
        let Some(is_first) = is_first.await? else {
            return Ok(None);
        };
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

    /// One thing that the agent of a conversation does in the background, and what that wrote or
    /// did so far. `None` if it doesn't do that.
    pub async fn task(
        &self,
        conversation: &Conversation,
        task: &str,
    ) -> Result<Option<(Task, Told)>> {
        let Some(session) = self.session(conversation)? else {
            return Ok(None);
        };
        Ok(session.task(task).await)
    }

    /// A helper of a session outside of Starfen, with what it did. `None` if there's none like that.
    pub async fn helped(&self, agent: &str, session: &str, helper: &str) -> Result<Option<Helped>> {
        let agent = self.agent("model", agent)?;
        agent.helped(session.into(), helper.into()).await
    }

    /// Take away what failed in the background of a session outside of Starfen. `false` if there's
    /// nothing like that.
    pub fn forget_failed(&self, agent: &str, session: &str, task: &str) -> Result<bool> {
        Ok(self.agent("model", agent)?.forget_failed(session, task))
    }

    /// Let a call of the agent go on in the background. `false` if that's not possible.
    pub fn let_go(&self, conversation: &Conversation, call: &str) -> Result<bool> {
        let session = self.session(conversation)?;
        Ok(session.is_some_and(|session| session.let_go(call)))
    }

    /// Begin a response to what the user said.
    pub fn respond(&self, request: &Request) -> Result<Arc<Live>> {
        let agent = self.agent("model", &request.model)?;
        let more = request.functions.iter().map(|function| &*function.name);
        let more: Vec<_> = more.filter(|name| *name != Request::ASK_USER).collect();
        if !agent.takes_functions() && !more.is_empty() {
            let (name, known) = (agent.about().name, Request::ASK_USER);
            let message = format!(
                "{name} brings its own tools. A client can only offer it '{known}', not '{}'.",
                more.join("', '")
            );
            return Err(Invalid::new("tools", message).into());
        }
        let agent = agent.about();
        if request.is_aside
            && let Some(conversation) = self.conversation_of(request, agent)?
        {
            let (question, before) = request.read_aside()?;
            let session = self.session(&conversation)?.ok_or_else(|| {
                let message = "Nothing was said in this conversation yet.";
                Invalid::new("conversation", message)
            })?;
            return session.ask_aside(self.ready(&conversation)?, question, before);
        }
        let input = request.read(&self.uploads)?;
        if let Input::Message(message) = &input
            && let Some(refusal) = self.agent("model", &request.model)?.refuses(message)
        {
            return Err(refusal.into());
        }
        let conversation = self.conversation(request, agent, &input)?;
        if let Input::Message(message) = &input {
            for file in &message.attachments {
                self.store.attach(&conversation.id, &file.id)?;
            }
        }
        let session = self.session(&conversation)?.context("it has an agent")?;
        let mut setup = self.ready(&conversation)?;
        if request.effort.is_some() {
            setup.effort.clone_from(&request.effort); // Only this time.
        }
        session.respond(request, input, setup)
    }

    /// What waits for an answer is over once the user begins afresh, as if they had stopped it.
    pub async fn make_way(&self, request: &Request) -> Result<()> {
        if !request.begins_afresh() {
            return Ok(());
        }
        let agent = self.agent("model", &request.model)?.about();
        let conversation = self.conversation_of(request, agent)?;
        let session = conversation.and_then(|one| self.sessions().get(&one.id).cloned());
        if let Some(session) = session {
            session.stop_asking().await;
        }
        Ok(())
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

    /// What the agent of a conversation is doing, what it tells about itself, and the folders it
    /// works in. `None` if the conversation has no agent.
    pub fn view(&self, conversation: &Conversation) -> Option<Value> {
        let session = self.session(conversation).ok()??;
        let mut view = session.view();
        if let Ok(setup) = self.setup(conversation) {
            view["workspace"] = json!(setup.workspace);
            // That every agent has the files that the user gives agents is no news to the user.
            let given = self.uploads.folder();
            let folders: Vec<_> = setup.folders.iter().filter(|one| *one != given).collect();
            view["folders"] = json!(folders);
            if let Some(trashed_at) = self.workspaces.away_since(&setup.workspace) {
                view["workspace_trashed_at"] = json!(trashed_at);
            }
        }
        Some(view)
    }

    /// What the agents of many conversations are doing, and nothing else. Each agent is looked for
    /// only once, because that takes longer than all the rest.
    pub fn doing(&self, conversations: &[Conversation]) -> Vec<Option<Doing>> {
        let mut agents = HashMap::new();
        let all = conversations.iter().map(|conversation| {
            let name = conversation.metadata.get("agent")?;
            let agent = *agents
                .entry(name)
                .or_insert_with(|| self.agent("metadata", name).ok());
            let agent = agent?.about();
            let session = self.sessions().get(&conversation.id).cloned();
            Some(session.map_or_else(|| Doing::nothing(agent), |session| session.doing()))
        });
        all.collect()
    }

    /// Look for something in a conversation from its end, where it mostly is: `look` gets the newest
    /// items, and all of them only if it finds nothing in those. It hears whether these are all.
    async fn look_back<T>(
        &self,
        conversation: &Conversation,
        look: impl Fn(&mut dyn Iterator<Item = &Item>, bool) -> Option<T>,
    ) -> Result<Option<T>> {
        let newest = Page {
            limit: 100,
            after: None,
            newest_first: true,
        };
        if let Some(newest) = self.page(conversation, newest).await? {
            let found = look(&mut newest.data.iter(), !newest.has_more);
            if found.is_some() || !newest.has_more {
                return Ok(found);
            }
        }
        let all = self.history(conversation).await?;
        Ok(look(&mut all.iter().rev(), true))
    }

    /// Another one whenever anything in the list of conversations changed, with all that
    /// [`Self::doing`] tells about them. So nobody has to read the whole list to find that out.
    pub fn version(&self) -> String {
        let agents = self.agents().into_iter().map(|agent| agent.id);
        let list = (self.store.turns(), agents.collect::<Vec<_>>());
        let sessions: Vec<_> = self.sessions().values().cloned().collect();
        let doing = sessions.iter().map(|one| (one, one.doing()));
        // One that somebody only looked at tells the same as if it weren't there.
        let doing = doing.filter(|(one, doing)| *doing != Doing::nothing(one.about()));
        let doing = doing.map(|(one, doing)| self.hasher.hash_one((&one.conversation, doing)));
        // They come in any order.
        let all = doing.fold(self.hasher.hash_one(list), u64::wrapping_add);
        format!("{all:016x}")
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

    /// A page of that, with what the user decided before each call that asked for it. `None` if what it
    /// begins after isn't there.
    pub async fn page(
        &self,
        conversation: &Conversation,
        page: Page,
    ) -> Result<Option<Listing<Item>>> {
        let mut found = self.remembered(conversation, page.clone()).await?;
        // The agent knows nothing of what was decided, and may answer that with nothing: of a long
        // session it only reads the end.
        let is_unknown = found.as_ref().is_none_or(|found| found.data.is_empty());
        if is_unknown
            && let Some(after) = &page.after
            && let Some(decision) = self.decision(conversation, after)?
        {
            // No page ends between a call and what was decided about it.
            let after = Some(decision.call);
            let page = Page { after, ..page };
            found = self.remembered(conversation, page).await?;
        }
        if let Some(found) = &mut found {
            self.add_decisions(conversation, found, page.newest_first)?;
        }
        Ok(found)
    }

    /// The decision that an item with this ID would tell of.
    fn decision(&self, conversation: &Conversation, id: &str) -> Result<Option<Decision>> {
        let id = Decision::answered_by(id).unwrap_or(id);
        self.store.decision(&conversation.id, id)
    }

    fn add_decisions(
        &self,
        conversation: &Conversation,
        page: &mut Listing<Item>,
        newest_first: bool,
    ) -> Result<()> {
        let calls = page.data.iter().filter(|item| item.kind() == "mcp_call");
        let calls: Vec<_> = calls.map(Item::id).collect();
        if calls.is_empty() {
            return Ok(());
        }
        let decisions = self.store.decisions(&conversation.id, &calls)?;
        if decisions.is_empty() {
            return Ok(());
        }
        let with_decisions = |mut call: Item| {
            let about = decisions.iter().filter(|one| one.call == call.id());
            let mut all: Vec<_> = about.clone().flat_map(|one| one.items(&call)).collect();
            if let Some(request) = about.filter_map(Decision::approval).next_back() {
                call.set_approval(request);
            }
            all.push(call);
            if newest_first {
                all.reverse();
            }
            all
        };
        let items = mem::take(&mut page.data).into_iter();
        page.data = items.flat_map(with_decisions).collect();
        Ok(())
    }

    /// A page of what the agent itself remembers, which takes less than reading all of it.
    async fn remembered(
        &self,
        conversation: &Conversation,
        page: Page,
    ) -> Result<Option<Listing<Item>>> {
        if let Some((name, session)) = whole(conversation) {
            let agent = self.agent("metadata", name)?;
            return agent.page(session.into(), page).await;
        }
        let items = self.history(conversation).await?;
        Ok(page.of(&items, Item::id))
    }

    /// One of the things that were said, done and decided in a conversation, or `None` if it isn't
    /// there.
    pub async fn item(&self, conversation: &Conversation, id: &str) -> Result<Option<Item>> {
        let decision = self.decision(conversation, id)?;
        let wanted = decision.as_ref().map_or(id, |decision| &decision.call);
        let Some(found) = self.remembered_item(conversation, wanted).await? else {
            return Ok(None);
        };
        let mut found = Listing {
            data: vec![found],
            has_more: false,
        };
        self.add_decisions(conversation, &mut found, false)?;
        Ok(found.data.into_iter().find(|item| item.id() == id))
    }

    async fn remembered_item(&self, conversation: &Conversation, id: &str) -> Result<Option<Item>> {
        if let Some((name, session)) = whole(conversation) {
            let agent = self.agent("metadata", name)?;
            return agent.item(session.into(), id.into()).await;
        }
        let items = self.history(conversation).await?;
        Ok(items.into_iter().find(|item| item.id() == id))
    }

    /// Send away the agent of a conversation.
    pub async fn close(&self, conversation: &str) {
        let session = self.sessions().remove(conversation);
        if let Some(session) = session {
            session.close().await;
        }
    }

    pub async fn close_all(&self) {
        let sessions: Vec<_> = self.sessions().drain().collect();
        join_all(sessions.iter().map(|(_, session)| session.close())).await;
    }

    fn agent(&self, param: &'static str, name: &str) -> Result<&Arc<dyn Agent>, Invalid> {
        let agent = self.agents.iter().find(|agent| agent.about().id == name);
        let message = match agent.filter(|agent| agent.is_installed()) {
            Some(agent) if self.is_on(agent) => return Ok(agent),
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

    /// The same as [`Self::setup`] for an agent that goes on now. The folders that Starfen made for it,
    /// or for another conversation, are there then.
    fn ready(&self, conversation: &Conversation) -> Result<Setup> {
        let setup = self.setup(conversation)?;
        let agent = conversation.metadata.get("agent").unwrap_or_default();
        if self.agent("metadata", agent)?.is_program() {
            for folder in iter::once(&setup.workspace).chain(&setup.folders) {
                if let Some(own) = self.workspaces.holding(folder) {
                    self.workspaces.ready(&own)?;
                }
            }
        }
        Ok(setup)
    }

    /// How an agent should be set up, according to the metadata of its conversation. Only
    /// [`Self::ready`] makes folders, so that looking changes nothing.
    fn setup(&self, conversation: &Conversation) -> Result<Setup> {
        let metadata = &conversation.metadata;
        let invalid = |message: String| Err(Invalid::new("metadata", message).into());
        let workspace = match metadata.get("workspace") {
            None => self.workspaces.of(&conversation.id),
            Some(path) => self.folder(path)?,
        };
        // One that's gone by now is no reason to stop. Each agent also has the files that the user
        // gives agents, as if it worked there.
        let folders = metadata.get("folders").unwrap_or_default().lines();
        let mut folders: Vec<_> = folders.filter_map(|one| self.folder(one).ok()).collect();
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

    /// A folder that has to be there. One that Starfen made may be in the Trash.
    fn folder(&self, path: &str) -> Result<PathBuf, Invalid> {
        let folder = expand(path);
        if folder.is_absolute() && (folder.is_dir() || self.workspaces.comes(&folder)) {
            return Ok(folder);
        }
        let message = format!("There is no folder '{path}' on this computer.");
        Err(Invalid::new("metadata", message))
    }

    fn sessions(&self) -> MutexGuard<'_, HashMap<String, Arc<Session>>> {
        self.sessions.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// The agent of a conversation and its session there, if all of that session counts. It doesn't as
/// long as the user went back in it, and the agent hasn't heard that yet.
fn whole(conversation: &Conversation) -> Option<(&str, &str)> {
    let metadata = &conversation.metadata;
    let found = metadata.get("agent").zip(metadata.get("session"));
    found.filter(|_| metadata.get("rewind").is_none())
}

/// What an agent tells about itself, unless it takes too long, or can't. Then this is why.
async fn told<T>(asked: impl Future<Output = Result<T>>) -> Result<T, String> {
    match timeout(WAIT, asked).await {
        Ok(told) => told.map_err(|error| format!("{error:#}")),
        Err(_) => Err(String::new()),
    }
}

/// It didn't tell what a client wanted to know.
fn silence(agent: &Arc<dyn Agent>, what: &str, why: &str) -> Invalid {
    let message = format!("{} didn't say {what}. {why}", agent.about().name);
    Invalid::new("include", message.trim())
}

/// A path that may start with `~/`.
fn expand(path: &str) -> PathBuf {
    match path.strip_prefix("~/") {
        Some(rest) => env::home_dir().unwrap_or_default().join(rest),
        None => path.into(),
    }
}
