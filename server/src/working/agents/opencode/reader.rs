//! Makes steps out of what happens in a turn of OpenCode. The history has the same parts, only all
//! of them at once.

use std::{
    collections::{HashMap, HashSet},
    fs, mem,
};

use serde_json::Value;

use super::{
    list,
    rules::is_plan,
    text,
    tools::{Call, PLAN},
};
use crate::{
    objects::Usage,
    working::agent::{Compacted, Step},
};

#[derive(Default)]
pub struct Reader {
    /// What the tools of the user's servers begin with.
    pub servers: Vec<String>,
    /// Who wrote each of the messages in this turn.
    authors: HashMap<String, Author>,
    /// The message that it's still writing.
    current: Option<String>,
    /// The texts that aren't done.
    texts: HashMap<String, Text>,
    /// The calls that aren't done, also those of helpers, and the input that was passed on.
    calls: HashMap<Place, (Call, Option<String>)>,
    /// Those that are done. OpenCode may still change something about them later.
    done: HashSet<String>,
    /// What its plan says, as far as it's known.
    plan: String,
    /// It's summing up the conversation. This is the ID of that, and the summary.
    compaction: Option<(String, String)>,
    usage: Usage,
    /// How many tokens it has in mind, and how many it had before it summed up the conversation.
    pub size: u64,
    size_before: u64,
}

/// The message and the number of a call. Only both together are unique.
type Place = (String, String);

#[derive(Clone, Copy, PartialEq)]
enum Author {
    User,
    OpenCode,
    /// It sums up the conversation for itself.
    Summary,
}

#[derive(Default)]
struct Text {
    is_thought: bool,
    /// Whether some of it came already.
    was_streamed: bool,
}

impl Reader {
    /// The tools of the user's servers begin with one of these `prefixes`.
    pub fn new(prefixes: Vec<String>) -> Self {
        Self {
            servers: prefixes,
            ..Self::default()
        }
    }

    /// There's a message, or it's different now.
    pub fn begin(&mut self, message: &Value) {
        let id = text(&message["id"]);
        let author = match message["role"].as_str() {
            Some("user") => Author::User,
            _ if message["summary"] == true => Author::Summary,
            _ => Author::OpenCode,
        };
        if author != Author::User && message["time"]["completed"].is_null() {
            self.current = Some(id.clone());
        } else if self.current.as_ref() == Some(&id) {
            self.current = None;
        }
        self.authors.insert(id, author);
    }

    /// Whether the newest message isn't complete.
    pub fn is_writing(&self) -> bool {
        self.current.is_some()
    }

    /// A message is complete.
    pub fn finish(&mut self, message: &Value) -> Vec<Step> {
        if message["summary"] != true {
            return Vec::new();
        }
        let Some((id, summary)) = self.compaction.take() else {
            return Vec::new();
        };
        let result = message["error"].is_null().then_some(Compacted {
            before: self.size_before,
            after: self.size,
            summary,
        });
        vec![Step::Compacted { id, result }]
    }

    /// A part of a message is there, or it's different now.
    pub fn read(&mut self, part: &Value) -> Vec<Step> {
        let message = text(&part["messageID"]);
        let Some(author) = self.authors.get(&message) else {
            return Vec::new();
        };
        match (author, part["type"].as_str().unwrap_or_default()) {
            (Author::User, "compaction") => {
                let id = text(&part["id"]);
                self.size_before = self.size;
                self.compaction = Some((id.clone(), String::new()));
                vec![Step::Compacting { id }]
            }
            (Author::User, _) => Vec::new(),
            (Author::Summary, "text") => {
                if let Some((_, summary)) = &mut self.compaction {
                    *summary = text(&part["text"]);
                }
                Vec::new()
            }
            (author, "step-finish") => {
                self.size = size(&part["tokens"]);
                if *author == Author::Summary {
                    // That's all that's left of the conversation.
                    self.size = count(&part["tokens"], "output");
                }
                self.count(&part["tokens"]);
                Vec::new()
            }
            (Author::OpenCode, "text" | "reasoning") => self.text(part),
            (Author::OpenCode, "tool") => self.call(part),
            _ => Vec::new(),
        }
    }

    /// It wrote a bit more of a text.
    pub fn add(&mut self, id: &str, delta: &str) -> Vec<Step> {
        let Some(text) = self.texts.get_mut(id) else {
            return Vec::new();
        };
        text.was_streamed = true;
        vec![write(text.is_thought, id, delta)]
    }

    fn text(&mut self, part: &Value) -> Vec<Step> {
        let id = text(&part["id"]);
        let is_thought = part["type"] == "reasoning";
        if part["time"]["end"].is_null() {
            self.texts.entry(id).or_insert(Text {
                is_thought,
                was_streamed: false,
            });
            return Vec::new();
        }
        let known = self.texts.remove(&id).unwrap_or_default();
        let mut steps = Vec::new();
        if !known.was_streamed {
            steps.push(write(is_thought, &id, &text(&part["text"])));
        }
        steps.push(Step::TextDone { id });
        steps
    }

