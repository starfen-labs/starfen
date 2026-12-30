use serde_json::{Map, Value, json};

use super::{Item, now};

/// What the user decided when an agent asked for something. The agent itself only remembers what came
/// of the call. As in OpenAI's API, the request and the answer are items of their own before it.
#[derive(Clone, Debug, PartialEq)]
pub struct Decision {
    /// The ID of the request.
    pub id: String,
    /// The ID of the call that it was about.
    pub call: String,
    /// What the request said that the call doesn't say too.
    pub asked: Value,
    /// What the user answered, without what each answer has.
    pub answer: Value,
    /// Unix seconds.
    pub at: i64,
}

impl Decision {
    /// `request` is what a response ended with, `call` what that was about, and `answer` what an item
    /// with the answer has besides its own type and the ID of the request.
    pub fn new(mut request: Value, call: &Value, answer: Value) -> Self {
        let read =
            |arguments: &Value| -> Option<Value> { serde_json::from_str(arguments.as_str()?).ok() };
        // Agents write the same with other spaces.
        if read(&request["arguments"]) == read(&call["arguments"]) {
            request["arguments"] = call["arguments"].clone();
        }
        let text = |value: &Value| value.as_str().unwrap_or_default().to_owned();
        let mut decision = Self {
            id: text(&request["id"]),
            call: text(&call["id"]),
            asked: json!({}),
            answer,
            at: now(),
        };
        let plain = decision.plain(call);
        decision.asked = difference(&request, &plain).unwrap_or(json!({}));
        decision
    }

    /// Whether the user chose between answers, and not whether the agent may do something.
    fn is_choice(&self) -> bool {
        !self.answer["output"].is_null()
    }

    /// The request, if it said nothing but what the call does.
    fn plain(&self, call: &Value) -> Value {
        let mut request = match self.is_choice() {
            true => json!({
                "id": self.id,
                "type": "function_call",
                "status": "completed",
                "call_id": self.id,
            }),
            false => json!({
                "id": self.id,
                "type": "mcp_approval_request",
                "server_label": call["server_label"],
                "always": null,
            }),
        };
        for name in ["name", "action", "arguments"] {
            request[name] = call[name].clone();
        }
        request["mcp_call_id"] = json!(self.call);
        // This is only about a call that goes on.
        if let Some(action) = request["action"].as_object_mut() {
            action.remove("started_at");
        }
        request
    }

    /// The request, and what the user answered. `call` is what it was about, as the agent remembers
    /// it.
    pub fn items(&self, call: &Item) -> [Item; 2] {
        let mut request = self.plain(call.body());
        put(&mut request, &self.asked);
        let id = format!("{}{ANSWER}", self.id);
        let mut answer = match self.is_choice() {
            true => json!({ "id": id, "type": "function_call_output", "call_id": self.id }),
            false => {
                json!({ "id": id, "type": "mcp_approval_response", "approval_request_id": self.id })
            }
        };
        answer["at"] = json!(self.at);
        put(&mut answer, &self.answer);
        [Item::stored(request), Item::stored(answer)]
    }

    /// The ID of the request that an item with this ID would answer.
    pub fn answered_by(id: &str) -> Option<&str> {
        id.strip_suffix(ANSWER)
    }

    /// The request that the call says it had, if the user was asked whether it may.
    pub fn approval(&self) -> Option<&str> {
        (!self.is_choice()).then_some(&*self.id)
    }
}

const ANSWER: &str = "-answer";

/// What one says that the other one doesn't: of an object, only the fields.
fn difference(new: &Value, old: &Value) -> Option<Value> {
    if new == old {
        return None;
    }
    let (Some(fields), Some(known)) = (new.as_object(), old.as_object()) else {
        return Some(new.clone());
    };
    let other = fields.iter().filter_map(|(name, value)| {
        let value = difference(value, known.get(name).unwrap_or(&Value::Null))?;
        Some((name.clone(), value))
    });
    Some(Value::Object(other.collect::<Map<_, _>>()))
}

/// Puts such a difference back.
fn put(into: &mut Value, other: &Value) {
    match (into, other) {
        (Value::Object(into), Value::Object(other)) => {
            for (name, value) in other {
                put(into.entry(name.clone()).or_insert(Value::Null), value);
            }
        }
        (into, other) => *into = other.clone(),
    }
}
