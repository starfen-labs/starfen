//! What was said and done, the way clients see it, as in the stream: calls with their results,
//! and what the agent told the user as messages.

use std::collections::HashMap;

use serde_json::{Value, json};

use super::{
    Personal,
    choice::SWITCH,
    scopes::{Call, SENT},
};
use crate::{
    objects::Item,
    working::agent::{Action, Kind},
};

/// Longer results are cut for clients. All of it is only good for a model.
const MOST: usize = 4_000;

/// Our own field on what makes the agent act without a message: why it woke up. With `alone`, the
/// user wasn't there, so what it wrote then was only for itself.
pub const WAKE: &str = "wake";

/// Our own field on what the agent heard about a call that went on by itself: the ID of the call,
/// and what came of it. Without that, it was stopped.
pub const RESULT: &str = "result";

impl Personal {
    pub fn shown(&self, items: Vec<Item>) -> Vec<Item> {
        let read = |of: &Value| (text(&of["output"]), of["failed"] == true);
        // The others only tell the agent why there's nothing yet.
        let is_whole = |item: &&Value| item["status"] == "completed";
        let outputs = items
            .iter()
            .map(Item::body)
            .filter(|item| item["type"] == "function_call_output");
        // Maybe there's no way to find that out any longer, such as which button it was.
        let about = outputs
            .clone()
            .map(|item| (text(&item["call_id"]), item["about"].as_str()));
        let about: HashMap<_, _> = about.collect();
        let outputs: HashMap<_, _> = outputs
            .filter(is_whole)
            .map(|item| (text(&item["call_id"]), read(item)))
            .collect();
        let later = items.iter().map(|item| &item.body()[RESULT]);
        let later: HashMap<_, _> = later
            .filter(|result| result["output"].is_string())
            .map(|result| (text(&result["id"]), read(result)))
            .collect();
        let mut is_alone = false;
        let shown = items.iter().map(Item::body).filter_map(|item| {
            if item["role"] == "user" {
                is_alone = false;
            } else if item[WAKE].is_object() {
                is_alone = item[WAKE]["alone"] == true;
            }
            match item["type"].as_str()? {
                "message" if item["role"] == "user" => Some(item.clone()),
                "message" if item["role"] == "assistant" => {
                    Some(match is_alone && item["told"] != true {
                        true => thought(&item["id"], &item["content"][0]["text"]),
                        false => item.clone(),
                    })
                }
                "message" => {
                    let about = item[WAKE]["about"].as_str()?;
                    let action = Action::new(Kind::Wake, about);
                    let done = (String::new(), false);
                    let mut woke = call(&item["id"], "wake", "{}", &action, Some(&done));
                    woke["at"] = item["at"].clone();
                    Some(woke)
                }
                "reasoning" => Some(thought(&item["id"], &item["summary"][0]["text"])),
                "function_call" => {
                    let later = later.get(&text(&item["id"]));
                    let id = text(&item["call_id"]);
                    let about = about.get(&id).copied().flatten();
                    Some(self.shown_call(item, later.or(outputs.get(&id)), about))
                }
                "compaction" | SWITCH => Some(item.clone()),
                _ => None,
            }
        });
        shown.map(Item::stored).collect()
    }

    /// `about` is what people read about it when it was done.
    fn shown_call(
        &self,
        item: &Value,
        output: Option<&(String, bool)>,
        about: Option<&str>,
    ) -> Value {
        let (scope, tool) = (text(&item["namespace"]), text(&item["name"]));
        let arguments = text(&item["arguments"]);
        let input: Value = serde_json::from_str(&arguments).unwrap_or_default();
        let was_sent = output.is_some_and(|(output, _)| output == SENT);
        if scope == "contact" && tool == "tell" && was_sent {
            return message(&item["id"], &text(&input["text"]));
        }
        let id = text(&item["id"]);
        let mut action = self.describe(
            &scope,
            Call {
                id: &id,
                tool: &tool,
                input: &input,
            },
        );
        if let Some(about) = about {
            action.about = about.into();
        }
        call(&item["id"], &tool, &arguments, &action, output)
    }
}

/// What the agent said, as OpenAI writes it.
pub fn message(id: &Value, text: &str) -> Value {
    json!({
        "id": id,
        "type": "message",
        "status": "completed",
        "role": "assistant",
        "content": [{ "type": "output_text", "text": text, "annotations": [], "logprobs": [] }],
    })
}

fn thought(id: &Value, text: &Value) -> Value {
    let summary = text
        .as_str()
        .map(|text| json!({ "type": "summary_text", "text": text }));
    let summary: Vec<_> = summary.into_iter().collect();
    json!({ "id": id, "type": "reasoning", "status": "completed", "summary": summary })
}

fn call(
    id: &Value,
    name: &str,
    arguments: &str,
    action: &Action,
    output: Option<&(String, bool)>,
) -> Value {
    let (status, output, error) = match output {
        Some((output, false)) => ("completed", json!(cut(output)), Value::Null),
        Some((reason, true)) => {
            let content = json!([{ "type": "text", "text": cut(reason) }]);
            let error = json!({ "type": "mcp_tool_execution_error", "content": content });
            ("failed", Value::Null, error)
        }
        None => ("incomplete", Value::Null, Value::Null),
    };
    json!({
        "id": id,
        "type": "mcp_call",
        "status": status,
        "server_label": super::ID,
        "name": name,
        "action": action,
        "arguments": arguments,
        "output": output,
        "error": error,
        "approval_request_id": null,
    })
}

pub fn cut(output: &str) -> String {
    match output.char_indices().nth(MOST) {
        Some((end, _)) => format!("{}\n…", &output[..end]),
        None => output.to_owned(),
    }
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().to_owned()
}
