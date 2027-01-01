//! Makes steps out of what `claude` writes.

use std::collections::HashMap;

use serde_json::{Value, json};

use super::{info::limits, permissions, text, tools};
use crate::{
    objects::Usage,
    working::agent::{Compacted, Step, Task, TaskKind},
};

#[derive(Default)]
pub struct Reader {
    /// The ID of the newest message.
    message: String,
    is_streamed: bool,
    is_writing: bool,
    /// How many of its blocks came in one piece.
    blocks: u64,
    /// The calls in it that are being streamed, by their place.
    calls: HashMap<u64, Call>,
    /// Whether anything was said since the last result.
    spoke: bool,
    /// The ID of the summary it's working on.
    compacting: Option<String>,
    /// How many tokens it had in mind before and after that. The summary itself comes next.
    sizes: Option<(u64, u64)>,
}

struct Call {
    id: String,
    tool: String,
    input: String,
}

impl Reader {
    /// Whether a message is still being streamed.
    pub fn is_writing(&self) -> bool {
        self.is_writing
    }

    pub fn read(&mut self, line: &Value) -> Vec<Step> {
        // What a subagent does is part of the call that started it.
        if line["parent_tool_use_id"].is_string() {
            return Vec::new();
        }
        match line["type"].as_str() {
            Some("system") => self.system(line),
            // `/clear`. The next line has the ID of the new session.
            Some("conversation_reset") => vec![Step::Title(None)],
            Some("rate_limit_event") => vec![Step::Limits(limits(&line["rate_limit_info"]))],
            Some("stream_event") => self.stream(&line["event"]).into_iter().collect(),
            Some("assistant") => self.whole(&line["message"]),
            Some("user") => match self.sizes.take() {
                Some(sizes) => self.summary(sizes, &line["message"]),
                None => results(line),
            },
            Some("result") => self.end(line),
            _ => Vec::new(),
        }
    }

    /// What isn't part of the conversation itself.
    fn system(&mut self, line: &Value) -> Vec<Step> {
        match line["subtype"].as_str() {
            Some("init") => vec![Step::Session(Some(text(&line["session_id"])))],
            Some("session_title_changed") => vec![Step::Title(Some(text(&line["title"])))],
            Some("background_tasks_changed") => {
                let tasks = line["tasks"].as_array().into_iter().flatten();
                let tasks = tasks.map(|task| Task {
                    kind: kind(&task["task_type"]),
                    ..Task::new(text(&task["task_id"]), text(&task["description"]))
                });
                vec![Step::Background(tasks.collect())]
            }
            Some("status") => {
                if line["status"] == "compacting" {
                    // It says so again and again until it's done, each time with another ID.
                    if self.compacting.is_some() {
                        return Vec::new();
                    }
                    let id = text(&line["uuid"]);
                    self.compacting = Some(id.clone());
                    return vec![Step::Began, Step::Compacting { id }];
                }
                if line["compact_result"] == "failed" {
                    let id = self.compacting.take();
                    return id
                        .map(|id| Step::Compacted { id, result: None })
                        .into_iter()
                        .collect();
                }
                let mode = line["permissionMode"].as_str().and_then(permissions);
                mode.map(Step::Permissions).into_iter().collect()
            }
            Some("compact_boundary") => {
                // The history spells it differently, and only has the end of it.
                let sizes = [&line["compact_metadata"], &line["compactMetadata"]];
                let size = |names: [&str; 2]| {
                    let mut places = sizes.iter().flat_map(|of| names.map(|name| &of[name]));
                    places.find_map(Value::as_u64).unwrap_or_default()
                };
                self.sizes = Some((
                    size(["pre_tokens", "preTokens"]),
                    size(["post_tokens", "postTokens"]),
                ));
                if self.compacting.is_some() {
                    return Vec::new();
                }
                let id = text(&line["uuid"]);
                self.compacting = Some(id.clone());
                vec![Step::Compacting { id }]
            }
            _ => Vec::new(),
        }
    }

    /// It tells itself what the conversation was about, in the user's name.
    fn summary(&mut self, (before, after): (u64, u64), message: &Value) -> Vec<Step> {
        let Some(id) = self.compacting.take() else {
            return Vec::new();
        };
        let result = Some(Compacted {
            before,
            after,
            summary: without_notes(&output(&message["content"])),
        });
        vec![Step::Compacted { id, result }]
    }

