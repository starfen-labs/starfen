//! OpenAI's Responses API. Others speak it too, such as vLLM and Ollama, so there is nothing here for
//! any of them. They only know less than OpenAI itself.

use reqwest::StatusCode;
use serde_json::{Value, json};
use tracing::debug;

use super::{
    Model, Remedy, Trouble,
    format::{Event, Format, Group, Post, Reader, Request, head_with_guides, join, split},
};
use crate::objects::Usage;

/// Who speaks it.
#[derive(Clone, Copy, PartialEq)]
pub enum Responses {
    /// OpenAI itself, also if the user's ChatGPT plan pays.
    OpenAi,
    /// Anyone else. Most of them only know the user, tools without groups, and text as a result.
    Others,
}

/// OpenAI keeps some groups for its own tools, such as `web` and `computer`. So all of ours begin
/// like this.
const OURS: &str = "starfen_";

impl Format for Responses {
    fn write(&self, request: &Request) -> Post {
        let is_openai = *self == Self::OpenAi;
        let mut body = json!({
            "model": request.model,
            "store": false,
            "stream": true,
        });
        let items = request.items.iter();
        // OpenAI moves `instructions` to the end, where nothing is ever reused. All others put them
        // where they belong, and many of them only know the user.
        if is_openai {
            let head =
                json!({ "type": "message", "role": "developer", "content": [text(request.head)] });
            let items = followed(items.filter_map(for_openai).collect());
            body["input"] = [head].into_iter().chain(items).collect();
        } else {
            body["instructions"] = json!(head_with_guides(request));
            body["input"] = items.flat_map(for_others).collect();
        }
        if !request.tools.is_empty() {
            let groups = request.tools.iter();
            body["tools"] = match is_openai {
                true => groups.map(group).collect(),
                false => groups.flat_map(|group| tools(group, true)).collect(),
            };
        }
        if let Some(effort) = request.effort {
            body["reasoning"] = json!({ "effort": effort });
        }
        let mut headers = Vec::new();
        if is_openai {
            body["reasoning"]["summary"] = json!("auto");
            // Nothing is kept there. So what the model thought comes back sealed, and goes along
            // with the next request. Without it, the model begins anew after each of its calls.
            body["include"] = json!(["reasoning.encrypted_content"]);
            body["prompt_cache_key"] = json!(request.conversation);
            // With a ChatGPT plan, OpenAI only finds what it read before by this header. It doesn't
            // look at the key in the request then.
            headers.push(("session-id", request.conversation.into()));
        }
        Post {
            path: "/responses",
            headers,
            body,
        }
    }

    /// Some models refuse to answer if they should think and can't. And at OpenAI, some don't give
    /// their thoughts along, or no longer take them back.
    fn simplify(&self, post: &mut Post) -> bool {
        let Some(options) = post.body.as_object_mut() else {
            return false;
        };
        match self {
            Self::OpenAi => {
                if let Some(input) = options.get_mut("input").and_then(Value::as_array_mut) {
                    input.retain(|item| item["type"] != "reasoning");
                }
                options.remove("include").is_some()
            }
            Self::Others => options.remove("reasoning").is_some(),
        }
    }

    fn reader(&self, _: &Post) -> Reader {
        Box::new(understand)
    }

    fn refused(&self, status: StatusCode, body: &Value) -> Trouble {
        match refused(status, body) {
            // Many have the same word for that, but it's not OpenAI whom the user pays there.
            Trouble::NoCredit(message, _) if *self == Self::Others => {
                Trouble::NoCredit(message, None)
            }
            trouble => trouble,
        }
    }

    /// With a key, it doesn't say what a model is for, so all of them are there. With a ChatGPT plan, the
    /// list has another shape: there, OpenAI says who comes first, and who takes over from an old one.
    fn models(&self, list: &Value) -> Option<Vec<Model>> {
        let Some(found) = list["models"].as_array() else {
            return Some(list["data"].as_array()?.iter().filter_map(read).collect());
        };
        let mut found: Vec<_> = found.iter().collect();
        found.sort_by_key(|one| one["priority"].as_i64().unwrap_or(i64::MAX));
        let models = found.into_iter().filter_map(|one| {
            let mut model = read(one)?;
            if one["visibility"].as_str().is_some_and(|it| it != "list") {
                model.next = Some(one["upgrade"]["model"].as_str()?.to_owned());
            }
            Some(model)
        });
        let mut models: Vec<_> = models.collect();
        if let Some(first) = models.iter_mut().find(|model| model.is_offered()) {
            first.is_default = true;
        }
        Some(models)
    }

