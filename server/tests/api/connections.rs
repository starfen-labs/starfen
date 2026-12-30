//! Services that the user connected for the Personal Agent.

use std::time::Duration;

use axum::{
    Json, Router,
    http::{HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::post,
};
use scenarios::scenario;
use serde_json::{Value, json};
use tokio::{net::TcpListener, time::sleep};

use super::{
    openai::{calls, says},
    personal::{agree, ready, say},
    questions::asking,
    server::Server,
};

const PROGRAM: &str = env!("CARGO_BIN_EXE_stand-in-service");

/// The only service, once it's like that.
async fn until(server: &Server, status: &str) -> Value {
    for _ in 0..500 {
        let shown = server.get("/v1/connections").await.1["data"][0].clone();
        if shown["status"] == status {
            return shown;
        }
        sleep(Duration::from_millis(20)).await;
    }
    panic!(
        "it never happened: {:#}",
        server.get("/v1/connections").await.1
    );
}

/// What the user decided about the only service, and what there is to decide.
async fn scope(server: &Server) -> Value {
    let agent = server.get("/v1/models/personal").await.1;
    let mut scopes = agent["scopes"].as_array().unwrap().iter();
    let found = scopes.find(|scope| scope["id"] == "mcp_my_notes");
    found.cloned().unwrap_or_default()
}

#[tokio::test]
async fn a_service_brings_its_tools() {
    let (openai, server) = ready().await;
    let notes = json!({ "command": PROGRAM, "env": { "KEY": "secret" } });
    let notes = json!({ "mcpServers": { "My notes": notes } });
    let (_, new) = server.post("/v1/connections", notes).await;
    assert_eq!(new["data"][0]["status"], "pending");
    let expected = json!({
        "id": "mcp_my_notes",
        "object": "connection",
        "name": "My notes",
        "status": "connected",
        "problem": null,
        "about": scenario().fill("{service.name} 1.0"),
        "tools": 2,
        "command": "stand-in-service",
    });
    assert_eq!(until(&server, "connected").await, expected);

    // Looking is fine. The service knows its key, and nothing else that Starfen knows.
    openai.answers([
        vec![calls("mcp_my_notes", "look_up", json!({}))],
        vec![says(&scenario()["chat.found"])],
    ]);
    say(&server, &scenario()["chat.notes_question"]).await;
    let asked = openai.asked();
    let [first, second] = &asked[asked.len() - 2..] else {
        panic!()
    };
    let offered = first["tools"].as_array().unwrap().last().unwrap();
    assert_eq!(offered["name"], "starfen_mcp_my_notes");
    assert!(
        offered["description"]
            .as_str()
            .unwrap()
            .ends_with(&scenario()["service.instructions"])
    );
    let result = second["input"].as_array().unwrap().last().unwrap();
    assert_eq!(result["output"], "secret, and nothing else");

    // For anything else, it has to ask.
    let write = || {
        [
            vec![calls("mcp_my_notes", "write", json!({ "text": "Milk" }))],
            vec![says("Done.")],
        ]
    };
    openai.answers(write());
    let response = say(&server, &scenario()["chat.note_this"]).await;
    agree(&server, &response, true).await;
    for _ in 0..500 {
        if scope(&server).await["tools"][1]["always"] == false {
            break;
        }
        sleep(Duration::from_millis(20)).await;
    }

    // It now says something else about that tool, so it's not what the user agreed to.
    openai.answers(write());
    let response = say(&server, &scenario()["chat.note_more"]).await;
    let ask = response["output"].as_array().unwrap().last().unwrap();
    assert_eq!(ask["type"], "mcp_approval_request");
    assert_eq!(ask["action"]["about"], "write from my_notes");

    let (status, _) = server.delete("/v1/connections/mcp_my_notes").await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(scope(&server).await, Value::Null);
    let agent = server.get("/v1/models/personal").await.1;
    assert_eq!(agent["settings"]["scopes"], json!({}));
}

/// Stands in for a service that's an address. It speaks the version of 2026-07-28.
async fn service(headers: HeaderMap, Json(asked): Json<Value>) -> Response {
    if headers.get("x-key").is_none_or(|key| key != "right") {
        return (StatusCode::UNAUTHORIZED, &scenario()["service.stranger"]).into_response();
    }
    let mut result = match asked["method"].as_str().unwrap() {
        "server/discover" => {
            json!({ "supportedVersions": ["2026-07-28"], "capabilities": { "tools": {} } })
        }
        "tools/list" => {
            json!({ "tools": [{ "name": "today", "inputSchema": { "type": "object" } }] })
        }
        "tools/call" => json!({ "content": [{ "type": "text", "text": "Sunday" }] }),
        _ => json!({}),
    };
    result["resultType"] = json!("complete");
    result["ttlMs"] = json!(0);
    result["cacheScope"] = json!("private");
    Json(json!({ "jsonrpc": "2.0", "id": asked["id"], "result": result })).into_response()
}

#[tokio::test]
async fn an_address_wants_its_key() {
    let server = Server::start();
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = format!("http://{}/mcp", listener.local_addr().unwrap());
    let router = Router::new().route("/mcp", post(service));
    tokio::spawn(async { axum::serve(listener, router).await });

    let calendar = |key: &str| json!({ "mcpServers": { "calendar": { "type": "http", "url": address, "headers": { "X-Key": key } } } });
    server.post("/v1/connections", calendar("wrong")).await;
    until(&server, "needs-auth").await;
    server.post("/v1/connections", calendar("right")).await;
    let shown = until(&server, "connected").await;
    assert_eq!(
        (&shown["tools"], &shown["url"]),
        (&json!(1), &json!(address))
    );
    assert!(
        !shown.to_string().contains("right"),
        "keys stay on the server"
    );

    for wrong in [
        json!({}),
        json!({ "x": {} }),
        json!({ "Calendar": { "command": "x" } }),
    ] {
        let (status, _) = server.post("/v1/connections", wrong).await;
        assert_eq!(status, StatusCode::BAD_REQUEST);
    }
}

#[tokio::test]
async fn a_question_comes_back_before_its_service_does() {
    let (openai, server) = ready().await;
    let router = || Router::new().route("/mcp", post(service));
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let address = listener.local_addr().unwrap();
    let there = tokio::spawn(async move { axum::serve(listener, router()).await });
    let calendar = json!({ "type": "http", "url": format!("http://{address}/mcp"), "headers": { "X-Key": "right" } });
    let calendar = json!({ "mcpServers": { "calendar": calendar } });
    server.post("/v1/connections", calendar).await;
    until(&server, "connected").await;
    openai.answers([vec![calls("mcp_calendar", "today", json!({}))]]);
    say(&server, &scenario()["chat.question"]).await;

    there.abort();
    let _ = there.await;
    let server = server.restart().await;
    let again = asking(&server).await;
    until(&server, "failed").await;

    // Once the user says yes, it tries to reach the service again.
    let listener = TcpListener::bind(address).await.unwrap();
    tokio::spawn(async move { axum::serve(listener, router()).await });
    openai.answers([vec![says(&scenario()["chat.found"])]]);
    agree(&server, &again, false).await;
    let asked = openai.asked().pop().unwrap()["input"].take();
    let result = asked.as_array().unwrap().last().unwrap();
    assert_eq!(result["output"], "Sunday", "{asked:#}");
}