    /// These are the events of Anthropic's Messages API.
    fn stream(&mut self, event: &Value) -> Option<Step> {
        let place = event["index"].as_u64().unwrap_or_default();
        let (block, delta) = (&event["content_block"], &event["delta"]);
        match event["type"].as_str()? {
            "message_start" => {
                self.message = text(&event["message"]["id"]);
                self.is_streamed = true;
                self.is_writing = true;
                self.calls.clear();
                Some(Step::Began)
            }
            "message_stop" => {
                self.is_writing = false;
                None
            }
            "content_block_start" if block["type"] == "tool_use" => {
                let (id, tool) = (text(&block["id"]), text(&block["name"]));
                let call = Call {
                    id: id.clone(),
                    tool: tool.clone(),
                    input: String::new(),
                };
                self.calls.insert(place, call);
                begin(id, tool)
            }
            "content_block_delta" => match delta["type"].as_str()? {
                "text_delta" => {
                    self.spoke = true;
                    let (id, delta) = (self.id(place), text(&delta["text"]));
                    Some(Step::Text { id, delta })
                }
                "thinking_delta" => {
                    let (id, delta) = (self.id(place), text(&delta["thinking"]));
                    Some(Step::Thinking { id, delta })
                }
                "input_json_delta" => {
                    let call = self.calls.get_mut(&place)?;
                    let (id, delta) = (call.id.clone(), text(&delta["partial_json"]));
                    call.input.push_str(&delta);
                    Some(Step::CallInput { id, delta })
                }
                _ => None,
            },
            "content_block_stop" => Some(match self.calls.remove(&place) {
                None => Step::TextDone { id: self.id(place) },
                Some(Call { id, tool, input }) => {
                    let input = if input.is_empty() { "{}".into() } else { input };
                    ready(id, &tool, input)
                }
            }),
            _ => None,
        }
    }

    /// One or more complete blocks of a message. Usually they were already streamed, but not if
    /// streaming failed, and not in the history.
    fn whole(&mut self, message: &Value) -> Vec<Step> {
        // Synthetic messages repeat what `result` says.
        if message["model"] == "<synthetic>" {
            return Vec::new();
        }
        if message["id"] != self.message.as_str() {
            self.message = text(&message["id"]);
            self.is_streamed = false;
            self.is_writing = false;
            self.blocks = 0;
        }
        if self.is_streamed {
            return Vec::new();
        }
        let mut steps = vec![Step::Began];
        for block in message["content"].as_array().into_iter().flatten() {
            let id = self.id(self.blocks);
            self.blocks += 1;
            match block["type"].as_str() {
                Some("text") => {
                    self.spoke = true;
                    let delta = text(&block["text"]);
                    steps.push(Step::Text {
                        id: id.clone(),
                        delta,
                    });
                    steps.push(Step::TextDone { id });
                }
                Some("thinking") => {
                    let delta = text(&block["thinking"]);
                    steps.push(Step::Thinking {
                        id: id.clone(),
                        delta,
                    });
                    steps.push(Step::TextDone { id });
                }
                Some("tool_use") => {
                    let (id, tool) = (text(&block["id"]), text(&block["name"]));
                    let ready = ready(id.clone(), &tool, block["input"].to_string());
                    steps.extend(begin(id, tool));
                    steps.push(ready);
                }
                _ => {}
            }
        }
        steps
    }

    /// Blocks have no ID of their own, but their place in a message says which one it is.
    fn id(&self, place: u64) -> String {
        format!("{}_{place}", self.message)
    }

    fn end(&mut self, line: &Value) -> Vec<Step> {
        let spoke = std::mem::take(&mut self.spoke);
        self.is_writing = false;
        // A summary that was broken off doesn't come any more.
        (self.compacting, self.sizes) = (None, None);
        let said = line["result"].as_str().unwrap_or_default();
        if line["is_error"] == true {
            let error = line["errors"][0].as_str().unwrap_or(said);
            return vec![if error.starts_with("No conversation found") {
                Step::Lost
            } else if error.is_empty() {
                Step::Failed("Claude Code failed without saying why.".into())
            } else {
                Step::Failed(error.into())
            }];
        }
        let usage = &line["usage"];
        let count = |name: &str| usage[name].as_u64().unwrap_or_default();
        let cache_read = count("cache_read_input_tokens");
        let cache_write = count("cache_creation_input_tokens");
        let reasoning = &usage["output_tokens_details"]["thinking_tokens"];
        let finished = Step::Finished(Usage {
            input: count("input_tokens") + cache_read + cache_write,
            cache_read,
            cache_write,
            output: count("output_tokens"),
            reasoning: reasoning.as_u64().unwrap_or_default(),
        });
        // Its own commands, such as `/cost`, answer only here.
        if spoke || said.is_empty() {
            return vec![finished];
        }
        let (id, delta) = (text(&line["uuid"]), said.into());
        let done = Step::TextDone { id: id.clone() };
        vec![Step::Text { id, delta }, done, finished]
    }
}

