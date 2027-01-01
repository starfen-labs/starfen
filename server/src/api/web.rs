//! The web client, carried in the program and shown at `/`. It is a client like any other, and only
//! uses the API. As the server is built, `STARFEN_WEB_DIST` names what the client was built to.

use std::{hash::BuildHasher, io::Write, sync::LazyLock};

use axum::{
    body::Bytes,
    extract::{MatchedPath, Request},
    http::{
        HeaderMap, HeaderName, HeaderValue, Method, StatusCode, Uri,
        header::{
            ACCEPT_ENCODING, CACHE_CONTROL, CONTENT_ENCODING, CONTENT_SECURITY_POLICY,
            CONTENT_TYPE, ETAG, HOST, IF_NONE_MATCH, REFERRER_POLICY, VARY, X_CONTENT_TYPE_OPTIONS,
        },
    },
    middleware::Next,
    response::{IntoResponse, Redirect, Response},
};
use flate2::{Compression, write::GzEncoder};
use foldhash::fast::FixedState;

// `FILES`: each by its address and with its bytes, or none. `build.rs` writes that.
include!(concat!(env!("OUT_DIR"), "/web.rs"));

/// The page itself, among the files.
const INDEX: &str = "index.html";

/// The page of a build that was given none.
const NONE: &str = r#"<!doctype html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width">
<meta name="color-scheme" content="light dark">
<title>Starfen</title>
<p>Starfen runs here, but it was built without its page.</p>
<p>To bring the page along, build it first, and name what it was built to in <code>STARFEN_WEB_DIST</code>. The server’s README says how.</p>
</html>
"#;

/// Only what came with the page may run, and it asks nobody but this server. Pages that agents
/// wrote are shown at `localhost`, in a frame.
const POLICY: &str = "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; \
     img-src 'self' data: blob:; media-src 'self' blob:; font-src 'self'; manifest-src 'self'; \
     worker-src 'self'; frame-src 'self' http://localhost:*; base-uri 'none'; form-action 'none'; \
     frame-ancestors 'none'";

/// One file, as it goes out: what it is, a tag that tells it from any other, and its bytes, made
/// small too where that helps.
struct File {
    name: &'static str,
    kind: &'static str,
    tag: HeaderValue,
    bytes: &'static [u8],
    small: Option<Bytes>,
}

/// The files of this build, worked out once: making them small takes a moment, and they never change.
static PAGE: LazyLock<Vec<File>> = LazyLock::new(|| match FILES {
    [] => ready(&[(INDEX, NONE.as_bytes())]),
    files => ready(files),
});

fn ready(files: &[(&'static str, &'static [u8])]) -> Vec<File> {
    let made = files.iter().map(|&(name, bytes)| {
        let (kind, is_text) = kind(name);
        let hash = FixedState::default().hash_one(bytes);
        let tag = format!("\"{hash:016x}\"");
        File {
            name,
            kind,
            tag: tag.parse().expect("a tag of letters"),
            bytes,
            small: is_text.then(|| gzip(bytes)).flatten(),
        }
    });
    made.collect()
}

/// What a file is by the end of its name, and whether it is text that gets smaller.
fn kind(name: &str) -> (&'static str, bool) {
    match name.rsplit_once('.').map_or("", |(_, end)| end) {
        "html" => ("text/html; charset=utf-8", true),
        "js" => ("text/javascript; charset=utf-8", true),
        "css" => ("text/css; charset=utf-8", true),
        "svg" => ("image/svg+xml", true),
        "json" | "map" => ("application/json", true),
        "webmanifest" => ("application/manifest+json", true),
        "txt" => ("text/plain; charset=utf-8", true),
        "png" => ("image/png", false),
        "ico" => ("image/x-icon", false),
        "webp" => ("image/webp", false),
        "woff2" => ("font/woff2", false),
        _ => ("application/octet-stream", false),
    }
}

/// The bytes made small, unless that saves nothing.
fn gzip(bytes: &[u8]) -> Option<Bytes> {
    let mut encoder = GzEncoder::new(Vec::with_capacity(bytes.len() / 3), Compression::best());
    encoder.write_all(bytes).ok()?;
    let small = encoder.finish().ok()?;
    (small.len() < bytes.len()).then(|| small.into())
}

/// What nothing else has is an address of the client. The API keeps its own: what it doesn't have
/// is still for a key to hear.
pub async fn or_page(request: Request, next: Next) -> Response {
    let is_known = request.extensions().get::<MatchedPath>().is_some();
    let is_api = request.uri().path().split('/').nth(1) == Some("v1");
    let looks = [Method::GET, Method::HEAD].contains(request.method());
    if is_known || is_api || !looks {
        return next.run(request).await;
    }
    answer(&PAGE, request.uri().path(), request.headers())
}

pub async fn show(uri: Uri, headers: HeaderMap) -> Response {
    answer(&PAGE, uri.path(), &headers)
}

