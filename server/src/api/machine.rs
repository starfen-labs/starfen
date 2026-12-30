//! `/v1/machine`: what this computer has to work with, and what the user decided about that. OpenAI's
//! API has no place for it.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde_json::Value;

use super::{Result, extract::Body};
use crate::{
    computers::Computers, network::Network, objects::Invalid, tailscale::Tailscale,
    working::Working,
};

/// Whoever asks sees how other devices reach this computer right now, and not how it was.
pub async fn retrieve(
    State(working): State<Arc<Working>>,
    State(computers): State<Arc<Computers>>,
    State(tailscale): State<Arc<Tailscale>>,
    State(network): State<Arc<Network>>,
) -> Json<Value> {
    tokio::join!(tailscale.look(), network.look());
    Json(show(&working, &computers, &tailscale, &network))
}

/// A merge patch (RFC 7396) of `agents` by ID, `folders`, `at_once`, `shared`, `blocked`,
/// `time_zone`, `computers`, `tailscale`, or `network`. Nothing changes unless all of it can.
pub async fn update(
    State(working): State<Arc<Working>>,
    State(computers): State<Arc<Computers>>,
    State(tailscale): State<Arc<Tailscale>>,
    State(network): State<Arc<Network>>,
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
    let near = all.remove("network");
    let near = near.map(|patch| network.check(&patch)).transpose()?;
    let (forward, near) = (forward.flatten(), near.flatten());
    if forward.is_some() || near.is_some() {
        // The ways in are asked last of all that can say no, and first of all that changes.
        working.check_machine(patch.clone())?;
    }
    if let Some(on) = near {
        network.turn(on).await?;
    }
    if let Some(on) = forward {
        tailscale.turn(on).await?;
    }
    working.change_machine(patch)?;
    if let Some(settings) = settings {
        computers.keep_settings(settings)?;
    }
    Ok(Json(show(&working, &computers, &tailscale, &network)))
}

fn show(
    working: &Working,
    computers: &Computers,
    tailscale: &Tailscale,
    network: &Network,
) -> Value {
    let mut machine = working.show_machine();
    // Which Starfen this is, for people to read. Whether a client fits is on every answer.
    machine["version"] = crate::version::version().into();
    machine["computers"] = computers.show_settings();
    // Whether Starfen keeps Tailscale's forward to itself, and where that brings other devices.
    machine["tailscale"] = tailscale.show();
    // Whether devices on the local network reach it directly, and where.
    machine["network"] = network.show();
    machine
}
