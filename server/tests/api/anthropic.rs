//! A stand-in for Anthropic. Its model says what a test tells it, but only to requests that the
//! real Messages API would take.

use std::{
    collections::{HashMap, HashSet, VecDeque},
    sync::{Arc, Mutex},
};

use axum::{
    Json, Router,
    extract::State,
    http::{HeaderMap, StatusCode, header::CONTENT_TYPE},
    response::{IntoResponse, Response},
    routing::{get, post},
};
use base64::{Engine, prelude::BASE64_STANDARD as BASE64};
use scenarios::scenario;
use serde_json::{Value, json};

pub const KEY: &str = "sk-ant-test";

const EFFORTS: [&str; 5] = ["low", "medium", "high", "xhigh", "max"];

#[derive(Clone, Default)]
pub struct Anthropic(Arc<Shared>);

#[derive(Default)]
struct Shared {
    /// What each answer consists of. After the last one, it only says "Okay.".
    script: Mutex<VecDeque<Vec<Value>>>,
    asked: Mutex<Vec<Value>>,
    /// Everything it thought, by the signature of that.
    thoughts: Mutex<HashMap<String, Thought>>,
}

struct Thought {
    block: Value,
    model: Value,
    past: Past,
}

/// What came before something.
#[derive(Clone)]
struct Past {
    /// All of it except for thoughts.
    said: Vec<Value>,
    /// The signature of the last thought.
    thought: Option<String>,
}

impl Anthropic {
    pub fn router(&self) -> Router {
        Router::new()
            .route("/models", get(models))
            .route("/messages", post(answer))
            .with_state(self.0.clone())
    }

    /// What the model does each time it's asked.
    pub fn answers(&self, script: impl IntoIterator<Item = Vec<Value>>) {
        self.0.script.lock().unwrap().extend(script);
    }

    /// Everything that the model was asked, the oldest first.
    pub fn asked(&self) -> Vec<Value> {
        self.0.asked.lock().unwrap().clone()
    }
}

pub fn says(text: &str) -> Value {
    json!({ "type": "text", "text": text })
}

pub fn thinks(text: &str) -> Value {
    json!({ "type": "thinking", "thinking": text })
}

pub fn calls(scope: &str, tool: &str, input: Value) -> Value {
    json!({ "type": "tool_use", "name": format!("{scope}__{tool}"), "input": input })
}

/// It doesn't even begin to answer.
pub fn refuses(status: u16, kind: &str, message: &str) -> Vec<Value> {
    vec![json!({ "type": "refusal", "status": status, "error": error(kind, message) })]
}

/// Something goes wrong here, while it already answers.
pub fn fails(kind: &str, message: &str) -> Value {
    error(kind, message)
}

/// It ends here for another reason than usual.
pub fn ends(reason: &str, why: &str) -> Value {
    json!({ "type": "end", "stop_reason": reason, "stop_details": { "type": reason, "explanation": why } })
}

fn error(kind: &str, message: &str) -> Value {
    json!({ "type": "error", "error": { "type": kind, "message": message }, "request_id": "req_1" })
}

/// Who can't show a key, or doesn't say which version it speaks, gets nothing.
fn check_headers(headers: &HeaderMap) -> Result<(), Response> {
    assert_eq!(headers["anthropic-version"], "2026-10-21");
    if headers["authorization"] == format!("Bearer {KEY}") {
        return Ok(());
    }
    let error = error("authentication_error", "Invalid bearer token");
    Err((StatusCode::UNAUTHORIZED, Json(error)).into_response())
}

async fn models(headers: HeaderMap) -> Response {
    if let Err(no) = check_headers(&headers) {
        return no;
    }
    let can = |is: bool| json!({ "supported": is });
    let model = |role: &str, stage: &str| {
        let (id, name) = (
            &scenario()[&*format!("anthropic.{role}")],
            &scenario()[&*format!("anthropic.{role}_name")],
        );
        let line = id.split('-').nth(1).unwrap();
        let mut effort = json!({ "supported": true });
        for one in EFFORTS {
            effort[one] = can(one != "max" || line == "opus");
        }
        json!({ "type": "model", "id": id, "line": line, "display_name": name, "lifecycle": stage, "max_input_tokens": 1_000_000, "max_tokens": 128_000, "capabilities": { "effort": effort } })
    };
    // The newest ones come first.
    Json(json!({ "has_more": false, "data": [
        model("light", "active"),
        model("top", "active"),
        model("strong", "active"),
        model("before", "active"),
        model("old", "deprecated"),
    ] }))
    .into_response()
}

