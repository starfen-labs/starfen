//! What the user decides: how often the agent wakes up, what it may do, and which models it thinks
//! with. It can read these settings, but it has no way to change them.

use std::{
    collections::{BTreeMap, HashMap},
    iter, mem,
    time::Duration,
};

use serde::{Deserialize, Deserializer, Serialize, de::Error};
use serde_json::Value;

use super::{
    providers::{Model, prefix},
    scopes::memory::{self, WAYS},
};
use crate::{config::patched, objects::Invalid};

/// How much a model can think, from little to much.
pub const EFFORTS: [&str; 7] = ["none", "minimal", "low", "medium", "high", "xhigh", "max"];

/// The least and the most of that which the agent takes by itself.
const OWN: (&str, &str) = ("low", "high");

/// The most minutes that a model may be silent. That's a day.
const LONGEST: i64 = 24 * 60;

/// How many models a line can have. Whoever takes over has to read the whole conversation first, so
/// more than this is hardly ever worth it.
pub const MOST: usize = 3;

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(default)]
pub struct Settings {
    /// How long it sleeps. If nothing else wakes it for the longest time, it has a look around.
    pub wake: Range,
    /// How far apart it can speak up by itself.
    pub contact: Range,
    /// How much it thinks at first, as one of [`EFFORTS`].
    #[serde(deserialize_with = "effort")]
    pub effort: String,
    /// Whether it wakes up after the longest time without anything else that woke it.
    pub looks_around: bool,
    /// Only those that are different from how they came.
    pub scopes: BTreeMap<String, Switch>,
    /// All the models that may be used. Nobody ever takes another one.
    pub models: Vec<Entry>,
    /// Who answers what the user wants from it, by their IDs: the usual one, and then whoever takes
    /// over if that one can't.
    pub strong: Vec<String>,
    /// The same for what it does by itself.
    pub fast: Vec<String>,
    /// For how many minutes a model may be silent, before it begins to answer and between two parts
    /// of its answer. After that, whoever is next in the line takes over.
    pub patience: i64,
    /// The ID of the computer that's its own. Without that, it has none, and never takes one that's
    /// there. This is always written, so a file without it is from before computers were anyone's.
    pub computer: Option<String>,
    /// The ID of the way that it remembers in. Without that, the user didn't choose one yet, and it's
    /// the usual one.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub memory: Option<String>,
    /// The names of the sources, by their IDs. Those are only known while Starfen runs, and never
    /// kept in here.
    #[serde(skip)]
    pub sources: BTreeMap<String, String>,
}

/// In minutes.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
pub struct Range {
    pub min: i64,
    pub max: i64,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(default)]
pub struct Switch {
    pub on: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub level: Option<Level>,
    /// The tools in it that are switched off.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub off: Vec<String>,
    /// The tools that don't have to ask any longer, and what they looked like when the user said
    /// so.
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub always: BTreeMap<String, String>,
}

/// How far it may go.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Level {
    /// It only looks.
    Look,
    /// It asks before it changes something.
    Ask,
    /// It decides by itself.
    Free,
}

/// A model that may be used.
#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Entry {
    /// How Starfen knows it: its provider, and what that calls it, such as `chatgpt/gpt-9`. That
    /// stays the same when the provider gets another name.
    pub id: String,
    pub name: String,
    /// What it's good at.
    #[serde(default)]
    pub about: String,
    pub provider: String,
    /// What the provider calls it.
    pub model: String,
}

impl Default for Settings {
    fn default() -> Self {
        const DAY: i64 = 24 * 60;
        Self {
            wake: Range { min: 10, max: DAY },
            contact: Range { min: 60, max: DAY },
            effort: "medium".into(),
            looks_around: true,
            scopes: BTreeMap::new(),
            models: Vec::new(),
            strong: Vec::new(),
            fast: Vec::new(),
            patience: 10,
            computer: None,
            memory: None,
            sources: BTreeMap::new(),
        }
    }
}

impl Default for Switch {
    fn default() -> Self {
        Self {
            on: true,
            level: None,
            off: Vec::new(),
            always: BTreeMap::new(),
        }
    }
}

/// Settings from before have a range here. That no longer counts.
fn effort<'de, D: Deserializer<'de>>(from: D) -> Result<String, D::Error> {
    match Value::deserialize(from)? {
        Value::String(effort) => Ok(effort),
        Value::Object(range) if range.contains_key("min") => Ok(Settings::default().effort),
        _ => Err(D::Error::custom("an effort is one word, such as 'medium'")),
    }
}