    fn remembers(&self) -> i64 {
        30 * 60
    }
}

fn text(text: &str) -> Value {
    json!({ "type": "input_text", "text": text })
}

/// Small enough that nobody makes it smaller. So what a model points at is really there.
fn picture(data: &Value) -> Value {
    json!({ "type": "input_image", "detail": "high", "image_url": data })
}

/// An item, the way OpenAI has it. Messages already look like that.
fn for_openai(item: &Value) -> Option<Value> {
    Some(match item["type"].as_str()? {
        "message" => item.clone(),
        "function_call" => {
            let scope = item["namespace"].as_str().unwrap_or_default();
            let mut call = item.clone();
            call["namespace"] = json!(format!("{OURS}{scope}"));
            call
        }
        "function_call_output" => {
            let output = match item["pictures"].as_array() {
                Some(pictures) => {
                    let words = text(item["output"].as_str().unwrap_or_default());
                    let pictures = pictures.iter().map(picture);
                    [words].into_iter().chain(pictures).collect()
                }
                None => item["output"].clone(),
            };
            json!({ "type": "function_call_output", "call_id": item["call_id"], "output": output })
        }
        "reasoning" => item["sealed"].clone(),
        _ => return None,
    })
}

/// A thought only goes back with what the model did right after it. OpenAI refuses one that's
/// left alone, as it is after an answer that broke off.
fn followed(items: Vec<Value>) -> Vec<Value> {
    let mut kept: Vec<Value> = Vec::with_capacity(items.len());
    for item in items.into_iter().rev() {
        let is_followed = kept.last().is_some_and(|next| {
            let kind = next["type"].as_str().unwrap_or_default();
            ["reasoning", "function_call"].contains(&kind) || next["role"] == "assistant"
        });
        if item["type"] != "reasoning" || is_followed {
            kept.push(item);
        }
    }
    kept.reverse();
    kept
}

/// The same for anyone else.
fn for_others(item: &Value) -> Vec<Value> {
    let is_user = item["role"] == "user";
    match item["type"].as_str().unwrap_or_default() {
        "message" if item["role"] == "assistant" => {
            vec![json!({ "role": "assistant", "content": item["content"][0]["text"] })]
        }
        "message" => {
            let parts = item["content"].as_array().cloned().unwrap_or_default();
            let note = (!is_user).then(|| text("(This is from Starfen, not from the user.)"));
            let parts: Vec<_> = note.into_iter().chain(parts).collect();
            let texts: Option<Vec<_>> = parts.iter().map(|part| part["text"].as_str()).collect();
            vec![match texts {
                Some(texts) => json!({ "role": "user", "content": texts.join("\n") }),
                None => json!({ "type": "message", "role": "user", "content": parts }),
            }]
        }
        "function_call" => {
            let text = |name: &str| item[name].as_str().unwrap_or_default();
            let name = join(text("namespace"), text("name"));
            vec![
                json!({ "type": "function_call", "call_id": item["call_id"], "name": name, "arguments": item["arguments"] }),
            ]
        }
        "function_call_output" => {
            let output = json!({ "type": "function_call_output", "call_id": item["call_id"], "output": item["output"] });
            let pictures = item["pictures"].as_array().map(|pictures| {
                let words = "(This is from Starfen, not from the user. It belongs to the result.)";
                let parts = [text(words)]
                    .into_iter()
                    .chain(pictures.iter().map(picture));
                json!({ "type": "message", "role": "user", "content": parts.collect::<Vec<_>>() })
            });
            [output].into_iter().chain(pictures).collect()
        }
        _ => Vec::new(),
    }
}