/// Whether a task is a command or a helper, as far as its type says. A workflow is helpers too.
pub fn kind(task_type: &Value) -> Option<TaskKind> {
    match task_type.as_str()? {
        "local_bash" => Some(TaskKind::Command),
        "local_agent" | "remote_agent" | "local_workflow" => Some(TaskKind::Agent),
        _ => None,
    }
}

fn begin(id: String, tool: String) -> Option<Step> {
    let action = tools::action(&tool, &Value::Null);
    let call = Step::Call {
        id,
        name: tool,
        action,
    };
    (!matches!(&call, Step::Call { name, .. } if name == tools::HIDDEN)).then_some(call)
}

fn ready(id: String, tool: &str, input: String) -> Step {
    let action = tools::action(tool, &serde_json::from_str(&input).unwrap_or_default());
    Step::CallReady { id, input, action }
}

/// What came back from tools.
fn results(line: &Value) -> Vec<Step> {
    // What the user chose is also there in a form that is easy to read. The history spells it
    // differently.
    let details = [&line["tool_use_result"], &line["toolUseResult"]];
    let mut answers = details.iter().map(|details| &details["answers"]);
    let answers = answers.find(|answers| answers.is_object());

    let blocks = line["message"]["content"].as_array().into_iter().flatten();
    let results = blocks.filter(|block| block["type"] == "tool_result");
    results
        .map(|result| Step::CallDone {
            id: text(&result["tool_use_id"]),
            output: match answers {
                Some(answers) => json!({ "answers": answers }).to_string(),
                None => output(&result["content"]),
            },
            failed: result["is_error"] == true,
        })
        .collect()
}

/// Text, or a list of parts, where anything but text is only named.
fn output(content: &Value) -> String {
    let Some(parts) = content.as_array() else {
        return text(content);
    };
    let part = |part: &Value| match part["text"].as_str() {
        Some(text) => text.to_owned(),
        None => format!("[{}]", text(&part["type"])),
    };
    parts.iter().map(part).collect::<Vec<_>>().join("\n")
}

