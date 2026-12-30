//! `/v1/pairings`: how a new device gets a key, which OpenAI's API has no place for. The two
//! addresses that the new device uses take no key: it only has the code, and then the claim.

use std::{fmt::Write, sync::Arc};

use axum::{
    Extension, Json,
    extract::State,
    http::{HeaderMap, StatusCode, Uri},
    response::{IntoResponse, Response},
};
use qrcode::{Color, EcLevel, QrCode};
use serde::Deserialize;
use serde_json::{Value, json};

use super::{
    Result,
    auth::{self, Caller},
    error::Error,
    extract::{Body, Path, Query},
    gate::Via,
    keys,
};
use crate::{
    keys::{Keys, Pairing, Scopes, Sent},
    network::Network,
    objects::now,
    tailscale::Tailscale,
};

/// How many seconds an answer can wait for something to happen.
const LONGEST: u64 = 25;

#[derive(Deserialize)]
pub struct Wanted {
    /// Where the new device reaches this server, such as `https://mac.example.ts.net`. Without one,
    /// where the asker did; on this computer, a way that works now: Tailscale, or the network.
    address: Option<String>,
    /// Allow the device beforehand. Only the owner can, for a program on this computer.
    trusted: Option<bool>,
    /// What the device will be able to do, such as `["*:write"]`. Without them, the same as the
    /// one who asks. Nobody gives more than that.
    scopes: Option<Vec<String>>,
}

/// A new code. It's only ever in this answer.
pub async fn create(
    State(keys): State<Arc<Keys>>,
    State(tailscale): State<Arc<Tailscale>>,
    State(network): State<Arc<Network>>,
    Extension(via): Extension<Via>,
    Extension(caller): Extension<Caller>,
    Body(wanted): Body<Wanted>,
) -> Result<Json<Value>> {
    let scopes = wanted.scopes.as_deref().map(Scopes::parse).transpose()?;
    let trusted = wanted.trusted == Some(true);
    let is_here = via.address == keys.here() && !trusted;
    let mut address = wanted.address;
    if is_here && address.is_none() {
        // Tailscale first: that address works from anywhere, and what it carries is encrypted.
        tokio::join!(tailscale.look(), network.look());
        address = tailscale.address().or_else(|| network.address());
    }
    let offer = keys.offer(address.as_deref(), &via.address, &caller, trusted, scopes)?;
    let mut pairing = show(&offer.pairing);
    pairing["code"] = json!(offer.code);
    pairing["qr"] = json!(picture(&offer.link));
    pairing["link"] = json!(offer.link);
    Ok(Json(pairing))
}

#[derive(Deserialize)]
pub struct Waiting {
    /// Up to that many seconds, until something happens.
    wait: Option<u64>,
}

/// How a pairing is going. With `wait`, the answer comes when a device asked.
pub async fn retrieve(
    State(keys): State<Arc<Keys>>,
    Path(id): Path<String>,
    Query(waiting): Query<Waiting>,
) -> Result<Json<Value>> {
    let pairing = match waiting.wait {
        Some(seconds) => keys.watch(&id, seconds.min(LONGEST)).await,
        None => keys.pairing(&id),
    };
    Ok(Json(show(&pairing.ok_or_else(|| not_found(&id))?)))
}

/// Let the device in that asked.
pub async fn approve(
    State(keys): State<Arc<Keys>>,
    Extension(caller): Extension<Caller>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    if keys.pairing(&id).is_none() {
        return Err(not_found(&id));
    }
    let Some(pairing) = keys.allow(&id, &caller)? else {
        let message =
            "There's nothing to allow: no device sent the code yet, or this pairing is over.";
        return Err(Error::conflict(message));
    };
    Ok(Json(show(&pairing)))
}

/// Say no to the device that asked, or take the code back.
pub async fn delete(State(keys): State<Arc<Keys>>, Path(id): Path<String>) -> Result<Json<Value>> {
    if !keys.deny(&id) {
        return Err(not_found(&id));
    }
    Ok(Json(
        json!({ "id": id, "object": "pairing.deleted", "deleted": true }),
    ))
}

#[derive(Deserialize)]
pub struct Claiming {
    code: String,
    /// What the device calls itself, and what it runs on. Only for showing.
    name: Option<String>,
    platform: Option<String>,
}

