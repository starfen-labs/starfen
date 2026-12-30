//! The Personal Agent: it belongs to the user, knows them, and wakes up by itself. Starfen controls
//! what it reads, may do, and thinks with. To the rest of Starfen, it's like any other [`Agent`].

mod backups;
mod choice;
mod clock;
mod connections;
mod context;
mod files;
mod history;
mod inbox;
mod introduction;
mod jobs;
mod notify;
pub mod providers;
mod question;
mod scopes;
mod secrets;
mod settings;
mod skills;
mod summary;
mod talk;
mod turn;

use std::{
    fs,
    ops::ControlFlow,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard, OnceLock, PoisonError, Weak},
    time::{Duration, Instant},
};

use anyhow::{Context as _, Result};
use futures_util::future::BoxFuture;
use serde_json::{Map, Value, json};
use tokio::{sync::watch, time::sleep};
use tracing::{error, info, warn};

use crate::{
    computers::{Computer, Computers, last_due},
    config::{Kept, save},
    objects::{Conversation, Invalid, Item, Metadata, now, zone},
    store::{Listing, Page, Store},
    working::{
        Uploads, Working,
        agent::{
            About, Action, Agent, Context, File, Info, Kind, McpServer, Message, Mode, Model, Past,
            Permissions, Running, Setup, Shortcut, Skill,
        },
        uploads,
    },
};
use backups::Backups;
use clock::{Automation, Plans, When};
use connections::Connections;
use files::{Files, IDENTITY, SOUL, USER};
pub use introduction::{Line, News};
use providers::{Callback, Providers, Sources, Trouble};
use scopes::{
    Call, Scope, Service,
    memory::{self, WAYS, Way},
};
use settings::{Entry, Settings, rank};
pub use skills::{Bundle, LARGEST_BUNDLE};
use summary::{Back, Cut, Reason};
use turn::Why;

/// What clients ask for as a `model`.
pub const ID: &str = "personal";

/// Where the user's settings for it are kept, its plans, and what happened with its skills, out of
/// its reach.
const SETTINGS: &str = "settings.json";
const PLANS: &str = "automations.json";
const SKILLS: &str = "skills.json";

static ABOUT: About = About {
    id: ID,
    owned_by: "starfen",
    // Until it has a name of its own in `IDENTITY.md`.
    name: "Starfen",
    instructions: SOUL,
    resume: "",
    sign_in: "",
    site: "",
    permissions: &[Mode::new(
        Permissions::ApprovalRequired,
        "Its scopes say what it may do.",
    )],
    changes_at_once: true,
};

/// How long after it asked a client still counts as being there. Browsers let a page that nobody
/// looks at do something only once a minute.
const WATCHED: Duration = Duration::from_secs(90);

/// What every model understands, if nobody told what it can do.
const USUAL: [&str; 3] = ["low", "medium", "high"];

pub struct Personal {
    me: Weak<Self>,
    files: Files,
    kept_settings: Kept<Settings>,
    kept_plans: Kept<Plans>,
    kept_skills: Kept<skills::Notes>,
    /// Copies of what it knows, one a day.
    backups: Backups,
    /// How it remembers what it learns. See [`Self::remember`].
    way: Mutex<&'static dyn Way>,
    store: Arc<Store>,
    pub providers: Providers,
    pub connections: Connections,
    computers: Arc<Computers>,
    /// The files that the user gave agents.
    uploads: Uploads,
    /// The others on this computer. It's one of them there, so they come after it.
    working: OnceLock<Weak<Working>>,
    /// Only one at a time changes the settings, the plans, the skills, and what it remembers.
    writing: Mutex<()>,
    changed: watch::Sender<()>,
    state: Mutex<State>,
}

#[derive(Default)]
struct State {
    /// The conversation that's always open.
    home: Option<String>,
    /// A client shows notifications itself until then.
    is_watched_until: Option<Instant>,
    /// The languages that the user reads, as in `Accept-Language`.
    language: Option<String>,
    /// A client introduces the user, so it says hello only after that, or from then on.
    holds_back_until: Option<Instant>,
}

/// The model and the effort that the user chose only for one conversation. Without them, the agent
/// decides.
type Wanted = (Option<String>, Option<String>);

