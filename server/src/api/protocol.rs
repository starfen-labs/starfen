//! How this server speaks, as a number, so that a client knows at once whether the two fit. The
//! README says when each number goes up.

use axum::{
    extract::Request,
    http::{HeaderName, HeaderValue},
    middleware::Next,
    response::Response,
};

/// It goes up when a client of the one before could no longer follow: something is gone, or means
/// something else. More addresses or fields change nothing.
pub const PROTOCOL: u32 = 1;
/// The oldest that still gets what it needs here. Never above [`PROTOCOL`].
pub const MIN_PROTOCOL: u32 = 1;

const SPEAKS: HeaderName = HeaderName::from_static("starfen-protocol");
const STILL_ANSWERS: HeaderName = HeaderName::from_static("starfen-min-protocol");

/// Says both on every answer of the API, also to who isn't let in: a device may be too old to pair.
pub async fn tell(request: Request, next: Next) -> Response {
    let is_api = request.uri().path().starts_with("/v1/");
    let mut answer = next.run(request).await;
    if is_api {
        let headers = answer.headers_mut();
        headers.insert(SPEAKS, HeaderValue::from(PROTOCOL));
        headers.insert(STILL_ANSWERS, HeaderValue::from(MIN_PROTOCOL));
    }
    answer
}

const _: () = assert!(MIN_PROTOCOL >= 1 && MIN_PROTOCOL <= PROTOCOL);
