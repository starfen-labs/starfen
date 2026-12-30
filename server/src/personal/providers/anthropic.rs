//! Anthropic's Messages API, for Claude. One side of the conversation is what Claude wrote, and
//! the other all it read: what the user said, what came of its calls, and what Starfen says.

use std::{
    collections::BTreeSet,
    hash::{DefaultHasher, Hash, Hasher},
};

use reqwest::StatusCode;
use serde_json::{Value, json};
use tracing::debug;

use super::{
    Model, Remedy, Trouble,
    format::{Event, Format, Post, Reader, Request, head_with_guides, join, split},
};
use crate::objects::Usage;

pub struct Messages;

/// Whose side something is on.
const USER: &str = "user";
const MODEL: &str = "assistant";

/// How many tokens an answer can have, with all that Claude thinks for it. Every model can do that.
const MOST: u32 = 64_000;

/// How much a model can think, from little to much.
const EFFORTS: [&str; 5] = ["low", "medium", "high", "xhigh", "max"];

/// What comes from Starfen begins like this, because Claude only knows the user.
const NOTE: &str = "(This is from Starfen, not from the user.)";

/// Where the user can do something about these.
const CREDITS: Remedy = Remedy {
    what: "Add credits",
    url: "https://console.anthropic.com/settings/billing",
};
const LIMITS: Remedy = Remedy {
    what: "Manage usage",
    url: "https://console.anthropic.com/settings/limits",
};

/// Claude doesn't answer to its own words. They're the last ones if an answer broke off.
const GO_ON: &str = "Your answer broke off here. If there's more to do or to say, go on.";