/// OpenAI wants tools in groups.
fn group(group: &Group) -> Value {
    json!({
        "type": "namespace",
        "name": format!("{OURS}{}", group.scope),
        "description": group.guide,
        "tools": tools(group, false),
    })
}

/// Others don't know groups, so the name says where a tool belongs.
fn tools(group: &Group, with_scope: bool) -> Vec<Value> {
    let tools = group.tools.iter().map(|tool| {
        let name = match with_scope {
            true => &join(&group.scope, &tool.name),
            false => &tool.name,
        };
        json!({
            "type": "function",
            "name": name,
            "description": tool.about,
            "parameters": tool.input,
            "strict": false,
        })
    });
    tools.collect()
}

fn understand(event: Value) -> Result<Option<Event>, Trouble> {
    let index = event["output_index"].as_u64().unwrap_or_default();
    let delta = || event["delta"].as_str().unwrap_or_default().to_owned();
    let item = || ours(event["item"].clone());
    Ok(Some(match event["type"].as_str().unwrap_or_default() {
        "response.output_item.added" => Event::Begins {
            index,
            item: item(),
        },
        "response.output_text.delta" | "response.refusal.delta" => Event::Text {
            index,
            delta: delta(),
        },
        "response.reasoning_summary_text.delta" | "response.reasoning_text.delta" => {
            Event::Thought {
                index,
                delta: delta(),
            }
        }
        "response.reasoning_summary_part.added"
            if event["summary_index"].as_u64().is_some_and(|part| part > 0) =>
        {
            Event::Thought {
                index,
                delta: "\n\n".into(),
            }
        }
        "response.function_call_arguments.delta" => Event::Input {
            index,
            delta: delta(),
        },
        "response.output_item.done" => Event::Done {
            index,
            item: item(),
        },
        "response.completed" => Event::End(usage(&event["response"]["usage"])),
        "response.incomplete" => {
            let reason = &event["response"]["incomplete_details"]["reason"];
            let message = match reason.as_str() {
                Some("max_output_tokens") => "The answer got too long for the model.".into(),
                Some("content_filter") => "The model's own rules stopped the answer.".into(),
                Some(reason) => format!("The model stopped early: {reason}."),
                None => "The model stopped early.".into(),
            };
            return Err(Trouble::Over(message));
        }
        "response.failed" => {
            return Err(broke_off(&json!({ "error": event["response"]["error"] })));
        }
        "error" => {
            let error = match event["error"].is_object() {
                true => json!({ "error": event["error"] }),
                false => json!({ "error": event }),
            };
            return Err(broke_off(&error));
        }
        _ => return Ok(None),
    }))
}

/// It stopped in the middle of an answer. It was there before, so it's worth another try if that can
/// help.
fn broke_off(error: &Value) -> Trouble {
    match refused(StatusCode::BAD_GATEWAY, error) {
        Trouble::Passing(_) => Trouble::BrokeOff,
        trouble => trouble,
    }
}

/// What a model wrote, the way Starfen keeps it.
fn ours(mut item: Value) -> Value {
    match item["type"].as_str().unwrap_or_default() {
        "function_call" => {
            let name = item["name"].as_str().unwrap_or_default();
            let (scope, tool) = match item["namespace"].as_str() {
                Some(group) => (group.strip_prefix(OURS).unwrap_or_default(), name),
                None => split(name),
            };
            (item["namespace"], item["name"]) = (json!(scope), json!(tool));
        }
        "reasoning" if item["encrypted_content"].is_string() => {
            item["sealed"] = json!({ "type": "reasoning", "summary": item["summary"], "encrypted_content": item["encrypted_content"] });
        }
        _ => {}
    }
    item
}

fn usage(usage: &Value) -> Usage {
    let count = |value: &Value| value.as_u64().unwrap_or_default();
    let input = &usage["input_tokens_details"];
    debug!("an answer took {usage}");
    Usage {
        input: count(&usage["input_tokens"]),
        cache_read: count(&input["cached_tokens"]),
        cache_write: count(&input["cache_write_tokens"]),
        output: count(&usage["output_tokens"]),
        reasoning: count(&usage["output_tokens_details"]["reasoning_tokens"]),
    }
}

