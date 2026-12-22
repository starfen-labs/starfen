//! `/v1/responses`, as OpenAI defines it. The model is an agent.

use std::{convert::Infallible, sync::Arc};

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
};
use crate::{
    objects::{Invalid, Item, Metadata},
    working::{Live, Request, Working},
};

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
        let is_known =
            |tool: &Value| tool["type"] == "function" && tool["name"] == Request::ASK_USER;
        if !tools.iter().all(is_known) {
            let name = Request::ASK_USER;
            let message =
                format!("Agents bring their own tools. A client can only offer '{name}'.");
            return Err(Invalid::new("tools", message));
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
            can_choose: !tools.is_empty(),
            is_aside: self.store == Some(false),
        })
    }
}

pub async fn create(
    State(working): State<Arc<Working>>,
    Body(body): Body<Create>,
) -> Result<Response> {
    let stream = body.stream == Some(true);
    let request = body.check()?;
    let live = working.respond(&request)?;
    // Without `background`, the work belongs to this connection, and stops when the client leaves.
    let leash = (!request.background).then(|| Leash(working, live.clone()));
    if stream {
        return Ok(follow(live, None, leash));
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
) -> Result<Response> {
    let live = find(&working, &id)?;
    if query.stream == Some(true) {
        return Ok(follow(live, query.starting_after, None));
    }
    Ok(Json(live.body()).into_response())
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

/// Send the events of a response as they happen. `leash` lasts as long as the connection.
fn follow(live: Arc<Live>, after: Option<u64>, leash: Option<Leash>) -> Response {
    let events = stream::unfold(
        (live.follow(after), leash),
        async |(mut follower, leash)| {
            let event = follower.next().await?;
            let event = Event::default().event(event.kind).data(&*event.data);
            Some((Ok::<_, Infallible>(event), (follower, leash)))
        },
    );
    let events = Sse::new(events).keep_alive(KeepAlive::default());
    events.into_response()
}

fn find(working: &Working, id: &str) -> Result<Arc<Live>> {
    let response = working.response(id);
    response.ok_or_else(|| Error::not_found(format!("No response found with id '{id}'.")))
}
