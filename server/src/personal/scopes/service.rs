//! A service that the user connected. Its tools come from outside, so what they say about
//! themselves is only a hint, and the agent asks before it uses one that isn't just for looking.

use std::sync::Arc;

use futures_util::future::BoxFuture;
use serde_json::{Map, Value, json};

use super::{Call, Outcome, Place, Scope, Tool};
use crate::{
    personal::{
        Personal,
        connections::{self, Connection, State},
        settings::Level,
        turn::Turn,
    },
    working::agent::{Action, Kind},
};

/// How many letters of what a service says about itself, and about a tool, a model gets to read.
const GUIDE: usize = 2_000;
const ABOUT: usize = 4_000;

/// What OpenAI doesn't take at the top of an input. The service still looks at all of it.
const TOO_MUCH: [&str; 7] = ["$schema", "allOf", "anyOf", "enum", "not", "oneOf", "$id"];

pub struct Service {
    connection: Arc<Connection>,
    /// What's known about it now.
    state: State,
    about: String,
    guide: String,
}

impl Service {
    pub fn new(connection: Arc<Connection>) -> Self {
        let state = connection.state();
        let about = match &*state.about {
            "" => "A service that you connected".into(),
            name => format!("A service that you connected: {name}"),
        };
        let mut guide = format!("{}, a service that the user connected.", connection.name);
        if !state.guide.trim().is_empty() {
            let text: String = state.guide.trim().chars().take(GUIDE).collect();
            guide = format!("{guide} It says about itself:\n\n{text}");
        }
        Self {
            connection,
            state,
            about,
            guide,
        }
    }
}

/// What a call to a service does. This also works if the service is gone by now.
pub fn describe(scope: &str, tool: &str) -> Option<Action> {
    let name = connections::service(scope)?;
    Some(Action::new(Kind::Connection, format!("{tool} from {name}")))
}

impl Scope for Service {
    fn id(&self) -> &str {
        &self.connection.id
    }

    fn name(&self) -> &str {
        &self.connection.name
    }

    fn about(&self) -> &str {
        &self.about
    }

    fn guide(&self) -> &str {
        &self.guide
    }

    fn level(&self) -> Level {
        Level::Ask
    }

    fn tools(&self) -> Vec<Tool> {
        let tools = self.state.tools.iter().map(|known| {
            let offer = &known.offer;
            Tool {
                id: known.id.clone(),
                name: offer.title.clone().unwrap_or_else(|| offer.name.clone()),
                about: offer.about.chars().take(ABOUT).collect(),
                input: simple(&offer.input),
                changes: !offer.only_looks,
                place: Place::Always,
                origin: self.connection.identity(),
            }
        });
        tools.collect()
    }

    fn describe(&self, call: Call, _: &Personal) -> Action {
        describe(self.id(), call.tool).unwrap_or_default()
    }

    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome> {
        let about = format!("{} from {}", call.tool, self.name());
        let (tool, input) = (call.tool.to_owned(), call.input.clone());
        let connection = self.connection.clone();
        let work = async move { connection.call(&tool, &input).await };
        Box::pin(async move { turn.take_time(call, &about, work).await })
    }
}

/// The input of a tool, without what makes a provider refuse everything.
pub(super) fn simple(input: &Value) -> Value {
    let mut input = input.as_object().cloned().unwrap_or_default();
    input.retain(|name, _| !TOO_MUCH.contains(&&**name));
    input.insert("type".into(), json!("object"));
    if !input.get("properties").is_some_and(Value::is_object) {
        input.insert("properties".into(), Value::Object(Map::new()));
    }
    Value::Object(input)
}