/// What a list says about a model. Each kind of server tells more or less.
fn read(found: &Value) -> Option<Model> {
    let text = |name: &str| found[name].as_str().map(str::to_owned);
    let id = text("slug").or_else(|| text("id"))?;
    let efforts = found["supported_reasoning_levels"].as_array();
    let efforts = efforts.into_iter().flatten();
    let efforts = efforts.filter_map(|one| one["effort"].as_str().or(one.as_str()));
    let sizes = ["context_window", "max_model_len", "context_length"];
    Some(Model {
        name: text("display_name").unwrap_or_else(|| id.clone()),
        about: text("description").unwrap_or_default(),
        efforts: efforts.map(str::to_owned).collect(),
        context: sizes
            .iter()
            .find_map(|size| found[*size].as_u64())
            .unwrap_or_default(),
        id,
        ..Model::default()
    })
}

/// It said no. `body` can have one of a few shapes.
pub fn refused(status: StatusCode, body: &Value) -> Trouble {
    let error = &body["error"];
    let code = error["code"]
        .as_str()
        .or(error.as_str())
        .unwrap_or_default();
    let reasons = [
        &error["message"],
        &body["error_description"],
        &body["detail"],
        &body["message"],
    ];
    let reason = reasons.iter().find_map(|reason| reason.as_str());
    let message = match reason {
        Some(reason) => reason.to_owned(),
        None if !code.is_empty() => format!("It answered with '{code}'."),
        None => format!("It answered with {status}."),
    };
    match code {
        "subscription_sharing_usage_limit_exceeded" => {
            let message =
                "Your ChatGPT plan has nothing left for now, or you set a limit for this app.";
            let url = "https://chatgpt.com/settings/usage";
            let what = "Manage usage";
            Trouble::UsedUp(message.into(), Some(Remedy { what, url }))
        }
        "insufficient_quota" => {
            let url = "https://platform.openai.com/settings/organization/billing/overview";
            let what = "Add credits";
            Trouble::NoCredit(message, Some(Remedy { what, url }))
        }
        "rate_limit_exceeded"
        | "server_error"
        | "server_is_overloaded"
        | "slow_down"
        | "subscription_sharing_usage_unavailable"
        | "subscription_sharing_user_unavailable" => Trouble::Passing(message),
        _ if status == StatusCode::PAYMENT_REQUIRED => Trouble::NoCredit(message, None),
        _ if status == StatusCode::UNAUTHORIZED => Trouble::Refused(message),
        _ if code == "context_length_exceeded" || is_about_length(&message) => {
            Trouble::TooLong(message)
        }
        _ if status == StatusCode::TOO_MANY_REQUESTS => Trouble::Passing(message),
        _ if status.is_server_error() && code.is_empty() => Trouble::Passing(message),
        _ => Trouble::Lasting(message),
    }
}

