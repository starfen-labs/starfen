//! Writes down what an agent does as the items and events of a response, the way OpenAI streams
//! them.

use std::{mem, sync::Arc};

use serde_json::{Value, json};

use super::{
    agent::{Ask, Compacted, Step, Wants},
    live::Live,
    request::Request,
};
use crate::objects::{Event, Response, Status, now};

pub struct Writer {
    pub response: Response,
    live: Arc<Live>,
    /// The events that clients can't see yet.
    events: Vec<Event>,
    /// How many events there were in total.
    count: usize,
    /// Whether the response is different from what clients can see.
    changed: bool,
}

/// The two kinds of text an agent writes. They are streamed the same way, under other names.
struct Kind {
    item: fn(&str) -> Value,
    /// Where the item keeps its text, and what its parts look like.
    parts: &'static str,
    part: fn() -> Value,
    /// What events call the number of a part.
    index: &'static str,
    part_added: &'static str,
    delta: &'static str,
    done: &'static str,
    part_done: &'static str,
    /// OpenAI requires `logprobs` in events about the text of a message. Agents have none.
    logprobs: bool,
}

impl Kind {
    /// What an event says about the text. `name` is the field for it.
    fn fields(&self, name: &str, text: &str) -> Value {
        let mut fields = json!({ self.index: 0, name: text });
        if self.logprobs {
            fields["logprobs"] = json!([]);
        }
        fields
    }
}

static MESSAGE: Kind = Kind {
    item: |id| json!({ "id": id, "type": "message", "status": "in_progress", "role": "assistant", "content": [] }),
    parts: "content",
    part: || json!({ "type": "output_text", "text": "", "annotations": [], "logprobs": [] }),
    index: "content_index",
    part_added: "response.content_part.added",
    delta: "response.output_text.delta",
    done: "response.output_text.done",
    part_done: "response.content_part.done",
    logprobs: true,
};

static REASONING: Kind = Kind {
    item: |id| json!({ "id": id, "type": "reasoning", "status": "in_progress", "summary": [] }),
    parts: "summary",
    part: || json!({ "type": "summary_text", "text": "" }),
    index: "summary_index",
    part_added: "response.reasoning_summary_part.added",
    delta: "response.reasoning_summary_text.delta",
    done: "response.reasoning_summary_text.done",
    part_done: "response.reasoning_summary_part.done",
    logprobs: false,
};

impl Writer {
    pub fn new(response: Response, live: Arc<Live>) -> Self {
        let mut writer = Self {
            response,
            live,
            events: Vec::new(),
            count: 0,
            changed: false,
        };
        writer.announce("response.created");
        writer.announce("response.in_progress");
        writer
    }

    /// Let clients see everything up to now.
    pub fn publish(&mut self) {
        let body = mem::take(&mut self.changed).then(|| self.response.to_json());
        let has_ended = self.response.status != Status::InProgress;
        self.live.add(mem::take(&mut self.events), body, has_ended);
    }

    /// Steps that are about the agent itself mean nothing here.
    pub fn write(&mut self, step: Step) {
        match step {
            Step::Text { id, delta } => self.add_text(&MESSAGE, &id, &delta),
            Step::Thinking { id, delta } => self.add_text(&REASONING, &id, &delta),
            Step::TextDone { id } => self.end_text(&id, "completed"),
            Step::Call { id, name, action } => self.add_call(json!({
                "id": id,
                "type": "mcp_call",
                "status": "in_progress",
                "server_label": self.response.model,
                "name": name,
                // Our own addition: what the call does, in words that don't depend on the agent.
                "action": action,
                "arguments": "",
                "output": null,
                "error": null,
                "approval_request_id": null,
            })),
            Step::CallInput { id, delta } => {
                if let Some(index) = self.find(&id) {
                    let fields = json!({ "delta": delta });
                    self.emit_for(index, "response.mcp_call_arguments.delta", fields);
                }
            }
            Step::CallReady { id, input, action } => self.call_ready(&id, &input, &json!(action)),
            Step::CallDone { id, output, failed } => self.call_done(&id, &output, failed),
            Step::CallSkipped { id } => {
                if let Some(index) = self.find(&id) {
                    self.response.output[index]["status"] = json!("incomplete");
                    self.end_item(index);
                }
            }
            Step::Compacting { id } => {
                let index = self.add_item(json!({
                    "id": id,
                    "type": "compaction",
                    "status": "in_progress",
                    // OpenAI's clients send this back later. Agents keep it themselves.
                    "encrypted_content": "",
                    "summary": [],
                    "tokens": null,
                }));
                self.emit_for(index, "response.compaction.compacting", json!({}));
            }
            Step::Compacted { id, result } => self.compacted(&id, result),
            Step::Switched {
                id,
                from,
                to,
                reason,
            } => {
                let index = self.add_item(json!({
                    "id": id,
                    "type": "starfen:model_switch",
                    "status": "completed",
                    "from": from,
                    "to": to,
                    "reason": reason,
                }));
                self.end_item(index);
            }
            _ => {}
        }
    }

