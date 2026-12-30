//! `/v1/workspaces`: the folders of conversations that came without one. OpenAI's API has containers
//! for that, and they too are gone once nobody used them for a while. These only go to the Trash.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde::Deserialize;
use serde_json::{Value, json};

use super::{
    Result,
    error::Error,
    extract::{Body, Path, Query},
    paging::{self, Entry, List, Paging},
};
use crate::working::{Working, Workspace};

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Change {
    kept: bool,
}

impl Entry for Workspace {
    fn id(&self) -> &str {
        &self.id
    }
}

/// Those with something in them, the one that was used last first.
pub async fn list(
    State(working): State<Arc<Working>>,
    Query(paging): Query<Paging>,
) -> Result<Json<List<Workspace>>> {
    let page = paging.up_to(1_000)?;
    let all = working.own_workspaces().await?;
    paging::list(page.of(&all, |one| &one.id))
}

pub async fn retrieve(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
) -> Result<Json<Workspace>> {
    Ok(Json(find(&working, &id).await?))
}

/// With `kept`, it stays until the user themselves moves it to the Trash.
pub async fn update(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
    Body(change): Body<Change>,
) -> Result<Json<Workspace>> {
    find(&working, &id).await?;
    working.keep_workspace(&id, change.kept)?;
    Ok(Json(find(&working, &id).await?))
}

/// Moves it to the Trash. Its conversation stays, and can still go on.
pub async fn delete(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    let found = find(&working, &id).await?;
    working.throw_away_workspace(&found).await?;
    Ok(Json(json!({
        "id": id,
        "object": "workspace.deleted",
        "deleted": true,
    })))
}

/// Gets it back from the Trash.
pub async fn restore(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
) -> Result<Json<Workspace>> {
    find(&working, &id).await?;
    working.bring_back_workspace(&id)?;
    Ok(Json(find(&working, &id).await?))
}

async fn find(working: &Arc<Working>, id: &str) -> Result<Workspace> {
    let found = working.own_workspace(id).await?;
    found.ok_or_else(|| Error::not_found(format!("No workspace found with id '{id}'.")))
}
