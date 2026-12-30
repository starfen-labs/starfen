//! `/v1/conversations`, as OpenAI defines it, plus two additions: listing them, and an `agent`
//! field that says what a Working Agent is doing there.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::{
    Result,
    error::Error,
    extract::{Body, Path, Query},
    paging::{self, Entry, List, Paging},
};
use crate::{
    objects::{Conversation, Invalid, Item, Metadata},
    store::{Listing, Store},
    working::{Doing, Working},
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

/// A conversation, with what its agent is doing, and what that tells about itself.
#[derive(Serialize)]
pub struct Shown<A> {
    #[serde(flatten)]
    conversation: Conversation,
    #[serde(skip_serializing_if = "Option::is_none")]
    agent: Option<A>,
}

impl<A: Serialize> Entry for Shown<A> {
    fn id(&self) -> &str {
        &self.conversation.id
    }
}

/// With an `agent` in its metadata, this also starts that agent.
pub async fn create(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Body(body): Body<Create>,
) -> Result<Json<Shown<Value>>> {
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
    Ok(show(&working, conversation))
}

pub async fn list(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Query(paging): Query<Paging>,
) -> Result<Json<List<Shown<Doing>>>> {
    let page = paging.up_to(1_000)?;
    let version = working.version();
    let conversations = store.conversations(&page)?;
    let Json(mut list) = paging::list(conversations.map(|Listing { data, has_more }| {
        let agents = working.doing(&data);
        let data = data.into_iter().zip(agents);
        let data = data.map(|(conversation, agent)| Shown {
            conversation,
            agent,
        });
        Listing {
            data: data.collect(),
            has_more,
        }
    }))?;
    // If something changed while this read them, they are of no version.
    list.version = Some(version).filter(|version| *version == working.version());
    Ok(Json(list))
}

pub async fn retrieve(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
    Query(Include { include }): Query<Include>,
) -> Result<Json<Shown<Value>>> {
    let conversation = find(&store, &id)?;
    match include.as_deref() {
        None => {}
        Some("agent.quota") => working.ask_quota(&conversation).await?,
        Some(_) => {
            let message = "The only thing to include is 'agent.quota'.";
            return Err(Invalid::new("include", message).into());
        }
    }
    Ok(show(&working, conversation))
}

/// Also wakes up the agent, so that a client can have it ready before the user is done typing.
pub async fn update(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
    Body(body): Body<Update>,
) -> Result<Json<Shown<Value>>> {
    let mut conversation = find(&store, &id)?;
    let called = conversation.metadata.get("title").map(str::to_owned);
    if let Some(metadata) = body.metadata {
        conversation.metadata = keep(&conversation.metadata, metadata.check()?);
        working.check(&conversation)?;
        let metadata = conversation.metadata;
        let changed = store.change_metadata(&id, |old| *old = keep(old, metadata))?;
        conversation = changed.ok_or_else(|| missing(&id))?;
    }
    working.open(&conversation)?;
    if conversation.metadata.get("title") != called.as_deref() {
        working.rename(&conversation)?;
    }
    Ok(show(&working, conversation))
}

/// Sends away its agent. The user's folders stay as they are, and so does what the agent remembers.
/// What Starfen made for it goes to the Trash: its own folder, and copies that nobody else was given.
pub async fn delete(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    let conversation = find(&store, &id)?;
    working.close(&id).await;
    let files = store.delete_conversation(&id)?;
    let files = files.ok_or_else(|| missing(&id))?;
    working.leave_workspace(&conversation).await;
    working.leave_files(&conversation, files).await;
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

pub fn show(working: &Working, conversation: Conversation) -> Json<Shown<Value>> {
    let agent = working.view(&conversation);
    Json(Shown {
        conversation,
        agent,
    })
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
