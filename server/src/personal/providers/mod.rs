//! Where models come from: the user's ChatGPT plans, Anthropic, or any Responses API address,
//! each a source the user can rename. Keys and tokens stay in here: no agent or client sees them.

mod anthropic;
mod chatgpt;
mod door;
mod format;
mod openai;
mod rests;

pub use chatgpt::{Callback, OpenAi};
pub use format::{Event, Group, Request, Tool};

use std::{
    collections::{BTreeMap, HashMap},
    fmt,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::Duration,
};

use anyhow::Result;
use reqwest::{Client, Url};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::sync::{Mutex as AsyncMutex, watch};
use tracing::error;

use crate::config::{load, save};
use crate::objects::{Invalid, new_id, now};
use anthropic::Messages;
use chatgpt::{Account, Attempt};
use door::{Door, Refusal};
use format::Format;
use openai::Responses;
use rests::{Rests, Who};

/// The first ChatGPT account. The others get IDs of their own.
pub const CHATGPT: &str = "chatgpt";
const CHATGPT_SPEAKS: &dyn Format = &Responses::OpenAi;

/// Renew tokens this many seconds before they end.
const EARLY: i64 = 5 * 60;

/// How many letters a name can have.
const LONGEST: usize = 60;

/// Where the trouble with signing in to an account goes that isn't a source yet.
const NEW: &str = "";

/// Where OpenAI and Anthropic are. Only tests have others.
pub struct Sources {
    pub openai: OpenAi,
    pub anthropic: String,
}

impl Default for Sources {
    fn default() -> Self {
        Self {
            openai: OpenAi::default(),
            anthropic: "https://api.anthropic.com".into(),
        }
    }
}

pub struct Providers {
    openai: OpenAi,
    /// Whoever is there talks like Anthropic.
    anthropic: String,
    folder: PathBuf,
    http: Client,
    /// For servers that signed their certificate themselves.
    lax: Client,
    state: Mutex<State>,
    /// Only for as long as Starfen runs. After that, everyone is worth a try.
    rests: Arc<Mutex<Rests>>,
    /// Two must never renew the tokens at once, because the old ones work only one time.
    renewing: AsyncMutex<()>,
    changed: watch::Sender<()>,
}

struct State {
    /// All sources, in the order that the user added them.
    places: Vec<Place>,
    secrets: Secrets,
    /// Why the user couldn't sign in to a ChatGPT account the last time, by the source.
    refusals: HashMap<String, Trouble>,
    /// The models that each of them has, or why that isn't known.
    models: HashMap<String, Result<Vec<Model>, Trouble>>,
}

/// A source that the user added: an address, or a ChatGPT account.
#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Place {
    pub id: String,
    pub name: String,
    /// Empty for a ChatGPT account.
    #[serde(default)]
    pub url: String,
    /// It signed its certificate itself.
    #[serde(default)]
    pub insecure: bool,
    #[serde(default, skip_serializing_if = "Kind::is_api")]
    pub kind: Kind,
}

#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    /// An address with models, and maybe a key for it.
    #[default]
    Api,
    /// Someone's ChatGPT plan.
    ChatGpt,
}

impl Kind {
    fn is_api(&self) -> bool {
        *self == Self::Api
    }
}

#[derive(Default, Deserialize, Serialize)]
#[serde(default)]
struct Secrets {
    /// The account of `chatgpt`. Its ID for this computer stays, also once nobody uses it.
    chatgpt: Account,
    /// All other ChatGPT accounts, by the ID of their source.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    accounts: BTreeMap<String, Account>,
    /// The user can begin in one browser, and finish in another one.
    attempts: Vec<Attempt>,
    /// By the ID of the place.
    keys: BTreeMap<String, String>,
}

impl Secrets {
    fn account(&self, id: &str) -> Option<&Account> {
        match id {
            CHATGPT => Some(&self.chatgpt),
            _ => self.accounts.get(id),
        }
    }

