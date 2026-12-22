//! `/v1/conversations/{conversation}/items`, as OpenAI defines it.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde::Deserialize;
use serde_json::{Value, json};

use super::{
    Result,
    conversations::{check_is_ours, check_items, find, show},
    error::Error,
    extract::{Body, Path, Query},
    paging::{self, Paging},
};
use crate::{
    objects::Item,
    store::{Listing, Store},
    working::Working,
};

#[derive(Deserialize)]
pub struct Create {
    items: Vec<Value>,
}

pub async fn create(
    State(store): State<Arc<Store>>,
    Path(id): Path<String>,
    Body(body): Body<Create>,
) -> Result<Json<Value>> {
    check_is_ours(&find(&store, &id)?, "conversation")?;
    let data = check_items(body.items)?;
    store.add_items(&id, &data)?;
    paging::list(Some(Listing {
        data,
        has_more: false,
    }))
}

pub async fn list(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
    Query(paging): Query<Paging>,
) -> Result<Json<Value>> {
    let conversation = find(&store, &id)?;
    let page = paging.page()?;
    if conversation.metadata.get("agent").is_none() {
        return paging::list(store.items(&id, &page)?);
    }
    let items = working.history(&conversation).await?;
    paging::list(page.of(items, Item::id))
}

pub async fn retrieve(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path((conversation, id)): Path<(String, String)>,
) -> Result<Json<Item>> {
    let conversation = find(&store, &conversation)?;
    let item = if conversation.metadata.get("agent").is_none() {
        store.item(&conversation.id, &id)?
    } else {
        let items = working.history(&conversation).await?;
        items.into_iter().find(|item| item.id() == id)
    };
    item.map(Json).ok_or_else(|| missing(&id))
}

/// Answers with the conversation, as OpenAI does. An agent can't forget something in the middle,
/// so there this goes back to before a message of the user's, and everything after it goes too.
pub async fn delete(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path((conversation, id)): Path<(String, String)>,
) -> Result<Json<Value>> {
    let found = find(&store, &conversation)?;
    if found.metadata.get("agent").is_none() {
        if !store.delete_item(&conversation, &id)? {
            return Err(missing(&id));
        }
        return Ok(Json(json!(found)));
    }
    let found = working.go_back(&found, &id).await?;
    let found = found.ok_or_else(|| missing(&id))?;
    Ok(Json(show(&working, &found, true)))
}

fn missing(id: &str) -> Error {
    Error::not_found(format!("No item found with id '{id}'."))
}
