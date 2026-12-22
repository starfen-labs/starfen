//! Makes steps out of what happens in a turn of Codex. The history has the same items, only all at
//! once.

use std::{
    collections::{HashMap, HashSet},
    mem,
};

use serde_json::{Value, json};

use super::{text, tools};
use crate::{
    objects::Usage,
    working::agent::{Action, Ask, Compacted, Kind, Step},
};

#[derive(Default)]
pub struct Reader {
    /// The texts that came bit by bit.
    streamed: HashSet<String>,
    /// The calls that aren't done, the way they looked last.
    open: HashMap<String, Value>,
    /// What it wants to know once the turn is over.
    pub asks: Vec<Ask>,
    usage: Usage,
    /// How many tokens it has in mind, and how many it had before it summed up the conversation.
    pub size: u64,
    size_before: u64,
    /// How many times it wrote down what's left to do.
    lists: u64,
}

impl Reader {
    pub fn read(&mut self, method: &str, params: &Value) -> Vec<Step> {
        let item = &params["item"];
        let (id, delta) = (text(&params["itemId"]), text(&params["delta"]));
        match method {
            "item/started" => self.begin(item),
            "item/completed" => self.finish(item),
            "item/agentMessage/delta" => {
                self.streamed.insert(id.clone());
                vec![Step::Text { id, delta }]
            }
            "item/reasoning/summaryTextDelta" | "item/reasoning/textDelta" => {
                self.streamed.insert(id.clone());
                vec![Step::Thinking { id, delta }]
            }
            "item/reasoning/summaryPartAdded" if self.streamed.contains(&id) => {
                let delta = "\n\n".into();
                vec![Step::Thinking { id, delta }]
            }
            "item/fileChange/patchUpdated" => {
                let Some(mut item) = self.open.get(&id).cloned() else {
                    return Vec::new();
                };
                item["changes"] = params["changes"].clone();
                self.know(&item).into_iter().collect()
            }
            "turn/plan/updated" => self.list(params),
            _ => Vec::new(),
        }
    }

    fn begin(&mut self, item: &Value) -> Vec<Step> {
        let id = text(&item["id"]);
        if item["type"] == "contextCompaction" {
            self.open.insert(id.clone(), item.clone());
            self.size_before = self.size;
            return vec![Step::Compacting { id }];
        }
        let Some(call) = tools::call(item) else {
            return Vec::new();
        };
        self.open.insert(id.clone(), Value::Null);
        let (name, action) = (call.name, call.action);
        let mut steps = vec![Step::Call { id, name, action }];
        steps.extend(self.know(item));
        steps
    }

    /// The end of an item, or all of it at once.
    pub fn finish(&mut self, item: &Value) -> Vec<Step> {
        let id = text(&item["id"]);
        let was_streamed = self.streamed.remove(&id);
        let ask = tools::ask_later(item);
        let list = |name: &str| {
            let parts = item[name].as_array().into_iter().flatten().map(text);
            parts.collect::<Vec<_>>().join("\n\n")
        };
        let whole = |delta: String, step: fn(String, String) -> Step| {
            let done = Step::TextDone { id: id.clone() };
            match was_streamed || delta.is_empty() {
                true => vec![done],
                false => vec![step(id.clone(), delta), done],
            }
        };
        match item["type"].as_str() {
            Some("agentMessage") if ask.is_none() => {
                return whole(text(&item["text"]), |id, delta| Step::Text { id, delta });
            }
            Some("reasoning") => {
                let thought = match list("summary") {
                    summary if summary.is_empty() => list("content"),
                    summary => summary,
                };
                return whole(thought, |id, delta| Step::Thinking { id, delta });
            }
            _ => {}
        }
        let mut steps = if self.open.contains_key(&id) {
            Vec::new()
        } else {
            self.begin(item)
        };
        steps.extend(self.know(item));
        if self.open.remove(&id).is_none() {
            return Vec::new();
        }
        if item["type"] == "contextCompaction" {
            let result = Some(Compacted {
                before: self.size_before,
                after: self.size,
                summary: String::new(),
            });
            steps.push(Step::Compacted { id, result });
            return steps;
        }
        if let Some(ask) = ask {
            // It's only done once the user has answered.
            self.asks.push(ask);
            return steps;
        }
        let (output, failed) = tools::result(item);
        steps.push(Step::CallDone { id, output, failed });
        steps
    }

    /// Remember how a call looks now, and tell if that's new.
    fn know(&mut self, item: &Value) -> Option<Step> {
        let id = text(&item["id"]);
        let known = self.open.get_mut(&id)?;
        let before = tools::call(known).map(|call| call.input);
        let call = tools::call(item)?;
        *known = item.clone();
        (before.as_ref() != Some(&call.input)).then(|| Step::CallReady {
            id,
            input: call.input.to_string(),
            action: call.action,
        })
    }

    /// What it knows about a call that isn't done.
    pub fn open(&self, id: &str) -> Option<&Value> {
        self.open.get(id)
    }

    /// It wrote down what's left to do.
    fn list(&mut self, params: &Value) -> Vec<Step> {
        self.lists += 1;
        let id = format!("list-{}-{}", text(&params["turnId"]), self.lists);
        let steps = params["plan"].as_array().into_iter().flatten().map(|step| {
            let is_done = step["status"] == "completed";
            let mark = if is_done { "x" } else { " " };
            format!("- [{mark}] {}", text(&step["step"]))
        });
        let action = Action::new(Kind::Todo, steps.collect::<Vec<_>>().join("\n"));
        let input = json!({ "explanation": params["explanation"], "plan": params["plan"] });
        vec![
            Step::Call {
                id: id.clone(),
                name: "update_plan".into(),
                action: action.clone(),
            },
            Step::CallReady {
                id: id.clone(),
                input: input.to_string(),
                action,
            },
            Step::CallDone {
                id,
                output: String::new(),
                failed: false,
            },
        ]
    }

    /// It used the model once more.
    pub fn count(&mut self, usage: &Value) {
        let count = |name: &str| usage["last"][name].as_u64().unwrap_or_default();
        self.size = count("totalTokens");
        self.usage.input += count("inputTokens");
        self.usage.cache_read += count("cachedInputTokens");
        self.usage.cache_write += count("cacheWriteInputTokens");
        self.usage.output += count("outputTokens");
        self.usage.reasoning += count("reasoningOutputTokens");
    }

    /// What it used since the last time.
    pub fn used(&mut self) -> Usage {
        mem::take(&mut self.usage)
    }

    /// The turn is over. Returns what it used, and the calls that are still going on.
    pub fn end(&mut self) -> (Usage, Vec<String>) {
        self.streamed.clear();
        let open = mem::take(&mut self.open).into_keys().collect();
        (self.used(), open)
    }
}