impl Format for Messages {
    fn headers(&self) -> &'static [(&'static str, &'static str)] {
        &[("anthropic-version", "2026-10-21")]
    }

    /// Without a limit, it only has the first 20.
    fn list(&self) -> &'static str {
        "/models?limit=1000"
    }

    fn write(&self, request: &Request) -> Post {
        // It only remembers what it's told to: the head, and the conversation up to its end. An hour
        // costs a bit more than the usual five minutes, but people take longer than that.
        let remember = json!({ "type": "ephemeral", "ttl": "1h" });
        let head = head_with_guides(request);
        let mut body = json!({
            "model": request.model,
            "max_tokens": MOST,
            "stream": true,
            "cache_control": remember,
            "thinking": { "type": "adaptive", "display": "summarized" },
            "system": [{ "type": "text", "text": head, "cache_control": remember }],
        });
        if let Some(effort) = request.effort {
            body["output_config"] = json!({ "effort": effort });
        }
        let tools = request.tools.iter().flat_map(|group| {
            group.tools.iter().map(|tool| {
                json!({
                    "name": join(&group.scope, &tool.name),
                    "description": tool.about,
                    "input_schema": tool.input,
                    // Otherwise, nothing of an input comes before all of it is there.
                    "eager_input_streaming": true,
                })
            })
        });
        let tools: Vec<_> = tools.collect();
        let calls = request.items.iter();
        let calls = calls.filter(|item| item["type"] == "function_call");
        let used: BTreeSet<_> = calls.map(name).collect();
        if !tools.is_empty() {
            body["tools"] = json!(tools);
        } else if !used.is_empty() {
            // It can't use any now, but it has to know those that it used before.
            let used = used.iter();
            let used =
                used.map(|name| json!({ "name": name, "input_schema": { "type": "object" } }));
            body["tools"] = used.collect();
            body["tool_choice"] = json!({ "type": "none" });
        }
        body["messages"] = json!(messages(&request.items, Past::of(&body)));
        Post {
            path: "/messages",
            headers: Vec::new(),
            body,
        }
    }

    /// Older models can't decide by themselves how much to think. And if Claude doesn't take back
    /// what it thought before, it can do without that.
    fn simplify(&self, post: &mut Post) -> bool {
        let Some(body) = post.body.as_object_mut() else {
            return false;
        };
        let options = ["thinking", "output_config"].map(|name| body.remove(name));
        let messages = body.get_mut("messages").and_then(Value::as_array_mut);
        for message in messages.into_iter().flatten() {
            if let Some(content) = message["content"].as_array_mut() {
                let kinds = ["thinking", "redacted_thinking"];
                content.retain(|block| !kinds.iter().any(|kind| block["type"] == *kind));
            }
        }
        options.iter().any(Option::is_some)
    }

    fn reader(&self, post: &Post) -> Reader {
        let mut answer = Answer {
            past: Past::of(&post.body),
            block: Value::Null,
            written: String::new(),
            signature: String::new(),
            usage: json!({}),
        };
        Box::new(move |event| answer.read(&event))
    }

    /// It says what kind of error it is. If not, the answer is from someone on the way.
    fn refused(&self, status: StatusCode, body: &Value) -> Trouble {
        let error = &body["error"];
        let message = match error["message"].as_str() {
            Some(message) => message.to_owned(),
            None => format!("It answered with {status}."),
        };
        let kind = error["type"].as_str().unwrap_or(match status.as_u16() {
            401 => "authentication_error",
            402 => "billing_error",
            413 => "request_too_large",
            429 => "rate_limit_error",
            500.. => "api_error",
            _ => "",
        });
        let code = error["details"]["error_code"].as_str().unwrap_or_default();
        match kind {
            "authentication_error" => Trouble::Refused(message),
            "billing_error" => Trouble::NoCredit(message, Some(CREDITS)),
            "request_too_large" => Trouble::TooLong(message),
            // There's no other sign of these two.
            _ if message.contains("prompt is too long") => Trouble::TooLong(message),
            _ if message.contains("credit balance is too low") => {
                Trouble::NoCredit(message, Some(CREDITS))
            }
            // The user set that limit, and a few seconds don't change it.
            "rate_limit_error" if code.contains("spend_limit") => {
                Trouble::UsedUp(message, Some(LIMITS))
            }
            "rate_limit_error" | "overloaded_error" | "api_error" | "timeout_error" => {
                Trouble::Passing(message)
            }
            _ => Trouble::Lasting(message),
        }
    }

    /// The newest come first there, and nobody says which one to begin with.
    fn models(&self, list: &Value) -> Option<Vec<Model>> {
        let found = list["data"].as_array()?;
        let stays = |one: &&Value| one["lifecycle"].as_str().is_none_or(|it| it == "active");
        // The newest of the same line takes over from one that's on its way out.
        let next = |old: &Value| {
            let line = old["line"].as_str()?;
            let mut stay = found.iter().filter(stays);
            stay.find(|one| one["line"] == line)?["id"].as_str()
        };
        let models = found.iter().filter_map(|one| {
            let id = one["id"].as_str()?;
            let next = match stays(&one) {
                true => None,
                false => Some(next(one)?.to_owned()),
            };
            let known = &one["capabilities"]["effort"];
            let efforts = EFFORTS
                .iter()
                .filter(|effort| known[**effort]["supported"] == true);
            Some(Model {
                id: id.into(),
                name: one["display_name"].as_str().unwrap_or(id).into(),
                about: String::new(),
                efforts: efforts.map(|&effort| effort.into()).collect(),
                context: one["max_input_tokens"].as_u64().unwrap_or_default(),
                is_default: false,
                next,
            })
        });
        Some(models.collect())
    }

    fn remembers(&self) -> i64 {
        60 * 60
    }
}

/// Everything before a thought, as one number. If that changed, such as a picture gone or a
/// result cut, the thought stays out: Claude could refuse the whole conversation otherwise.
struct Past(DefaultHasher);

impl Past {
    /// What an answer to this comes after.
    fn of(body: &Value) -> Self {
        let mut past = Self(DefaultHasher::new());
        (&body["system"], &body["tools"]).hash(&mut past.0);
        for message in body["messages"].as_array().into_iter().flatten() {
            for block in message["content"].as_array().into_iter().flatten() {
                (message["role"].as_str(), block).hash(&mut past.0);
            }
        }
        past
    }

