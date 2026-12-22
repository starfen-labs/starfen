//! `/v1/conversations`, as OpenAI defines it, plus two additions: listing them, and an `agent`
//! field that says what a Working Agent is doing there.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde::Deserialize;
use serde_json::{Value, json};

use super::{
    Result,
    error::Error,
    extract::{Body, Path, Query},
    paging::{self, Paging},
};
use crate::{
    objects::{Conversation, Invalid, Item, Metadata},
    store::{Listing, Store},
    working::Working,
};

#[derive(Deserialize)]
pub struct Create {
    metadata: Option<Metadata>,
    items: Option<Vec<Value>>,
}

#[derive(Deserialize)]
pub struct Update {
    metadata: Option<Metadata>,
}

/// What to add to a conversation, because it takes longer to find out.
#[derive(Deserialize)]
pub struct Include {
    /// OpenAI's SDKs write it as a list.
    #[serde(alias = "include[]")]
    include: Option<String>,
}

/// With an `agent` in its metadata, this also starts that agent.
pub async fn create(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Body(body): Body<Create>,
) -> Result<Json<Value>> {
    let mut metadata = body.metadata.unwrap_or_default().check()?;
    working.machine().begin(&mut metadata);
    let conversation = Conversation::new(metadata);
    let items = check_items(body.items.unwrap_or_default())?;
    if !items.is_empty() {
        check_is_ours(&conversation, "items")?;
    }
    working.check(&conversation)?;
    store.add_conversation(&conversation, &items)?;
    working.open(&conversation)?;
    Ok(Json(show(&working, &conversation, true)))
}

pub async fn list(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Query(paging): Query<Paging>,
) -> Result<Json<Value>> {
    let conversations = store.conversations(&paging.page()?)?;
    paging::list(conversations.map(|Listing { data, has_more }| {
        let data = data.iter().map(|found| show(&working, found, false));
        Listing {
            data: data.collect(),
            has_more,
        }
    }))
}

pub async fn retrieve(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
    Query(Include { include }): Query<Include>,
) -> Result<Json<Value>> {
    let conversation = find(&store, &id)?;
    match include.as_deref() {
        None => {}
        Some("agent.quota") => working.ask_quota(&conversation).await?,
        Some(_) => {
            let message = "The only thing to include is 'agent.quota'.";
            return Err(Invalid::new("include", message).into());
        }
    }
    Ok(Json(show(&working, &conversation, true)))
}

/// Also wakes up the agent, so that a client can have it ready before the user is done typing.
pub async fn update(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
    Body(body): Body<Update>,
) -> Result<Json<Value>> {
    let mut conversation = find(&store, &id)?;
    if let Some(metadata) = body.metadata {
        conversation.metadata = keep(&conversation.metadata, metadata.check()?);
        working.check(&conversation)?;
        let metadata = conversation.metadata;
        let changed = store.change_metadata(&id, |old| *old = keep(old, metadata))?;
        conversation = changed.ok_or_else(|| missing(&id))?;
    }
    working.open(&conversation)?;
    Ok(Json(show(&working, &conversation, true)))
}

/// Sends away its agent. The files it worked on stay where they are, and so does what the agent
/// itself remembers.
pub async fn delete(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    working.close(&id).await;
    if !store.delete_conversation(&id)? {
        return Err(missing(&id));
    }
    working.tidy(&id);
    Ok(Json(json!({
        "id": id,
        "object": "conversation.deleted",
        "deleted": true,
    })))
}

/// New metadata replaces the old, except for what ties a conversation to its agent. A client that
/// doesn't know about that can't lose it by accident.
fn keep(old: &Metadata, mut new: Metadata) -> Metadata {
    if let Some(agent) = old.get("agent") {
        new.set("agent", Some(agent));
        new.set("given_by", old.get("given_by"));
        if new.get("session").is_none() {
            new.set("session", old.get("session"));
        }
    }
    new
}

/// A conversation, with what its agent is doing.
pub fn show(working: &Working, conversation: &Conversation, with_info: bool) -> Value {
    let mut shown = json!(conversation);
    if let Some(agent) = working.view(conversation, with_info) {
        shown["agent"] = agent;
    }
    shown
}

/// Also used by `items`, whose addresses all start with a conversation.
pub fn find(store: &Store, id: &str) -> Result<Conversation> {
    store.conversation(id)?.ok_or_else(|| missing(id))
}

/// Check items that a client adds by hand.
pub fn check_items(items: Vec<Value>) -> Result<Vec<Item>> {
    if items.len() > Item::MAX_AT_ONCE {
        let message = format!("Add up to {} items at a time.", Item::MAX_AT_ONCE);
        return Err(Invalid::new("items", message).into());
    }
    Ok(Item::check_all("items", items)?)
}

/// A Working Agent keeps its conversations itself, so nobody else can edit what's in there.
pub fn check_is_ours(conversation: &Conversation, param: &'static str) -> Result<(), Invalid> {
    match conversation.metadata.get("agent") {
        None => Ok(()),
        Some(agent) => {
            let message = format!("{agent} keeps this conversation itself, so it can't be edited.");
            Err(Invalid::new(param, message))
        }
    }
}

fn missing(id: &str) -> Error {
    Error::not_found(format!("No conversation found with id '{id}'."))
}