    fn account_mut(&mut self, id: &str) -> &mut Account {
        match id {
            CHATGPT => &mut self.chatgpt,
            _ => self.accounts.entry(id.into()).or_default(),
        }
    }
}

impl State {
    fn place(&self, id: &str) -> Option<&Place> {
        self.places.iter().find(|place| place.id == id)
    }

    /// Whether that's a ChatGPT account.
    fn is_chatgpt(&self, id: &str) -> bool {
        self.place(id)
            .is_some_and(|place| place.kind == Kind::ChatGpt)
    }

    /// `wanted`, or with a number after it if another source has that name already.
    fn free(&self, wanted: &str, except: &str) -> String {
        let is_taken = |name: &str| {
            let others = self.places.iter().filter(|place| place.id != except);
            others
                .map(|place| prefix(&place.name))
                .any(|one| one == prefix(name))
        };
        let numbered = (2..).map(|n| format!("{wanted} {n}"));
        let mut all = [wanted.to_owned()].into_iter().chain(numbered);
        all.find(|name| !is_taken(name)).unwrap_or_default()
    }
}

/// How the agent writes the name of a source in front of a model: in small letters, and with `-` for
/// a space.
pub fn prefix(name: &str) -> String {
    let words: Vec<_> = name.split_whitespace().collect();
    words.join("-").to_lowercase()
}

/// A name that the user gave. `None` if it's empty.
fn named(name: &str) -> Result<Option<String>, Invalid> {
    let name = name.trim();
    if name.contains('/') {
        return Err(Invalid::new("name", "A name can't have a “/” in it."));
    }
    if name.chars().count() > LONGEST {
        let message = format!("A name has up to {LONGEST} letters.");
        return Err(Invalid::new("name", message));
    }
    Ok(Some(name.to_owned()).filter(|name| !name.is_empty()))
}

/// Something that can think. All that's known about it is what its provider says here. New ones come
/// all the time, so nothing may ever depend on what one is called.
#[derive(Clone, Debug, Default, Deserialize, PartialEq, Serialize)]
#[serde(default)]
pub struct Model {
    pub id: String,
    pub name: String,
    pub about: String,
    /// How much it can think, from little to much. Empty if that isn't known.
    pub efforts: Vec<String>,
    /// How many tokens fit. 0 if that isn't known.
    pub context: u64,
    /// Whether its provider puts it before all others.
    pub is_default: bool,
    /// Who takes its place. With that, its provider doesn't offer it any longer.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub next: Option<String>,
}

impl Model {
    pub fn is_offered(&self) -> bool {
        self.next.is_none()
    }
}

/// Why a model doesn't answer.
#[derive(Clone, Debug, PartialEq)]
pub enum Trouble {
    /// There is none to ask.
    NoModel,
    /// The user has to sign in to ChatGPT, maybe again.
    SignedOut,
    /// The user's plan has nothing left for now, or they reached a limit that they set.
    UsedUp(String, Option<Remedy>),
    /// There's nothing left to pay with.
    NoCredit(String, Option<Remedy>),
    /// The key is wrong.
    Refused(String),
    /// It may work a bit later.
    Passing(String),
    /// The model began to answer, and then it was gone.
    BrokeOff,
    /// It's more than the model can read at once.
    TooLong(String),
    /// It won't work like this. Another model may still be able to do it.
    Lasting(String),
    /// Nobody else should try. The model's own rules stopped it, for example, or something is wrong
    /// with Starfen itself.
    Over(String),
    /// The user didn't want to wait any longer.
    Stopped,
}

/// What the user can do about a trouble, and where.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Remedy {
    pub what: &'static str,
    pub url: &'static str,
}

impl fmt::Display for Remedy {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        write!(f, "{}: {}", self.what, self.url)
    }
}

impl Trouble {
    /// Whether someone else can take over.
    pub fn is_only_here(&self) -> bool {
        !matches!(self, Self::Over(_) | Self::Stopped)
    }