    /// Add what comes next. Returns it the way Claude reads it, or `None` if it has to stay out.
    fn then(&mut self, side: &str, block: Value) -> Option<Value> {
        let block = match &block["after"] {
            Value::Null => block,
            after if *after == self.0.finish() => block["block"].clone(),
            _ => return None,
        };
        (Some(side), &block).hash(&mut self.0);
        Some(block)
    }
}

/// The conversation, back and forth. `past` is what comes before it.
fn messages(items: &[Value], mut past: Past) -> Vec<Value> {
    let mut blocks: Vec<_> = items.iter().flat_map(blocks).collect();
    // What came of a call has to be the next thing that Claude reads. But something else can be in
    // between: news, or other calls if it was stopped before all of them were done.
    for at in (0..blocks.len()).rev() {
        let later = &mut blocks[at..];
        let Some(id) = later[0].1.get("id").cloned() else {
            continue;
        };
        let next = later.iter().position(|(side, _)| *side == USER);
        let result = later
            .iter()
            .position(|(_, block)| block["tool_use_id"] == id);
        if let (Some(next), Some(result)) = (next, result) {
            later[next..=result].rotate_right(1);
        }
    }
    // Claude doesn't take a thought that led to nothing.
    let mut next = USER;
    blocks.reverse();
    blocks.retain(|(side, block)| {
        let stays = block["after"].is_null() || next == MODEL;
        if stays {
            next = *side;
        }
        stays
    });
    blocks.reverse();
    if blocks.last().is_none_or(|(side, _)| *side == MODEL) {
        let text = format!("{NOTE}\n{GO_ON}");
        blocks.push((USER, json!({ "type": "text", "text": text })));
    }
    let turns = blocks.chunk_by_mut(|one, next| one.0 == next.0);
    let turns = turns.map(|turn| {
        let side = turn[0].0;
        let blocks = turn.iter_mut();
        let blocks = blocks.filter_map(|(side, block)| past.then(side, block.take()));
        json!({ "role": side, "content": blocks.collect::<Vec<_>>() })
    });
    turns.collect()
}

/// An item, the way Claude has it, and whose side it's on.
fn blocks(item: &Value) -> Vec<(&'static str, Value)> {
    let words = |name: &str| item[name].as_str().unwrap_or_default();
    match words("type") {
        "message" if words("role") == MODEL => {
            let text = item["content"][0]["text"].as_str().and_then(text);
            text.into_iter().map(|text| (MODEL, text)).collect()
        }
        "message" => {
            let note = json!({ "text": NOTE });
            let note = (words("role") != USER).then_some(&note);
            let parts = item["content"].as_array().into_iter().flatten();
            let parts: Vec<_> = note.into_iter().chain(parts).collect();
            // There would be nothing between two texts, not even a space. So they become one.
            let is_text = |part: &Value| part["text"].is_string();
            let parts = parts.chunk_by(|one, next| is_text(one) && is_text(next));
            parts
                .filter_map(of_user)
                .map(|block| (USER, block))
                .collect()
        }
        "function_call" => {
            let input = match serde_json::from_str(words("arguments")) {
                Ok(input @ Value::Object(_)) => input,
                _ if words("arguments").is_empty() => json!({}),
                _ => json!({ "INVALID_JSON": item["arguments"] }),
            };
            let id = plain(words("call_id"));
            let call = json!({ "type": "tool_use", "id": id, "name": name(item), "input": input });
            vec![(MODEL, call)]
        }
        "function_call_output" => {
            let mut result =
                json!({ "type": "tool_result", "tool_use_id": plain(words("call_id")) });
            let pictures = item["pictures"].as_array().into_iter().flatten();
            let pictures = pictures.filter_map(|picture| file("image", picture));
            let content: Vec<_> = text(words("output")).into_iter().chain(pictures).collect();
            if !content.is_empty() {
                result["content"] = json!(content);
            }
            vec![(USER, result)]
        }
        "reasoning" => vec![(MODEL, item["sealed"].clone())],
        _ => Vec::new(),
    }
}

