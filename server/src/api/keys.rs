//! `/v1/keys`: who may use this server, and taking that away again. OpenAI's API has no place for
//! it. A key itself is only ever in the answer that makes it.

use std::sync::Arc;

use axum::{Extension, Json, extract::State};
use serde::Deserialize;
use serde_json::{Value, json};

use super::{
    Result,
    auth::Caller,
    error::Error,
    extract::{Body, Path},
};
use crate::{
    keys::{IDLE, Keys, Scopes},
    store::Key,
    working::Working,
};

pub async fn list(
    State(keys): State<Arc<Keys>>,
    Extension(caller): Extension<Caller>,
) -> Result<Json<Value>> {
    let keys: Vec<_> = keys.list()?.iter().map(|key| show(key, &caller)).collect();
    Ok(Json(json!({ "object": "list", "data": keys })))
}

/// One key. `current` is the key that asks, so every key can see what it may do.
pub async fn retrieve(
    State(keys): State<Arc<Keys>>,
    Extension(caller): Extension<Caller>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    let id = named(id, &caller)?;
    let Some(key) = keys.find(&id)? else {
        return Err(Error::not_found(format!("No key found with id '{id}'.")));
    };
    Ok(Json(show(&key, &caller)))
}

#[derive(Deserialize)]
pub struct New {
    name: String,
    /// Where the script reaches the server, if that's not on its own computer.
    address: Option<String>,
    /// What it may do, such as `["shared:write", "uploads:write"]`. Without them, everything.
    scopes: Option<Vec<String>>,
}

/// A key for a script. Only the owner makes one, on the server's own computer, because nothing
/// binds such a key to a device: whoever has it can use it.
pub async fn create(
    State(keys): State<Arc<Keys>>,
    Extension(caller): Extension<Caller>,
    Body(new): Body<New>,
) -> Result<Json<Value>> {
    if caller.key.is_some() {
        let message = "Only the owner makes a key for a script, on the computer that runs \
                       Starfen: starfen keys new --name …";
        return Err(Error::forbidden(message));
    }
    let scopes = match &new.scopes {
        Some(scopes) => Scopes::parse(scopes)?,
        None => Scopes::all(),
    };
    let (key, shown) = keys.make(&new.name, new.address.as_deref(), scopes)?;
    let mut key = show(&key, &caller);
    key["key"] = json!(shown);
    Ok(Json(key))
}

/// Take a key away, with all that it let in. `current` is the key that asks: that's how a device
/// disconnects.
pub async fn delete(
    State(keys): State<Arc<Keys>>,
    State(working): State<Arc<Working>>,
    Extension(caller): Extension<Caller>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    let id = named(id, &caller)?;
    let gone = keys.remove(&id)?;
    let Some((_, also)) = gone.split_first() else {
        return Err(Error::not_found(format!("No key found with id '{id}'.")));
    };
    // Whatever it could load without a key ends too.
    working.forget_links();
    Ok(Json(
        json!({ "id": id, "object": "key.deleted", "deleted": true, "also": also }),
    ))
}

/// The key that's meant: `current` is the one that asks.
fn named(id: String, caller: &Caller) -> Result<String> {
    match (&*id, &caller.key) {
        ("current", Some(own)) => Ok(own.clone()),
        ("current", None) => Err(Error::not_found("The owner needs no key, so has none.")),
        _ => Ok(id),
    }
}

pub fn show(key: &Key, caller: &Caller) -> Value {
    json!({
        "id": key.id,
        "object": "key",
        "name": key.name,
        "platform": key.platform,
        // A device proves itself with each request. A script only has the key.
        "kind": if key.thumbprint.is_some() { "device" } else { "script" },
        // What it may do. `*` is everything.
        "scopes": key.scopes,
        "address": key.address,
        "from": key.source,
        "added_by": key.added_by,
        "created_at": key.created_at,
        "last_used_at": key.used_at,
        "expires_at": key.used_at + IDLE,
        "current": caller.key.as_ref() == Some(&key.id),
    })
}