    pub fn remedy(&self) -> Option<Remedy> {
        match self {
            Self::UsedUp(_, remedy) | Self::NoCredit(_, remedy) => *remedy,
            _ => None,
        }
    }
}

/// An answer on its way. Dropping it stops the model.
pub struct Answer {
    answer: door::Answer,
    who: Who,
    rests: Arc<Mutex<Rests>>,
}

impl Answer {
    /// What happens next. Only [`Event::End`] means that all went well.
    pub async fn next(&mut self) -> Result<Event, Trouble> {
        let next = self.answer.next().await;
        let mut rests = lock(&self.rests);
        match &next {
            Ok(_) => rests.answered(&self.who),
            Err(trouble) => rests.refused(&self.who, trouble, None, now()),
        }
        next
    }
}

impl fmt::Display for Trouble {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        f.write_str(match self {
            Self::NoModel => "It has no model to think with yet. Give it one first.",
            Self::SignedOut => "It's signed out of ChatGPT. Sign in again first.",
            Self::UsedUp(reason, Some(remedy)) | Self::NoCredit(reason, Some(remedy)) => {
                return write!(f, "{reason}\n{remedy}");
            }
            Self::Stopped => "It was stopped.",
            Self::BrokeOff => "The answer broke off.",
            Self::UsedUp(reason, None)
            | Self::NoCredit(reason, None)
            | Self::Refused(reason)
            | Self::Passing(reason)
            | Self::TooLong(reason)
            | Self::Lasting(reason)
            | Self::Over(reason) => reason,
        })
    }
}

impl Providers {
    pub fn open(folder: &Path, sources: Sources, changed: watch::Sender<()>) -> Result<Self> {
        let client = || {
            let name = concat!("starfen/", env!("CARGO_PKG_VERSION"));
            let client = Client::builder().user_agent(name);
            client.connect_timeout(Duration::from_secs(5))
        };
        // These are only from the last time. Soon after the start, all of them are asked again.
        let models: HashMap<_, _> = load(&folder.join("models.json")).unwrap_or_default();
        let mut state = State {
            places: load(&folder.join("providers.json"))?,
            secrets: load(&folder.join("secrets.json"))?,
            models: models.into_iter().map(|(id, all)| (id, Ok(all))).collect(),
            refusals: HashMap::new(),
        };
        // Before there were many, the first account wasn't in the list.
        let was_there = state.secrets.chatgpt.is_known() || state.models.contains_key(CHATGPT);
        if state.place(CHATGPT).is_none() && was_there {
            let first = Place {
                id: CHATGPT.into(),
                name: state.free("ChatGPT", CHATGPT),
                url: String::new(),
                insecure: false,
                kind: Kind::ChatGpt,
            };
            state.places.insert(0, first);
        }
        Ok(Self {
            openai: sources.openai,
            anthropic: sources.anthropic,
            folder: folder.into(),
            http: client().build()?,
            lax: client().danger_accept_invalid_certs(true).build()?,
            state: Mutex::new(state),
            rests: Arc::default(),
            renewing: AsyncMutex::default(),
            changed,
        })
    }