async fn answer(
    State(shared): State<Arc<Shared>>,
    headers: HeaderMap,
    Json(request): Json<Value>,
) -> Response {
    if let Err(no) = check_headers(&headers) {
        return no;
    }
    let past = check(&request, &shared.thoughts.lock().unwrap());
    let model = request["model"].clone();
    shared.asked.lock().unwrap().push(request);
    let script = shared.script.lock().unwrap().pop_front();
    let blocks = script.unwrap_or_else(|| vec![says("Okay.")]);
    if let Some(status) = blocks[0]["status"].as_u64() {
        let status = StatusCode::from_u16(status.try_into().unwrap()).unwrap();
        return (status, Json(blocks[0]["error"].clone())).into_response();
    }
    let events = events(blocks, &model, past, &shared);
    ([(CONTENT_TYPE, "text/event-stream")], events).into_response()
}

/// Panics if the real one would refuse this. Returns all that was said and thought.
fn check(request: &Value, thoughts: &HashMap<String, Thought>) -> Past {
    let fields = [
        "cache_control",
        "max_tokens",
        "messages",
        "model",
        "output_config",
        "stream",
        "system",
        "thinking",
        "tool_choice",
        "tools",
    ];
    has_only(request, &fields);
    assert_eq!(request["stream"], true);
    let most = request["max_tokens"].as_u64().unwrap();
    assert!((1..=64_000).contains(&most), "{most}");
    if let Some(thinking) = request.get("thinking") {
        assert_eq!(
            *thinking,
            json!({ "type": "adaptive", "display": "summarized" })
        );
    }
    if let Some(output) = request.get("output_config") {
        has_only(output, &["effort"]);
        assert!(EFFORTS.contains(&output["effort"].as_str().unwrap()));
    }
    // The newest ones don't let anyone else decide that they have to use a tool.
    let choice = request.get("tool_choice");
    assert!(choice.is_none_or(|choice| *choice == json!({ "type": "none" })));

    // Without these, it forgets everything at once.
    let hour = json!({ "type": "ephemeral", "ttl": "1h" });
    let system = request["system"].as_array().unwrap();
    assert_eq!(system.len(), 1);
    has_only(&system[0], &["type", "text", "cache_control"]);
    check_text(&system[0]);
    assert_eq!(
        (&request["cache_control"], &system[0]["cache_control"]),
        (&hour, &hour)
    );

    let mut names = HashSet::new();
    let tools = request["tools"].as_array();
    for tool in tools.into_iter().flatten() {
        let fields = [
            "name",
            "description",
            "input_schema",
            "eager_input_streaming",
        ];
        has_only(tool, &fields);
        let name = tool["name"].as_str().unwrap();
        assert!(is_plain(name) && name.len() <= 128, "{name}");
        assert!(names.insert(name), "{name} is there twice");
        let input = &tool["input_schema"];
        assert_eq!(input["type"], "object", "{tool}");
        for word in ["allOf", "anyOf", "oneOf"] {
            assert!(input.get(word).is_none(), "{tool}");
        }
    }

    let messages = request["messages"].as_array().unwrap();
    assert_eq!(
        messages.len() % 2,
        1,
        "the user begins, and is the last one"
    );
    let mut past = Past {
        said: vec![json!([system[0]["text"], tools])],
        thought: None,
    };
    let (mut ids, mut open) = (HashSet::new(), HashSet::new());
    for (number, message) in messages.iter().enumerate() {
        has_only(message, &["role", "content"]);
        let side = ["user", "assistant"][number % 2];
        assert_eq!(message["role"], side, "it goes back and forth");
        let content = message["content"].as_array().unwrap();
        let last = content.last().expect("a message without anything");
        assert!(!is_thought(last), "a thought that led to nothing");

        // Each call gets its result right away, before anything else.
        let is_result = |block: &&Value| block["type"] == "tool_result";
        if side == "user" {
            let results = content.iter().take_while(is_result);
            let results: Vec<_> = results.map(|one| text(one, "tool_use_id")).collect();
            assert_eq!(results.len(), open.len(), "{results:?} for {open:?}");
            assert!(results.iter().all(|id| open.remove(id)), "{results:?}");
            assert_eq!(content.iter().filter(is_result).count(), results.len());
        }
        for block in content {
            match (side, text(block, "type")) {
                (_, "text") => {
                    has_only(block, &["type", "text"]);
                    check_text(block);
                }
                ("user", "image" | "document") => check_file(block),
                ("user", "tool_result") => {
                    has_only(block, &["type", "tool_use_id", "content"]);
                    for part in block["content"].as_array().into_iter().flatten() {
                        match text(part, "type") {
                            "text" => check_text(part),
                            _ => check_file(part),
                        }
                    }
                }
                ("assistant", "tool_use") => {
                    has_only(block, &["type", "id", "name", "input"]);
                    let (id, name) = (text(block, "id"), text(block, "name"));
                    assert!(is_plain(id) && ids.insert(id) && open.insert(id), "{id}");
                    assert!((1..=200).contains(&name.len()), "{name}");
                    assert!(block["input"].is_object(), "{block}");
                    assert!(!names.is_empty(), "it doesn't know any tools");
                }
                ("assistant", "thinking" | "redacted_thinking") => {
                    let thought = thoughts.get(signature(block));
                    let thought = thought.expect("it never thought that");
                    assert_eq!(*block, thought.block, "that was a bit different");
                    assert_eq!(request["model"], thought.model);
                    assert!(
                        past.said == thought.past.said,
                        "something before this thought was different: {block}"
                    );
                    // Only the first one can be without those before it.
                    assert!(
                        past.thought.is_none() || past.thought == thought.past.thought,
                        "a thought before this one is missing: {block}"
                    );
                    past.thought = Some(signature(block).into());
                    continue;
                }
                (side, kind) => panic!("there's no {kind} on the side of the {side}"),
            }
            past.said.push(json!([side, block]));
        }
    }
    past
}

