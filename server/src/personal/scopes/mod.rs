//! What the agent can do, in scopes that the user switches on or off. The server enforces them,
//! whatever a model wants. To add one, implement [`Scope`] in its own file, and list it in [`own`].

mod agents;
mod automation;
mod client;
mod computer;
mod contact;
pub mod memory;
mod models;
mod service;
mod skills;

pub use client::Client;
pub use contact::SENT;
pub use service::{Service, describe};

use std::{path::PathBuf, sync::LazyLock};

use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD as BASE64};
use futures_util::future::BoxFuture;
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

use super::{
    Personal, providers,
    settings::{Level, Settings, Switch},
    turn::Turn,
};
use crate::working::agent::Action;
use memory::Way;

/// Those that are always there. `has_takers` is whether the user lets anyone take work from it, and
/// `way` is how it remembers.
pub fn own(has_takers: bool, way: &'static dyn Way) -> Vec<Box<dyn Scope>> {
    vec![
        Box::new(memory::Memory(way)),
        Box::new(automation::Automation),
        Box::new(contact::Contact),
        Box::new(computer::OwnComputer),
        Box::new(agents::WorkingAgents { has_takers }),
        Box::new(skills::Skills),
        Box::new(models::Models),
    ]
}

/// Whether one of those has such a tool. Every way to remember has the same ones, and none of them
/// comes or goes while Starfen runs.
pub fn has(scope: &str, tool: &str) -> bool {
    static TOOLS: LazyLock<Vec<(String, Vec<Tool>)>> = LazyLock::new(|| {
        let scopes = own(true, memory::WAYS[0]).into_iter();
        let tools = scopes.map(|scope| (scope.id().to_owned(), scope.tools()));
        tools.collect()
    });
    let mut scopes = TOOLS.iter().filter(|(id, _)| id == scope);
    scopes.any(|(_, tools)| tools.iter().any(|one| one.id == tool))
}

pub trait Scope: Send + Sync {
    fn id(&self) -> &str;

    /// What people call it, and what it's for.
    fn name(&self) -> &str;
    fn about(&self) -> &str;

    /// What the model should know about it.
    fn guide(&self) -> &str;

    /// How far it may go, unless the user decides something else.
    fn level(&self) -> Level;

    fn tools(&self) -> Vec<Tool>;

    /// What a call does, in words that clients understand.
    fn describe(&self, call: Call, agent: &Personal) -> Action;

    /// Whether a call can work at all. This comes before the user has to decide about it, so it also
    /// returns what else they should know for that.
    fn check(&self, _: Call, _: &Personal) -> Result<Terms, String> {
        Ok(Terms::default())
    }

    /// Do it. Returns what the model gets to know, also if it didn't work.
    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome>;
}

pub type Outcome = Result<String, String>;

/// What a call would do that the user should know before they decide about it.
#[derive(Default)]
pub struct Terms {
    /// In words. Without any, it's what the call says about itself.
    pub reason: Option<String>,
    /// The folder on this computer where another agent would do it, if that's not a new one.
    pub workspace: Option<PathBuf>,
    /// They decide about that folder whatever else they allowed, and "always" is only about it.
    pub is_closed: bool,
}

impl Terms {
    fn because(reason: Option<String>) -> Self {
        Self {
            reason,
            ..Self::default()
        }
    }
}

#[derive(Clone, Copy)]
pub struct Call<'a> {
    pub id: &'a str,
    pub tool: &'a str,
    pub input: &'a Value,
    /// Whether the user said yes to just this.
    pub is_agreed: bool,
}

impl<'a> Call<'a> {
    pub fn new(id: &'a str, tool: &'a str, input: &'a Value) -> Self {
        Self {
            id,
            tool,
            input,
            is_agreed: false,
        }
    }

    /// The same with another input.
    pub fn with<'b>(self, input: &'b Value) -> Call<'b>
    where
        'a: 'b,
    {
        Call { input, ..self }
    }

    /// A part of the input, if there's something in it.
    pub fn text(&self, name: &str) -> Option<&'a str> {
        self.input[name]
            .as_str()
            .map(str::trim)
            .filter(|text| !text.is_empty())
    }

    pub fn need(&self, name: &str) -> Result<&'a str, String> {
        self.text(name)
            .ok_or_else(|| format!("'{name}' is missing."))
    }
}

pub struct Tool {
    pub id: String,
    /// For the user.
    pub name: String,
    /// For the model.
    pub about: String,
    /// A JSON schema.
    pub input: Value,
    /// Whether it does more than look.
    pub changes: bool,
    pub place: Place,
    /// Where it comes from, if that's not Starfen.
    pub origin: String,
}