    /// What clients can know about them.
    pub fn list(&self) -> Vec<Value> {
        let state = self.lock();
        let show = |place: &Place| {
            let id = &place.id;
            let offered = |models: &Vec<Model>| -> Vec<Model> {
                let models = models.iter().filter(|model| model.is_offered());
                models.cloned().collect()
            };
            let (models, problem) = match state.models.get(id) {
                Some(Ok(models)) => (Some(offered(models)), None),
                Some(Err(trouble)) => (None, Some(trouble.to_string())),
                None => (None, None),
            };
            let account = state.secrets.account(id);
            let is_ready = match place.kind {
                Kind::Api => true,
                Kind::ChatGpt => account.is_some_and(|account| account.access.is_some()),
            };
            let status = match (is_ready, problem.is_some()) {
                (false, _) => "signed-out",
                (true, false) => "ready",
                (true, true) => "failed",
            };
            let mut shown = json!({ "id": id, "name": place.name, "kind": place.kind, "status": status, "problem": problem, "models": models.unwrap_or_default() });
            match place.kind {
                Kind::ChatGpt => {
                    shown["account"] = json!(account.and_then(|account| account.email.clone()));
                    if let Some(trouble) = state.refusals.get(id) {
                        shown["problem"] = json!(trouble.to_string());
                    }
                }
                Kind::Api => {
                    shown["url"] = json!(place.url);
                    shown["insecure"] = json!(place.insecure);
                    shown["has_key"] = json!(state.secrets.keys.contains_key(id));
                }
            }
            shown
        };
        state.places.iter().map(show).collect()
    }

    /// Why the user couldn't add a ChatGPT account the last time.
    pub fn problem(&self) -> Option<String> {
        let state = self.lock();
        state.refusals.get(NEW).map(Trouble::to_string)
    }

    /// The names of all sources, by their IDs.
    pub fn names(&self) -> BTreeMap<String, String> {
        let state = self.lock();
        let names = state
            .places
            .iter()
            .map(|place| (place.id.clone(), place.name.clone()));
        names.collect()
    }

    /// Those of one provider, as far as that's known.
    pub fn models(&self, id: &str) -> Vec<Model> {
        match self.lock().models.get(id) {
            Some(Ok(models)) => models.clone(),
            _ => Vec::new(),
        }
    }

    /// Whether there's someone to ask.
    pub fn is_ready(&self, id: &str) -> bool {
        let state = self.lock();
        match state.place(id).map(|place| place.kind) {
            Some(Kind::Api) => true,
            Some(Kind::ChatGpt) => state
                .secrets
                .account(id)
                .is_some_and(|it| it.access.is_some()),
            None => false,
        }
    }

    /// Why a model can't answer right now, as far as that's known.
    pub fn trouble(&self, id: &str, model: &str) -> Option<Trouble> {
        if !self.is_ready(id) {
            return Some(Trouble::SignedOut);
        }
        let who = (id.to_owned(), model.to_owned());
        lock(&self.rests).of(&who, now()).cloned()
    }

    /// The IDs of all of them.
    pub fn ids(&self) -> Vec<String> {
        let state = self.lock();
        state.places.iter().map(|place| place.id.clone()).collect()
    }

    /// Find out which models all of them have now. `false` if one of them didn't answer.
    pub async fn look_at_all(&self) -> bool {
        let ids = self.ids();
        for id in ids.iter().filter(|id| self.is_ready(id)) {
            self.look_at(id).await;
        }
        !self.lock().models.values().any(Result::is_err)
    }

    async fn look_at(&self, id: &str) {
        let is_chatgpt = self.lock().is_chatgpt(id);
        let models = match self.door(id).await {
            Ok(door) => match door.models().await {
                Err(Trouble::Refused(_)) if is_chatgpt => self.look_again(id, &door).await,
                models => models,
            },
            Err(trouble) => Err(trouble),
        };
        if models.is_ok() {
            lock(&self.rests).let_in(id);
        }
        let mut state = self.lock();
        state.models.insert(id.into(), models);
        if let Err(error) = self.save(&state) {
            error!("can't keep the list of models: {error:#}");
        }
        drop(state);
        self.changed.send_replace(());
    }

    async fn look_again(&self, id: &str, door: &Door) -> Result<Vec<Model>, Trouble> {
        self.other_key(id, door).await?.models().await
    }

