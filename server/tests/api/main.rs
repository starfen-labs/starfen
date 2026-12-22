//! The whole server, from its HTTP API down to the programs it runs.

mod anthropic;
mod computers;
mod connections;
mod conversations;
mod fallback;
mod files;
mod keys;
mod leading;
mod openai;
mod personal;
mod providers;
mod responses;
mod scopes;
mod screen;
mod server;
mod tailscale;
mod uploads;

use std::{fs, sync::Arc};

use axum::http::StatusCode;
use serde_json::json;

use server::{Server, request};

#[tokio::test]
async fn wrong_addresses_and_methods_are_refused() {
    let server = Server::start();
    let (status, _) = server.get("/v1/made-up").await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    let (status, _) = server.get("/v1/conversations/%FF").await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    let (status, _) = server.delete("/v1/models").await;
    assert_eq!(status, StatusCode::METHOD_NOT_ALLOWED);
}

#[tokio::test]
async fn models_are_the_agents_on_this_computer() {
    let server = Server::start();
    let (_, models) = server.get("/v1/models").await;
    assert_eq!(models["data"][0]["name"], "Starfen", "{models}");
    assert_eq!(models["data"][1]["id"], "claude-code");

    // It knows where it worked before.
    let (old, gone) = (env!("CARGO_MANIFEST_DIR"), "/not/here");
    let list = json!({ "projects": { old: {}, gone: {} }, "account": "private" });
    fs::create_dir(server.dir.path().join("claude")).unwrap();
    fs::write(
        server.dir.path().join("claude/.claude.json"),
        list.to_string(),
    )
    .unwrap();
    let (_, model) = server.get("/v1/models/claude-code").await;
    assert_eq!(model["id"], "claude-code");
    assert_eq!(model["workspaces"], json!([old]));

    let server = Server::start_in(Arc::new(tempfile::tempdir().unwrap()), "/not/here/claude");
    let (_, models) = server.get("/v1/models").await;
    assert_eq!(models["data"].as_array().unwrap().len(), 1, "{models}");
    let (status, _) = server.get("/v1/models/claude-code").await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    let (status, body) = server
        .post("/v1/responses", request("say hi", json!({})))
        .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(body["error"]["code"], "model_not_found");
}