/// A new device sends the code. It needs no key, but a proof made with the key pair that its key
/// will be bound to. Only a browser on the local network has none, and gets a key that isn't.
pub async fn claim(
    State(keys): State<Arc<Keys>>,
    Extension(via): Extension<Via>,
    uri: Uri,
    headers: HeaderMap,
    Body(claiming): Body<Claiming>,
) -> Result<Json<Value>> {
    let url = format!("{}{}", via.address, uri.path());
    let sent = Sent {
        method: "POST",
        url: &url,
        place: &via.place,
        plain: via.plain,
    };
    let (name, platform) = (
        claiming.name.unwrap_or_default(),
        claiming.platform.unwrap_or_default(),
    );
    let proof = auth::proof(&headers)?;
    let claim = keys.claim(sent, &via.address, proof, &claiming.code, &name, &platform)?;
    Ok(Json(json!({
        "object": "pairing.claim",
        "claim": claim.claim,
        "check": claim.check,
        "expires_at": claim.expires_at,
    })))
}

#[derive(Deserialize)]
pub struct Collecting {
    claim: String,
}

/// The device comes for its key. As long as nobody decided, the answer is 202.
pub async fn collect(
    State(keys): State<Arc<Keys>>,
    Extension(via): Extension<Via>,
    uri: Uri,
    headers: HeaderMap,
    Query(waiting): Query<Waiting>,
    Body(collecting): Body<Collecting>,
) -> Result<Response> {
    let url = format!("{}{}", via.address, uri.path());
    let sent = Sent {
        method: "POST",
        url: &url,
        place: &via.place,
        plain: via.plain,
    };
    let seconds = waiting.wait.unwrap_or(0).min(LONGEST);
    let proof = auth::proof(&headers)?;
    let got = keys
        .collect(sent, proof, &collecting.claim, seconds)
        .await?;
    let Some((key, shown)) = got else {
        let waiting = json!({ "object": "pairing.claim", "status": "claimed" });
        return Ok((StatusCode::ACCEPTED, Json(waiting)).into_response());
    };
    let own = Caller {
        key: Some(key.id.clone()),
        scopes: Scopes::stored(&key.scopes),
    };
    let mut key = keys::show(&key, &own);
    key["key"] = json!(shown);
    let server = keys.server();
    key["server"] = json!({ "id": server.id, "name": server.name });
    Ok(Json(key).into_response())
}

fn show(pairing: &Pairing) -> Value {
    let asking = pairing.asking();
    // `bound` says that its key will only work with a key pair that the device keeps to itself.
    let device = asking.map(|asking| {
        json!({
            "name": asking.name,
            "platform": asking.platform,
            "from": asking.source,
            "bound": asking.thumbprint.is_some(),
        })
    });
    json!({
        "id": pairing.id,
        "object": "pairing",
        "status": pairing.status(now()),
        "address": pairing.address,
        "trusted": pairing.trusted,
        // What the device will be able to do.
        "scopes": pairing.scopes.written(),
        "created_at": pairing.created_at,
        "expires_at": pairing.expires_at,
        // What the device says it is, and where it came from.
        "device": device,
        // The digits that the device shows too. Allow it only if they are the same.
        "check": asking.map(|asking| &asking.check).filter(|_| !pairing.trusted),
    })
}

/// The link as a QR code, for a client that can't draw one: an SVG picture.
fn picture(link: &str) -> Option<String> {
    const EDGE: usize = 4;
    let code = QrCode::with_error_correction_level(link, EcLevel::M).ok()?;
    let (width, dots) = (code.width(), code.to_colors());
    let mut dark = String::new();
    for (y, row) in dots.chunks(width).enumerate() {
        // Dots that lie side by side make one bar.
        let mut x = 0;
        while x < width {
            let long = row[x..]
                .iter()
                .take_while(|dot| **dot == Color::Dark)
                .count();
            if long > 0 {
                let _ = write!(dark, "M{} {}h{long}v1h-{long}z", x + EDGE, y + EDGE);
            }
            x += long.max(1);
        }
    }
    let size = width + 2 * EDGE;
    Some(format!(
        r##"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {size} {size}" shape-rendering="crispEdges"><path fill="#fff" d="M0 0h{size}v{size}H0z"/><path d="{dark}"/></svg>"##
    ))
}

fn not_found(id: &str) -> Error {
    Error::not_found(format!("No pairing found with id '{id}'."))
}