    /// Ask a model something. Returns once it begins to answer. `is_last` means that nobody else can
    /// take over, and `patience` is how long it may be silent.
    pub async fn ask(
        &self,
        provider: &str,
        request: &Request<'_>,
        is_last: bool,
        patience: Duration,
    ) -> Result<Answer, Trouble> {
        let who = (provider.to_owned(), request.model.to_owned());
        match self.knock(provider, request, is_last, patience).await {
            Ok(answer) => Ok(Answer {
                answer,
                who,
                rests: self.rests.clone(),
            }),
            Err(Refusal { trouble, wait }) => {
                lock(&self.rests).refused(&who, &trouble, wait, now());
                Err(trouble)
            }
        }
    }

    async fn knock(
        &self,
        provider: &str,
        request: &Request<'_>,
        is_last: bool,
        patience: Duration,
    ) -> Result<door::Answer, Refusal> {
        let door = self.door(provider).await?;
        let is_refused = |no: &Refusal| matches!(no.trouble, Trouble::Refused(_));
        let answer = door.ask(request, is_last, patience).await;
        if !self.lock().is_chatgpt(provider) || !answer.as_ref().is_err_and(is_refused) {
            return answer;
        }
        let answer = self.other_key(provider, &door).await?;
        let answer = answer.ask(request, is_last, patience).await;
        answer.map_err(|no| match is_refused(&no) {
            true => Trouble::SignedOut.into(),
            false => no,
        })
    }

    /// For how many seconds its models surely still know what they read.
    pub fn remembers(&self, id: &str) -> i64 {
        let state = self.lock();
        let format = match state.place(id) {
            Some(place) if place.kind == Kind::Api => self.speaks(&place.url),
            _ => CHATGPT_SPEAKS,
        };
        format.remembers()
    }

    /// Add an address, if there are models. `name` and `key` can be empty.
    pub async fn add(&self, name: &str, url: &str, key: &str, insecure: bool) -> Result<Place> {
        let invalid = |param, message: String| Err(Invalid::new(param, message).into());
        let name = named(name)?;
        let url = url
            .trim()
            .trim_end_matches('/')
            .trim_end_matches("/responses")
            .trim_end_matches("/messages");
        let parsed = Url::parse(url).ok();
        let Some(host) = parsed.as_ref().and_then(Url::host_str) else {
            return invalid(
                "url",
                "An address looks like https://example.com/v1.".into(),
            );
        };
        let key = Some(key.trim().to_owned()).filter(|key| !key.is_empty());
        let door = |url: &str| Door {
            client: if insecure { &self.lax } else { &self.http }.clone(),
            url: url.into(),
            key: key.clone(),
            format: self.speaks(url),
        };
        // Many leave out the last part.
        let mut place = url.to_owned();
        let mut models = door(url).models().await;
        if matches!(models, Err(Trouble::Lasting(_))) && !url.ends_with("/v1") {
            let longer = format!("{url}/v1");
            let found = door(&longer).models().await;
            if matches!(found, Ok(_) | Err(Trouble::Refused(_))) {
                (place, models) = (longer, found);
            }
        }
        let models = match models {
            Ok(models) if models.is_empty() => {
                return invalid("url", format!("{host} has no models."));
            }
            Ok(models) => models,
            Err(trouble) => return invalid("url", format!("That didn't work. {trouble}")),
        };
        let mut state = self.lock();
        // The same models with the same key are there once.
        let is_same = |one: &&Place| {
            let has_key = state.secrets.keys.get(&one.id) == key.as_ref();
            one.kind == Kind::Api && one.url == place && has_key
        };
        if let Some(same) = state.places.iter().find(is_same) {
            return invalid("url", format!("That's here already, as “{}”.", same.name));
        }
        let name = name.unwrap_or_else(|| host.chars().take(LONGEST).collect());
        let place = Place {
            id: new_id("prov"),
            name: state.free(&name, ""),
            url: place,
            insecure,
            kind: Kind::Api,
        };
        state.places.push(place.clone());
        state
            .secrets
            .keys
            .extend(key.map(|key| (place.id.clone(), key)));
        state.models.insert(place.id.clone(), Ok(models));
        self.save(&state)?;
        drop(state);
        self.changed.send_replace(());
        Ok(place)
    }

