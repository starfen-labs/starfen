//! What OpenAI's API has no place for: the files that a Working Agent changed, and what an agent does
//! in the background.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde_json::{Value, json};

use super::{Result, conversations::find, error::Error, extract::Path};
use crate::{store::Store, working::Working};

/// `GET /v1/conversations/{conversation}/items/{item}/changes`: the files that the agent changed
/// since this message.
pub async fn changes(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path((conversation, item)): Path<(String, String)>,
) -> Result<Json<Value>> {
    let conversation = find(&store, &conversation)?;
    let files = working.changes(&conversation, &item, false).await?;
    Ok(Json(show(&files)))
}

/// The same with `DELETE` puts these files back the way they were. Answers with which ones.
pub async fn undo(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path((conversation, item)): Path<(String, String)>,
) -> Result<Json<Value>> {
    let conversation = find(&store, &conversation)?;
    let files = working.changes(&conversation, &item, true).await?;
    Ok(Json(show(&files)))
}

fn show(files: &[String]) -> Value {
    json!({ "object": "conversation.item.changes", "files": files })
}

/// `GET /v1/conversations/{conversation}/background/{task}`: something in the background, with what
/// it wrote or said last in `output`, or `null`. A helper also has `asked` and its `steps`.
pub async fn task(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path((conversation, task)): Path<(String, String)>,
) -> Result<Json<Value>> {
    let conversation = find(&store, &conversation)?;
    let Some((about, told)) = working.task(&conversation, &task).await? else {
        let message = format!("The agent does nothing called '{task}' in the background.");
        return Err(Error::not_found(message));
    };
    let mut about = json!(about);
    about["object"] = json!("conversation.background");
    for (name, value) in json!(told).as_object().into_iter().flatten() {
        about[name] = value.clone();
    }
    Ok(Json(about))
}

/// `POST /v1/conversations/{conversation}/background/{call}`: let a call go on in the background, so
/// that the agent doesn't wait for it any longer. That works if its `action` has a `started_at`.
pub async fn let_go(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path((conversation, call)): Path<(String, String)>,
) -> Result<Json<Value>> {
    let conversation = find(&store, &conversation)?;
    if !working.let_go(&conversation, &call)? {
        let message = format!("The agent isn't waiting for a call '{call}' that can go on alone.");
        return Err(Error::not_found(message));
    }
    Ok(Json(json!({
        "id": call,
        "object": "conversation.background",
    })))
}

/// The same with `DELETE` stops one thing that the agent does, in the background or not. If it's in
/// the background, it's gone from there once it has stopped.
pub async fn stop(
    State(store): State<Arc<Store>>,
    State(working): State<Arc<Working>>,
    Path((conversation, task)): Path<(String, String)>,
) -> Result<Json<Value>> {
    let conversation = find(&store, &conversation)?;
    if !working.stop_task(&conversation, &task)? {
        let message = format!("The agent does nothing called '{task}' that can be stopped alone.");
        return Err(Error::not_found(message));
    }
    Ok(Json(json!({
        "id": task,
        "object": "conversation.background.deleted",
        "deleted": true,
    })))
}