impl Settings {
    /// The line for all that the user brings about.
    pub const STRONG: &str = "strong";
    /// The line for all that it does by itself.
    pub const FAST: &str = "fast";
    /// There are no others. Which one it begins with is only up to `Why::is_alone` in `turn.rs`, so
    /// there's nothing to set for each thing that it can do.
    const LINES: [&str; 2] = [Self::STRONG, Self::FAST];

    /// Change only what's in `patch`, as in RFC 7396.
    pub fn patch(&self, patch: Value) -> Result<Self, Invalid> {
        let invalid = |message: String| Invalid::new("settings", message);
        let mut new: Self = patched(self, patch).map_err(|error| invalid(format!("{error}.")))?;
        if new.models.is_empty() && !self.models.is_empty() {
            return Err(invalid("It needs at least one model.".into()));
        }
        new.keyed();
        for (place, one) in new.models.iter().enumerate() {
            if new.models[..place].iter().any(|other| other.id == one.id) {
                return Err(invalid(format!("'{}' is in the list twice.", one.id)));
            }
        }
        // The user can also write what they call them.
        new.sources.clone_from(&self.sources);
        (new.strong, new.fast) = (new.ids(&new.strong), new.ids(&new.fast));
        let has = |id: &str| new.models.iter().any(|one| one.id == id);
        for line in [&mut new.strong, &mut new.fast] {
            // Whoever left the list leaves the line too.
            line.retain(|id| has(id) || self.find(id).is_none());
            if let Some(id) = line.iter().find(|id| !has(id)) {
                return Err(invalid(format!("There's no model '{id}' in the list.")));
            }
            let is_twice = |(place, id): (usize, &String)| line[..place].contains(id);
            if line.len() > MOST || line.iter().enumerate().any(is_twice) {
                let message = format!("A line has up to {MOST} models, and each of them once.");
                return Err(invalid(message));
            }
        }
        new.fill(false);
        new.check()
    }

    /// The user can also write these by hand.
    pub fn check(self) -> Result<Self, Invalid> {
        let invalid = |message: String| Err(Invalid::new("settings", message));
        for range in [self.wake, self.contact] {
            if !(1..=range.max).contains(&range.min) {
                let message =
                    "A range needs a 'min' of 1 minute or more, and a 'max' that isn't less.";
                return invalid(message.into());
            }
        }
        if rank(&self.effort).is_none() {
            return invalid(format!("An effort is one of {}.", EFFORTS.join(", ")));
        }
        if !(1..=LONGEST).contains(&self.patience) {
            return invalid(format!("'patience' is from 1 to {LONGEST} minutes."));
        }
        if memory::way(self.memory.as_deref()).is_none() {
            let ways: Vec<_> = WAYS.iter().map(|way| way.id()).collect();
            return invalid(format!("'memory' is one of {}.", ways.join(", ")));
        }
        Ok(self)
    }

    /// How long a model may be silent.
    pub fn patience(&self) -> Duration {
        Duration::from_secs(self.patience.unsigned_abs().saturating_mul(60))
    }