    /// The calls that aren't done.
    pub fn open_calls(&self) -> Vec<Value> {
        let items = self.response.output.iter();
        let open = items.filter(|item| item["type"] == "mcp_call" && is_open(item));
        open.cloned().collect()
    }

    /// Go on with a call from the response before.
    pub fn continue_call(&mut self, mut call: Value) {
        let (id, input) = (text(&call["id"]), text(&call["arguments"]));
        let action = call["action"].clone();
        call["arguments"] = json!("");
        self.add_call(call);
        self.call_ready(&id, &input, &action);
    }

    /// End the response with requests for permission. Returns the calls that weren't done, for the
    /// next response to go on with.
    pub fn end_with_asks(&mut self, asks: &[Ask]) -> Vec<Value> {
        let calls = self.open_calls();
        self.end_items("completed");
        for ask in asks {
            let index = self.add_item(match &ask.wants {
                Wants::Permission { always } => json!({
                    "id": ask.id,
                    "type": "mcp_approval_request",
                    "server_label": self.response.model,
                    "name": ask.tool,
                    "action": ask.action,
                    "arguments": ask.input,
                    "always": always,
                }),
                Wants::Choice => json!({
                    "id": ask.id,
                    "type": "function_call",
                    "status": "completed",
                    "call_id": ask.id,
                    "name": Request::ASK_USER,
                    "action": ask.action,
                    "arguments": ask.input,
                }),
            });
            if ask.wants == Wants::Choice {
                let fields = json!({ "name": Request::ASK_USER, "arguments": ask.input });
                self.emit_for(index, "response.function_call_arguments.done", fields);
            }
            self.end_item(index);
        }
        self.end(Status::Completed);
        calls
    }

    pub fn end(&mut self, status: Status) {
        self.end_items(if status == Status::Completed {
            "completed"
        } else {
            "incomplete"
        });
        self.response.status = status;
        self.response.completed_at = (status == Status::Completed).then(now);
        self.announce(status.event());
    }

    /// End whatever is still going on. `status` is for texts. Anything else without a result is
    /// always incomplete.
    fn end_items(&mut self, status: &str) {
        for index in 0..self.response.output.len() {
            let item = &self.response.output[index];
            if !is_open(item) {
                continue;
            }
            if item["type"] == "message" || item["type"] == "reasoning" {
                self.end_text(&text(&item["id"]), status);
            } else {
                self.response.output[index]["status"] = json!("incomplete");
                self.end_item(index);
            }
        }
    }

    fn add_text(&mut self, kind: &Kind, id: &str, delta: &str) {
        if delta.is_empty() {
            return;
        }
        let index = self.find(id).unwrap_or_else(|| {
            let index = self.add_item((kind.item)(id));
            let part = (kind.part)();
            self.response.output[index][kind.parts] = json!([part]);
            let fields = json!({ kind.index: 0, "part": part });
            self.emit_for(index, kind.part_added, fields);
            index
        });
        if let Value::String(text) = &mut self.response.output[index][kind.parts][0]["text"] {
            text.push_str(delta);
        }
        self.emit_for(index, kind.delta, kind.fields("delta", delta));
    }

