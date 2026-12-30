//! `/v1/responses`, as OpenAI defines it. The model is an agent.

use std::{borrow::Cow, convert::Infallible, sync::Arc};

use axum::{
    Json,
    extract::State,
    response::{
        IntoResponse, Response,
        sse::{Event, KeepAlive, Sse},
    },
};
use futures_util::stream;
use serde::Deserialize;
use serde_json::{Value, json};

use super::{
    Result,
    error::Error,
    extract::{Body, Path, Query},
    items::Omit,
};
use crate::{
    objects::{Invalid, Item, Metadata},
    working::{Live, Request, Working, agent::Function},
};

/// How many functions a client can offer, how long the name of one can be, and how many letters of
/// what it says about itself and of what it takes an agent gets.
const FUNCTIONS: usize = 64;
const NAME: usize = 48;
const ABOUT: usize = 4_000;
const INPUT: usize = 20_000;

#[derive(Deserialize)]
pub struct Create {
    model: String,
    input: Input,
    conversation: Option<Conversation>,
    previous_response_id: Option<String>,
    metadata: Option<Metadata>,
    stream: Option<bool>,
    background: Option<bool>,
    store: Option<bool>,
    instructions: Option<String>,
    text: Option<Value>,
    tools: Option<Vec<Value>>,
    reasoning: Option<Reasoning>,
}