    /// Takes in the models each place has now. A `new` place brings the one that it begins with, and so
    /// does the very first. Where nobody says which one that is, the user picks. What they took out stays out.
    pub fn take_in(&mut self, places: &[Offer], new: Option<&str>) {
        let of = |place: &str| {
            let found = places.iter().find(|(id, _)| id == place);
            found.map(|(_, models)| models.as_slice())
        };
        // In settings from before, two of the models have the names of the lines.
        let is_old = |one: &Entry| Self::LINES.contains(&&*one.id);
        let is_from_before = self.models.iter().any(is_old);
        if is_from_before {
            self.strong = vec![Self::STRONG.into()];
            self.fast = vec![Self::FAST.into()];
        }
        let is_there = |one: &Entry| {
            let models = of(&one.provider).unwrap_or_default();
            let mut offered = models.iter().filter(|model| model.is_offered());
            models.is_empty() || offered.any(|model| model.id == one.model)
        };
        // With its place, a model is gone too.
        let mut known = mem::take(&mut self.models);
        known.retain(|one| of(&one.provider).is_some());
        let (stay, others): (Vec<_>, Vec<_>) = known
            .into_iter()
            .partition(|one| !is_from_before && is_there(one));
        self.models = stay;
        self.keyed();
        let mut renamed = HashMap::new();
        for one in others {
            let models = of(&one.provider).unwrap_or_default();
            let unknown = Model {
                id: one.model.clone(),
                name: one.model.clone(),
                ..Model::default()
            };
            let next = match models.is_empty() {
                true => Some(&unknown),
                false => after(&one.model, models),
            };
            if let Some(next) = next {
                renamed.insert(one.id, self.add(&one.provider, next));
            }
        }
        for (place, models) in places {
            let has_one = self.models.iter().any(|one| one.provider == *place);
            let is_due = self.models.is_empty() || (new == Some(place) && !has_one);
            if let Some(first) = first(models).filter(|_| is_due) {
                self.add(place, first);
            }
        }
        for line in [&mut self.strong, &mut self.fast] {
            let mut ids: Vec<String> = Vec::new();
            for id in mem::take(line) {
                let id = renamed.get(&id).cloned().unwrap_or(id);
                if !ids.contains(&id) && self.models.iter().any(|one| one.id == id) {
                    ids.push(id);
                }
            }
            *line = ids;
        }
        self.fill(is_from_before);
    }

    /// Put a model into the list, if it isn't there yet. Returns its ID.
    fn add(&mut self, provider: &str, model: &Model) -> String {
        let id = key(provider, &model.id);
        if self.model(&id).is_none() {
            self.models.push(Entry {
                id: id.clone(),
                name: model.name.clone(),
                about: model.about.clone(),
                provider: provider.into(),
                model: model.id.clone(),
            });
        }
        id
    }

    /// The IDs of the models in a line, where it has what they're called.
    fn ids(&self, line: &[String]) -> Vec<String> {
        let found = |name: &String| self.find(name).map(|one| one.id.clone());
        line.iter()
            .map(|name| found(name).unwrap_or(name.clone()))
            .collect()
    }

    /// Models from before had IDs that were made for the agent. Now they have one that never
    /// changes, and the lines have that too.
    fn keyed(&mut self) {
        let mut renamed = HashMap::new();
        for one in &mut self.models {
            let id = key(&one.provider, &one.model);
            if one.id != id {
                renamed.insert(mem::replace(&mut one.id, id.clone()), id);
            }
        }
        for id in self.strong.iter_mut().chain(&mut self.fast) {
            if let Some(new) = renamed.get(id) {
                id.clone_from(new);
            }
        }
    }

    /// Fills a line the user didn't: the first in the list, another one of its place, and one of another
    /// place. The fast line begins as the strong one. `anew` is for one that only has its first model.
    fn fill(&mut self, anew: bool) {
        if anew || self.strong.is_empty() {
            let named = self.strong.first().and_then(|id| self.model(id));
            let first = named.or(self.models.first());
            let line = first.map(|first| {
                let others = || self.models.iter().filter(|one| one.id != first.id);
                let same = others().find(|one| one.provider == first.provider);
                let other = others().find(|one| one.provider != first.provider);
                let line = [Some(first), same, other].into_iter().flatten();
                line.map(|one| one.id.clone()).collect()
            });
            self.strong = line.unwrap_or_default();
        }
        if self.fast.is_empty() {
            self.fast.clone_from(&self.strong);
        }
    }

    /// Who answers, and who takes over, in this order. `called` is a model, or one of the lines, and
    /// comes first. After that, it's the `usual` line.
    pub fn line(&self, called: &str, usual: &str) -> Vec<Entry> {
        let mut line: Vec<Entry> = Vec::new();
        for name in [called, usual] {
            let one = self.find(name).map(|one| one.id.clone());
            let ids = match name {
                Self::STRONG => &self.strong[..],
                Self::FAST => &self.fast[..],
                _ => one.as_slice(),
            };
            for one in ids.iter().filter_map(|id| self.model(id)) {
                if line.len() < MOST && line.iter().all(|other| other.id != one.id) {
                    line.push(one.clone());
                }
            }
        }
        line
    }

    /// Whether a scope is switched on.
    pub fn has(&self, scope: &str) -> bool {
        self.scopes.get(scope).is_none_or(|switch| switch.on)
    }

    fn model(&self, id: &str) -> Option<&Entry> {
        self.models.iter().find(|one| one.id == id)
    }