/// It refuses everything that it doesn't know.
fn has_only(value: &Value, names: &[&str]) {
    for name in value.as_object().unwrap().keys() {
        assert!(names.contains(&&**name), "what's {name}? {value:.500}");
    }
}

fn check_text(block: &Value) {
    assert!(!text(block, "text").trim().is_empty(), "an empty text");
}

fn check_file(block: &Value) {
    let source = &block["source"];
    has_only(source, &["type", "media_type", "data"]);
    assert_eq!(source["type"], "base64");
    let kinds: &[_] = match text(block, "type") {
        "image" => {
            has_only(block, &["type", "source"]);
            &["image/gif", "image/jpeg", "image/png", "image/webp"]
        }
        _ => {
            has_only(block, &["type", "source", "title"]);
            let title = block.get("title").map(|title| title.as_str().unwrap());
            assert!(title.is_none_or(|title| (1..=500).contains(&title.chars().count())));
            &["application/pdf"]
        }
    };
    assert!(kinds.contains(&text(source, "media_type")), "{source:.100}");
    assert!(!BASE64.decode(text(source, "data")).unwrap().is_empty());
}

fn is_plain(name: &str) -> bool {
    let mut letters = name.chars();
    !name.is_empty() && letters.all(|it| it.is_ascii_alphanumeric() || "_-".contains(it))
}

fn is_thought(block: &Value) -> bool {
    block["type"] == "thinking" || block["type"] == "redacted_thinking"
}

/// What shows that a thought is its own.
fn signature(block: &Value) -> &str {
    let names = ["signature", "data"];
    let found = names.iter().find_map(|name| block[*name].as_str());
    found.expect("a thought without a signature")
}