#[derive(Deserialize)]
struct Reasoning {
    effort: Option<String>,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum Input {
    Text(String),
    Items(Vec<Value>),
}

#[derive(Deserialize)]
#[serde(untagged)]
enum Conversation {
    Id(String),
    Object { id: String },
}

impl Create {
    /// Agents choose their own settings, so most of OpenAI's options mean nothing here. But a
    /// client counts on these, so they can't be quietly ignored.
    fn check(self) -> Result<Request, Invalid> {
        if self.instructions.is_some_and(|text| !text.is_empty()) {
            let message = "Agents follow their own instructions, from files in their folders.";
            return Err(Invalid::new("instructions", message));
        }
        let format = self.text.as_ref().map(|text| &text["format"]["type"]);
        if format.is_some_and(|format| !format.is_null() && format != "text") {
            let message = "Agents can only answer in plain text.";
            return Err(Invalid::new("text", message));
        }
        let tools = self.tools.unwrap_or_default();
        if tools.len() > FUNCTIONS {
            let message = format!("A client can offer up to {FUNCTIONS} functions.");
            return Err(Invalid::new("tools", message));
        }
        let mut functions: Vec<Function> = Vec::with_capacity(tools.len());
        for tool in &tools {
            let function = function(tool)?;
            if functions.iter().any(|one| one.name == function.name) {
                let message = format!("'{}' is offered twice.", function.name);
                return Err(Invalid::new("tools", message));
            }
            functions.push(function);
        }
        let input = match self.input {
            Input::Text(text) => vec![json!({ "role": "user", "content": text })],
            Input::Items(items) => items,
        };
        Ok(Request {
            model: self.model,
            input: Item::check_all("input", input)?,
            conversation: self.conversation.map(|conversation| match conversation {
                Conversation::Id(id) | Conversation::Object { id } => id,
            }),
            previous: self.previous_response_id,
            background: self.background == Some(true),
            metadata: self.metadata.unwrap_or_default().check()?,
            effort: self.reasoning.and_then(|reasoning| reasoning.effort),
            functions,
            is_aside: self.store == Some(false),
        })
    }
}

/// Something a client does itself, as OpenAI writes a function. Agents bring all other tools.
fn function(tool: &Value) -> Result<Function, Invalid> {
    let invalid = |message: String| Err(Invalid::new("tools", message));
    if tool["type"] != "function" {
        let message = "Agents bring their own tools. A client can only offer functions that it \
                       does itself, each with 'type': 'function' and a 'name'.";
        return invalid(message.into());
    }
    let name = tool["name"].as_str().unwrap_or_default();
    let is_plain = |letter: char| letter.is_ascii_alphanumeric() || "_-".contains(letter);
    if name.is_empty() || name.len() > NAME || !name.chars().all(is_plain) {
        return invalid(format!(
            "A function's 'name' has up to {NAME} letters, digits, '_' and '-'."
        ));
    }
    let about = match &tool["description"] {
        Value::Null => String::new(),
        Value::String(about) => about.chars().take(ABOUT).collect(),
        _ => return invalid(format!("The 'description' of '{name}' has to be text.")),
    };
    let input = match &tool["parameters"] {
        Value::Null => json!({ "type": "object", "properties": {} }),
        input @ Value::Object(_) if input.to_string().len() <= INPUT => input.clone(),
        Value::Object(_) => {
            return invalid(format!("The 'parameters' of '{name}' are too long."));
        }
        _ => {
            return invalid(format!(
                "The 'parameters' of '{name}' have to be a JSON schema."
            ));
        }
    };
    Ok(Function {
        name: name.into(),
        about,
        input,
    })
}

pub async fn create(
    State(working): State<Arc<Working>>,
    Body(body): Body<Create>,
) -> Result<Response> {
    let stream = body.stream == Some(true);
    let request = body.check()?;
    working.make_way(&request).await?;
    let live = working.respond(&request)?;
    // Without `background`, the work belongs to this connection, and stops when the client leaves.
    let leash = (!request.background).then(|| Leash(working, live.clone()));
    if stream {
        return Ok(follow(live, None, leash, false));
    }
    if !request.background {
        live.ended().await;
    }
    Ok(Json(live.body()).into_response())
}

#[derive(Deserialize)]
pub struct Follow {
    stream: Option<bool>,
    starting_after: Option<u64>,
}

pub async fn retrieve(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
    Query(query): Query<Follow>,
    Query(omit): Query<Omit>,
) -> Result<Response> {
    let live = find(&working, &id)?;
    let is_light = omit.output()?;
    if query.stream == Some(true) {
        return Ok(follow(live, query.starting_after, None, is_light));
    }
    let mut body = live.body();
    if is_light {
        drop_outputs(&mut body);
    }
    Ok(Json(body).into_response())
}

/// Answers with the response as it ended. If it had already ended, nothing happens, unless the
/// agent is still waiting for the permission it asked for.
pub async fn cancel(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    let live = find(&working, &id)?;
    working.cancel(&live).await;
    Ok(Json(live.body()))
}

pub async fn delete(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    working.forget(&*find(&working, &id)?).await;
    Ok(Json(
        json!({ "id": id, "object": "response", "deleted": true }),
    ))
}

/// Stops an agent when the client that's waiting for it goes away.
struct Leash(Arc<Working>, Arc<Live>);

impl Drop for Leash {
    fn drop(&mut self) {
        // If the response has ended, the agent may be waiting for an answer. Leave that alone.
        if !self.1.has_ended() {
            self.0.leave(&self.1);
        }
    }
}

/// Send the events of a response as they happen. `leash` lasts as long as the connection. A light
/// stream goes without what the calls gave back.
fn follow(live: Arc<Live>, after: Option<u64>, leash: Option<Leash>, is_light: bool) -> Response {
    let events = stream::unfold(
        (live.follow(after), leash),
        move |(mut follower, leash)| async move {
            let event = follower.next().await?;
            let mut data = Cow::from(&*event.data);
            // Few events have any. In a text of someone's, a backslash is before each of these quotes.
            if is_light && data.contains(r#""output":""#) {
                data = without_output(&data).unwrap_or(data);
            }
            let event = Event::default().event(event.kind()).data(data);
            Some((Ok::<_, Infallible>(event), (follower, leash)))
        },
    );
    let events = Sse::new(events).keep_alive(KeepAlive::default());
    events.into_response()
}

/// An event with an item or the whole response in it, without what the calls gave back.
fn without_output(data: &str) -> Option<Cow<'static, str>> {
    let mut event: Value = serde_json::from_str(data).ok()?;
    event.get_mut("item").map(drop_output);
    event.get_mut("response").map(drop_outputs);
    Some(event.to_string().into())
}

fn drop_outputs(response: &mut Value) {
    let items = response.get_mut("output").and_then(Value::as_array_mut);
    items.into_iter().flatten().for_each(drop_output);
}

fn drop_output(item: &mut Value) {
    let mut light = Item::stored(item.take());
    light.drop_output();
    *item = light.into_body();
}

fn find(working: &Working, id: &str) -> Result<Arc<Live>> {
    let response = working.response(id);
    response.ok_or_else(|| Error::not_found(format!("No response found with id '{id}'.")))
}