    /// The model with this ID, or the one that's called like this.
    fn find(&self, name: &str) -> Option<&Entry> {
        self.model(name).or_else(|| self.named(name))
    }

    /// Whether there's a model with this ID or name, or a line.
    pub fn has_model(&self, name: &str) -> bool {
        Self::LINES.contains(&name) || self.find(name).is_some()
    }

    /// The line that the agent means, or the ID of the model.
    pub fn called(&self, name: &str) -> Option<String> {
        match Self::LINES.contains(&name) {
            true => Some(name.into()),
            false => self.named(name).map(|one| one.id.clone()),
        }
    }

    /// The model that the agent means. If more than one have that name, it's the first of them.
    fn named(&self, name: &str) -> Option<&Entry> {
        let all = || self.models.iter();
        let by_handle = all().find(|one| self.handle(one) == name);
        let by_model = || all().find(|one| one.model == name);
        let by_source = || {
            let (source, model) = name.split_once('/')?;
            let is_it = |one: &&Entry| one.model == model && prefix(self.source(one)) == source;
            all().find(is_it)
        };
        by_handle.or_else(by_model).or_else(by_source)
    }

    /// What the user and the agent call a model: its provider's name for it, with the provider's
    /// name first, such as `work/gpt-9`, when another model or a line is called the same.
    pub fn handle(&self, one: &Entry) -> String {
        let is_shared = |other: &Entry| other.model == one.model && other.provider != one.provider;
        match self.models.iter().any(is_shared) || Self::LINES.contains(&&*one.model) {
            true => format!("{}/{}", prefix(self.source(one)), one.model),
            false => one.model.clone(),
        }
    }

    /// What the agent calls a line or a model.
    pub fn handle_of(&self, called: &str) -> String {
        match self.find(called) {
            Some(one) => self.handle(one),
            None => called.into(),
        }
    }

    /// The name of a model for the user. If another provider has one with the same name, the name
    /// of its provider comes after it.
    pub fn label(&self, one: &Entry) -> String {
        let is_shared = |other: &Entry| other.name == one.name && other.provider != one.provider;
        match self.models.iter().any(is_shared) {
            true => format!("{} · {}", one.name, self.source(one)),
            false => one.name.clone(),
        }
    }

    /// The name of its provider. Without that, it's the provider's ID.
    fn source<'a>(&'a self, one: &'a Entry) -> &'a str {
        self.sources.get(&one.provider).unwrap_or(&one.provider)
    }

    /// How much the agent may think, if it wants that much. Anything beyond is up to the user.
    pub fn within(&self, wanted: &str) -> String {
        let rank = |effort: &str| rank(effort).unwrap_or_default();
        let first = rank(&self.effort);
        let (min, max) = (rank(OWN.0).min(first), rank(OWN.1).max(first));
        EFFORTS[rank(wanted).clamp(min, max)].into()
    }
}

/// The ID of a place, and the models that it has. There are none if nobody knows them.
pub type Offer = (String, Vec<Model>);

/// The model that a place begins with, if it says that, or has no other.
fn first(models: &[Model]) -> Option<&Model> {
    let mut offered = models.iter().filter(|model| model.is_offered());
    let only = offered.next().filter(|_| offered.next().is_none());
    models.iter().find(|model| model.is_default).or(only)
}

/// Who takes the place of a model: itself if it's still offered, whoever its place says, or else the
/// one that the place begins with.
fn after<'a>(model: &str, models: &'a [Model]) -> Option<&'a Model> {
    let find = |id: &str| models.iter().find(|model| model.id == id);
    let line = iter::successors(find(model), |old| find(old.next.as_deref()?));
    // Two that name each other would never come to an end.
    let next = line.take(models.len()).find(|model| model.is_offered());
    next.or(first(models))
}

/// How Starfen knows a model: its provider, and what that calls it.
fn key(provider: &str, model: &str) -> String {
    format!("{provider}/{model}")
}

