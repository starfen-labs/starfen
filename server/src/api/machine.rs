//! `/v1/machine`: what this computer has to work with, and what the user decided about that. OpenAI's
//! API has no place for it.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde_json::Value;

use super::{Result, extract::Body};
use crate::{computers::Computers, objects::Invalid, tailscale::Tailscale, working::Working};

pub async fn retrieve(
    State(working): State<Arc<Working>>,
    State(computers): State<Arc<Computers>>,
    State(tailscale): State<Arc<Tailscale>>,
) -> Json<Value> {
    Json(show(&working, &computers, &tailscale))
}

/// A merge patch (RFC 7396) of `agents` by ID, `folders`, `at_once`, `shared`, `blocked`,
/// `time_zone`, `computers`, or `tailscale`. Nothing changes unless all of it can.
pub async fn update(
    State(working): State<Arc<Working>>,
    State(computers): State<Arc<Computers>>,
    State(tailscale): State<Arc<Tailscale>>,
    Body(mut patch): Body<Value>,
) -> Result<Json<Value>> {
    let Some(all) = patch.as_object_mut() else {
        return Err(Invalid::new("machine", "The body is an object.").into());
    };
    let settings = all.remove("computers");
    let settings = settings.map(|patch| computers.check_settings(patch));
    let settings = settings.transpose()?;
    let forward = all.remove("tailscale");
    let forward = forward.map(|patch| tailscale.check(&patch)).transpose()?;
    if let Some(on) = forward.flatten() {
        // Tailscale is asked last of all that can say no, and first of all that changes.
        working.check_machine(patch.clone())?;
        tailscale.turn(on).await?;
    }
    working.change_machine(patch)?;
    if let Some(settings) = settings {
        computers.keep_settings(settings)?;
    }
    Ok(Json(show(&working, &computers, &tailscale)))
}

fn show(working: &Working, computers: &Computers, tailscale: &Tailscale) -> Value {
    let mut machine = working.show_machine();
    machine["computers"] = computers.show_settings();
    // Whether Starfen keeps Tailscale's forward to itself, and where that brings other devices.
    machine["tailscale"] = tailscale.show();
    machine
}