/// A text without the notes in it that are only for the model.
fn without_notes(text: &str) -> String {
    let mut parts = text.split("<system-reminder>");
    let mut plain = parts.next().unwrap_or_default().to_owned();
    for part in parts {
        let after = part.split_once("</system-reminder>");
        plain += after.map_or("", |(_, after)| after.trim_start());
    }
    plain
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::working::agent::{Action, Kind};

    fn event(event: Value) -> Value {
        json!({ "type": "stream_event", "event": event, "parent_tool_use_id": null })
    }

    fn text_step(id: &str, delta: &str) -> Step {
        let (id, delta) = (id.into(), delta.into());
        Step::Text { id, delta }
    }

    #[test]
    fn a_streamed_message_is_read_once() {
        let mut reader = Reader::default();
        let call = json!({ "type": "tool_use", "id": "toolu_1", "name": "Bash", "input": {} });
        let input = |text| json!({ "type": "input_json_delta", "partial_json": text });
        let said = json!({ "type": "text_delta", "text": "Hi" });
        let lines = [
            json!({ "type": "system", "subtype": "init", "session_id": "s1" }),
            event(json!({ "type": "message_start", "message": { "id": "msg_1" } })),
            event(
                json!({ "type": "content_block_start", "index": 0, "content_block": { "type": "text" } }),
            ),
            event(json!({ "type": "content_block_delta", "index": 0, "delta": said })),
            json!({ "type": "assistant", "message": { "id": "msg_1", "content": [{ "type": "text", "text": "Hi" }] } }),
            event(json!({ "type": "content_block_stop", "index": 0 })),
            event(json!({ "type": "content_block_start", "index": 1, "content_block": call })),
            event(
                json!({ "type": "content_block_delta", "index": 1, "delta": input("{\"command\":") }),
            ),
            event(json!({ "type": "content_block_delta", "index": 1, "delta": input("\"ls\"}") })),
            event(json!({ "type": "content_block_stop", "index": 1 })),
        ];
        let steps: Vec<_> = lines.iter().flat_map(|line| reader.read(line)).collect();
        assert!(reader.is_writing());
        reader.read(&event(json!({ "type": "message_stop" })));
        assert!(!reader.is_writing());

        let id = || "toolu_1".to_owned();
        let delta = |delta: &str| Step::CallInput {
            id: id(),
            delta: delta.into(),
        };
        let expected = [
            Step::Session(Some("s1".into())),
            Step::Began,
            text_step("msg_1_0", "Hi"),
            Step::TextDone {
                id: "msg_1_0".into(),
            },
            Step::Call {
                id: id(),
                name: "Bash".into(),
                action: Action::new(Kind::Execute, ""),
            },
            delta("{\"command\":"),
            delta("\"ls\"}"),
            Step::CallReady {
                id: id(),
                input: "{\"command\":\"ls\"}".into(),
                action: Action::new(Kind::Execute, "ls"),
            },
        ];
        assert_eq!(steps, expected);
    }

    #[test]
    fn a_message_in_pieces_has_the_same_ids() {
        let mut reader = Reader::default();
        let mut read = |block: Value| {
            let message = json!({ "id": "msg_2", "content": [block] });
            reader.read(&json!({ "type": "assistant", "message": message }))
        };
        read(json!({ "type": "thinking", "thinking": "Hmm" }));
        let steps = read(json!({ "type": "text", "text": "Hi" }));
        assert_eq!(steps[1], text_step("msg_2_1", "Hi"));
        let call = json!({ "type": "tool_use", "id": "toolu_1", "name": "Read", "input": { "file_path": "a" } });
        let (id, input) = ("toolu_1".into(), "{\"file_path\":\"a\"}".into());
        let action = Action::file(Kind::Read, "a".into());
        let ready = Step::CallReady { id, input, action };
        assert_eq!(read(call).pop(), Some(ready));
    }

    #[test]
    fn tools_answer_with_text_or_parts() {
        let answer = |content: Value| {
            let result = json!({ "type": "tool_result", "tool_use_id": "toolu_1", "content": content, "is_error": true });
            let line = json!({ "type": "user", "message": { "content": [result] } });
            match Reader::default().read(&line).remove(0) {
                Step::CallDone { output, failed, .. } if failed => output,
                step => panic!("{step:?}"),
            }
        };
        assert_eq!(answer(json!("no such file")), "no such file");
        let parts = json!([{ "type": "text", "text": "one" }, { "type": "image", "source": {} }]);
        assert_eq!(answer(parts), "one\n[image]");
    }

    #[test]
    fn subagents_stay_out_of_it() {
        let message = json!({ "id": "msg_3", "content": [{ "type": "text", "text": "Hi" }] });
        let line =
            json!({ "type": "assistant", "parent_tool_use_id": "toolu_1", "message": message });
        assert_eq!(Reader::default().read(&line), []);
    }

    #[test]
    fn it_sums_up_once_however_often_it_says_so() {
        let mut reader = Reader::default();
        let says = |id: &str| json!({ "type": "system", "subtype": "status", "status": "compacting", "uuid": id });
        let begun = |id: &str| [Step::Began, Step::Compacting { id: id.into() }];
        assert_eq!(reader.read(&says("c1")), begun("c1"));
        assert_eq!(reader.read(&says("c2")), []);
        // The user stopped it, and later it begins anew.
        reader.read(&json!({ "type": "result", "is_error": false, "result": "" }));
        assert_eq!(reader.read(&says("c3")), begun("c3"));
    }

    #[test]
    fn the_result_says_how_it_ended() {
        let end = |line: Value| Reader::default().read(&line);
        let usage = json!({
            "input_tokens": 3, "cache_read_input_tokens": 100, "cache_creation_input_tokens": 20,
            "output_tokens": 9, "output_tokens_details": { "thinking_tokens": 4 },
        });
        let cost = json!({ "type": "result", "is_error": false, "uuid": "u1", "result": "$1", "usage": usage });
        let expected = [
            text_step("u1", "$1"),
            Step::TextDone { id: "u1".into() },
            Step::Finished(Usage {
                input: 123,
                cache_read: 100,
                cache_write: 20,
                output: 9,
                reasoning: 4,
            }),
        ];
        assert_eq!(end(cost), expected);

        let lost = json!(["No conversation found with session ID: s1"]);
        let lost = json!({ "type": "result", "is_error": true, "errors": lost });
        assert_eq!(end(lost), [Step::Lost]);
        let failed = json!({ "type": "result", "is_error": true, "result": "Not signed in" });
        assert_eq!(end(failed), [Step::Failed("Not signed in".into())]);
    }
}
