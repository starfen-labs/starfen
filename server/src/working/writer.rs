//! Writes down what an agent does as the items and events of a response, the way OpenAI streams
//! them.

use std::{collections::BTreeSet, mem, sync::Arc};

use serde_json::{Value, json};

use super::{
    agent::{Ask, Compacted, Step, Wants},
    live::{Live, News},
    request::Request,
};
use crate::objects::{Event, Response, Status, now};

pub struct Writer {
    pub response: Response,
    /// The places of the items that aren't done. That's only a few, however long the response is.
    open: Vec<usize>,
    /// For those who follow it. `None` where it only goes through what was said before.
    live: Option<Arc<Live>>,
    /// The events that clients can't see yet.
    events: Vec<Event>,
    /// How many events there were in total.
    count: usize,
    /// Whether the response is different from what clients can see.
    changed: bool,
    /// The places of the items that are.
    touched: BTreeSet<usize>,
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
            open: Vec::new(),
            live: Some(live),
            events: Vec::new(),
            count: 0,
            changed: false,
            touched: BTreeSet::new(),
        };
        writer.announce("response.created");
        writer.announce("response.in_progress");
        writer
    }

    /// For what an agent did before. Nobody follows that, so no events are made for it, and that is
    /// most of the work.
    pub fn past(agent: &str) -> Self {
        Self {
            response: Response::new("", agent, ""),
            open: Vec::new(),
            live: None,
            events: Vec::new(),
            count: 0,
            changed: false,
            touched: BTreeSet::new(),
        }
    }

    /// Let clients see everything up to now. A long response isn't copied for that, only what is
    /// new in it.
    pub fn publish(&mut self) {
        let Some(live) = &self.live else { return };
        let news = mem::take(&mut self.changed).then(|| {
            let touched = mem::take(&mut self.touched).into_iter();
            News {
                head: self.response.head(),
                items: touched
                    .map(|index| (index, self.response.output[index].clone()))
                    .collect(),
            }
        });
        let has_ended = self.response.status != Status::InProgress;
        live.add(mem::take(&mut self.events), news, has_ended);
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
                    self.emit_for(
                        index,
                        "response.mcp_call_arguments.delta",
                        |_| json!({ "delta": delta }),
                    );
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
                self.emit_for(index, "response.compaction.compacting", |_| json!({}));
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
        let open = self.open.iter().map(|index| &self.response.output[*index]);
        let calls = open.filter(|item| item["type"] == "mcp_call");
        calls.cloned().collect()
    }

    /// The calls that aren't done won't be any more.
    pub fn drop_calls(&mut self) {
        for call in self.open_calls() {
            let id = text(&call["id"]);
            self.write(Step::CallSkipped { id });
        }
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
            let index = self.add_item(request(ask, &self.response.model));
            if !matches!(ask.wants, Wants::Permission { .. }) {
                self.emit_for(
                    index,
                    "response.function_call_arguments.done",
                    |_| json!({ "name": function(ask), "arguments": ask.input }),
                );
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
        for index in self.open.clone() {
            let item = &self.response.output[index];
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
        // Something of another kind may have this ID, if an agent mixes them up.
        let item = self.find(id);
        let item = item.filter(|at| self.response.output[*at][kind.parts].is_array());
        let index = item.unwrap_or_else(|| {
            let index = self.add_item((kind.item)(id));
            let part = (kind.part)();
            self.response.output[index][kind.parts] = json!([part]);
            self.emit_for(
                index,
                kind.part_added,
                |_| json!({ kind.index: 0, "part": part }),
            );
            index
        });
        if let Value::String(text) = &mut self.response.output[index][kind.parts][0]["text"] {
            text.push_str(delta);
        }
        self.emit_for(index, kind.delta, |_| kind.fields("delta", delta));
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
        self.emit_for(index, kind.done, |item| {
            let written = item[kind.parts][0]["text"].as_str();
            kind.fields("text", written.unwrap_or_default())
        });
        self.emit_for(
            index,
            kind.part_done,
            |item| json!({ kind.index: 0, "part": item[kind.parts][0] }),
        );
        self.end_item(index);
    }

    fn add_call(&mut self, call: Value) {
        let index = self.add_item(call);
        self.emit_for(index, "response.mcp_call.in_progress", |_| json!({}));
    }

    fn call_ready(&mut self, id: &str, input: &str, action: &Value) {
        if let Some(index) = self.find(id) {
            let call = &mut self.response.output[index];
            call["arguments"] = json!(input);
            call["action"] = action.clone();
            self.emit_for(
                index,
                "response.mcp_call_arguments.done",
                |_| json!({ "arguments": input, "action": action }),
            );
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
        self.emit_for(index, event, |_| json!({}));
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
        let mut open = self.open.iter().rev();
        let index = open.find(|index| self.response.output[**index]["id"] == id);
        index.copied()
    }

    /// Returns its place in the output.
    pub fn add_item(&mut self, item: Value) -> usize {
        let index = self.response.output.len();
        if is_open(&item) {
            self.open.push(index);
        }
        self.response.output.push(item);
        self.touch(index);
        self.emit(
            "response.output_item.added",
            |response| json!({ "output_index": index, "item": response.output[index] }),
        );
        index
    }

    /// Puts an item in front of the one before it.
    pub fn move_up(&mut self, index: usize) {
        self.response.output.swap(index - 1, index);
        for place in &mut self.open {
            *place = match *place {
                place if place == index => index - 1,
                place if place == index - 1 => index,
                place => place,
            };
        }
    }

    fn end_item(&mut self, index: usize) {
        self.open.retain(|open| *open != index);
        let item = &mut self.response.output[index];
        if let Some(action) = item.get_mut("action").and_then(Value::as_object_mut) {
            action.remove("started_at"); // It doesn't run any longer.
        }
        self.touch(index);
        self.emit(
            "response.output_item.done",
            |response| json!({ "output_index": index, "item": response.output[index] }),
        );
        self.changed = true;
    }

    /// An event that carries the whole response.
    fn announce(&mut self, kind: &'static str) {
        self.emit(kind, |response| json!({ "response": response.to_json() }));
        self.changed = true;
    }

    fn touch(&mut self, index: usize) {
        if self.live.is_some() {
            self.touched.insert(index);
        }
    }

    /// An event about one item, for what is new in it.
    fn emit_for(&mut self, index: usize, kind: &'static str, fields: impl FnOnce(&Value) -> Value) {
        self.touch(index);
        self.emit(kind, |response| {
            let item = &response.output[index];
            let mut fields = fields(item);
            fields["item_id"] = item["id"].clone();
            fields["output_index"] = json!(index);
            fields
        });
    }

    /// `fields` is only asked for if somebody follows.
    fn emit(&mut self, kind: &'static str, fields: impl FnOnce(&Response) -> Value) {
        if self.live.is_some() {
            let fields = fields(&self.response);
            self.events.push(Event::new(kind, self.count, fields));
            self.count += 1;
        }
    }
}

/// What a response ends with if the agent asks for something.
pub fn request(ask: &Ask, agent: &str) -> Value {
    let mut item = match &ask.wants {
        Wants::Permission { always, .. } => json!({
            "id": ask.id,
            "type": "mcp_approval_request",
            "server_label": agent,
            "always": always,
        }),
        Wants::Choice | Wants::Output => json!({
            "id": ask.id,
            "type": "function_call",
            "status": "completed",
            "call_id": ask.id,
        }),
    };
    item["name"] = json!(function(ask));
    item["action"] = json!(ask.action);
    item["arguments"] = json!(ask.input);
    item["mcp_call_id"] = json!(ask.call);
    item
}

/// What it asks for: a tool of its own, or a function that the client is to do.
fn function(ask: &Ask) -> &str {
    match ask.wants {
        Wants::Choice => Request::ASK_USER,
        _ => &ask.tool,
    }
}

fn is_open(item: &Value) -> bool {
    item["status"] == "in_progress"
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().to_owned()
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::{super::agent::Action, *};

    fn writer() -> (Writer, Arc<Live>) {
        let live = Live::new("resp", "conv");
        let writer = Writer::new(Response::new("resp", "agent", "conv"), live.clone());
        (writer, live)
    }

    fn call(id: &str) -> [Step; 2] {
        let (id, action) = (id.to_owned(), Action::default());
        let begun = Step::Call {
            id: id.clone(),
            name: "run".into(),
            action: action.clone(),
        };
        let ready = Step::CallReady {
            id,
            input: "{}".into(),
            action,
        };
        [begun, ready]
    }

    #[test]
    fn clients_see_all_that_is_new_in_a_response() {
        let (mut writer, live) = writer();
        let (id, delta) = ("text".to_owned(), scenario()["work.answer"].to_owned());
        let mut steps = Vec::from(call("one"));
        steps.extend(call("two"));
        steps.push(Step::CallDone {
            id: "two".into(),
            output: scenario()["work.finished"].to_owned(),
            failed: false,
        });
        steps.push(Step::Text {
            id: id.clone(),
            delta,
        });
        steps.push(Step::TextDone { id });
        steps.push(Step::CallSkipped { id: "one".into() });
        for step in steps {
            let ends = matches!(
                step,
                Step::CallDone { .. } | Step::TextDone { .. } | Step::CallSkipped { .. }
            );
            writer.write(step);
            writer.publish();
            if ends {
                assert_eq!(live.body(), writer.response.to_json());
            }
        }
        writer.end(Status::Completed);
        writer.publish();
        assert_eq!(live.body(), writer.response.to_json());
        assert_eq!(live.body()["output"].as_array().unwrap().len(), 3);
    }

    #[test]
    fn a_thought_and_an_answer_with_one_id_are_both_kept() {
        let (mut writer, _) = writer();
        let s = scenario();
        let (thought, answer) = (&s["work.thought"], &s["work.answer"]);
        let id = || "same".to_owned();
        writer.write(Step::Thinking {
            id: id(),
            delta: thought.to_owned(),
        });
        writer.write(Step::Text {
            id: id(),
            delta: answer.to_owned(),
        });
        writer.end(Status::Completed);
        let output = &writer.response.output;
        assert_eq!(output[0]["summary"][0]["text"], *thought);
        assert_eq!(output[1]["content"][0]["text"], *answer);
    }
}
