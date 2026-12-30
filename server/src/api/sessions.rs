//! `/v1/sessions`: what people do with agents outside of Starfen, such as in a terminal, for as long
//! as it's open there. Each looks like a conversation, but nothing can be said in it here.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde_json::{Value, json};

use super::{
    Result,
    error::Error,
    extract::{Path, Query},
    items::{self, Omit},
    paging::{self, List, Paging},
};
use crate::{
    objects::{Invalid, Item},
    store::Listing,
    working::{
        Working,
        agent::{At, Elsewhere, Left, TaskKind, TaskStatus},
        agents::output,
    },
};

/// What comes before the agent's own ID.
const PREFIX: &str = "sess_";

/// All of them, the one where something happened last first.
pub async fn list(State(working): State<Arc<Working>>) -> Result<Json<List<Value>>> {
    let open = working.elsewhere().await;
    paging::list(Some(Listing {
        data: open.iter().map(show).collect(),
        has_more: false,
    }))
}

pub async fn retrieve(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    Ok(Json(show(&find(&working, &id).await?)))
}

pub async fn items(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
    Query(paging): Query<Paging>,
    Query(omit): Query<Omit>,
) -> Result<Json<List<Item>>> {
    let (page, is_light) = (paging.page()?, omit.output()?);
    let (agent, open) = find(&working, &id).await?;
    items::page(working.look_on(agent, &open, page).await?, is_light)
}

/// How many of a helper's steps are told: the newest.
const MOST_STEPS: usize = 200;

/// `GET /v1/sessions/{session}/background/{task}`: a command in the background there, with the end of
/// what it wrote so far, or a helper with what it was asked for, what it did, and what it said last.
pub async fn task(
    State(working): State<Arc<Working>>,
    Path((id, task)): Path<(String, String)>,
) -> Result<Json<Value>> {
    let (agent, open) = find(&working, &id).await?;
    let listed = open.background.iter().find(|one| one.task.id == task);
    let mut about = match listed {
        Some(one) if one.task.kind != Some(TaskKind::Agent) => {
            let mut about = json!(one.task);
            about["output"] = json!(output::end_of(&one.path).await);
            about
        }
        // A helper that is over isn't listed any more, and its agent still knows what it did.
        _ => {
            let helped = working.helped(agent, &open.session.id, &task).await?;
            let helped = helped.ok_or_else(|| missing(&task))?;
            let mut about = json!(listed.map_or(&helped.task, |one| &one.task));
            // One that isn't listed doesn't run, whatever the last is that was written down of it.
            if listed.is_none() {
                about["status"] = json!(TaskStatus::Completed);
            }
            tell(&mut about, &helped.items);
            about
        }
    };
    about["object"] = json!("session.background");
    Ok(Json(about))
}

/// What a helper was asked for, what it did, and what it said last, out of all that was said in it.
fn tell(about: &mut Value, items: &[Item]) {
    let by = |role: &'static str| {
        move |item: &Item| item.said().filter(|said| said.0 == role).map(|said| said.1)
    };
    if let Some(asked) = items.iter().find_map(by("user")) {
        about["asked"] = json!(asked);
    }
    about["output"] = json!(items.iter().rev().find_map(by("assistant")));
    let calls = items.iter().filter(|item| item.kind() == "mcp_call");
    let steps = calls.map(|call| {
        let mut step = call.body()["action"].clone();
        // What it changed can be much, and nobody looks at that here.
        step.as_object_mut().map(|step| step.remove("changes"));
        // One that never got a result didn't work either.
        let status = call.body()["status"].as_str();
        let status = status.filter(|status| ["in_progress", "completed"].contains(status));
        step["status"] = json!(status.unwrap_or("failed"));
        step
    });
    let steps: Vec<_> = steps.collect();
    if !steps.is_empty() {
        about["steps"] = json!(steps[steps.len().saturating_sub(MOST_STEPS)..]);
    }
}

/// The same with `DELETE` takes away one that failed.
pub async fn forget(
    State(working): State<Arc<Working>>,
    Path((id, task)): Path<(String, String)>,
) -> Result<Json<Value>> {
    let (agent, open) = find(&working, &id).await?;
    if left(&open, &task)?.task.status != TaskStatus::Failed {
        let message = "This runs outside of Starfen. It can only be stopped there.";
        return Err(Invalid::new("task", message).into());
    }
    working.forget_failed(agent, &open.session.id, &task)?;
    Ok(Json(json!({
        "id": task,
        "object": "session.background.deleted",
        "deleted": true,
    })))
}

fn left<'a>(open: &'a Elsewhere, task: &str) -> Result<&'a Left> {
    let one = open.background.iter().find(|one| one.task.id == task);
    one.ok_or_else(|| missing(task))
}

fn missing(task: &str) -> Error {
    let message = format!("Nothing called '{task}' is in the background of this session.");
    Error::not_found(message)
}

fn show((agent, open): &(&str, Elsewhere)) -> Value {
    let session = &open.session;
    json!({
        "id": format!("{PREFIX}{}", session.id),
        "object": "session",
        "created_at": open.since,
        "updated_at": session.updated_at,
        // Goes up with everything that happens there, so a client knows when to read again.
        "version": open.size,
        "metadata": {
            "agent": agent,
            "session": session.id,
            "title": session.title,
            "workspace": open.workspace,
        },
        "agent": {
            "name": agent,
            "status": match open.at {
                At::Work => "working",
                At::Question => "waiting",
                At::Rest => "idle",
            },
            "background": open.background.iter().map(|one| &one.task).collect::<Vec<_>>(),
            "workspace": open.workspace,
            // The app that it runs in, such as an editor or a terminal, if anyone knows.
            "app": open.app,
            // On the same computer, a client can find its window with this.
            "process": open.process,
        },
    })
}

async fn find(working: &Working, id: &str) -> Result<(&'static str, Elsewhere)> {
    let open = working.elsewhere().await.into_iter();
    let mut open = open.filter(|(_, open)| id.strip_prefix(PREFIX) == Some(&open.session.id));
    open.next().ok_or_else(|| {
        let message = format!("No session with id '{id}' is open on this computer.");
        Error::not_found(message)
    })
}
