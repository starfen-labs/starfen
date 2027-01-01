//! The web client, or what a build without it says: it takes no key, and every address that nothing
//! else has gives its page.

use axum::http::StatusCode;

use crate::server::Server;

#[tokio::test]
async fn every_address_that_nothing_else_has_gives_the_page() {
    let server = Server::start();
    let (status, headers, page) = server.file("GET", "/", &[]).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(headers["content-type"], "text/html; charset=utf-8");
    assert_eq!(headers["cross-origin-opener-policy"], "same-origin");
    assert!(page.contains("<title>Starfen</title>"), "{page}");
    for path in ["/work", "/work/conv_1", "/files/shared/v1.2", "/made-up"] {
        let (status, _, body) = server.file("GET", path, &[]).await;
        assert_eq!(status, StatusCode::OK, "{path}");
        assert_eq!(body, page, "{path}");
    }

    // It only answers who looks, and what the API doesn't have is still for a key to hear.
    for (method, path) in [("POST", "/work"), ("GET", "/v1/made-up"), ("GET", "/v1")] {
        let (status, ..) = server.file(method, path, &[]).await;
        assert_eq!(status, StatusCode::UNAUTHORIZED, "{method} {path}");
    }
    let (status, ..) = server.file("POST", "/", &[]).await;
    assert_eq!(status, StatusCode::METHOD_NOT_ALLOWED);
}

#[tokio::test]
async fn the_page_is_never_shown_where_agents_pages_are() {
    let server = Server::start();
    let host = [("host", "localhost:7827")];
    let (status, headers, _) = server.file("GET", "/work", &host).await;
    assert_eq!(status, StatusCode::TEMPORARY_REDIRECT);
    assert_eq!(headers["location"], "http://127.0.0.1:7827/work");
}
