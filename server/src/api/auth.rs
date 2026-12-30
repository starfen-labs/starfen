//! Who a request is from. Only the owner and devices with a good key get in.

use std::sync::Arc;

use axum::{
    body::Body,
    extract::{Request, State},
    http::{
        HeaderMap, Method, Uri,
        header::{AUTHORIZATION, CONTENT_TYPE, SEC_WEBSOCKET_PROTOCOL},
    },
    middleware::Next,
    response::{IntoResponse, Response},
};
use futures_util::StreamExt;

use super::{
    error::Error,
    gate::Via,
    needs::{self, Need},
};
pub use crate::keys::Caller;
use crate::keys::{
    Keys, Refusal, Sent, Shown,
    scope::{self, Area, Level},
};

/// What a browser's WebSocket asks for. It can't send headers, so its key comes as a second
/// protocol, `openai-insecure-api-key.<key>` as in OpenAI's Realtime API, and its proof as a third.
pub const PLAIN: &str = "binary";
const KEY: &str = "openai-insecure-api-key.";
const PROOF: &str = "starfen-dpop.";

/// Runs before routing, so others can't even learn which addresses exist.
pub async fn check(State(keys): State<Arc<Keys>>, mut request: Request, next: Next) -> Response {
    let (via, method) = (request.extensions().get::<Via>(), request.method());
    let caller = who(&keys, via, method, request.uri(), request.headers());
    let caller = caller.and_then(|caller| {
        may(&caller, method, request.uri().path())?;
        Ok(caller)
    });
    let caller = match caller {
        Ok(caller) => caller,
        Err(error) => return error.into_response(),
    };
    request.extensions_mut().insert(caller.clone());
    let response = next.run(request).await;
    let kind = response.headers().get(CONTENT_TYPE);
    let goes_on = kind.is_some_and(|kind| kind.as_bytes().starts_with(b"text/event-stream"));
    match caller.key {
        // What a device reads along with ends when its key is taken away.
        Some(key) if goes_on => {
            let (parts, body) = response.into_parts();
            let gone = async move { keys.gone(&key).await };
            let body = body.into_data_stream().take_until(Box::pin(gone));
            Response::from_parts(parts, Body::from_stream(body))
        }
        _ => response,
    }
}

/// Whether the key of a request goes far enough for what it asks. What `needs.rs` doesn't list is
/// only for keys that may do everything.
fn may(caller: &Caller, method: &Method, path: &str) -> Result<(), Error> {
    let scopes = &caller.scopes;
    if scopes.is_all() {
        return Ok(());
    }
    let files = [Area::Shared, Area::Host];
    match needs::of(method, path) {
        Some(Need::Own) => Ok(()),
        Some(Need::Scope(area, level)) if scopes.allow(area, level) => Ok(()),
        Some(Need::Scope(area, level)) => Err(Error::scope(&scope::written(area, level))),
        // Which file it is, and whether the key reaches it, is for the handler to see.
        Some(Need::File) if files.iter().any(|area| scopes.touch(*area, Level::Read)) => Ok(()),
        Some(Need::File) => Err(Error::scope(&scope::written(Area::Shared, Level::Read))),
        None => Err(Error::scope("*")),
    }
}

/// Who sent this, if it's someone the server lets in.
pub fn who(
    keys: &Keys,
    via: Option<&Via>,
    method: &Method,
    uri: &Uri,
    headers: &HeaderMap,
) -> Result<Caller, Error> {
    let Some(via) = via else {
        return Err(anyhow::anyhow!("a request came in without passing the gate").into());
    };
    if via.owner {
        return Ok(Caller::owner());
    }
    let text = |name: &str| headers.get(name).and_then(|value| value.to_str().ok());
    let sent = text(AUTHORIZATION.as_str());
    let sent = sent.and_then(|sent| {
        sent.strip_prefix("Bearer ")
            .or_else(|| sent.strip_prefix("DPoP "))
    });
    let named = text(SEC_WEBSOCKET_PROTOCOL.as_str()).unwrap_or_default();
    let named = || named.split(',').map(str::trim);
    let url = format!("{}{}", via.address, uri.path());
    let shown = Shown {
        key: sent.or_else(|| named().find_map(|one| one.strip_prefix(KEY))),
        proof: proof(headers)?.or_else(|| named().find_map(|one| one.strip_prefix(PROOF))),
        sent: Sent {
            method: method.as_str(),
            url: &url,
            place: &via.place,
            plain: via.plain,
        },
    };
    Ok(keys.check(&shown)?)
}

/// The proof of a device, in the `DPoP` header. There can only be one.
pub fn proof(headers: &HeaderMap) -> Result<Option<&str>, Error> {
    let mut all = headers.get_all("dpop").iter();
    let (first, second) = (all.next(), all.next());
    if second.is_some() {
        return Err(Refusal::Proof("A request has one 'DPoP' header.").into());
    }
    Ok(first.and_then(|proof| proof.to_str().ok()))
}
