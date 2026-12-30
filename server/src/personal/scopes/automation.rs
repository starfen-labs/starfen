//! What it plans for later.

use futures_util::future::BoxFuture;
use serde_json::json;

use super::{Call, Outcome, Scope, Tool};
use crate::{
    personal::{
        Personal,
        clock::{self, When},
        settings::{EFFORTS, Level},
        turn::Turn,
    },
    working::agent::{Action, Kind},
};

/// More than this is never a good plan.
const MOST: usize = 60;

pub struct Automation;

impl Scope for Automation {
    fn id(&self) -> &str {
        "automation"
    }

    fn name(&self) -> &str {
        "Automation"
    }

    fn about(&self) -> &str {
        "It plans when to wake up, and what for"
    }

    fn guide(&self) -> &str {
        "Your plans for later. Nothing else makes you wake up at the right time, so whenever you \
         promise something for later, or something is worth another look, plan it here."
    }

    fn level(&self) -> Level {
        Level::Free
    }

    fn tools(&self) -> Vec<Tool> {
        vec![
            Tool::new(
                "plan",
                "Plan something",
                "Plan something for later, once or again and again. Or change a plan, with its `id`.",
                json!({
                    "title": { "type": "string", "description": "A few words that the user understands." },
                    "task": {
                        "type": "string",
                        "description": "What to do then, so that you understand it without this \
                            conversation. Also say when the user wants to hear about it.",
                    },
                    "at": { "type": "string", "description": "Once, in the user's time, such as `2026-12-31 08:00`." },
                    "cron": {
                        "type": "string",
                        "description": "Again and again, in the user's time, such as `0 8 * * 1-5`. \
                            Use this or `at`, not both.",
                    },
                    "model": { "type": "string", "description": "Only if it needs another model than usual." },
                    "effort": { "type": "string", "enum": EFFORTS, "description": "Only if it needs more or less thought than usual." },
                    "id": { "type": "string", "description": "The plan to change, if it isn't a new one." },
                }),
                &["title", "task"],
            ),
            Tool::new(
                "cancel",
                "Call something off",
                "Call off a plan.",
                json!({ "id": { "type": "string" } }),
                &["id"],
            ),
        ]
    }

    fn describe(&self, call: Call, agent: &Personal) -> Action {
        let title = call.text("title").map(str::to_owned).or_else(|| {
            let plans = agent.plans().ok()?;
            let plan = plans
                .automations
                .into_iter()
                .find(|one| Some(&*one.id) == call.text("id"))?;
            Some(match call.tool {
                "cancel" => format!("{} (called off)", plan.title),
                _ => plan.title,
            })
        });
        let when = call.text("cron").map(|cron| When::Cron(cron.into()).say());
        let when = when.or_else(|| call.text("at").map(str::to_owned));
        let about = [title, when]
            .into_iter()
            .flatten()
            .collect::<Vec<_>>()
            .join(", ");
        Action::new(Kind::Schedule, about)
    }

    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome> {
        Box::pin(async move {
            match call.tool {
                "plan" => plan(call, turn),
                _ => cancel(call, turn),
            }
        })
    }
}

fn plan(call: Call, turn: &Turn) -> Outcome {
    let (when, next) = When::new(call.text("cron"), call.text("at"))?;
    let mut plan = clock::Automation {
        exact: !turn.is_alone(),
        ..clock::Automation::new(call.need("title")?.into(), call.need("task")?.into(), when)
    };
    let settings = turn.agent.settings().map_err(|error| error.to_string())?;
    plan.effort = call.text("effort").map(|effort| settings.within(effort));
    plan.model = match call
        .text("model")
        .map(|model| (model, settings.called(model)))
    {
        Some((_, Some(called))) => Some(called),
        Some((model, None)) => return Err(format!("You have no model called '{model}'.")),
        None => None,
    };
    let said = format!(
        "Planned, with the id `{}`. It's next at {}.",
        call.text("id").unwrap_or(&plan.id),
        clock::at(next)
    );
    let changed = turn.agent.change_plans(|plans| {
        let Some(id) = call.text("id") else {
            if plans.automations.len() >= MOST {
                return Err(format!(
                    "There are {MOST} plans already. Call some off first."
                ));
            }
            plans.automations.push(plan);
            return Ok(());
        };
        let old = plans.automations.iter_mut().find(|one| one.id == id);
        let old = old.ok_or_else(|| format!("There's no plan '{id}'."))?;
        *old = clock::Automation {
            id: old.id.clone(),
            from: old.from.clone(),
            on: old.on,
            last: old.last,
            ..plan
        };
        Ok(())
    });
    changed.map_err(|error| error.to_string())??;
    Ok(said)
}

fn cancel(call: Call, turn: &Turn) -> Outcome {
    let id = call.need("id")?;
    let was_there = turn.agent.change_plans(|plans| {
        let before = plans.automations.len();
        plans.automations.retain(|one| one.id != id);
        plans.automations.len() < before
    });
    match was_there {
        Ok(true) => Ok("Called off.".into()),
        Ok(false) => Err(format!("There's no plan '{id}'.")),
        Err(error) => Err(error.to_string()),
    }
}