/// A file of the client, or its page for every address that isn't one: the page looks there what
/// to show, so an address of it can be opened and loaded again.
fn answer(page: &[File], path: &str, headers: &HeaderMap) -> Response {
    // Pages that agents wrote are shown at `localhost`, and mustn't find the key there.
    let host = headers.get(HOST).and_then(|host| host.to_str().ok());
    if let Some(port) = host.and_then(|host| host.strip_prefix("localhost")) {
        return Redirect::temporary(&format!("http://127.0.0.1{port}{path}")).into_response();
    }
    let name = path.trim_start_matches('/');
    let named = |name: &str| page.iter().find(|file| file.name == name);
    // What is named like a file of its own and isn't there is missing. All else is an address of
    // the page, such as that of a folder with a dot in its name.
    let is_file = match name.split_once('/') {
        Some((folder, _)) => folder == "assets",
        None => name.contains('.'),
    };
    let found = named(name).or_else(|| named(INDEX).filter(|_| !is_file));
    let Some(file) = found else {
        return super::Error::not_found("There is nothing at this address.").into_response();
    };
    // What the build named after its contents never changes. All else is asked for again.
    let keeps = if file.name.starts_with("assets/") {
        "public, max-age=31536000, immutable"
    } else {
        "no-cache"
    };
    let mut answer = HeaderMap::new();
    answer.insert(CONTENT_TYPE, HeaderValue::from_static(file.kind));
    answer.insert(CACHE_CONTROL, HeaderValue::from_static(keeps));
    answer.insert(ETAG, file.tag.clone());
    answer.insert(X_CONTENT_TYPE_OPTIONS, HeaderValue::from_static("nosniff"));
    if file.name == INDEX {
        answer.insert(CONTENT_SECURITY_POLICY, HeaderValue::from_static(POLICY));
        answer.insert(REFERRER_POLICY, HeaderValue::from_static("no-referrer"));
        // A page that an agent wrote can open this one. It can't look inside.
        let opener = HeaderName::from_static("cross-origin-opener-policy");
        answer.insert(opener, HeaderValue::from_static("same-origin"));
    }
    if headers.get(IF_NONE_MATCH) == Some(&file.tag) {
        return (StatusCode::NOT_MODIFIED, answer).into_response();
    }
    let takes_small = headers.get_all(ACCEPT_ENCODING).iter().any(|line| {
        let line = line.to_str().unwrap_or_default();
        line.split(',').any(|word| word.trim().starts_with("gzip"))
    });
    if let Some(small) = file.small.as_ref() {
        answer.insert(VARY, HeaderValue::from_static("accept-encoding"));
        if takes_small {
            answer.insert(CONTENT_ENCODING, HeaderValue::from_static("gzip"));
            return (answer, small.clone()).into_response();
        }
    }
    (answer, file.bytes).into_response()
}

#[cfg(test)]
mod tests {
    use super::*;

    const SCRIPT: &str = "let a = \"again and again and again and again and again and again\";\n";

    /// What a build makes: the page, and a script that is named after its contents.
    fn page() -> Vec<File> {
        ready(&[
            ("assets/main-1.js", SCRIPT.as_bytes()),
            (INDEX, b"<div id=\"root\"></div>"),
        ])
    }

    fn get(path: &str, headers: &[(HeaderName, &str)]) -> Response {
        let headers = headers
            .iter()
            .map(|(name, value)| (name.clone(), value.parse().unwrap()));
        answer(&page(), path, &headers.collect())
    }

    #[test]
    fn the_page_runs_only_its_own_scripts() {
        let page = get("/", &[]);
        assert_eq!(page.status(), StatusCode::OK);
        assert_eq!(page.headers()[CONTENT_TYPE], "text/html; charset=utf-8");
        assert_eq!(page.headers()[CACHE_CONTROL], "no-cache");
        assert_eq!(page.headers()[X_CONTENT_TYPE_OPTIONS], "nosniff");
        let policy = page.headers()[CONTENT_SECURITY_POLICY].to_str().unwrap();
        for rule in [
            "default-src 'none'",
            "script-src 'self'",
            "connect-src 'self'",
            "frame-ancestors 'none'",
        ] {
            assert!(policy.contains(rule), "{policy}");
        }
        assert!(!policy.contains("unsafe"), "{policy}");
    }

    #[test]
    fn what_is_named_after_its_contents_is_kept_and_comes_small() {
        let script = get("/assets/main-1.js", &[]);
        assert_eq!(script.status(), StatusCode::OK);
        let keeps = "public, max-age=31536000, immutable";
        assert_eq!(script.headers()[CACHE_CONTROL], keeps);
        assert!(!script.headers().contains_key(CONTENT_ENCODING));
        assert!(!script.headers().contains_key(CONTENT_SECURITY_POLICY));
        let small = get("/assets/main-1.js", &[(ACCEPT_ENCODING, "br, gzip")]);
        assert_eq!(small.headers()[CONTENT_ENCODING], "gzip");
        assert_eq!(small.headers()[VARY], "accept-encoding");
    }

    #[test]
    fn every_address_gives_the_page_and_a_missing_file_is_missing() {
        let tag = get("/", &[]).headers()[ETAG].clone();
        for path in ["/work", "/work/conv_1", "/files/shared/v1.2"] {
            assert_eq!(get(path, &[]).headers()[ETAG], tag, "{path}");
        }
        for path in ["/assets/nothing.js", "/nothing.svg"] {
            assert_eq!(get(path, &[]).status(), StatusCode::NOT_FOUND, "{path}");
        }
        // The same page again costs nothing.
        let again = get("/work", &[(IF_NONE_MATCH, tag.to_str().unwrap())]);
        assert_eq!(again.status(), StatusCode::NOT_MODIFIED);
    }
}
