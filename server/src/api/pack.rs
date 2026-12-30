//! Makes answers small on their way out. Clients look again and again whether something is new,
//! so whoever has an answer already gets only that word. A long one is compressed.

use std::{
    hash::BuildHasher,
    io::{self, Write},
};

use axum::{
    body::{Body, Bytes, HttpBody, to_bytes},
    extract::Request,
    http::{
        HeaderMap, HeaderValue, StatusCode,
        header::{
            ACCEPT_ENCODING, CACHE_CONTROL, CONTENT_ENCODING, CONTENT_LENGTH, CONTENT_TYPE, ETAG,
            HeaderName, IF_NONE_MATCH, LAST_MODIFIED, VARY,
        },
    },
    middleware::Next,
    response::{IntoResponse, Response},
};
use flate2::{Compression, write::GzEncoder};
use foldhash::quality::FixedState;
use tokio::task::spawn_blocking;
use tracing::error;

use super::error::Error;

/// What is shorter goes out in one packet anyway.
const LONG: usize = 1400;

pub async fn answer(request: Request, next: Next) -> Response {
    let unchanged = match request.method().as_str() {
        "GET" => Some(StatusCode::NOT_MODIFIED),
        // Of a folder. HTTP has another word for that than for a GET.
        "PROPFIND" => Some(StatusCode::PRECONDITION_FAILED),
        _ => None,
    };
    let has = words(request.headers(), IF_NONE_MATCH);
    let reads_gzip = words(request.headers(), ACCEPT_ENCODING)
        .iter()
        .any(|way| way == "gzip" || way.starts_with("gzip;") && !way.ends_with("q=0"));
    let response = next.run(request).await;
    // Events go out as they come, and a file has a date of its own and can be read in parts.
    let effort = effort(response.headers())
        .filter(|_| response.body().size_hint().exact().is_some())
        .filter(|_| !response.headers().contains_key(LAST_MODIFIED));
    let Some(effort) = effort else {
        return response;
    };

    let (mut head, body) = response.into_parts();
    let body = match to_bytes(body, usize::MAX).await {
        Ok(body) => body,
        Err(error) => return Error::from(anyhow::Error::from(error)).into_response(),
    };
    let is_whole = [StatusCode::OK, StatusCode::MULTI_STATUS].contains(&head.status);
    if let Some(unchanged) = unchanged
        && is_whole
        && !head.headers.contains_key(CACHE_CONTROL)
    {
        let tag = tag(&body);
        let again = has.iter().any(|one| *one == tag || one == "*");
        let tag = HeaderValue::from_str(&tag).expect("a tag is a valid header");
        head.headers.insert(ETAG, tag);
        let ask_again = HeaderValue::from_static("private, no-cache");
        head.headers.insert(CACHE_CONTROL, ask_again);
        if again {
            head.status = unchanged;
            head.headers.remove(CONTENT_TYPE);
            return Response::from_parts(head, Body::empty());
        }
    }
    if body.len() < LONG {
        return Response::from_parts(head, body.into());
    }
    let varies = HeaderValue::from_static("accept-encoding");
    head.headers.insert(VARY, varies);
    if !reads_gzip {
        return Response::from_parts(head, body.into());
    }
    // It takes a moment, and meanwhile nothing else would be answered on this thread.
    let whole = body.clone();
    let body = match spawn_blocking(move || gzip(&whole, effort)).await {
        Ok(Ok(small)) => {
            let gzip = HeaderValue::from_static("gzip");
            head.headers.insert(CONTENT_ENCODING, gzip);
            head.headers.remove(CONTENT_LENGTH);
            small
        }
        failed => {
            error!("An answer couldn't be compressed: {failed:?}");
            body
        }
    };
    Response::from_parts(head, body.into())
}

/// How much to try to make an answer smaller. This is for what the API says and what a folder holds, and
/// for the playground. All else is `None`, and goes out as it is.
fn effort(headers: &HeaderMap) -> Option<Compression> {
    let kind = headers.get(CONTENT_TYPE)?.as_bytes();
    let is = |one: &str| kind.starts_with(one.as_bytes());
    if is("application/json") || is("application/xml") {
        // A history gets six times as small even in the quickest way, and nobody waits for it.
        return Some(Compression::fast());
    }
    // This one is long, and comes only once.
    is("text/html").then(Compression::default)
}

/// The parts of a header that lists something.
fn words(headers: &HeaderMap, name: HeaderName) -> Vec<String> {
    let lines = headers.get_all(name).into_iter();
    lines
        .filter_map(|line| line.to_str().ok())
        .flat_map(|line| line.split(','))
        .map(|word| word.trim().to_owned())
        .collect()
}

/// Tells an answer from any other one. It's a weak tag: the same words may go out compressed or not.
/// Every answer goes through this, also the long ones, so it's a hash that is quick with those.
fn tag(body: &Bytes) -> String {
    let hash = FixedState::default().hash_one(&body[..]);
    format!("W/\"{hash:016x}\"")
}

fn gzip(body: &[u8], effort: Compression) -> io::Result<Bytes> {
    let mut encoder = GzEncoder::new(Vec::with_capacity(body.len() / 4), effort);
    encoder.write_all(body)?;
    Ok(encoder.finish()?.into())
}
