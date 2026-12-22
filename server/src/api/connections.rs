//! `/v1/connections`: services that the user connected for the Personal Agent. OpenAI's API has no
//! place for this. Keys only ever go in here, and never come out again.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde_json::{Value, json};

use super::{
    Result,
    error::Error,
    extract::{Body, Path},
};
use crate::personal::Personal;

pub async fn list(State(personal): State<Arc<Personal>>) -> Json<Value> {
    Json(json!({ "object": "list", "data": personal.connections.list() }))
}

/// Connect services. The body is the same as in other apps: an object with `mcpServers`. This
/// answers at once, and the list tells how it went.
pub async fn create(
    State(personal): State<Arc<Personal>>,
    Body(services): Body<Value>,
) -> Result<Json<Value>> {
    let new = personal.connect(services)?;
    Ok(Json(json!({ "object": "list", "data": new })))
}

/// Forget a service and its keys.
pub async fn delete(
    State(personal): State<Arc<Personal>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    if !personal.disconnect(&id)? {
        return Err(Error::not_found(format!(
            "No connection found with id '{id}'."
        )));
    }
    Ok(Json(
        json!({ "id": id, "object": "connection.deleted", "deleted": true }),
    ))
}