/// A picture, a PDF, or some texts.
fn of_user(parts: &[&Value]) -> Option<Value> {
    let part = parts[0];
    match part["type"].as_str() {
        Some("input_image") => file("image", &part["image_url"]),
        Some("input_file") => {
            let mut pdf = file("document", &part["file_data"])?;
            let name = part["filename"].as_str().unwrap_or_default();
            if !name.is_empty() {
                pdf["title"] = json!(name.chars().take(500).collect::<String>());
            }
            Some(pdf)
        }
        _ => {
            let texts = parts.iter().filter_map(|part| part["text"].as_str());
            text(&texts.collect::<Vec<_>>().join("\n"))
        }
    }
}

/// `None` if there's nothing in it, because Claude refuses that.
fn text(text: &str) -> Option<Value> {
    (!text.trim().is_empty()).then(|| json!({ "type": "text", "text": text }))
}

/// All of a file is in its address.
fn file(kind: &str, address: &Value) -> Option<Value> {
    let (media_type, data) = address
        .as_str()?
        .strip_prefix("data:")?
        .split_once(";base64,")?;
    let source = json!({ "type": "base64", "media_type": media_type, "data": data });
    Some(json!({ "type": kind, "source": source }))
}

/// What the tool of a call is named.
fn name(call: &Value) -> String {
    let text = |name: &str| call[name].as_str().unwrap_or_default();
    plain(&join(text("namespace"), text("name")))
}

/// Other models may have other letters in the names of tools and calls. Claude refuses those.
fn plain(name: &str) -> String {
    let is_plain = |letter: char| letter.is_ascii_alphanumeric() || "_-".contains(letter);
    let letters = name.chars();
    letters
        .map(|letter| if is_plain(letter) { letter } else { '_' })
        .collect()
}

/// An answer, as far as it came. Claude writes one block after the other.
struct Answer {
    past: Past,
    /// The block that it's at, and what came for that so far.
    block: Value,
    written: String,
    signature: String,
    usage: Value,
}

impl Answer {
    fn read(&mut self, event: &Value) -> Result<Option<Event>, Trouble> {
        let index = event["index"].as_u64().unwrap_or_default();
        Ok(match event["type"].as_str().unwrap_or_default() {
            "message_start" => {
                self.count(&event["message"]["usage"]);
                None
            }
            "content_block_start" => {
                self.block = event["content_block"].clone();
                self.written.clear();
                self.signature.clear();
                self.item().map(|item| Event::Begins { index, item })
            }
            "content_block_delta" => self.write(index, &event["delta"]),
            "content_block_stop" => {
                let item = self.item();
                for (side, block) in item.iter().flat_map(blocks) {
                    self.past.then(side, block);
                }
                item.map(|item| Event::Done { index, item })
            }
            "message_delta" => {
                self.count(&event["usage"]);
                ended(&event["delta"])?;
                None
            }
            "message_stop" => Some(Event::End(self.usage())),
            // It was there before, so it's worth another try.
            "error" => {
                return Err(match Messages.refused(StatusCode::BAD_GATEWAY, event) {
                    Trouble::Passing(_) => Trouble::BrokeOff,
                    trouble => trouble,
                });
            }
            _ => None,
        })
    }

    /// The next piece of a block.
    fn write(&mut self, index: u64, delta: &Value) -> Option<Event> {
        let text = |name: &str| delta[name].as_str().filter(|text| !text.is_empty());
        let (delta, event): (_, fn(u64, String) -> Event) = match delta["type"].as_str()? {
            "text_delta" => (text("text")?, |index, delta| Event::Text { index, delta }),
            "thinking_delta" => (text("thinking")?, |index, delta| Event::Thought {
                index,
                delta,
            }),
            "input_json_delta" => (text("partial_json")?, |index, delta| Event::Input {
                index,
                delta,
            }),
            "signature_delta" => {
                self.signature.push_str(text("signature")?);
                return None;
            }
            _ => return None,
        };
        self.written.push_str(delta);
        Some(event(index, delta.into()))
    }

