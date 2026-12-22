use std::sync::Arc;

use serde_json::{Value, json};

/// One event in the stream of a response.
#[derive(Clone, Debug)]
pub struct Event {
    pub kind: &'static str,
    /// The whole event as JSON, including its kind.
    pub data: Arc<str>,
}

impl Event {
    /// Events count up from 0, so a client that lost its connection can say where it was.
    pub fn new(kind: &'static str, number: usize, fields: Value) -> Self {
        let mut body = json!({ "type": kind, "sequence_number": number });
        if let (Value::Object(body), Value::Object(mut fields)) = (&mut body, fields) {
            body.append(&mut fields);
        }
        let data = body.to_string().into();
        Self { kind, data }
    }
}