/// When a tool makes sense.
#[derive(Clone, Copy, PartialEq)]
pub enum Place {
    Always,
    /// Only while the user is there.
    Together,
    /// Only if it woke up by itself.
    Alone,
}

impl Tool {
    /// `input` has the properties, and `needs` those that must be there.
    fn new(id: &str, name: &str, about: &str, input: Value, needs: &[&str]) -> Self {
        Self {
            id: id.into(),
            name: name.into(),
            about: about.into(),
            input: json!({
                "type": "object",
                "properties": input,
                "required": needs,
                "additionalProperties": false,
            }),
            changes: true,
            place: Place::Always,
            origin: String::new(),
        }
    }

    fn only_looks(self) -> Self {
        Self {
            changes: false,
            ..self
        }
    }

    fn at(self, place: Place) -> Self {
        Self { place, ..self }
    }

    /// What it looks like. If this is different later, it may not be what the user agreed to.
    pub fn print(&self) -> String {
        let all = json!([self.name, self.about, self.input, self.origin]).to_string();
        BASE64.encode(&Sha256::digest(all)[..12])
    }
}

/// What the agent should know about the others on this computer.
pub fn others(agent: &Personal, settings: &Settings) -> Option<String> {
    let scopes = agent.scopes();
    let scope = scopes.iter().find(|one| one.id() == agents::SCOPE)?;
    let (switch, _) = switch(&**scope, settings);
    let tools = tools(&**scope, settings, false);
    let can_give = tools.iter().any(|tool| tool.id == agents::GIVE);
    switch.on.then(|| agents::others(agent, can_give)).flatten()
}

/// What the user decided about a scope.
pub fn switch(scope: &dyn Scope, settings: &Settings) -> (Switch, Level) {
    let switch = settings.scopes.get(scope.id()).cloned().unwrap_or_default();
    let level = switch.level.unwrap_or(scope.level());
    (switch, level)
}

/// Whether the agent has to ask the user before it uses a tool.
pub fn must_ask(scope: &dyn Scope, tool: &Tool, settings: &Settings) -> bool {
    let (switch, level) = switch(scope, settings);
    tool.changes && level == Level::Ask && !needs_no_asking(&switch, tool)
}

/// Whether the user said that a tool doesn't have to ask any longer, and it's still the same.
fn needs_no_asking(switch: &Switch, tool: &Tool) -> bool {
    let print = switch.always.get(&tool.id);
    print.is_some_and(|print| *print == tool.print())
}

/// Whether the agent may change something in a scope without asking.
pub fn can_change(scopes: &[Box<dyn Scope>], settings: &Settings, id: &str) -> bool {
    let scope = scopes.iter().find(|scope| scope.id() == id);
    scope.is_some_and(|scope| {
        let tools = tools(&**scope, settings, false);
        let mut changing = tools.iter().filter(|tool| tool.changes);
        changing.any(|tool| !must_ask(&**scope, tool, settings))
    })
}

/// The tools that the agent may use now.
pub fn tools(scope: &dyn Scope, settings: &Settings, is_alone: bool) -> Vec<Tool> {
    let (switch, level) = switch(scope, settings);
    let mut tools = scope.tools();
    tools.retain(|tool| {
        let fits = match tool.place {
            Place::Always => true,
            Place::Together => !is_alone,
            Place::Alone => is_alone,
        };
        switch.on
            && fits
            && !switch.off.contains(&tool.id)
            && (!tool.changes || level != Level::Look)
    });
    tools
}

/// The same for a model. Scopes without any are left out.
pub fn offer(
    scopes: &[Box<dyn Scope>],
    settings: &Settings,
    is_alone: bool,
) -> Vec<providers::Group> {
    let groups = scopes.iter().map(|scope| {
        let tools = tools(&**scope, settings, is_alone).into_iter();
        let tools = tools.map(|tool| providers::Tool {
            name: tool.id,
            about: tool.about,
            input: tool.input,
        });
        providers::Group {
            scope: scope.id().into(),
            guide: scope.guide().into(),
            tools: tools.collect(),
        }
    });
    groups.filter(|group| !group.tools.is_empty()).collect()
}

/// For clients: what there is, and what the user decided.
pub fn show(scope: &dyn Scope, settings: &Settings) -> Value {
    let (switch, level) = switch(scope, settings);
    let tools = scope.tools().into_iter().map(|tool| {
        json!({
            "id": tool.id,
            "name": tool.name,
            "on": !switch.off.contains(&tool.id),
            "changes": tool.changes,
            "always": needs_no_asking(&switch, &tool),
        })
    });
    json!({
        "id": scope.id(),
        "name": scope.name(),
        "description": scope.about(),
        "on": switch.on,
        "level": level,
        "tools": tools.collect::<Vec<_>>(),
    })
}
