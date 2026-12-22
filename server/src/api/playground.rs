//! The playground: one HTML file to try things out with. It uses the same API as everyone else.

use axum::{
    http::{
        HeaderMap, HeaderName, Uri,
        header::{CACHE_CONTROL, CONTENT_SECURITY_POLICY, CONTENT_TYPE, HOST, REFERRER_POLICY},
    },
    response::{Html, IntoResponse, Redirect, Response},
};

use crate::random::random_hex;

const PAGE: &str = include_str!("../../playground.html");

/// What the page brings along: what stands for it in a browser's tab and on a phone's home screen,
/// and how it opens there. The icons are the brand's own files, as they are in its kit.
const ASSETS: [(&str, &str, &[u8]); 4] = [
    (
        "/favicon.svg",
        "image/svg+xml",
        include_bytes!("../../icons/favicon.svg"),
    ),
    (
        "/favicon.ico",
        "image/x-icon",
        include_bytes!("../../icons/favicon.ico"),
    ),
    (
        "/apple-touch-icon.png",
        "image/png",
        include_bytes!("../../icons/apple-touch-icon.png"),
    ),
    (
        "/manifest.webmanifest",
        "application/manifest+json",
        MANIFEST.as_bytes(),
    ),
];
/// Where they are, for the router.
pub const ASSET_PATHS: [&str; 4] = [ASSETS[0].0, ASSETS[1].0, ASSETS[2].0, ASSETS[3].0];

/// On a phone's home screen, the page opens as an app. All of the site is in it, so a browser's
/// bars don't come back on another address, and it always begins with the page itself.
const MANIFEST: &str = r#"{
  "name": "Starfen",
  "short_name": "Starfen",
  "id": "/",
  "start_url": "/",
  "scope": "/",
  "display": "standalone",
  "icons": [
    { "src": "/apple-touch-icon.png", "sizes": "180x180", "type": "image/png" },
    { "src": "/favicon.svg", "sizes": "any", "type": "image/svg+xml" }
  ]
}
"#;

/// One of those. A phone asks for them when the page goes onto its home screen, and a browser for
/// its tab: both without a key, and there's nothing to hide in them.
pub async fn asset(uri: Uri) -> Response {
    let found = ASSETS.iter().find(|(path, ..)| *path == uri.path());
    let Some((_, kind, bytes)) = found else {
        return crate::api::Error::not_found("There is nothing at this address.").into_response();
    };
    let headers = [
        (CONTENT_TYPE, *kind),
        (CACHE_CONTROL, "public, max-age=86400"),
    ];
    (headers, *bytes).into_response()
}

/// It's the same one for every address, and looks there what it should show.
pub async fn show(uri: Uri, headers: HeaderMap) -> Response {
    // Pages that agents wrote are shown at `localhost`, and mustn't find the key there.
    let host = headers.get(HOST).and_then(|host| host.to_str().ok());
    if let Some(port) = host.and_then(|host| host.strip_prefix("localhost")) {
        let address = format!("http://127.0.0.1{port}{}", uri.path());
        return Redirect::temporary(&address).into_response();
    }
    // Only the scripts that came with the page may run, whatever an agent writes into it.
    let nonce = random_hex::<16>();
    let policy = format!(
        "default-src 'none'; script-src 'nonce-{nonce}'; style-src 'unsafe-inline'; \
         connect-src 'self'; img-src 'self' data: blob:; media-src 'self'; manifest-src 'self'; \
         frame-src 'self' http://localhost:*; base-uri 'none'; form-action 'none'; \
         frame-ancestors 'none'"
    );
    let headers = [
        (CONTENT_SECURITY_POLICY, policy),
        (REFERRER_POLICY, "no-referrer".into()),
        (CACHE_CONTROL, "no-store".into()),
        // A page that an agent wrote can open this one, with any file in it. It can't look inside.
        (
            HeaderName::from_static("cross-origin-opener-policy"),
            "same-origin".into(),
        ),
    ];
    (headers, Html(PAGE.replace("{{nonce}}", &nonce))).into_response()
}