/// Its place in [`EFFORTS`].
pub fn rank(effort: &str) -> Option<usize> {
    EFFORTS.iter().position(|one| *one == effort)
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;
    use serde_json::json;

    use super::*;

    #[test]
    fn a_patch_changes_only_what_it_names() {
        let old = Settings::default();
        let new =
            old.patch(json!({ "wake": { "max": 720 }, "scopes": { "memory": { "on": false } } }));
        let new = new.unwrap();
        assert_eq!(new.wake, Range { min: 10, max: 720 });
        assert_eq!(new.contact, old.contact);
        assert!(!new.scopes["memory"].on);
        assert_eq!(new.effort, "medium");
        for wrong in [
            json!({ "wake": { "min": 0 } }),
            json!({ "wake": { "max": 5 } }),
            json!({ "effort": "a lot" }),
            json!({ "effort": { "max": "high" } }),
        ] {
            assert!(old.patch(wrong).is_err());
        }
    }

    #[test]
    fn settings_from_before_still_count() {
        let old = json!({
            "wake": { "min": 20, "max": 720 },
            "effort": { "min": "low", "max": "xhigh" },
            "uses": { "chat": { "model": "fast", "effort": "high", "locked": true } },
        });
        let now: Settings = serde_json::from_value(old).unwrap();
        assert_eq!((now.wake.min, &*now.effort), (20, "medium"));
        assert_eq!(now.patience, 10);
    }

    #[test]
    fn a_model_may_be_silent_for_as_long_as_the_user_says() {
        let old = Settings::default();
        assert_eq!(old.patience(), Duration::from_secs(10 * 60));
        let new = old.patch(json!({ "patience": 3 })).unwrap();
        assert_eq!(new.patience(), Duration::from_secs(3 * 60));
        // Without it, it's the usual time again.
        let usual = new.patch(json!({ "patience": null })).unwrap();
        assert_eq!(usual.patience, old.patience);
        for wrong in [
            json!(0),
            json!(-5),
            json!(LONGEST + 1),
            json!(2.5),
            json!("long"),
        ] {
            assert!(old.patch(json!({ "patience": wrong })).is_err());
        }
    }

    fn place(id: &str, models: &[&str]) -> Offer {
        let new = |id: &&str| Model {
            id: (*id).into(),
            name: id.to_uppercase(),
            ..Model::default()
        };
        (id.into(), models.iter().map(new).collect())
    }

    fn ids(settings: &Settings) -> Vec<&str> {
        settings.models.iter().map(|one| &*one.id).collect()
    }

    fn handles(settings: &Settings) -> Vec<String> {
        let models = settings.models.iter();
        models.map(|one| settings.handle(one)).collect()
    }

    fn sources(names: &[(&str, &str)]) -> BTreeMap<String, String> {
        let names = names
            .iter()
            .map(|(id, name)| ((*id).into(), (*name).into()));
        names.collect()
    }

    /// The model of the scenario that has this role, such as `strong`.
    fn model(role: &str) -> &'static str {
        &scenario()[format!("models.{role}").as_str()]
    }

    /// That model where a place has it.
    fn at(place: &str, role: &str) -> String {
        format!("{place}/{}", model(role))
    }

    /// The same place, which says that it begins with this one.
    fn begins(mut place: Offer, first: &str) -> Offer {
        for model in &mut place.1 {
            model.is_default = model.id == first;
        }
        place
    }

    /// What ChatGPT has: the strong one that it begins with, one with a name, a light one and an old
    /// one.
    fn chatgpt() -> Offer {
        let models = ["strong", "named", "fast", "old"].map(model);
        begins(place("chatgpt", &models), model("strong"))
    }

    /// The settings once the user also picked this model of a place.
    fn picked(settings: &Settings, place: &str, role: &str) -> Settings {
        let mut models: Vec<_> = settings.models.iter().map(|one| json!(one)).collect();
        let name = model(role).to_uppercase();
        models.push(
            json!({ "id": at(place, role), "name": name, "provider": place, "model": model(role) }),
        );
        settings.patch(json!({ "models": models })).unwrap()
    }

    #[test]
    fn a_place_brings_the_model_that_it_begins_with() {
        let mut settings = Settings::default();
        settings.take_in(&[place("chatgpt", &[])], None);
        assert!(settings.models.is_empty() && settings.strong.is_empty());

        // It's for everything, until the user picks another one for what it does by itself.
        let mut places = vec![chatgpt()];
        settings.take_in(&places, None);
        let big = [at("chatgpt", "strong")];
        assert_eq!(ids(&settings), big);
        assert_eq!(
            (&settings.strong[..], &settings.fast[..]),
            (&big[..], &big[..])
        );

        // Later ones leave the lines alone. Each model keeps its own name, and only where two are
        // called the same, or like a line, their provider comes first.
        let local = model("local");
        for new in [
            place("prov_1", &[local]),
            begins(place("prov_2", &[model("strong"), "fast"]), "fast"),
            place("prov_3", &[local]),
        ] {
            places.push(new.clone());
            settings.take_in(&places, Some(&new.0));
        }
        let all = [
            at("chatgpt", "strong"),
            at("prov_1", "local"),
            "prov_2/fast".into(),
            at("prov_3", "local"),
        ];
        assert_eq!(ids(&settings), all);
        settings.sources = sources(&[("prov_1", "Ollama"), ("prov_3", "Home GPU")]);
        let called = [
            model("strong").into(),
            at("ollama", "local"),
            "prov_2/fast".into(),
            at("home-gpu", "local"),
        ];
        assert_eq!(handles(&settings), called);
        assert_eq!(settings.models[1].name, local.to_uppercase());
        assert_eq!(
            (&settings.strong[..], &settings.fast[..]),
            (&big[..], &big[..])
        );

        // If it's gone, its models are gone too, and others have to do it.
        places.remove(0);
        settings.take_in(&places, None);
        assert_eq!(ids(&settings), all[1..]);
        assert_eq!(settings.strong, all[1..3]);
        assert_eq!(settings.fast, settings.strong);

        // A place that nobody knows anything about stays as it is.
        settings.take_in(&[place("prov_1", &[]), place("prov_2", &[])], None);
        assert_eq!(ids(&settings), all[1..3]);
    }

    #[test]
    fn the_user_picks_where_nobody_says_which_one_comes_first() {
        // Their names would tell which of them is strong, and which is light. That doesn't count.
        let several = ["other_fast", "other", "other_strong"].map(model);
        let places = [place("prov_1", &several)];
        let mut settings = Settings::default();
        for new in [Some("prov_1"), None] {
            settings.take_in(&places, new);
            assert!(settings.models.is_empty() && settings.fast.is_empty());
        }
        let mut settings = picked(&settings, "prov_1", "other");
        let pro = [at("prov_1", "other")];
        assert_eq!(
            (&settings.strong[..], &settings.fast[..]),
            (&pro[..], &pro[..])
        );

        // Now something else can be for what it does by itself, and it stays like that.
        settings = picked(&settings, "prov_1", "other_fast");
        let flash = [at("prov_1", "other_fast")];
        settings = settings.patch(json!({ "fast": flash })).unwrap();
        settings.take_in(&places, None);
        assert_eq!(
            (&settings.strong[..], &settings.fast[..]),
            (&pro[..], &flash[..])
        );
    }

    #[test]
    fn a_model_that_is_gone_makes_room_for_the_one_its_place_names() {
        let mut settings = Settings::default();
        settings.take_in(&[chatgpt()], None);
        settings = picked(&settings, "chatgpt", "fast");
        // A client from before gives it an ID of its own. That becomes the usual one.
        let sun =
            json!({ "id": "sun", "name": "", "provider": "chatgpt", "model": model("named") });
        let mut models: Vec<_> = settings.models.iter().map(|one| json!(one)).collect();
        models.push(sun);
        let strong = [at("chatgpt", "strong"), "sun".into()];
        let fast = [at("chatgpt", "fast")];
        let patch = json!({ "models": models, "strong": strong, "fast": fast });
        let mut settings = settings.patch(patch).unwrap();
        assert_eq!(
            settings.strong,
            [at("chatgpt", "strong"), at("chatgpt", "named")]
        );

        // The strong one gives way to one that gives way too. Of the light one, there's no word.
        let all = ["newer", "named", "newer_fast", "strong", "plain"].map(model);
        let mut offer = begins(place("chatgpt", &all), model("newer"));
        offer.1[3].next = Some(model("plain").into());
        offer.1[4].next = Some(model("newer_fast").into());
        settings.take_in(&[offer.clone()], None);
        let all = [
            at("chatgpt", "named"),
            at("chatgpt", "newer_fast"),
            at("chatgpt", "newer"),
        ];
        assert_eq!(ids(&settings), all);
        assert_eq!(
            settings.strong,
            [at("chatgpt", "newer_fast"), at("chatgpt", "named")]
        );
        assert_eq!(settings.fast, [at("chatgpt", "newer")]);

        // Two that only name each other lead nowhere, so it's the one that the place begins with.
        offer.1[2].next = Some(model("strong").into());
        settings.take_in(&[offer], None);
        assert_eq!(
            ids(&settings),
            [at("chatgpt", "named"), at("chatgpt", "newer")]
        );
        assert_eq!(
            settings.strong,
            [at("chatgpt", "newer"), at("chatgpt", "named")]
        );

        // Where nobody knows a better one, the next in the line takes over, and then the user picks.
        let unsaid = place("chatgpt", &["named", "newer_fast"].map(model));
        settings.take_in(&[unsaid], None);
        let sun = [at("chatgpt", "named")];
        assert_eq!(
            (&settings.strong[..], &settings.fast[..]),
            (&sun[..], &sun[..])
        );
        let unsaid = place("chatgpt", &["newer", "newer_fast"].map(model));
        settings.take_in(&[unsaid], None);
        assert!(settings.models.is_empty() && settings.strong.is_empty());

        // The only one that's left needs nobody to say so.
        settings = picked(&settings, "chatgpt", "newer");
        settings.take_in(&[place("chatgpt", &[model("newer_fast")])], None);
        assert_eq!(ids(&settings), [at("chatgpt", "newer_fast")]);
        assert_eq!((settings.strong.len(), settings.fast.len()), (1, 1));
    }

    #[test]
    fn models_from_before_come_into_the_lines() {
        let one = |id: &str, provider: &str, offered: &str| json!({ "id": id, "name": id, "about": "Old.", "provider": provider, "model": offered });
        let (big, named, light) = (model("strong"), model("named"), model("fast"));
        let (other_strong, other) = (model("other_strong"), model("other"));
        let old = json!({ "models": [
            one("strong", "chatgpt", big),
            one("fast", "prov_1", other),
            one(light, "chatgpt", light),
            one(&named.replace('.', "-"), "chatgpt", named),
            one(other_strong, "prov_1", other_strong),
            one("sun", "chatgpt", named),
        ] });
        let places = [
            chatgpt(),
            place(
                "prov_1",
                &["other_strong", "other", "other_fast"].map(model),
            ),
        ];
        let mut settings: Settings = serde_json::from_value(old).unwrap();
        settings.take_in(&places, None);
        let all = [
            at("chatgpt", "strong"),
            at("prov_1", "other"),
            at("chatgpt", "fast"),
            at("chatgpt", "named"),
            at("prov_1", "other_strong"),
        ];
        assert_eq!(ids(&settings), all);
        assert_eq!(settings.models[0].name, big.to_uppercase());
        let strong = [
            at("chatgpt", "strong"),
            at("chatgpt", "fast"),
            at("prov_1", "other"),
        ];
        assert_eq!(settings.strong, strong);
        assert_eq!(settings.fast, [at("prov_1", "other")]);

        // It only happens once.
        let now = json!(settings);
        settings.take_in(&places, None);
        assert_eq!(json!(settings), now);
    }

    #[test]
    fn whoever_is_not_in_the_list_never_answers() {
        let mut old = Settings::default();
        let places = [chatgpt(), place("prov_1", &[model("other")])];
        old.take_in(&places, Some("prov_1"));
        let old = picked(&old, "chatgpt", "fast");
        let line = |settings: &Settings, called: &str, usual: &str| -> Vec<String> {
            let line = settings.line(called, usual).into_iter();
            line.map(|one| one.id).collect()
        };
        let (big, pro, light) = (
            at("chatgpt", "strong"),
            at("prov_1", "other"),
            at("chatgpt", "fast"),
        );
        let (big, pro, light) = (big.as_str(), pro.as_str(), light.as_str());
        let new = old.patch(json!({ "strong": [pro, big], "fast": [light] }));
        let new = new.unwrap();
        assert_eq!(line(&new, "strong", "strong"), [pro, big]);
        // The agent calls them by their names.
        assert_eq!(line(&new, model("strong"), "strong"), [big, pro]);
        assert_eq!(line(&new, "fast", "strong"), [light, pro, big]);
        assert_eq!(line(&new, model("old"), "fast"), [light]);

        // There are never more than three in a row, also if the user chose another one.
        let mut models = new.models.clone();
        let sun = at("chatgpt", "named");
        models.push(Entry {
            id: sun.clone(),
            name: "Sun".into(),
            about: String::new(),
            provider: "chatgpt".into(),
            model: model("named").into(),
        });
        let four = [pro, big, light, sun.as_str()];
        let full = new.patch(json!({ "models": models, "strong": four[..3] }));
        let full = full.unwrap();
        assert_eq!(
            line(&full, model("named"), "strong"),
            [sun.as_str(), pro, big]
        );
        assert!(full.patch(json!({ "strong": four })).is_err());

        // Whoever leaves the list leaves the lines too. But someone always has to answer.
        let models = json!([new.models[0]]);
        let one = new.patch(json!({ "models": models })).unwrap();
        assert_eq!(
            (&one.strong, &one.fast),
            (&vec![big.to_owned()], &vec![big.to_owned()])
        );
        let twice = json!([new.models[0], new.models[0]]);
        for wrong in [
            json!({ "models": [] }),
            json!({ "models": twice }),
            json!({ "strong": [model("old")] }),
            json!({ "strong": [pro, pro] }),
        ] {
            assert!(new.patch(wrong.clone()).is_err(), "{wrong}");
        }
    }

    #[test]
    fn models_with_the_same_name_say_where_they_are_from() {
        let (plain, light) = (model("plain"), model("fast"));
        let places = [
            begins(place("chatgpt", &[plain, light]), plain),
            begins(place("prov_1", &[plain, model("local")]), plain),
            place("prov_2", &["fast"]),
        ];
        let mut settings = Settings::default();
        settings.take_in(&places, None);
        let mut settings = picked(&settings, "chatgpt", "fast");
        settings.take_in(&places, Some("prov_1"));
        settings.take_in(&places, Some("prov_2"));
        let names = [
            ("chatgpt", "ChatGPT"),
            ("prov_1", "My Work"),
            ("prov_2", "Home"),
        ];
        settings.sources = sources(&names);
        let called = [
            format!("chatgpt/{plain}"),
            light.into(),
            format!("my-work/{plain}"),
            "home/fast".into(),
        ];
        assert_eq!(handles(&settings), called);
        let labels = settings.models.iter().map(|one| settings.label(one));
        let labels: Vec<_> = labels.collect();
        let loud = plain.to_uppercase();
        let shown = [
            format!("{loud} · ChatGPT"),
            light.to_uppercase(),
            format!("{loud} · My Work"),
            "FAST".into(),
        ];
        assert_eq!(labels, shown);

        // The agent can also leave out where it's from. Then it's the first one.
        let ids = |names: &[&str]| -> Vec<Option<String>> {
            names.iter().map(|name| settings.called(name)).collect()
        };
        let wanted = [
            format!("my-work/{plain}"),
            plain.into(),
            format!("chatgpt/{light}"),
            "fast".into(),
            "home/fast".into(),
            format!("work/{plain}"),
        ];
        let found = [
            Some(format!("prov_1/{plain}")),
            Some(format!("chatgpt/{plain}")),
            Some(format!("chatgpt/{light}")),
            Some("fast".into()),
            Some("prov_2/fast".into()),
            None,
        ];
        assert_eq!(ids(&wanted.each_ref().map(String::as_str)), found);

        // With another name, only what it's called is different.
        let before = json!(settings);
        settings.sources.insert("prov_1".into(), "Office".into());
        assert_eq!(handles(&settings)[2], format!("office/{plain}"));
        let (there, gone) = (format!("prov_1/{plain}"), format!("my-work/{plain}"));
        assert!(settings.has_model(&there) && !settings.has_model(&gone));
        assert_eq!(json!(settings), before);

        // Once only one has it, that's what it's called again.
        let models = json!(settings.models[1..]);
        let mut settings = settings.patch(json!({ "models": models })).unwrap();
        settings.sources = sources(&names);
        assert_eq!(handles(&settings), [light, plain, "home/fast"]);
    }

    #[test]
    fn the_agent_stays_within_the_efforts_it_may_choose() {
        let mut settings = Settings::default();
        assert_eq!(settings.within("max"), "high");
        assert_eq!(settings.within("none"), "low");
        assert_eq!(settings.within("medium"), "medium");
        // What the user wants is fine, whatever it is.
        settings.effort = "xhigh".into();
        assert_eq!(settings.within("max"), "xhigh");
        settings.effort = "none".into();
        assert_eq!(settings.within("none"), "none");
    }
}