    fn call(&mut self, part: &Value) -> Vec<Step> {
        let (id, state) = (text(&part["id"]), &part["state"]);
        if self.done.contains(&id) {
            return Vec::new();
        }
        let at = place(part);
        let is_new = !self.calls.contains_key(&at);
        self.follow(part);
        let mut steps = Vec::new();
        if is_new && let Some((call, _)) = self.calls.get(&at) {
            steps.push(Step::Call {
                id: id.clone(),
                name: call.tool.clone(),
                action: call.action(&self.servers),
            });
        }
        if state["status"] != "pending" {
            steps.extend(self.ready(&at));
        }
        let is_done = state["status"] == "completed" || state["status"] == "error";
        if is_done && let Some((call, _)) = self.calls.remove(&at) {
            let (output, failed) = call.result(state);
            if !failed {
                self.remember_plan(&call);
            }
            self.done.insert(id.clone());
            steps.push(Step::CallDone { id, output, failed });
        }
        steps
    }

    /// Remember how a call looks now. That's all there is to do for one of a helper.
    pub fn follow(&mut self, part: &Value) {
        if part["type"] != "tool" {
            return;
        }
        let state = &part["state"];
        let (call, _) = self.calls.entry(place(part)).or_default();
        call.id = text(&part["id"]);
        call.tool = text(&part["tool"]);
        call.input = state["input"].clone();
        for (name, detail) in state["metadata"].as_object().into_iter().flatten() {
            call.details.insert(name.clone(), detail.clone());
        }
        if call.tool == PLAN {
            let plan = call.details.entry("plan");
            plan.or_insert_with(|| self.plan.clone().into());
        }
    }

    /// When it's done with its plan, it only tells where that is. So keep in mind what it wrote.
    fn remember_plan(&mut self, call: &Call) {
        let of = |name: &str| text(&call.input[name]);
        match call.tool.as_str() {
            "write" if is_plan(&of("filePath")) => self.plan = of("content"),
            "edit" if is_plan(&of("filePath")) => {
                let (old, new) = (of("oldString"), of("newString"));
                self.plan = self.plan.replacen(&old, &new, 1);
            }
            "apply_patch" => {
                let files = call.details.get("files").into_iter().flat_map(list);
                let mut paths = files.map(|file| text(&file["filePath"]));
                if let Some(path) = paths.find(|path| is_plan(path)) {
                    self.plan = fs::read_to_string(path).unwrap_or_default();
                }
            }
            _ => {}
        }
    }

    /// OpenCode told more about a call when it asked for something.
    pub fn learn(&mut self, request: &Value, details: &Value) -> Vec<Step> {
        let place = asked(request);
        let Some((call, passed_on)) = self.calls.get_mut(&place) else {
            return Vec::new();
        };
        for (name, detail) in details.as_object().into_iter().flatten() {
            call.details.insert(name.clone(), detail.clone());
        }
        match passed_on.take() {
            Some(_) => self.ready(&place).into_iter().collect(),
            // It didn't get that far yet.
            None => Vec::new(),
        }
    }

    /// The call that a request belongs to.
    pub fn find(&self, request: &Value) -> Option<&Call> {
        let (call, _) = self.calls.get(&asked(request))?;
        Some(call)
    }

    /// A call is complete. This tells so only once, unless it looks different now.
    fn ready(&mut self, place: &Place) -> Option<Step> {
        if !self.authors.contains_key(&place.0) {
            return None; // This is one of a helper.
        }
        let (call, passed_on) = self.calls.get_mut(place)?;
        let input = call.input.to_string();
        if passed_on.as_ref() == Some(&input) {
            return None;
        }
        *passed_on = Some(input.clone());
        Some(Step::CallReady {
            id: call.id.clone(),
            input,
            action: call.action(&self.servers),
        })
    }

    /// It used the model once more.
    fn count(&mut self, tokens: &Value) {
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
        let usage = self.used();
        self.authors.clear();
        self.texts.clear();
        self.calls.clear();
        self.current = None;
        let compaction = self.compaction.take();
        let failed = compaction.map(|(id, _)| Step::Compacted { id, result: None });
        (failed, usage)
    }

    /// What it used since the last time.
    pub fn used(&mut self) -> Usage {
        mem::take(&mut self.usage)
    }
}

fn write(is_thought: bool, id: &str, delta: &str) -> Step {
    let (id, delta) = (id.to_owned(), delta.to_owned());
    match is_thought {
        true => Step::Thinking { id, delta },
        false => Step::Text { id, delta },
    }
}

fn place(part: &Value) -> Place {
    (text(&part["messageID"]), text(&part["callID"]))
}

pub fn asked(request: &Value) -> Place {
    place(&request["tool"])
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
