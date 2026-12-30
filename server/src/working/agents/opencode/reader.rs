//! Makes steps out of what happens in a turn of OpenCode. The history has the same in it, only all of
//! that at once.

use std::{
    collections::{HashMap, HashSet},
    mem,
    path::PathBuf,
};

use serde_json::{Value, json};

use super::{list, text, tools::Call};
use crate::{
    objects::Usage,
    working::agent::{Action, Compacted, Step},
};

#[derive(Default)]
pub struct Reader {
    /// What the tools of the user's servers begin with.
    pub servers: Vec<String>,
    /// Where it works.
    folder: PathBuf,
    /// The calls that aren't done, also those of helpers.
    calls: HashMap<Place, Open>,
    /// The texts of which some came already.
    texts: HashSet<String>,
    /// It's summing up the conversation. This is the ID of that.
    compaction: Option<String>,
    usage: Usage,
    /// How many tokens it has in mind, and how many it had before it summed up the conversation.
    pub size: u64,
    size_before: u64,
}

/// The message and the number of a call. Only both together are unique.
pub type Place = (String, String);

#[derive(Default)]
struct Open {
    call: Call,
    /// What was passed on about it.
    told: Option<(String, Action)>,
}

impl Reader {
    pub fn new(folder: impl Into<PathBuf>) -> Self {
        Self {
            folder: folder.into(),
            ..Self::default()
        }
    }

    /// Something happened. `about` says more.
    pub fn read(&mut self, what: &str, about: &Value) -> Vec<Step> {
        match what {
            "session.text.delta" => self.add(about, false),
            "session.reasoning.delta" => self.add(about, true),
            "session.text.ended" => self.end_text(about, false),
            "session.reasoning.ended" => self.end_text(about, true),
            "session.step.ended" | "session.step.failed" => {
                self.count(&about["tokens"]);
                Vec::new()
            }
            "session.compaction.started" => {
                let id = match about["inputID"].as_str() {
                    Some(id) => id.to_owned(),
                    None => format!("compaction-{}", self.size),
                };
                self.begin_compaction(id)
            }
            "session.compaction.ended" => self.end_compaction(about, Some(&about["text"])),
            "session.compaction.failed" => self.end_compaction(about, None),
            _ => self.call(what, about),
        }
    }

    /// The same, but only for what a tool does. That's what a helper is seen to do, and asks about.
    pub fn follow(&mut self, what: &str, about: &Value) -> Vec<Step> {
        self.call(what, about)
    }

    fn call(&mut self, what: &str, about: &Value) -> Vec<Step> {
        let place = || place(&about["assistantMessageID"], &about["id"]);
        match what {
            "session.tool.input.started" => self.begin_call(place(), &text(&about["name"])),
            "session.tool.input.delta" => {
                let id = id(&place());
                let delta = text(&about["delta"]);
                vec![Step::CallInput { id, delta }]
            }
            "session.tool.called" => self.hear_input(&place(), &about["input"]),
            "session.tool.progress" => self.learn(&place(), &about["metadata"]),
            "session.tool.success" | "session.tool.failed" => self.end_call(&place(), about),
            _ => Vec::new(),
        }
    }

    /// It wrote a bit more of a text.
    fn add(&mut self, about: &Value, is_thought: bool) -> Vec<Step> {
        let (id, delta) = (text_id(about, is_thought), text(&about["delta"]));
        self.texts.insert(id.clone());
        vec![write(is_thought, id, delta)]
    }

    fn end_text(&mut self, about: &Value, is_thought: bool) -> Vec<Step> {
        let id = text_id(about, is_thought);
        let done = Step::TextDone { id: id.clone() };
        if self.texts.remove(&id) {
            return vec![done];
        }
        let text = text(&about["text"]);
        match text.trim().is_empty() {
            true => Vec::new(),
            false => vec![write(is_thought, id, text), done],
        }
    }

    fn begin_call(&mut self, place: Place, tool: &str) -> Vec<Step> {
        let call = Call {
            id: id(&place),
            tool: tool.to_owned(),
            folder: self.folder.clone(),
            ..Call::default()
        };
        let step = Step::Call {
            id: call.id.clone(),
            name: call.tool.clone(),
            action: call.action(&self.servers),
        };
        self.calls.insert(place, Open { call, told: None });
        vec![step]
    }

