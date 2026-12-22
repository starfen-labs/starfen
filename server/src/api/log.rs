//! One log line for each request that changes something, or that fails. Anything else logged while
//! handling a request carries the same ID.

use std::time::Instant;

use axum::{
    extract::Request,
    http::{HeaderValue, Method},
    middleware::Next,
    response::Response,
};
use tracing::{Instrument, debug, info, info_span};

use super::files;
use crate::objects::new_id;

/// The client gets the ID as `x-request-id`, where OpenAI's SDKs look for it.
pub async fn record(request: Request, next: Next) -> Response {
    let start = Instant::now();
    let id = new_id("req");
    let span = info_span!("request", %id);
    let header = HeaderValue::from_str(&id).expect("an ID is a valid header");
    let path = request.uri().path();
    let path = match path
        .strip_prefix(files::LINKS)
        .and_then(|rest| rest.split_once('/'))
    {
        // Whoever reads the log doesn't need the key.
        Some((_key, path)) => format!("{}…/{path}", files::LINKS),
        None => path.to_owned(),
    };
    let asked = format!("{} {path}", request.method());
    let only_looks = request.method() == Method::GET;
    async move {
        let mut response = next.run(request).await;
        response.headers_mut().insert("x-request-id", header);
        let status = response.status().as_u16();
        let took = start.elapsed();
        match only_looks && status < 400 {
            // Clients look again and again whether something is new.
            true => debug!("{asked} -> {status} in {took:.1?}"),
            false => info!("{asked} -> {status} in {took:.1?}"),
        }
        response
    }
    .instrument(span)
    .await
}
