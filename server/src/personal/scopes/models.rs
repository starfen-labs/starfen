//! Which model it thinks with, and how much.

use futures_util::future::BoxFuture;
use serde_json::json;

use super::{Call, Outcome, Scope, Tool};
use crate::{
    personal::{
        Personal,
        settings::{EFFORTS, Level},
        turn::Turn,
    },
    working::agent::{Action, Kind},
};

pub struct Models;

impl Scope for Models {
    fn id(&self) -> &str {
        "models"
    }

    fn name(&self) -> &str {
        "Models"
    }

    fn about(&self) -> &str {
        "It thinks harder, or lighter, when that fits better"
    }

    fn guide(&self) -> &str {
        "Think with another model, or more or less deeply."
    }

    fn level(&self) -> Level {
        Level::Free
    }

    fn tools(&self) -> Vec<Tool> {
        vec![Tool::new(
            "use",
            "Switch by itself",
            "Use another model, or think more or less, until you're done with this. Do it before \
             you begin, and only if it's worth it.",
            json!({
                "model": { "type": "string", "description": "The id of one of your models." },
                "effort": { "type": "string", "enum": EFFORTS },
            }),
            &[],
        )]
    }

    fn describe(&self, call: Call, _: &Personal) -> Action {
        let wanted = [call.text("model"), call.text("effort")];
        let wanted: Vec<_> = wanted.into_iter().flatten().collect();
        Action::new(Kind::Other, wanted.join(", "))
    }

    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome> {
        Box::pin(async move { turn.switch(call.text("model"), call.text("effort")) })
    }
}