fn text<'a>(value: &'a Value, name: &str) -> &'a str {
    value[name].as_str().unwrap()
}

/// The events that make up an answer.
fn events(blocks: Vec<Value>, model: &Value, mut past: Past, shared: &Shared) -> String {
    let mut events = Vec::new();
    let mut tell = |event: Value| {
        events.push(format!(
            "event: {}\ndata: {event}\n\n",
            text(&event, "type")
        ));
    };
    let count = shared.asked.lock().unwrap().len();
    let usage = json!({ "input_tokens": 10, "cache_creation_input_tokens": 30, "cache_read_input_tokens": 60, "output_tokens": 1 });
    tell(json!({ "type": "message_start", "message": {
        "id": format!("msg_{count}"), "type": "message", "role": "assistant", "content": [],
        "model": model, "stop_reason": null, "stop_sequence": null, "usage": usage,
    } }));
    tell(json!({ "type": "ping" }));
    let uses_tools = blocks.iter().any(|block| block["type"] == "tool_use");
    let mut end = json!({ "stop_reason": if uses_tools { "tool_use" } else { "end_turn" }, "stop_sequence": null });
    for (index, mut block) in blocks.into_iter().enumerate() {
        match text(&block, "type") {
            "error" => {
                tell(block);
                return events.concat();
            }
            "end" => {
                for name in ["stop_reason", "stop_details"] {
                    end[name] = block[name].clone();
                }
                continue;
            }
            "tool_use" => block["id"] = json!(format!("toolu_{count}_{index}")),
            "thinking" => block["signature"] = json!(format!("signed_{count}_{index}")),
            "redacted_thinking" => block["data"] = json!(format!("hidden_{count}_{index}")),
            _ => {}
        }
        if is_thought(&block) {
            let signature = signature(&block).to_owned();
            let thought = Thought {
                block: block.clone(),
                model: model.clone(),
                past: past.clone(),
            };
            past.thought = Some(signature.clone());
            shared.thoughts.lock().unwrap().insert(signature, thought);
        } else {
            past.said.push(json!(["assistant", block]));
        }

        let mut begun = block.clone();
        let mut deltas = Vec::new();
        let mut pieces = |kind: &str, name: &str, text: &str| {
            let pieces = text.split_inclusive(' ');
            deltas.extend(pieces.map(|piece| json!({ "type": kind, name: piece })));
        };
        match text(&block, "type") {
            "text" => {
                begun["text"] = json!("");
                pieces("text_delta", "text", text(&block, "text"));
            }
            "thinking" => {
                (begun["thinking"], begun["signature"]) = (json!(""), json!(""));
                pieces("thinking_delta", "thinking", text(&block, "thinking"));
                pieces("signature_delta", "signature", text(&block, "signature"));
            }
            "tool_use" => {
                begun["input"] = json!({});
                deltas.push(json!({ "type": "input_json_delta", "partial_json": "" }));
                let input = match &block["input"] {
                    // Not everything that it writes is an input.
                    Value::String(broken) => broken.clone(),
                    input if *input == json!({}) => String::new(),
                    input => input.to_string(),
                };
                let letters: Vec<_> = input.chars().collect();
                let pieces = letters
                    .chunks(7)
                    .map(|some| some.iter().collect::<String>());
                deltas.extend(
                    pieces.map(|some| json!({ "type": "input_json_delta", "partial_json": some })),
                );
            }
            _ => {}
        }
        tell(json!({ "type": "content_block_start", "index": index, "content_block": begun }));
        for delta in deltas {
            tell(json!({ "type": "content_block_delta", "index": index, "delta": delta }));
        }
        tell(json!({ "type": "content_block_stop", "index": index }));
    }
    let usage = json!({ "input_tokens": null, "cache_read_input_tokens": null, "output_tokens": 20, "output_tokens_details": { "thinking_tokens": 5 } });
    tell(json!({ "type": "message_delta", "delta": end, "usage": usage }));
    tell(json!({ "type": "message_stop" }));
    events.concat()
}