impl Personal {
    /// `home` is the folder that holds everything Starfen keeps.
    pub fn open(
        home: &Path,
        store: Arc<Store>,
        computers: Arc<Computers>,
        sources: Sources,
    ) -> Result<Arc<Self>> {
        let changed = watch::Sender::new(());
        let files = Files::open(home, ID)?;
        memory::open(&files)?;
        let kept_plans = Kept::<Plans>::new(files.outside.join(PLANS));
        let plans = kept_plans.load()?;
        let way = memory::way(plans.way.as_deref()).unwrap_or(WAYS[0]);
        way.open(&files)?;
        let providers = Providers::open(home, sources, changed.clone())?;
        let connections = Connections::new(files.outside.join("mcp.json"), changed.clone());
        let agent = Arc::new_cyclic(|me| Self {
            me: me.clone(),
            backups: Backups::new(&files),
            kept_settings: Kept::new(files.outside.join(SETTINGS)),
            kept_skills: Kept::new(files.outside.join(SKILLS)),
            kept_plans,
            files,
            way: Mutex::new(way),
            uploads: Uploads::new(home, store.clone()),
            store,
            providers,
            connections,
            computers,
            working: OnceLock::new(),
            writing: Mutex::default(),
            changed,
            state: Mutex::default(),
        });
        agent.keep_computer()?;
        // Now the files are there, so that the user finds them, and the countdown begins.
        agent.take_models(None)?;
        agent.change_plans(Plans::free_tidy)?;
        agent.remember()?;
        tokio::spawn(keep_up(agent.me.clone()));
        tokio::spawn(copy_daily(agent.me.clone()));
        Ok(agent)
    }

    /// Copy what it knows, if that's due. Old copies go. When that is, and for how long they're
    /// kept, is the same as for the computers.
    fn back_up(&self) {
        let ((at, days), now) = (self.computers.copies(), now());
        if let Some(at) = at {
            // It changes nothing while that's looked at and copied.
            let one_at_a_time = self.writing.lock().unwrap_or_else(PoisonError::into_inner);
            let zone = zone();
            if self.backups.is_due(last_due(now, at, &zone), now) {
                match self.backups.take(now, &zone) {
                    Ok(_) => info!("what the Personal Agent knows is copied"),
                    Err(error) => warn!("can't copy what the Personal Agent knows: {error:#}"),
                }
            }
            drop(one_at_a_time);
        }
        self.backups.keep(days, now);
    }

    /// From here on, it can give work to others, as far as the user allows that.
    pub fn lead(&self, working: &Arc<Working>) {
        let _ = self.working.set(Arc::downgrade(working));
    }

    fn working(&self) -> Option<Arc<Working>> {
        self.working.get()?.upgrade()
    }

    /// Where it's always there, and where it wakes up by itself.
    pub fn home(&self) -> Result<Conversation> {
        let known = self.lock().home.clone();
        if let Some(known) = known
            && let Some(home) = self.store.conversation(&known)?
        {
            return Ok(home);
        }
        let home = match self.store.first_with(ID)? {
            Some(home) => home,
            None => {
                let mut home = Conversation::new(Metadata::default());
                let name = self.files.name().unwrap_or_else(|| ABOUT.name.into());
                home.metadata.set("agent", Some(ID));
                home.metadata.set("session", Some(&home.id));
                home.metadata.set("title", Some(name));
                home.metadata
                    .set("workspace", Some(self.files.folder.to_string_lossy()));
                self.store.add_conversation(&home, &[])?;
                home
            }
        };
        self.lock().home = Some(home.id.clone());
        Ok(home)
    }