    /// Forgets an address with its key, or signs out of a ChatGPT account and forgets it. `None` if
    /// there's no such thing, else whether it's gone, and `false` if OpenAI doesn't know yet.
    pub async fn remove(&self, id: &str) -> Result<Option<(bool, bool)>> {
        let _one_at_a_time = self.renewing.lock().await;
        let account = {
            let state = self.lock();
            let Some(place) = state.place(id) else {
                return Ok(None);
            };
            let account = state
                .secrets
                .account(id)
                .filter(|_| place.kind == Kind::ChatGpt);
            account.filter(|account| account.access.is_some()).cloned()
        };
        if let Some(account) = account {
            // It stays, so that the user can sign in to the same account again.
            let is_known = self.openai.revoke(&self.http, &account).await;
            let mut state = self.lock();
            state.secrets.account_mut(id).sign_out();
            state.refusals.remove(id);
            state.models.remove(id);
            self.save(&state)?;
            drop(state);
            lock(&self.rests).forget(id);
            self.changed.send_replace(());
            return Ok(Some((false, is_known)));
        }
        let mut state = self.lock();
        state.places.retain(|place| place.id != id);
        state.secrets.keys.remove(id);
        state.secrets.accounts.remove(id);
        if id == CHATGPT {
            state.secrets.chatgpt = state.secrets.chatgpt.another();
        }
        state.refusals.remove(id);
        state.models.remove(id);
        self.save(&state)?;
        drop(state);
        lock(&self.rests).forget(id);
        self.changed.send_replace(());
        Ok(Some((true, true)))
    }

    /// Give a source another name. Without one, it gets the name that it had at first. `None` if
    /// there's no such source.
    pub fn rename(&self, id: &str, name: &str) -> Result<Option<Place>> {
        let name = named(name)?;
        let mut state = self.lock();
        let Some(place) = state.place(id) else {
            return Ok(None);
        };
        let name = match (name, place.kind) {
            (Some(name), _) => {
                let is_same = |one: &&Place| one.id != id && prefix(&one.name) == prefix(&name);
                if let Some(other) = state.places.iter().find(is_same) {
                    let message = format!("“{}” has that name already.", other.name);
                    return Err(Invalid::new("name", message).into());
                }
                name
            }
            (None, Kind::ChatGpt) => state.free("ChatGPT", id),
            (None, Kind::Api) => {
                let url = Url::parse(&place.url).ok();
                let host = url.as_ref().and_then(Url::host_str).unwrap_or(id);
                state.free(&host.chars().take(LONGEST).collect::<String>(), id)
            }
        };
        let place = state.places.iter_mut().find(|place| place.id == id);
        let place = place.map(|place| {
            place.name = name;
            place.clone()
        });
        self.save(&state)?;
        drop(state);
        self.changed.send_replace(());
        Ok(place)
    }

    /// The page to sign in to a ChatGPT account, which then sends the user to `callback`. `another`
    /// is for a new account, as is `chatgpt` before there's any. `None` if there's no such account.
    pub fn sign_in(&self, id: &str, callback: String, another: bool) -> Result<Option<String>> {
        let mut state = self.lock();
        let is_there = state.is_chatgpt(id);
        if !is_there && (id != CHATGPT || state.place(id).is_some()) {
            return Ok(None);
        }
        let another = another || !is_there;
        let account = match another {
            // The new one gets the ID that this computer has.
            true => &mut state.secrets.chatgpt,
            false => state.secrets.account_mut(id),
        };
        let invited = self.openai.invite(account, callback, another);
        let (page, mut attempt) =
            invited.map_err(|trouble| Invalid::new("url", trouble.to_string()))?;
        attempt.provider = (!another).then(|| id.to_owned());
        state.refusals.remove(if another { NEW } else { id });
        state.secrets.attempts.retain(Attempt::is_fresh);
        state.secrets.attempts.push(attempt);
        self.save(&state)?;
        Ok(Some(page))
    }