    fn hear_input(&mut self, place: &Place, input: &Value) -> Vec<Step> {
        // It may have begun before anybody listened.
        let mut steps = match self.calls.contains_key(place) {
            true => Vec::new(),
            false => self.begin_call(place.clone(), ""),
        };
        if let Some(open) = self.calls.get_mut(place) {
            open.call.input = input.clone();
        }
        steps.extend(self.ready(place));
        steps
    }

    /// OpenCode told more about a call, such as when it asked for something.
    pub fn learn(&mut self, place: &Place, details: &Value) -> Vec<Step> {
        let Some(open) = self.calls.get_mut(place) else {
            return Vec::new();
        };
        for (name, detail) in details.as_object().into_iter().flatten() {
            open.call.details.insert(name.clone(), detail.clone());
        }
        match open.told {
            Some(_) => self.ready(place).into_iter().collect(),
            // It didn't get that far yet.
            None => Vec::new(),
        }
    }

    /// `state` is how it ended.
    fn end_call(&mut self, place: &Place, state: &Value) -> Vec<Step> {
        let mut steps = self.learn(place, &state["metadata"]);
        let Some(Open { mut call, told }) = self.calls.remove(place) else {
            return steps;
        };
        let (output, failed) = call.result(state);
        if call.tool == "write" && !failed && !output.starts_with("Created") {
            // Only now it says that there was one before.
            call.details.insert("exists".into(), json!(true));
        }
        let told = told.map(|(_, action)| action);
        let action = call.action(&self.servers);
        if told.is_some_and(|told| told != action) {
            let (id, input) = (call.id.clone(), call.input.to_string());
            steps.push(Step::CallReady { id, input, action });
        }
        let id = call.id;
        steps.push(Step::CallDone { id, output, failed });
        steps
    }

    /// The call at a place.
    pub fn find(&self, place: &Place) -> Option<&Call> {
        Some(&self.calls.get(place)?.call)
    }

    /// A call is complete. This tells so only once, unless it looks different now.
    fn ready(&mut self, place: &Place) -> Option<Step> {
        let open = self.calls.get_mut(place)?;
        let now = (open.call.input.to_string(), open.call.action(&self.servers));
        if open.told.as_ref() == Some(&now) {
            return None;
        }
        open.told = Some(now.clone());
        let (input, action) = now;
        let id = open.call.id.clone();
        Some(Step::CallReady { id, input, action })
    }

    fn begin_compaction(&mut self, id: String) -> Vec<Step> {
        self.size_before = self.size;
        self.compaction = Some(id.clone());
        vec![Step::Compacting { id }]
    }

    fn end_compaction(&mut self, about: &Value, summary: Option<&Value>) -> Vec<Step> {
        self.count(&about["tokens"]);
        if summary.is_some() {
            // That's all that's left of the conversation.
            self.size = count(&about["tokens"], "output");
        } else {
            self.size = self.size_before;
        }
        let Some(id) = self.compaction.take() else {
            return Vec::new();
        };
        let result = summary.map(|summary| Compacted {
            before: self.size_before,
            after: self.size,
            summary: text(summary),
        });
        vec![Step::Compacted { id, result }]
    }