    /// The block, the way Starfen keeps it.
    fn item(&self) -> Option<Value> {
        let text = &*self.written;
        let mut block = self.block.clone();
        match block["type"].as_str()? {
            "text" => {
                let content = json!([{ "type": "output_text", "text": text }]);
                return Some(json!({ "type": "message", "role": MODEL, "content": content }));
            }
            "tool_use" => {
                let (scope, tool) = split(block["name"].as_str()?);
                let input = if text.is_empty() { "{}" } else { text };
                return Some(json!({
                    "type": "function_call",
                    "call_id": block["id"],
                    "namespace": scope,
                    "name": tool,
                    "arguments": input,
                }));
            }
            "thinking" => {
                block["thinking"] = json!(text);
                block["signature"] = json!(self.signature);
            }
            // All of it came at once, and nobody can read it.
            "redacted_thinking" => {}
            _ => return None,
        }
        let summary = json!([{ "type": "summary_text", "text": text }]);
        let sealed = json!({ "after": self.past.0.finish(), "block": block });
        Some(json!({ "type": "reasoning", "summary": summary, "sealed": sealed }))
    }

    /// It counts at the beginning and again at the end. What's missing then is still the same.
    fn count(&mut self, usage: &Value) {
        for (name, count) in usage.as_object().into_iter().flatten() {
            if !count.is_null() {
                self.usage[name] = count.clone();
            }
        }
    }

    fn usage(&self) -> Usage {
        let usage = &self.usage;
        let count = |value: &Value| value.as_u64().unwrap_or_default();
        debug!("an answer took {usage}");
        let cache_read = count(&usage["cache_read_input_tokens"]);
        let cache_write = count(&usage["cache_creation_input_tokens"]);
        Usage {
            // This is only the rest.
            input: count(&usage["input_tokens"]) + cache_read + cache_write,
            cache_read,
            cache_write,
            output: count(&usage["output_tokens"]),
            reasoning: count(&usage["output_tokens_details"]["thinking_tokens"]),
        }
    }
}

