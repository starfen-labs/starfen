//! How a client knows whether it fits this server: two numbers on every answer of the API.

use axum::{
    body::Body,
    http::{HeaderMap, Request, StatusCode},
};
use serde_json::json;
use tower::ServiceExt;

use super::server::Server;

impl Server {
    /// What comes back on top of an answer, with or without the key.
    async fn told(&self, method: &str, path: &str, with_key: bool) -> (StatusCode, HeaderMap) {
        let mut request = Request::builder()
            .method(method)
            .uri(path)
            .header("host", "127.0.0.1:7827")
            .header("content-type", "application/json");
        if with_key {
            let (name, value) = self.auth();
            request = request.header(name, value);
        }
        let request = request.body(Body::from("{}")).unwrap();
        let response = self.network().oneshot(request).await.unwrap();
        (response.status(), response.headers().clone())
    }
}

fn numbers(headers: &HeaderMap) -> Option<(u32, u32)> {
    let number = |name: &str| headers.get(name)?.to_str().ok()?.parse().ok();
    Some((number("starfen-protocol")?, number("starfen-min-protocol")?))
}

#[tokio::test]
async fn every_answer_of_the_api_says_how_the_server_speaks() {
    let server = Server::start();

    // Who is let in hears it, and so does who isn't, and a device that has no key yet.
    let (status, let_in) = server.told("GET", "/v1/models", true).await;
    assert_eq!(status, StatusCode::OK);
    let (speaks, oldest) = numbers(&let_in).expect("both numbers");
    assert!(oldest >= 1 && oldest <= speaks);
    let (status, kept_out) = server.told("GET", "/v1/models", false).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
    assert_eq!(numbers(&kept_out), Some((speaks, oldest)));
    let (_, new) = server.told("POST", "/v1/pairings/claim", false).await;
    assert_eq!(numbers(&new), Some((speaks, oldest)));
    let (status, nowhere) = server.told("GET", "/v1/nothing", true).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert_eq!(numbers(&nowhere), Some((speaks, oldest)));

    // The page and the files are no part of the API, and say nothing of it.
    let (status, page) = server.told("GET", "/", false).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(numbers(&page), None);
}

#[tokio::test]
async fn the_machine_says_which_starfen_it_is() {
    let server = Server::start();
    let (status, machine) = server.get("/v1/machine").await;
    assert_eq!(status, StatusCode::OK);
    let name = starfen::version::version();
    assert_eq!(machine["version"], json!(name));
    // A release's three numbers, or what a build in between leads to, come first.
    let numbers = name.split(['-', '+']).next().unwrap_or_default();
    assert_eq!(
        numbers
            .split('.')
            .filter(|part| part.parse::<u64>().is_ok())
            .count(),
        3
    );

    // It's nothing that a client can set.
    let (_, after) = server.post("/v1/machine", json!({"at_once": 2})).await;
    assert_eq!(after["version"], machine["version"]);
}