    /// How it remembers now.
    fn way(&self) -> &'static dyn Way {
        *self.way.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// How it remembered before, as long as it plans to take over what it knows from there.
    fn before(&self) -> Vec<&'static dyn Way> {
        let plans = self.plans().unwrap_or_default().automations;
        let from: Vec<_> = plans.into_iter().flat_map(|one| one.from).collect();
        let has = |way: &&dyn Way| from.iter().any(|id| id == way.id());
        WAYS.into_iter().filter(has).collect()
    }

    /// Remember the way that the user wants by now, who can also have written that down by hand.
    /// What it knows from before stays there, and it plans to take that over right away.
    fn remember(&self) -> Result<()> {
        let mut way = self.way.lock().unwrap_or_else(PoisonError::into_inner);
        let wanted = memory::way(self.settings()?.memory.as_deref()).unwrap_or(WAYS[0]);
        if way.id() == wanted.id() {
            return Ok(());
        }
        wanted.open(&self.files)?;
        self.change_plans(|plans| {
            let mut from = self.before();
            if memory::leave(*way, &self.files) {
                from.push(*way);
            }
            from.retain(|one| one.id() != wanted.id());
            plans.way = Some(wanted.id().into());
            // What it didn't get to since the last time is part of the new plan.
            plans.automations.retain(|one| one.from.is_empty());
            if !from.is_empty() {
                let (task, when) = (memory::take_over(&from), When::At(clock::at(now())));
                plans.automations.push(Automation {
                    from: from.iter().map(|way| way.id().into()).collect(),
                    next: Some(now()),
                    ..Automation::new("Move its memory".into(), task, when)
                });
            }
        })?;
        *way = wanted;
        drop(way);
        self.has_changed();
        Ok(())
    }

    fn is_home(&self, conversation: &str) -> bool {
        self.home().is_ok_and(|home| home.id == conversation)
    }

    /// Everything about it that the user can see and change.
    pub fn view(&self) -> Result<Value> {
        let (settings, plans) = (self.settings()?, self.plans()?);
        let models = settings.models.iter().map(|entry| {
            let mut shown = json!(entry);
            shown["label"] = json!(settings.label(entry));
            shown["efforts"] = json!(self.efforts(entry));
            shown["ready"] = json!(self.providers.is_ready(&entry.provider));
            shown
        });
        let automations = plans.automations.iter().map(|one| {
            let shown = json!({
                "title": one.title,
                "task": one.task,
                "when": one.when.say(),
                "cron": one.when.cron(),
                "on": one.on,
                "next": one.next,
                "last": one.last,
            });
            (one.id.clone(), shown)
        });
        let next = plans.next(&settings).filter(|_| self.can_think());
        let scopes = self.scopes();
        let scopes = scopes.iter().map(|scope| scopes::show(&**scope, &settings));
        let before = self.before();
        let ways = WAYS.iter().map(|way| {
            let folder = self.files.path(way.folder());
            json!({ "id": way.id(), "name": way.name(), "about": way.about(), "folder": folder })
        });
        Ok(json!({
            "called": self.files.name(),
            "calls": self.files.user(),
            "emoji": self.files.emoji(),
            "conversation": self.home()?.id,
            "ready": self.can_think(),
            "next": next.map(|(at, title)| {
                json!({ "at": at.max(now()), "since": plans.woke_at, "title": title })
            }),
            "automations": automations.collect::<Map<_, _>>(),
            "memory": {
                "way": self.way().id(),
                "chosen": settings.memory.is_some(),
                "from": before.iter().map(|way| way.id()).collect::<Vec<_>>(),
                "ways": ways.collect::<Vec<_>>(),
            },
            "scopes": scopes.collect::<Vec<_>>(),
            "models": models.collect::<Vec<_>>(),
            "computer": self.computer().map(|one| one.id.clone()),
            "settings": settings,
        }))
    }

    /// When each of its automations comes, by their IDs: from now on, and in this time. The clock
    /// works it out as it does to wake it up. Those that are switched off don't come.
    pub fn times(&self, from: i64, to: i64) -> Result<Vec<(String, Vec<i64>)>> {
        let (settings, plans) = (self.settings()?, self.plans()?);
        Ok(plans.times(&settings, from.max(now()), to))
    }

    /// Change what's in `patch`, and leave the rest, as in RFC 7396. There are the `settings`, and
    /// the `automations` by ID: a new `title`, `task`, or time, switched `on` or off, or gone.
    pub fn change(&self, patch: Value) -> Result<()> {
        let Value::Object(mut patch) = patch else {
            return Err(Invalid::new("settings", "This must be an object.").into());
        };
        let settings = patch.remove("settings");
        let automations = patch.remove("automations");
        if let Some(name) = patch.keys().next() {
            let message = format!("'{name}' can't be changed like this.");
            return Err(Invalid::new("settings", message).into());
        }
        if let Some(settings) = settings {
            let changed = self.change_settings(|old| old.patch(settings).map(|new| *old = new));
            changed??;
            self.remember()?;
        }
        if let Some(Value::Object(automations)) = automations {
            let changed = self.change_plans(|old| old.patch(automations).map(|new| *old = new))?;
            changed.map_err(|message| Invalid::new("automations", message))?;
        }
        Ok(())
    }

    /// Add an address with models. `key` can be empty.
    pub async fn add_provider(
        &self,
        name: &str,
        url: &str,
        key: &str,
        insecure: bool,
    ) -> Result<String> {
        let place = self.providers.add(name, url, key, insecure).await?;
        self.take_models(Some(&place.id))?;
        Ok(place.id)
    }

    /// `None` if there is no such thing, and otherwise whether it's gone, or only signed out, and
    /// whether that went all the way.
    pub async fn remove_provider(&self, id: &str) -> Result<Option<(bool, bool)>> {
        let removed = self.providers.remove(id).await?;
        self.take_models(None)?;
        Ok(removed)
    }

    /// The user is back from signing in to ChatGPT. A new account brings the model that it begins with.
    pub async fn signed_in(&self, back: &Callback) -> Result<()> {
        let id = self.providers.signed_in(back).await?;
        self.take_models(id.as_deref())
    }

    /// Both lines have a model as soon as a place says which one it begins with, or the user picked one.
    /// `new` is a place that the user just added.
    fn take_models(&self, new: Option<&str>) -> Result<()> {
        let offers = self.providers.ids().into_iter().map(|id| {
            let models = self.providers.models(&id);
            (id, models)
        });
        let offers: Vec<_> = offers.collect();
        self.change_settings(|settings| settings.take_in(&offers, new))
    }

    /// Connect services, as other apps write them down. Returns before they're there, with what's
    /// known about them.
    pub fn connect(&self, services: Value) -> Result<Vec<Value>> {
        let ids = self.change_connections(|connections, _| connections.add(services))?;
        let mut new = self.connections.list();
        new.retain(|one| ids.iter().any(|id| one["id"] == **id));
        Ok(new)
    }

    /// Forget a service, and everything that the user decided about it. `false` if there is no such
    /// thing.
    pub fn disconnect(&self, id: &str) -> Result<bool> {
        self.change_connections(|connections, settings| {
            let was_there = connections.remove(id)?;
            if was_there {
                settings.scopes.remove(id);
            }
            Ok(was_there)
        })
    }

    fn change_connections<R>(
        &self,
        change: impl FnOnce(&Connections, &mut Settings) -> Result<R>,
    ) -> Result<R> {
        self.change_settings(|settings| change(&self.connections, settings))?
    }

    /// A client is there. It shows notifications itself if it says so.
    pub fn is_seen(&self, language: Option<&str>, notifies: bool) {
        let mut state = self.lock();
        if let Some(language) = language {
            state.language = Some(language.chars().take(100).collect());
        }
        if notifies {
            state.is_watched_until = Some(Instant::now() + WATCHED);
        }
    }

    fn notify(&self, text: &str) {
        let is_watched = self
            .lock()
            .is_watched_until
            .is_some_and(|until| until > Instant::now());
        if !is_watched {
            let name = self.files.name().unwrap_or_else(|| ABOUT.name.into());
            notify::notify(&name, text);
        }
    }

    fn language(&self) -> Option<String> {
        self.lock().language.clone()
    }

    fn settings(&self) -> Result<Settings> {
        let mut settings = self.kept_settings.load()?;
        settings.sources = self.providers.names();
        settings.check().with_context(|| {
            let path = self.kept_settings.path().display();
            format!("something is wrong in {path}")
        })
    }

    fn plans(&self) -> Result<Plans> {
        self.kept_plans.load()
    }

    /// The user lets the Working Agents have work from it in this folder too, from now on.
    fn open_folder(&self, folder: &Path) -> Result<()> {
        let working = self.working().context("nobody works on this computer")?;
        working.open_folder(folder)
    }

    fn change_settings<R>(&self, change: impl FnOnce(&mut Settings) -> R) -> Result<R> {
        let one_at_a_time = self.writing.lock().unwrap_or_else(PoisonError::into_inner);
        let mut settings = self.settings()?;
        let result = change(&mut settings);
        save(self.kept_settings.path(), &settings)?;
        self.connections.keep(|id| settings.has(id));
        drop(one_at_a_time);
        self.has_changed();
        Ok(result)
    }

    fn change_plans<R>(&self, change: impl FnOnce(&mut Plans) -> R) -> Result<R> {
        let one_at_a_time = self.writing.lock().unwrap_or_else(PoisonError::into_inner);
        let mut plans = self.plans()?;
        let result = change(&mut plans);
        save(self.kept_plans.path(), &plans)?;
        drop(one_at_a_time);
        self.has_changed();
        Ok(result)
    }

    /// Tell everyone who's listening to look again.
    fn has_changed(&self) {
        self.changed.send_replace(());
    }

    fn changes(&self) -> watch::Receiver<()> {
        self.changed.subscribe()
    }

    /// The last items of a conversation, the oldest of them first.
    fn items(&self, conversation: &str, most: u32) -> Result<Vec<Item>> {
        let page = Page {
            limit: most,
            after: None,
            newest_first: true,
        };
        let found = self.store.items(conversation, &page)?;
        let mut items = found.map(|found| found.data).unwrap_or_default();
        items.reverse();
        Ok(items)
    }

    /// What still counts of the last [`turn::MOST`] of them, for [`summary::latest`]. After a summary
    /// that isn't much, and what came before isn't read.
    fn counting(&self, conversation: &str) -> Result<Vec<Item>> {
        let (mut items, mut back) = (Vec::new(), Back::default());
        let all = 0..i64::MAX;
        self.store.walk(conversation, all, true, |(_, item)| {
            let goes_on = back.goes_on(&item);
            items.push(item);
            if goes_on && items.len() < turn::MOST as usize {
                ControlFlow::Continue(())
            } else {
                ControlFlow::Break(())
            }
        })?;
        items.reverse();
        Ok(items)
    }

    /// Whether nothing happened there yet.
    fn is_new(&self, conversation: &str) -> bool {
        self.store.has_items(conversation).is_ok_and(|has| !has)
    }

    /// What it can do now: its own scopes, and one for each service.
    fn scopes(&self) -> Vec<Box<dyn Scope>> {
        let has_takers = |working: Arc<Working>| !working.takers().is_empty();
        let mut scopes = scopes::own(self.working().is_some_and(has_takers), self.way());
        for connection in self.connections.all() {
            scopes.push(Box::new(Service::new(connection)));
        }
        scopes
    }

    /// What a call does, in words that clients understand.
    fn describe(&self, scope: &str, call: Call) -> Action {
        if let Some(action) = scopes::describe(scope, call.tool) {
            return action;
        }
        let scopes = scopes::own(true, self.way());
        let scope = scopes.iter().find(|one| one.id() == scope);
        // A tool from before may be gone. What it did is still in the conversation.
        let scope = scope.filter(|one| scopes::has(one.id(), call.tool));
        match scope {
            Some(scope) => scope.describe(call, self),
            None => Action::new(Kind::Other, call.tool),
        }
    }

    /// The computer that's its own, if it has one. It uses no other one, whatever else is there.
    fn computer(&self) -> Option<Arc<Computer>> {
        let own = self.settings().unwrap_or_default().computer;
        own.and_then(|id| self.computers.get(&id))
    }

    /// Make the computer that's its own from then on, as [`Computers::create`] makes one. It has one
    /// at most. Two who ask for it at once get one, and not one each.
    pub fn make_computer(
        &self,
        name: Option<&str>,
        image: Option<&str>,
        size: Option<Value>,
    ) -> Result<Arc<Computer>> {
        self.change_settings(|settings| {
            let own = settings.computer.as_deref();
            if own.is_some_and(|id| self.computers.get(id).is_some()) {
                let message = "It has a computer of its own already.";
                return Err(Invalid::new("agent", message).into());
            }
            let new = self.computers.create(name, image, size)?;
            settings.computer = Some(new.id.clone());
            Ok(new)
        })?
    }

    /// Until computers were somebody's, the oldest one was its own. So it keeps that one, once: a
    /// file that says which one it has, or that it has none, is left as it is.
    fn keep_computer(&self) -> Result<()> {
        let kept = fs::read_to_string(self.kept_settings.path()).unwrap_or_default();
        let kept: Value = serde_json::from_str(&kept).unwrap_or_default();
        if kept.get("computer").is_some() {
            return Ok(());
        }
        let oldest = self.computers.all().into_iter().next();
        self.change_settings(|settings| settings.computer = oldest.map(|one| one.id.clone()))
    }

    /// The skills that it may use.
    fn skills(&self, settings: &Settings) -> Vec<skills::Skill> {
        match settings.has("skills") {
            true => skills::all(&self.files.skills()),
            false => Vec::new(),
        }
    }

    /// Whether there's a model to think with.
    fn can_think(&self) -> bool {
        let settings = self.settings().unwrap_or_default();
        settings
            .models
            .iter()
            .any(|entry| self.providers.is_ready(&entry.provider))
    }

    /// How much a model can think, from little to much. OpenAI's list also has modes that only its
    /// own apps know, such as `ultra`.
    fn efforts(&self, entry: &Entry) -> Vec<String> {
        let models = self.providers.models(&entry.provider);
        let model = models.into_iter().find(|model| model.id == entry.model);
        let mut efforts = model.map(|model| model.efforts).unwrap_or_default();
        efforts.retain(|effort| rank(effort).is_some());
        efforts.sort_by_key(|effort| rank(effort));
        if efforts.is_empty() {
            return USUAL.map(str::to_owned).into();
        }
        efforts
    }

    /// The most that a model can think, but not more than this. If it can't think that little, it's
    /// the least.
    fn fit(&self, entry: &Entry, effort: Option<String>) -> Option<String> {
        let most = rank(&effort?)?;
        let mut efforts = self.efforts(entry);
        let fitting = efforts
            .iter()
            .rposition(|effort| rank(effort) <= Some(most));
        Some(efforts.swap_remove(fitting.unwrap_or(0)))
    }

    /// How many tokens fit into a model. 0 if nobody told.
    fn context_of(&self, entry: &Entry) -> u64 {
        let models = self.providers.models(&entry.provider);
        let model = models.iter().find(|model| model.id == entry.model);
        model.map_or(0, |model| model.context)
    }

    /// How many letters of a conversation fit in a model, next to all else it has to read. In some
    /// languages, two tokens are hardly more than one letter each.
    fn room(&self, entry: &Entry) -> usize {
        match usize::try_from(self.context_of(entry)) {
            Ok(0) | Err(_) => usize::MAX,
            Ok(tokens) => tokens.saturating_sub(16_000).max(tokens / 4),
        }
    }

    /// Where to cut a conversation to sum up the older part, if that's worth it.
    fn cut(&self, conversation: &str, wanted: &Wanted, reason: Reason) -> Result<Option<Cut>> {
        let Ok(choice) = self.choose(&Why::Met, wanted) else {
            return Ok(None);
        };
        let items = self.counting(conversation)?;
        let (_, items) = summary::latest(&items);
        let room = self.room(choice.line.entry()).min(turn::TOGETHER);
        Ok(summary::cut(items, room, reason))
    }

    /// What it tells about itself. `tokens` is how many it has in mind.
    fn info(&self, wanted: &Wanted, tokens: u64) -> Info {
        let settings = self.settings().unwrap_or_default();
        let choice = self.choose(&Why::Met, wanted).ok();
        let models = settings
            .models
            .iter()
            .filter(|one| self.providers.is_ready(&one.provider));
        let models = models.map(|one| Model {
            id: one.id.clone(),
            name: settings.label(one),
            description: one.about.clone(),
            efforts: self.efforts(one),
            is_default: Some(&one.id) == settings.strong.first(),
        });
        let head = self.way().head().iter().map(|(_, name)| *name);
        let files = [SOUL, IDENTITY, USER].into_iter().chain(head);
        let files = files.map(|name| File {
            path: self.files.path(name).to_string_lossy().into_owned(),
            tokens: None,
        });
        let skills = self.skills(&settings);
        let mut commands = COMMANDS.map(Shortcut::from).to_vec();
        for skill in skills.iter().filter(|skill| skill.for_user) {
            if !commands.iter().any(|one| one.name == skill.name) {
                commands.push((&*skill.name, &*skill.hint, &*skill.about).into());
            }
        }
        let skills = skills.into_iter().map(|skill| Skill {
            name: skill.name,
            description: skill.about,
        });
        let services = self.connections.all().into_iter().map(|one| McpServer {
            name: one.name.clone(),
            status: one.word().into(),
            tools: Some(one.state().tools.len()),
        });
        let entry = choice.as_ref().map(|choice| choice.line.entry());
        let effort = entry.and_then(|one| self.fit(one, choice.as_ref()?.effort.clone()));
        Info {
            version: env!("CARGO_PKG_VERSION").into(),
            // The line has them with the names that the user reads.
            model: entry.map(|one| one.name.clone()).unwrap_or_default(),
            models: models.collect(),
            effort: effort.unwrap_or_default(),
            context: Context {
                used: tokens,
                limit: entry.map_or(0, |one| self.context_of(one)),
            },
            skills: skills.collect(),
            mcp_servers: services.collect(),
            instructions: files.collect(),
            commands,
        }
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// What a message can begin with: the name, what can come after it, and what it does.
const COMMANDS: [(&str, &str, &str); 2] = [
    (
        "clear",
        "",
        "Begin afresh. What it wrote down stays, and you can still find the rest.",
    ),
    (
        "compact",
        "[what to keep]",
        "Sum up what came before. It also does that by itself when there's little room left.",
    ),
];

/// New models come and old ones go, so ask for them now and then.
async fn keep_up(agent: Weak<Personal>) {
    while let Some(agent) = agent.upgrade() {
        let has_all = agent.providers.look_at_all().await;
        if let Err(error) = agent.take_models(None) {
            error!("can't keep the models: {error:#}");
        }
        drop(agent);
        let pause = if has_all { 12 * 60 * 60 } else { 5 * 60 };
        sleep(Duration::from_secs(pause)).await;
    }
}

/// What it knows is copied once a day, like the disks of the computers.
async fn copy_daily(agent: Weak<Personal>) {
    while let Some(agent) = agent.upgrade() {
        agent.back_up();
        drop(agent);
        sleep(Duration::from_secs(60)).await;
    }
}

impl Agent for Personal {
    fn about(&self) -> &'static About {
        &ABOUT
    }

    fn is_installed(&self) -> bool {
        true
    }

    /// The user decides about it in its own settings.
    fn is_program(&self) -> bool {
        false
    }

    fn yields(&self) -> bool {
        true
    }

    /// What isn't for the model has to wait until the turn is over.
    fn hears(&self, message: &Message) -> bool {
        !talk::is_command(&message.text)
    }

    /// What's for a model has nobody to go to as long as none of them can be asked.
    fn refuses(&self, message: &Message) -> Option<Invalid> {
        if talk::is_command(&message.text) {
            return None;
        }
        let settings = self.settings().ok()?;
        let is_ready = |one: &Entry| self.providers.is_ready(&one.provider);
        if settings.models.iter().any(is_ready) {
            return None;
        }
        let (trouble, code) = match settings.models.is_empty() {
            true => (Trouble::NoModel, "model_missing"),
            false => (Trouble::SignedOut, "model_signed_out"),
        };
        Some(Invalid::new("model", trouble.to_string()).with_code(code))
    }

    /// They are one more scope, for as long as the client is there.
    fn takes_functions(&self) -> bool {
        true
    }

    fn needs(&self, file: &uploads::File) -> bool {
        let names_it = |text: &str| text.contains(&file.name) || text.contains(&file.id);
        let Ok(plans) = self.plans() else {
            return true;
        };
        let tasks = plans.automations.iter().map(|one| &one.task);
        tasks.chain(&plans.held).any(|text| names_it(text)) || self.has_noted(names_it)
    }

    fn start(&self, setup: Setup) -> Result<Running> {
        let agent = self.me.upgrade().context("it's on its way out")?;
        let (running, report, commands) = Running::new();
        tokio::spawn(talk::talk(agent, setup, commands, report));
        Ok(running)
    }

    /// Those are in its own settings.
    fn models(&self) -> BoxFuture<'_, Result<Vec<Model>>> {
        Box::pin(async { Ok(Vec::new()) })
    }

    /// The keys of its services are in there.
    fn secrets(&self) -> Vec<PathBuf> {
        vec![self.files.outside.join("mcp.json")]
    }

    /// It's at home in only one folder.
    fn workspaces(&self) -> BoxFuture<'_, Vec<PathBuf>> {
        Box::pin(async { Vec::new() })
    }

    fn sessions(&self, _: PathBuf) -> BoxFuture<'_, Vec<Past>> {
        Box::pin(async { Vec::new() })
    }

    fn history(&self, session: String, until: Option<String>) -> BoxFuture<'_, Result<Vec<Item>>> {
        Box::pin(async move {
            let all = Page {
                limit: u32::MAX,
                after: None,
                newest_first: false,
            };
            let found = self.shown(&session, &all, until.as_deref())?;
            Ok(found.map(|found| found.data).unwrap_or_default())
        })
    }

    fn page(&self, session: String, page: Page) -> BoxFuture<'_, Result<Option<Listing<Item>>>> {
        Box::pin(async move { self.shown(&session, &page, None) })
    }

    fn item(&self, session: String, id: String) -> BoxFuture<'_, Result<Option<Item>>> {
        Box::pin(async move { self.shown_one(&session, &id) })
    }
}