    /// The user is back from there. Returns the source that they're signed in to now. If something
    /// is wrong, the list says what.
    pub async fn signed_in(&self, back: &Callback) -> Result<Option<String>> {
        let attempt = {
            let mut state = self.lock();
            let mut attempts = state.secrets.attempts.iter();
            let Some(place) = attempts.position(|attempt| attempt.is_answered_by(back)) else {
                // The page was loaded twice, or it's too late, or nobody here asked for this.
                let ids = state.places.iter().map(|place| &place.id);
                let accounts = ids.filter_map(|id| state.secrets.account(id));
                if !accounts.into_iter().any(|account| account.access.is_some()) {
                    let message = "That sign-in doesn't count any longer. Try again.";
                    state
                        .refusals
                        .insert(NEW.into(), Trouble::Lasting(message.into()));
                    drop(state);
                    self.changed.send_replace(());
                }
                return Ok(None);
            };
            let attempt = state.secrets.attempts.remove(place);
            self.save(&state)?;
            attempt
        };
        let welcome = self.let_in(&attempt, back).await;
        {
            let mut state = self.lock();
            let who = attempt.provider.as_deref().filter(|_| !attempt.is_another);
            let who = who.unwrap_or(if attempt.is_another { NEW } else { CHATGPT });
            state.refusals.remove(who);
            match &welcome {
                Ok(id) => {
                    state.refusals.remove(id);
                    state.refusals.remove(NEW);
                }
                Err(trouble) => {
                    state.refusals.insert(who.into(), trouble.clone());
                }
            }
        }
        if let Ok(id) = &welcome {
            lock(&self.rests).forget(id);
            self.look_at(id).await;
        }
        self.changed.send_replace(());
        Ok(welcome.ok())
    }

    /// Make someone who signed in a source whose plan pays. That's the account that the user wanted
    /// to sign in to, or a new one. Whoever was there before stays until all of that went well.
    async fn let_in(&self, attempt: &Attempt, back: &Callback) -> Result<String, Trouble> {
        let _one_at_a_time = self.renewing.lock().await;
        let (id, before) = {
            let state = self.lock();
            let id = attempt.provider.as_deref().unwrap_or(CHATGPT);
            let id = Some(id).filter(|id| !attempt.is_another && state.is_chatgpt(id));
            let before = id.and_then(|id| state.secrets.account(id));
            let before = before.cloned();
            let before = before.unwrap_or_else(|| state.secrets.chatgpt.another());
            (id.map(str::to_owned), before)
        };
        let account = self
            .openai
            .welcome(&self.http, &before, attempt, back)
            .await?;
        if !account.has_plan() {
            let message = "You're signed in, but ChatGPT may not use your plan here. Continue with \
                           ChatGPT again and allow that, or add a key of your own.";
            return Err(Trouble::Lasting(message.into()));
        }
        let (openai, http) = (self.openai.clone(), self.http.clone());
        let mut state = self.lock();
        let id = match id {
            Some(id) => id,
            None => {
                let is_twin = |place: &&Place| {
                    let twin = state
                        .secrets
                        .account(&place.id)
                        .filter(|_| place.kind == Kind::ChatGpt);
                    twin.is_some_and(|twin| twin.is_same_person(&account))
                };
                if let Some(twin) = state.places.iter().find(is_twin) {
                    let message = format!("That account is here already, as “{}”.", twin.name);
                    let twin = state.secrets.account(&twin.id).cloned().unwrap_or_default();
                    if !account.is_same(&twin) {
                        // Nobody needs these tokens. They would be good for weeks.
                        tokio::spawn(async move { openai.revoke(&http, &account).await });
                    }
                    return Err(Trouble::Lasting(message));
                }
                // The first one is `chatgpt`, also if the user took it out before.
                let id = match state.place(CHATGPT) {
                    None => CHATGPT.to_owned(),
                    Some(_) => new_id("prov"),
                };
                let place = Place {
                    id: id.clone(),
                    name: state.free("ChatGPT", ""),
                    url: String::new(),
                    insecure: false,
                    kind: Kind::ChatGpt,
                };
                state.places.push(place);
                id
            }
        };
        let is_new = !account.is_same(&before);
        *state.secrets.account_mut(&id) = account;
        let saved = self.save(&state);
        drop(state);
        saved.map_err(|error| Trouble::Lasting(format!("{error:#}.")))?;
        if is_new && before.is_known() {
            // Nobody needs the old tokens any longer. They would be good for weeks.
            tokio::spawn(async move { openai.revoke(&http, &before).await });
        }
        Ok(id)
    }

