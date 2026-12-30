//! `/v1/conversations/{conversation}/items`, as OpenAI defines it.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde::Deserialize;
use serde_json::Value;

use super::{
    Result,
    conversations::{Shown, check_is_ours, check_items, find, show},
    error::Error,
    extract::{Body, Path, Query},
    paging::{self, List, Paging},
};
use crate::{
    objects::{Invalid, Item},
    store::{Listing, Store},
    working::Working,
};

#[derive(Deserialize)]
pub struct Create {
    items: Vec<Value>,
}

/// What a client can do without in a list of items.
#[derive(Deserialize)]
pub struct Omit {
    /// Also as `omit[]`, the way OpenAI's clients write a list.
    #[serde(alias = "omit[]")]
    omit: Option<String>,
}

impl Omit {
    /// Whether the calls come without what they gave back.
    pub fn output(self) -> Result<bool> {
        match self.omit.as_deref() {
            None => Ok(false),
            Some("output") => Ok(true),
            Some(_) => {
                let message = "The only thing to omit is 'output'.";
                Err(Invalid::new("omit", message).into())
            }
        }
    }
}

/// A page of items, as the client asked for it.
pub fn page(found: Option<Listing<Item>>, is_light: bool) -> Result<Json<List<Item>>> {
    let mut found = found;
    if let Some(found) = found.as_mut().filter(|_| is_light) {
        found.data.iter_mut().for_each(Item::drop_output);
    }
    paging::list(found)
}

pub async fn create(
    State(store): State<Arc<Store>>,
    Path(id): Path<String>,
    Body(body): Body<Create>,
) -> Result<Json<List<Item>>> {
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
    Query(omit): Query<Omit>,
) -> Result<Json<List<Item>>> {
    let conversation = find(&store, &id)?;
    let (asked, is_light) = (paging.page()?, omit.output()?);
    let found = if conversation.metadata.get("agent").is_none() {
        store.items(&id, &asked)?
    } else {
        working.page(&conversation, asked).await?
    };
    page(found, is_light)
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
        working.item(&conversation, &id).await?
    };
    item.map(Json).ok_or_else(|| missing(&id))
}

/// Answers with the conversation, as OpenAI does. An agent can't forget something in the middle,
/// so there this goes back to before a message of the user's, and everything after it goes too.
pub async fn delete(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path((conversation, id)): Path<(String, String)>,
) -> Result<Json<Shown<Value>>> {
    let found = find(&store, &conversation)?;
    if found.metadata.get("agent").is_none() {
        if !store.delete_item(&conversation, &id)? {
            return Err(missing(&id));
        }
        return Ok(show(&working, found));
    }
    let found = working.go_back(&found, &id).await?;
    let found = found.ok_or_else(|| missing(&id))?;
    Ok(show(&working, found))
}

fn missing(id: &str) -> Error {
    Error::not_found(format!("No item found with id '{id}'."))
}
