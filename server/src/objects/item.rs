use serde::Serialize;
use serde_json::{Map, Value, json};

use super::{Invalid, new_id};

/// One entry in a conversation: a message, a tool call, a request for permission, and so on.
#[derive(Clone, Debug, Serialize)]
#[serde(transparent)]
pub struct Item(Value);

impl Item {
    /// OpenAI's limit on how many items can be added to a conversation at once.
    pub const MAX_AT_ONCE: usize = 20;

    /// Check the items a client sent in `param`, and complete them.
    pub fn check_all(param: &'static str, items: Vec<Value>) -> Result<Vec<Self>, Invalid> {
        let check = |item| Self::check(item).map_err(|message| Invalid::new(param, message));
        items.into_iter().map(check).collect()
    }

    /// Give an item an ID, and spell out the short forms of a message.
    fn check(item: Value) -> Result<Self, &'static str> {
        let Value::Object(mut item) = item else {
            return Err("Each item must be an object.");
        };
        item.remove("id");
        let kind = match item.remove("type") {
            None => "message".to_owned(),
            Some(Value::String(kind)) => kind,
            Some(_) => return Err("An item's 'type' must be a string."),
        };
        let prefix = match kind.as_str() {
            "message" => "msg",
            "function_call" => "fc",
            "function_call_output" => "fco",
            "mcp_approval_response" => "mcpa",
            "reasoning" => "rs",
            _ => "item",
        };
        if kind == "message" {
            spell_out_message(&mut item)?;
        }
        let mut complete = Map::new();
        complete.insert("id".into(), json!(new_id(prefix)));
        complete.insert("type".into(), json!(kind));
        complete.append(&mut item);
        Ok(Self(Value::Object(complete)))
    }

    /// An item that is already complete, from the database or an agent.
    pub fn stored(body: Value) -> Self {
        Self(body)
    }

    pub fn id(&self) -> &str {
        self.0["id"].as_str().unwrap_or_default()
    }

    pub fn kind(&self) -> &str {
        self.0["type"].as_str().unwrap_or_default()
    }

    /// Who said it, if this is a message.
    pub fn role(&self) -> Option<&str> {
        self.0["role"].as_str()
    }

    /// Who said what, if this is a message with nothing but text.
    pub fn text(&self) -> Option<(&str, String)> {
        let role = self.role()?;
        let parts = self.0["content"].as_array()?.iter();
        let texts: Option<Vec<_>> = parts.map(|part| part["text"].as_str()).collect();
        Some((role, texts?.join("\n")))
    }

    /// Who said what in a message, without the pictures. An agent can also write something that's
    /// only for itself. Such a message has `alone`, our own field.
    pub fn said(&self) -> Option<(&str, String)> {
        let role = self
            .role()
            .filter(|role| ["user", "assistant"].contains(role))?;
        if self.kind() != "message" || self.0["alone"] == true {
            return None;
        }
        let parts = self.0["content"].as_array()?.iter();
        let texts: Vec<_> = parts.filter_map(|part| part["text"].as_str()).collect();
        let text = texts.join("\n");
        (!text.trim().is_empty()).then_some((role, text))
    }

    /// Forget what a call gave back, which is most of what it weighs. What the user answered to a
    /// question stays.
    pub fn drop_output(&mut self) {
        if self.kind() == "mcp_call" && self.0["action"]["type"] != "ask" {
            self.0["output"] = Value::Null;
        }
    }

    /// Say which request a call had to wait for.
    pub fn set_approval(&mut self, request: &str) {
        self.0["approval_request_id"] = json!(request);
    }

    pub fn body(&self) -> &Value {
        &self.0
    }

    pub fn into_body(self) -> Value {
        self.0
    }
}

fn spell_out_message(item: &mut Map<String, Value>) -> Result<(), &'static str> {
    let from_agent = match item.get("role").and_then(Value::as_str) {
        Some("user" | "system" | "developer") => false,
        Some("assistant") => true,
        _ => return Err("A message's 'role' must be user, assistant, system, or developer."),
    };
    let content = match item.remove("content") {
        Some(Value::String(text)) if from_agent => {
            json!([{ "type": "output_text", "text": text, "annotations": [], "logprobs": [] }])
        }
        Some(Value::String(text)) => json!([{ "type": "input_text", "text": text }]),
        Some(Value::Array(parts)) if parts.iter().all(|part| part["type"].is_string()) => {
            Value::Array(parts)
        }
        _ => return Err("A message's 'content' must be text or a list of typed parts."),
    };
    item.insert("status".into(), json!("completed"));
    item.insert("content".into(), content);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use scenarios::scenario;

    #[test]
    fn what_the_user_answered_is_never_left_out() {
        let answer = &scenario()["chat.answer"];
        let left = |action: &str| {
            let call =
                json!({ "type": "mcp_call", "action": { "type": action }, "output": answer });
            let mut item = Item::stored(call);
            item.drop_output();
            item.into_body()["output"].take()
        };
        assert_eq!(left("run"), Value::Null);
        assert_eq!(left("ask"), *answer);
    }
}