    async fn door(&self, id: &str) -> Result<Door, Trouble> {
        if self.lock().is_chatgpt(id) {
            return Ok(Door {
                client: self.http.clone(),
                url: self.openai.api.clone(),
                key: Some(self.token(id, None).await?),
                format: CHATGPT_SPEAKS,
            });
        }
        let state = self.lock();
        let place = state.place(id);
        let place = place.ok_or(Trouble::NoModel)?;
        Ok(Door {
            client: if place.insecure {
                &self.lax
            } else {
                &self.http
            }
            .clone(),
            url: place.url.clone(),
            key: state.secrets.keys.get(id).cloned(),
            format: self.speaks(&place.url),
        })
    }

    /// The same door, with a new token.
    async fn other_key(&self, id: &str, door: &Door) -> Result<Door, Trouble> {
        let key = Some(self.token(id, door.key.as_deref()).await?);
        Ok(Door {
            key,
            ..door.clone()
        })
    }

    /// A token for a ChatGPT account that's still good. `refused` is one that isn't.
    async fn token(&self, id: &str, refused: Option<&str>) -> Result<String, Trouble> {
        let _one_at_a_time = self.renewing.lock().await;
        let account = self.lock().secrets.account(id).cloned();
        let account = account.ok_or(Trouble::SignedOut)?;
        let token = account.access.clone().ok_or(Trouble::SignedOut)?;
        if account.expires_at > now() + EARLY && refused != Some(&token) {
            return Ok(token);
        }
        let renewed = self.openai.renew(&self.http, &account).await;
        let mut state = self.lock();
        match &renewed {
            Ok(account) => *state.secrets.account_mut(id) = account.clone(),
            Err(Trouble::SignedOut) => state.secrets.account_mut(id).sign_out(),
            Err(_) => {} // They may still be good once OpenAI can be reached again.
        }
        if let Err(error) = self.save(&state) {
            error!("can't keep the new tokens: {error:#}");
        }
        renewed?.access.ok_or(Trouble::SignedOut)
    }

    fn save(&self, state: &State) -> Result<()> {
        let models = state.models.iter();
        let models = models.filter_map(|(id, all)| Some((id, all.as_ref().ok()?)));
        let models: BTreeMap<_, _> = models.collect();
        save(&self.folder.join("models.json"), &models)?;
        save(&self.folder.join("providers.json"), &state.places)?;
        save(&self.folder.join("secrets.json"), &state.secrets)
    }

    /// The address says how to talk to whoever is there.
    fn speaks(&self, url: &str) -> &'static dyn Format {
        let url = Url::parse(url).ok();
        let path = url.as_ref().map(Url::as_str);
        let path = path.and_then(|url| url.strip_prefix(&*self.anthropic));
        if path.is_some_and(|path| path.is_empty() || path.starts_with('/')) {
            return &Messages;
        }
        match url.as_ref().and_then(Url::host_str) {
            Some("api.openai.com") => &Responses::OpenAi,
            _ => &Responses::Others,
        }
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        lock(&self.state)
    }
}

fn lock<T>(place: &Mutex<T>) -> MutexGuard<'_, T> {
    place.lock().unwrap_or_else(PoisonError::into_inner)
}