    /// A message from the history.
    pub fn recall(&mut self, message: &Value) -> Vec<Step> {
        let own = text(&message["id"]);
        match message["type"].as_str().unwrap_or_default() {
            "assistant" => {
                let mut steps = Vec::new();
                let (mut texts, mut thoughts) = (0, 0);
                for part in list(&message["content"]) {
                    match part["type"].as_str().unwrap_or_default() {
                        kind @ ("text" | "reasoning") => {
                            let is_thought = kind == "reasoning";
                            let number = if is_thought {
                                &mut thoughts
                            } else {
                                &mut texts
                            };
                            let about = json!({ "assistantMessageID": own, "ordinal": *number, "text": part["text"] });
                            *number += 1;
                            steps.extend(self.end_text(&about, is_thought));
                        }
                        "tool" => {
                            let place = (own.clone(), text(&part["id"]));
                            steps.extend(self.recall_call(place, part));
                        }
                        _ => {}
                    }
                }
                self.count(&message["tokens"]);
                steps
            }
            "shell" => {
                // The user ran that there.
                let output = message["output"]["output"].clone();
                let part = json!({ "name": "shell", "state": {
                    "status": if message["status"] == "running" { "running" } else { "completed" },
                    "input": { "command": message["command"] },
                    "content": [{ "text": output }],
                    "metadata": { "exit": message["exit"].as_i64().unwrap_or_default() },
                } });
                self.recall_call((own, "shell".into()), &part)
            }
            "compaction" => {
                let mut steps = self.begin_compaction(own);
                steps.extend(match message["status"].as_str() {
                    Some("completed") => self.end_compaction(message, Some(&message["summary"])),
                    Some("failed") => self.end_compaction(message, None),
                    _ => Vec::new(),
                });
                steps
            }
            _ => Vec::new(),
        }
    }

    fn recall_call(&mut self, place: Place, part: &Value) -> Vec<Step> {
        let state = &part["state"];
        let mut steps = self.begin_call(place.clone(), &text(&part["name"]));
        if state["status"] == "streaming" {
            return steps;
        }
        // All of it is known, so there's no need to tell it bit by bit.
        if let Some(open) = self.calls.get_mut(&place) {
            open.call.input = state["input"].clone();
            open.call.details = state["metadata"].as_object().cloned().unwrap_or_default();
        }
        steps.extend(self.ready(&place));
        if state["status"] == "completed" || state["status"] == "error" {
            steps.extend(self.end_call(&place, state));
        }
        steps
    }

    /// It used the model once more.
    fn count(&mut self, tokens: &Value) {
        if tokens.is_null() {
            return;
        }
        self.size = size(tokens);
        let cache = &tokens["cache"];
        let (cache_read, cache_write) = (count(cache, "read"), count(cache, "write"));
        let reasoning = count(tokens, "reasoning");
        self.usage.input += count(tokens, "input") + cache_read + cache_write;
        self.usage.cache_read += cache_read;
        self.usage.cache_write += cache_write;
        self.usage.output += count(tokens, "output") + reasoning;
        self.usage.reasoning += reasoning;
    }

    /// The turn is over. Returns what's left to say about it, and what it used.
    pub fn end(&mut self) -> (Option<Step>, Usage) {
        self.texts.clear();
        let compaction = self.compaction.take();
        let failed = compaction.map(|id| Step::Compacted { id, result: None });
        (failed, self.used())
    }

    /// What it used since the last time.
    pub fn used(&mut self) -> Usage {
        mem::take(&mut self.usage)
    }
}

fn write(is_thought: bool, id: String, delta: String) -> Step {
    match is_thought {
        true => Step::Thinking { id, delta },
        false => Step::Text { id, delta },
    }
}

/// OpenCode only numbers the texts of a message, and its thoughts too.
fn text_id(about: &Value, is_thought: bool) -> String {
    let kind = if is_thought { "thought" } else { "text" };
    let number = about["ordinal"].as_u64().unwrap_or_default();
    format!("{}-{kind}-{number}", text(&about["assistantMessageID"]))
}

fn place(message: &Value, call: &Value) -> Place {
    (text(message), text(call))
}

/// The call that a request belongs to.
pub fn asked(request: &Value) -> Place {
    let source = match &request["source"] {
        Value::Null => &request["metadata"]["tool"],
        source => source,
    };
    place(&source["messageID"], &source["id"])
}

/// What everybody else calls it.
pub fn id((message, call): &Place) -> String {
    format!("{message}-{call}")
}

fn count(tokens: &Value, name: &str) -> u64 {
    tokens[name].as_u64().unwrap_or_default()
}

/// How many tokens it had in mind when it was done with a message.
pub fn size(tokens: &Value) -> u64 {
    let own = ["input", "output", "reasoning"].map(|name| count(tokens, name));
    let cache = ["read", "write"].map(|name| count(&tokens["cache"], name));
    own.iter().chain(&cache).sum()
}