    fn end_text(&mut self, id: &str, status: &str) {
        let Some(index) = self.find(id) else {
            return;
        };
        let item = &mut self.response.output[index];
        item["status"] = json!(status);
        let kind = if item["type"] == "message" {
            &MESSAGE
        } else {
            &REASONING
        };
        let part = item[kind.parts][0].clone();
        self.emit_for(index, kind.done, kind.fields("text", &text(&part["text"])));
        let fields = json!({ kind.index: 0, "part": part });
        self.emit_for(index, kind.part_done, fields);
        self.end_item(index);
    }

    fn add_call(&mut self, call: Value) {
        let index = self.add_item(call);
        self.emit_for(index, "response.mcp_call.in_progress", json!({}));
    }

    fn call_ready(&mut self, id: &str, input: &str, action: &Value) {
        if let Some(index) = self.find(id) {
            let call = &mut self.response.output[index];
            call["arguments"] = json!(input);
            call["action"] = action.clone();
            let fields = json!({ "arguments": input, "action": action });
            self.emit_for(index, "response.mcp_call_arguments.done", fields);
        }
    }

    fn call_done(&mut self, id: &str, output: &str, failed: bool) {
        let Some(index) = self.find(id) else {
            return;
        };
        let call = &mut self.response.output[index];
        let event = if failed {
            let content = json!([{ "type": "text", "text": output }]);
            call["status"] = json!("failed");
            call["error"] = json!({ "type": "mcp_tool_execution_error", "content": content });
            "response.mcp_call.failed"
        } else {
            call["status"] = json!("completed");
            call["output"] = json!(output);
            "response.mcp_call.completed"
        };
        self.emit_for(index, event, json!({}));
        self.end_item(index);
    }

    fn compacted(&mut self, id: &str, result: Option<Compacted>) {
        let Some(index) = self.find(id) else {
            return;
        };
        let item = &mut self.response.output[index];
        item["status"] = json!(match result {
            Some(_) => "completed",
            None => "incomplete",
        });
        if let Some(Compacted {
            before,
            after,
            summary,
        }) = result
        {
            item["summary"] = json!([{ "type": "summary_text", "text": summary }]);
            item["tokens"] = json!({ "before": before, "after": after });
        }
        self.end_item(index);
    }

    /// The place of an item that isn't done. A call that isn't there is one the user refused.
    fn find(&self, id: &str) -> Option<usize> {
        let mut items = self.response.output.iter();
        items.rposition(|item| item["id"] == id && is_open(item))
    }

    /// Returns its place in the output.
    pub fn add_item(&mut self, item: Value) -> usize {
        let index = self.response.output.len();
        let fields = json!({ "output_index": index, "item": item });
        self.response.output.push(item);
        self.emit("response.output_item.added", fields);
        index
    }

    fn end_item(&mut self, index: usize) {
        let item = &mut self.response.output[index];
        if let Some(action) = item.get_mut("action").and_then(Value::as_object_mut) {
            action.remove("started_at"); // It doesn't run any longer.
        }
        let fields = json!({ "output_index": index, "item": item });
        self.emit("response.output_item.done", fields);
        self.changed = true;
    }

    /// An event that carries the whole response.
    fn announce(&mut self, kind: &'static str) {
        let response = self.response.to_json();
        self.emit(kind, json!({ "response": response }));
        self.changed = true;
    }

    /// An event about one item.
    fn emit_for(&mut self, index: usize, kind: &'static str, mut fields: Value) {
        fields["item_id"] = self.response.output[index]["id"].clone();
        fields["output_index"] = json!(index);
        self.emit(kind, fields);
    }

    fn emit(&mut self, kind: &'static str, fields: Value) {
        self.events.push(Event::new(kind, self.count, fields));
        self.count += 1;
    }
}

fn is_open(item: &Value) -> bool {
    item["status"] == "in_progress"
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().to_owned()
}
