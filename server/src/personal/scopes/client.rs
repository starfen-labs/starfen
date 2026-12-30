//! What the client that the user is at does itself. Its functions come with a request, so what
//! they say about themselves is only a hint, and they're gone when the user is.

use futures_util::future::BoxFuture;

use super::{Call, Outcome, Place, Scope, Tool, service::simple};
use crate::{
    objects::new_id,
    personal::{Personal, settings::Level, turn::Turn},
    working::{
        Request,
        agent::{Action, Answer, Ask, Function, Kind, Wants},
    },
};

pub struct Client(Vec<Function>);

impl Client {
    /// `None` if the client offers nothing that the agent has no tool of its own for.
    pub fn new(mut functions: Vec<Function>) -> Option<Self> {
        functions.retain(|function| function.name != Request::ASK_USER);
        (!functions.is_empty()).then_some(Self(functions))
    }
}

impl Scope for Client {
    fn id(&self) -> &str {
        "client"
    }

    fn name(&self) -> &str {
        "The app you're at"
    }

    fn about(&self) -> &str {
        "What that app lets it do there"
    }

    fn guide(&self) -> &str {
        "What the app that the user is at right now does itself, on their device. Another app may \
         not have any of it."
    }

    /// The app is the user's own, so it decides itself what it does, and whether it asks first.
    fn level(&self) -> Level {
        Level::Free
    }

    fn tools(&self) -> Vec<Tool> {
        let tools = self.0.iter().map(|function| Tool {
            id: function.name.clone(),
            name: function.name.clone(),
            about: function.about.clone(),
            input: simple(&function.input),
            changes: true,
            place: Place::Together,
            origin: self.id().into(),
        });
        tools.collect()
    }

    fn describe(&self, call: Call, _: &Personal) -> Action {
        Action::new(Kind::Other, call.tool)
    }

    /// The response ends here, with the call. The client's next request brings what came of it.
    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome> {
        Box::pin(async move {
            let answer = turn.ask(Ask {
                id: new_id("call"),
                call: call.id.into(),
                tool: call.tool.into(),
                input: call.input.to_string(),
                action: Action::new(Kind::Other, call.tool),
                wants: Wants::Output,
            });
            match answer.await {
                Some(Answer::Output(output)) => Ok(output),
                Some(Answer::No(Some(words))) => Err(format!(
                    "The app didn't do this, because the user said something first: {words}"
                )),
                Some(Answer::Unseen) => {
                    Err("The app that the user is at now doesn't do this.".into())
                }
                _ => Err(
                    "The app hasn't done this yet. Don't wait for it, and don't try again now."
                        .into(),
                ),
            }
        })
    }
}
