//! How it gets to the user, and the user to it.

use futures_util::future::BoxFuture;
use serde_json::{Value, json};

use super::{Call, Outcome, Place, Scope, Tool};
use crate::{
    objects::now,
    personal::{Personal, clock, settings::Level, turn::Turn},
    working::agent::{Action, Answer, Ask, Kind, Wants},
};

pub struct Contact;

impl Scope for Contact {
    fn id(&self) -> &str {
        "contact"
    }

    fn name(&self) -> &str {
        "Reaching you"
    }

    fn about(&self) -> &str {
        "It speaks up by itself, and lets you choose"
    }

    fn guide(&self) -> &str {
        "How you get to the user."
    }

    fn level(&self) -> Level {
        Level::Free
    }

    fn tools(&self) -> Vec<Tool> {
        vec![
            Tool::new(
                "tell",
                "Speak up",
                "Send the user a message, with a notification. Only this reaches them now. Only \
                 tell what's new and matters to them, all of it in one short message.",
                json!({
                    "text": { "type": "string", "description": "The message, in the user's language." },
                    "asked_for": {
                        "type": "boolean",
                        "description": "Whether the user asked for this message at this time, such \
                            as a reminder or a daily report. All else may have to wait a bit.",
                    },
                }),
                &["text"],
            )
            .at(Place::Alone),
            Tool::new(
                "ask",
                "Let you choose",
                "Ask the user a question with a few answers to choose from. Use it for a real \
                 choice, not for small talk. They can also answer in their own words.",
                json!({
                    "question": { "type": "string" },
                    "options": {
                        "type": "array",
                        "description": "Two to four. The one you would choose comes first.",
                        "items": {
                            "type": "object",
                            "properties": {
                                "label": { "type": "string", "description": "A few words." },
                                "description": { "type": "string", "description": "What it means, in one line." },
                            },
                            "required": ["label"],
                            "additionalProperties": false,
                        },
                    },
                    "several": { "type": "boolean", "description": "Whether they can choose more than one." },
                }),
                &["question", "options"],
            )
            .at(Place::Together),
        ]
    }

    fn describe(&self, call: Call, _: &Personal) -> Action {
        match call.tool {
            "ask" => Action::new(Kind::Ask, call.text("question").unwrap_or_default()),
            _ => Action::new(Kind::Other, "a message for later"),
        }
    }

    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome> {
        Box::pin(async move {
            match call.tool {
                "tell" => tell(call, turn),
                _ => ask(call, turn).await,
            }
        })
    }
}

/// What this says to the model is also how clients know whether it was sent. See `history.rs`.
pub const SENT: &str = "Sent.";

fn tell(call: Call, turn: &Turn) -> Outcome {
    let text = call.need("text")?;
    let agent = &turn.agent;
    let failed = |error: anyhow::Error| error.to_string();
    let speaks_at = agent
        .plans()
        .map_err(failed)?
        .speaks_at(&agent.settings().map_err(failed)?);
    if call.input["asked_for"] != true && now() < speaks_at {
        agent
            .change_plans(|plans| plans.held.push(text.into()))
            .map_err(failed)?;
        return Ok(format!(
            "You two spoke not long ago, so this goes out at {}. You don't have to do anything.",
            clock::at(speaks_at)
        ));
    }
    agent
        .change_plans(|plans| plans.spoke_at = now())
        .map_err(failed)?;
    agent.notify(text);
    Ok(SENT.into())
}

async fn ask(call: Call<'_>, turn: &Turn) -> Outcome {
    let question = call.need("question")?;
    let options = call.input["options"]
        .as_array()
        .cloned()
        .unwrap_or_default();
    let input = json!({ "questions": [{
        "question": question,
        "header": "",
        "multiSelect": call.input["several"] == true,
        "options": options,
    }] });
    let answer = turn.ask(Ask {
        id: crate::objects::new_id("call"),
        call: call.id.into(),
        tool: "ask".into(),
        input: input.to_string(),
        action: Action::new(Kind::Ask, question),
        wants: Wants::Choice,
    });
    let answer = match answer.await {
        Some(Answer::Chose(answers)) => answers,
        Some(Answer::No(Some(words))) => json!({ question: words }),
        Some(Answer::Unseen) => {
            let options = options.iter().filter_map(|option| option["label"].as_str());
            let options: String = options.map(|label| format!("\n- {label}")).collect();
            return Ok(format!(
                "The user can't see choices where they are now. Ask them in your own words, and \
                 wait for their next message.\n\n{question}{options}"
            ));
        }
        _ => {
            return Ok(
                "They haven't answered yet. Don't wait. They may come back to it later.".into(),
            );
        }
    };
    Ok(json!({ "answers": as_texts(answer) }).to_string())
}

fn as_texts(answers: Value) -> Value {
    match answers {
        Value::Object(mut answers) => {
            for answer in answers.values_mut().filter(|answer| !answer.is_string()) {
                *answer = json!(answer.to_string());
            }
            Value::Object(answers)
        }
        other => other,
    }
}