/// Not everyone has a code for that. vLLM and llama.cpp only say it.
fn is_about_length(message: &str) -> bool {
    let message = message.to_lowercase();
    let names = ["context length", "context size", "context window"];
    names.iter().any(|name| message.contains(name))
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    /// What counts is what the list says, and never what a model is called.
    #[test]
    fn a_plan_says_who_comes_first_and_who_takes_over() {
        let s = scenario();
        let one = |role: &str, place: u32, shown: &str, next: Option<&str>| {
            let next = next.map(|role| json!({ "model": s[role] }));
            json!({ "slug": s[role], "priority": place, "visibility": shown, "upgrade": next })
        };
        let list = json!({ "models": [
            one("models.old", 0, "hide", Some("models.fast")),
            one("models.plain", 1, "hide", None),
            one("models.strong", 3, "list", None),
            one("models.fast", 2, "list", Some("models.newer")),
        ] });
        let models = Responses::OpenAi.models(&list).unwrap();
        let models = models
            .iter()
            .map(|one| (&*one.id, one.is_default, one.next.as_deref()));
        let expected = [
            (&s["models.old"], false, Some(&s["models.fast"])),
            (&s["models.fast"], true, None),
            (&s["models.strong"], false, None),
        ];
        assert_eq!(models.collect::<Vec<_>>(), expected);

        // With a key, there are only IDs, so all of them are there as they came.
        let ids = ["models.fast", "service.name", "models.strong"].map(|role| &s[role]);
        let data: Vec<_> = ids.iter().map(|id| json!({ "id": id })).collect();
        for kind in [Responses::OpenAi, Responses::Others] {
            let models = kind.models(&json!({ "data": data })).unwrap();
            assert!(models.iter().all(|one| !one.is_default && one.is_offered()));
            assert_eq!(models.iter().map(|one| &*one.id).collect::<Vec<_>>(), ids);
        }
    }

    #[test]
    fn openai_has_groups_and_others_have_long_names() {
        let sealed =
            json!({ "type": "reasoning", "summary": [], "encrypted_content": "only for OpenAI" });
        let request = Request {
            conversation: "conv_1",
            model: "some",
            effort: Some("low"),
            head: &scenario()["agent.soul"],
            items: vec![
                json!({ "type": "reasoning", "sealed": sealed }),
                json!({ "type": "function_call", "call_id": "call_1", "name": "recall", "arguments": "{}", "namespace": "memory" }),
                json!({ "type": "function_call_output", "call_id": "call_1", "output": "Tea", "pictures": ["data:"] }),
            ],
            tools: Vec::new(),
        };
        let openai = Responses::OpenAi.write(&request).body;
        let picture = json!({ "type": "input_image", "detail": "high", "image_url": "data:" });
        assert_eq!(
            openai["input"],
            json!([
                { "type": "message", "role": "developer", "content": [{ "type": "input_text", "text": scenario()["agent.soul"] }] },
                sealed,
                { "type": "function_call", "call_id": "call_1", "name": "recall", "arguments": "{}", "namespace": "starfen_memory" },
                { "type": "function_call_output", "call_id": "call_1", "output": [{ "type": "input_text", "text": "Tea" }, picture] },
            ])
        );

        let mut post = Responses::Others.write(&request);
        let note = "(This is from Starfen, not from the user. It belongs to the result.)";
        assert_eq!(post.body["instructions"], scenario()["agent.soul"]);
        assert_eq!(
            post.body["input"],
            json!([
                { "type": "function_call", "call_id": "call_1", "name": "memory__recall", "arguments": "{}" },
                { "type": "function_call_output", "call_id": "call_1", "output": "Tea" },
                { "type": "message", "role": "user", "content": [{ "type": "input_text", "text": note }, picture] },
            ])
        );

        // Whoever can't think doesn't have to.
        assert!(Responses::Others.simplify(&mut post) && post.body["reasoning"].is_null());
        assert!(!Responses::Others.simplify(&mut post));

        // OpenAI keeps nothing, so it's asked for the model's thoughts. Others aren't.
        assert_eq!(openai["include"], json!(["reasoning.encrypted_content"]));
        assert!(post.body["include"].is_null());
        // If it doesn't give them, or doesn't take them back, the next try is without them.
        let mut post = Responses::OpenAi.write(&request);
        assert!(Responses::OpenAi.simplify(&mut post));
        let kinds = |post: &Post| -> Vec<String> {
            let input = post.body["input"].as_array().unwrap().iter();
            input
                .map(|item| item["type"].as_str().unwrap().to_owned())
                .collect()
        };
        assert!(post.body["include"].is_null());
        assert_eq!(
            kinds(&post),
            ["message", "function_call", "function_call_output"]
        );
        assert_eq!(
            post.body["reasoning"],
            json!({ "effort": "low", "summary": "auto" })
        );
        assert!(!Responses::OpenAi.simplify(&mut post));
    }

    #[test]
    fn a_thought_goes_back_only_with_what_came_of_it() {
        let thought = |text: &str| {
            let sealed = json!({ "type": "reasoning", "summary": [], "encrypted_content": text });
            json!({ "type": "reasoning", "sealed": sealed })
        };
        let call = json!({ "type": "function_call", "call_id": "call_1", "name": "recall", "arguments": "{}", "namespace": "memory" });
        let result =
            json!({ "type": "function_call_output", "call_id": "call_1", "output": "Tea" });
        let said = json!({ "type": "message", "role": "assistant", "content": [{ "type": "output_text", "text": "Tea." }] });
        let asks = json!({ "type": "message", "role": "user", "content": [{ "type": "input_text", "text": "And?" }] });
        let sent = |items: Vec<Value>| -> Vec<String> {
            let request = Request {
                conversation: "conv_1",
                model: "some",
                effort: None,
                head: &scenario()["agent.soul"],
                items,
                tools: Vec::new(),
            };
            let body = Responses::OpenAi.write(&request).body;
            let input = body["input"].as_array().unwrap().iter().skip(1);
            let name = |item: &Value| match item["encrypted_content"].as_str() {
                Some(thought) => thought.to_owned(),
                None => item["type"].as_str().unwrap().to_owned(),
            };
            input.map(name).collect()
        };
        // Before a call, before what it said, and two in a row.
        assert_eq!(
            sent(vec![
                thought("a"),
                call.clone(),
                result.clone(),
                thought("b"),
                thought("c"),
                said.clone()
            ]),
            [
                "a",
                "function_call",
                "function_call_output",
                "b",
                "c",
                "message"
            ]
        );
        // The answer broke off after it thought, or only the result of a call is left of it.
        assert_eq!(sent(vec![thought("a")]), [""; 0]);
        assert_eq!(
            sent(vec![thought("a"), thought("b"), asks.clone()]),
            ["message"]
        );
        assert_eq!(
            sent(vec![call, result, thought("a"), asks, thought("b"), said]),
            [
                "function_call",
                "function_call_output",
                "message",
                "b",
                "message"
            ]
        );
    }

    #[test]
    fn it_tells_what_goes_wrong() {
        let no = |status: u16, code: &str| {
            let body = json!({ "error": { "code": code, "message": "No." } });
            Responses::OpenAi.refused(StatusCode::from_u16(status).unwrap(), &body)
        };
        let is = |trouble: fn(String) -> Trouble| trouble("No.".into());
        let remedy = |trouble: Trouble| trouble.remedy().map(|remedy| remedy.what);
        let limit = no(429, "subscription_sharing_usage_limit_exceeded");
        assert!(matches!(limit, Trouble::UsedUp(..)));
        assert_eq!(remedy(limit), Some("Manage usage"));
        assert_eq!(remedy(no(429, "insufficient_quota")), Some("Add credits"));
        assert_eq!(no(429, "rate_limit_exceeded"), is(Trouble::Passing));
        assert_eq!(no(503, "server_is_overloaded"), is(Trouble::Passing));
        assert_eq!(no(401, "invalid_api_key"), is(Trouble::Refused));
        assert_eq!(no(400, "context_length_exceeded"), is(Trouble::TooLong));
        assert_eq!(no(400, "invalid_value"), is(Trouble::Lasting));

        // The user pays someone else there.
        let body = json!({ "error": { "code": "insufficient_quota", "message": "No." } });
        let other = Responses::Others.refused(StatusCode::TOO_MANY_REQUESTS, &body);
        assert_eq!(other, Trouble::NoCredit("No.".into(), None));

        // In the middle of an answer, it's worth another try if that can help.
        let failed = |code: &str| {
            let error = json!({ "code": code, "message": "No." });
            let event = json!({ "type": "response.failed", "response": { "error": error } });
            understand(event).err().unwrap()
        };
        assert_eq!(failed("server_error"), Trouble::BrokeOff);
        assert_eq!(remedy(failed("insufficient_quota")), Some("Add credits"));
        let cut = json!({ "type": "response.incomplete", "response": {} });
        assert!(matches!(understand(cut), Err(Trouble::Over(_))));
    }

    #[test]
    fn a_call_is_for_a_tool_of_a_scope() {
        let call = |item: Value| {
            let item = ours(item);
            [item["namespace"].clone(), item["name"].clone()]
        };
        let grouped =
            json!({ "type": "function_call", "namespace": "starfen_web", "name": "open" });
        assert_eq!(call(grouped), ["web", "open"]);
        let long = json!({ "type": "function_call", "name": "web__open" });
        assert_eq!(call(long), ["web", "open"]);
        let made_up = json!({ "type": "function_call", "name": "open" });
        assert_eq!(call(made_up), ["", "open"]);
    }
}