/// Whether an answer ended the way it should.
fn ended(delta: &Value) -> Result<(), Trouble> {
    let message = match delta["stop_reason"].as_str() {
        None | Some("end_turn" | "stop_sequence" | "tool_use") => return Ok(()),
        Some("max_tokens" | "model_context_window_exceeded") => {
            "The answer got too long for the model.".into()
        }
        Some("refusal") => match delta["stop_details"]["explanation"].as_str() {
            Some(why) => format!("The model's own rules stopped the answer. {why}"),
            None => "The model's own rules stopped the answer.".into(),
        },
        Some(reason) => format!("The model stopped early: {reason}."),
    };
    Err(Trouble::Over(message))
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    fn written(head: &str, items: Vec<Value>) -> Post {
        Messages.write(&Request {
            conversation: "conv_1",
            model: "some",
            effort: Some("low"),
            head,
            items,
            tools: Vec::new(),
        })
    }

    fn message(role: &str, parts: Value) -> Value {
        json!({ "type": "message", "role": role, "content": parts })
    }

    #[test]
    fn the_newest_of_a_line_takes_over_from_an_old_model() {
        let s = scenario();
        let one = |role: &str, line: &str, stage: &str| json!({ "id": s[role], "line": line, "lifecycle": stage });
        let list = json!({ "data": [
            one("anthropic.light", "a", "active"),
            one("anthropic.strong", "b", "active"),
            one("anthropic.before", "b", "active"),
            one("anthropic.old", "b", "deprecated"),
            one("anthropic.top", "c", "deprecated"),
        ] });
        let models = Messages.models(&list).unwrap();
        assert!(models.iter().all(|one| !one.is_default));
        let models = models.iter().map(|one| (&*one.id, one.next.as_deref()));
        let expected = [
            (&s["anthropic.light"], None),
            (&s["anthropic.strong"], None),
            (&s["anthropic.before"], None),
            (&s["anthropic.old"], Some(&s["anthropic.strong"])),
        ];
        assert_eq!(models.collect::<Vec<_>>(), expected);
    }

    #[test]
    fn a_conversation_goes_back_and_forth() {
        let s = scenario();
        let text = |text: &str| json!({ "type": "input_text", "text": text });
        let call = |id: &str, scope: &str, name: &str, input: &str| json!({ "type": "function_call", "call_id": id, "namespace": scope, "name": name, "arguments": input });
        let picture = json!({ "type": "input_image", "detail": "high", "image_url": "data:image/png;base64,AA==" });
        let pdf = json!({ "type": "input_file", "filename": s["files.tickets"], "file_data": "data:application/pdf;base64,AA==" });
        let items = vec![
            message("developer", json!([text(&s["chat.note"])])),
            message(
                "assistant",
                json!([{ "type": "output_text", "text": "Hello!" }]),
            ),
            message(
                "user",
                json!([text("[8:00]"), text("Look."), picture, pdf, text(" ")]),
            ),
            // Others have their own ways to write these.
            call("call:1", "memory", "read", ""),
            call("call:2", "", "web.open", "{\"url"),
            json!({ "type": "function_call_output", "call_id": "call:1", "output": "" }),
            message("developer", json!([text(&s["chat.other_note"])])),
            json!({ "type": "function_call_output", "call_id": "call:2", "output": "No.", "pictures": ["data:image/png;base64,AA=="] }),
            message(
                "assistant",
                json!([{ "type": "output_text", "text": s["chat.answer"] }]),
            ),
        ];
        let text = |text: &str| json!({ "type": "text", "text": text });
        let file = |kind: &str| json!({ "type": "base64", "media_type": kind, "data": "AA==" });
        let picture = json!({ "type": "image", "source": file("image/png") });
        let post = written(&s["agent.soul"], items);
        assert_eq!(
            post.body["messages"],
            json!([
                { "role": "user", "content": [text(&s.fill("(This is from Starfen, not from the user.)\n{chat.note}"))] },
                { "role": "assistant", "content": [text("Hello!")] },
                { "role": "user", "content": [
                    text("[8:00]\nLook."),
                    picture,
                    { "type": "document", "source": file("application/pdf"), "title": s["files.tickets"] },
                ] },
                { "role": "assistant", "content": [
                    { "type": "tool_use", "id": "call_1", "name": "memory__read", "input": {} },
                    { "type": "tool_use", "id": "call_2", "name": "web_open", "input": { "INVALID_JSON": "{\"url" } },
                ] },
                { "role": "user", "content": [
                    { "type": "tool_result", "tool_use_id": "call_1" },
                    { "type": "tool_result", "tool_use_id": "call_2", "content": [text("No."), picture] },
                    text(&s.fill("(This is from Starfen, not from the user.)\n{chat.other_note}")),
                ] },
                { "role": "assistant", "content": [text(&s["chat.answer"])] },
                { "role": "user", "content": [text("(This is from Starfen, not from the user.)\nYour answer broke off here. If there's more to do or to say, go on.")] },
            ])
        );
        let names = post.body["tools"].as_array().unwrap().iter();
        let names: Vec<_> = names.map(|tool| tool["name"].as_str().unwrap()).collect();
        assert_eq!(names, ["memory__read", "web_open"]);
    }

    #[test]
    fn a_thought_only_goes_back_to_where_it_came_from() {
        let said = |role: &str, text: &str| message(role, json!([{ "text": text }]));
        let s = scenario();
        let post = written(&s["agent.soul"], vec![said("user", "Tea?")]);
        let mut read = Messages.reader(&post);
        let block = json!({ "type": "thinking", "thinking": "", "signature": "" });
        let events = [
            json!({ "type": "content_block_start", "index": 0, "content_block": block }),
            json!({ "type": "content_block_delta", "index": 0, "delta": { "type": "thinking_delta", "thinking": "Green." } }),
            json!({ "type": "content_block_delta", "index": 0, "delta": { "type": "signature_delta", "signature": "abc" } }),
            json!({ "type": "content_block_stop", "index": 0 }),
        ];
        let events = events.into_iter().filter_map(|event| read(event).unwrap());
        let Some(Event::Done { item: thought, .. }) = events.last() else {
            panic!("it's never done")
        };
        let thoughts = |head: &str, items: &[&Value]| {
            let body = written(head, items.iter().map(|&item| item.clone()).collect()).body;
            let messages = body["messages"].as_array().unwrap().clone();
            let blocks = messages
                .iter()
                .flat_map(|one| one["content"].as_array().unwrap());
            let thoughts = blocks.filter(|block| block["type"] == "thinking");
            thoughts.cloned().collect::<Vec<_>>()
        };
        let (tea, coffee, yes) = (
            said("user", "Tea?"),
            said("user", "Coffee?"),
            said("assistant", "Yes."),
        );
        let whole = json!({ "type": "thinking", "thinking": "Green.", "signature": "abc" });
        assert_eq!(thoughts(&s["agent.soul"], &[&tea, &thought, &yes]), [whole]);
        assert!(thoughts(&s["agent.soul"], &[&coffee, &thought, &yes]).is_empty());
        assert!(thoughts(&s["agent.other_soul"], &[&tea, &thought, &yes]).is_empty());
        // Nothing came of it.
        assert!(thoughts(&s["agent.soul"], &[&tea, &thought, &coffee]).is_empty());

        let mut post = written(&s["agent.soul"], vec![tea, thought, yes]);
        assert!(Messages.simplify(&mut post) && post.body["output_config"].is_null());
        assert_eq!(
            post.body["messages"][1]["content"],
            json!([{ "type": "text", "text": "Yes." }])
        );
        assert!(!Messages.simplify(&mut post));
    }

    #[test]
    fn it_tells_what_goes_wrong() {
        let trouble = |status: u16, kind: &str, code: &str, message: &str| {
            let error =
                json!({ "type": kind, "message": message, "details": { "error_code": code } });
            Messages.refused(
                StatusCode::from_u16(status).unwrap(),
                &json!({ "error": error }),
            )
        };
        let no = || "No.".to_owned();
        let limit = "enforced_spend_limit_reached";
        for (found, expected) in [
            (
                trouble(401, "authentication_error", "", "No."),
                Trouble::Refused(no()),
            ),
            (
                trouble(400, "invalid_request_error", "", "No."),
                Trouble::Lasting(no()),
            ),
            (
                trouble(402, "billing_error", "", "No."),
                Trouble::NoCredit(no(), Some(CREDITS)),
            ),
            (
                trouble(413, "request_too_large", "", "No."),
                Trouble::TooLong(no()),
            ),
            (
                trouble(429, "rate_limit_error", "", "No."),
                Trouble::Passing(no()),
            ),
            (
                trouble(429, "rate_limit_error", limit, "No."),
                Trouble::UsedUp(no(), Some(LIMITS)),
            ),
            (
                trouble(529, "overloaded_error", "", "No."),
                Trouble::Passing(no()),
            ),
        ] {
            assert_eq!(found, expected);
        }
        let long = "prompt is too long: 1100000 tokens > 1000000 maximum";
        let found = trouble(400, "invalid_request_error", "", long);
        assert_eq!(found, Trouble::TooLong(long.into()));
        // Someone on the way says no.
        let found = Messages.refused(StatusCode::BAD_GATEWAY, &Value::Null);
        assert!(matches!(found, Trouble::Passing(_)));

        let mut read = Messages.reader(&written("", Vec::new()));
        let mut end = |reason: &str| {
            read(json!({ "type": "message_delta", "delta": { "stop_reason": reason } }))
        };
        assert!(end("end_turn").is_ok() && end("tool_use").is_ok());
        assert!(matches!(end("max_tokens"), Err(Trouble::Over(_))));
    }
}
