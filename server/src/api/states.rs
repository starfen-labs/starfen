//! `/v1/states`: what clients remember here, so that the user's other devices have it too. Only
//! clients know what it means. OpenAI's API has no place for it.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde::Deserialize;
use serde_json::{Value, json};

use super::{
    Result,
    error::Error,
    extract::{Body, Path, Query},
    paging::{self, List, Paging},
};
use crate::{config::patched, objects::ClientState, store::Store};

#[derive(Deserialize)]
pub struct Change {
    value: Value,
    /// The version that the client has read, if nothing else may have changed it since. 0 is none.
    version: Option<i64>,
}

/// Without what's in them: that's asked for one by one, where the version is another one.
pub async fn list(
    State(store): State<Arc<Store>>,
    Query(paging): Query<Paging>,
) -> Result<Json<List<ClientState>>> {
    paging::list(store.states(&paging.page()?)?)
}

pub async fn retrieve(
    State(store): State<Arc<Store>>,
    Path(id): Path<String>,
) -> Result<Json<ClientState>> {
    Ok(Json(store.state(&id)?.ok_or_else(|| missing(&id))?))
}

/// The value is all that's there afterwards.
pub async fn replace(
    State(store): State<Arc<Store>>,
    Path(id): Path<String>,
    Body(new): Body<Change>,
) -> Result<Json<ClientState>> {
    Ok(Json(
        store.change_state(&id, new.version, |_| Ok(new.value))?,
    ))
}

/// The value is a merge patch (RFC 7396) of what's there, so that two devices can each add
/// something without knowing of the other.
pub async fn update(
    State(store): State<Arc<Store>>,
    Path(id): Path<String>,
    Body(new): Body<Change>,
) -> Result<Json<ClientState>> {
    Ok(Json(store.change_state(&id, new.version, |old| {
        Ok(patched(&old, new.value)?)
    })?))
}

pub async fn delete(
    State(store): State<Arc<Store>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    if !store.delete_state(&id)? {
        return Err(missing(&id));
    }
    Ok(Json(
        json!({ "id": id, "object": "state", "deleted": true }),
    ))
}

fn missing(id: &str) -> Error {
    Error::not_found(format!("There's no state '{id}'."))
}
