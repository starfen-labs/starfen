//! `/v1/states`: what clients remember here for the user's other devices.

use axum::{
    body::Body,
    http::{Method, StatusCode},
};
use scenarios::scenario;
use serde_json::{Value, json};

use super::server::Server;

const LOOK: &str = "/v1/states/personal.look";

impl Server {
    /// Writes a state as the device with this key.
    async fn put(&self, path: &str, key: &str, body: Value) -> (StatusCode, Value) {
        let body = Body::from(body.to_string());
        self.send(Method::PUT, path, Some(key), body).await
    }
}

/// How an agent looks, with a state of its own that nobody here has heard of.
fn look() -> Value {
    json!({ "svg": &scenario()["agent.look"], "seconds": 4, "states": { "dancing": { "since": 1 } } })
}

/// The key of another device of the user, which may do this much.
async fn device(server: &Server, scopes: &[&str]) -> String {
    let made = json!({ "name": "Phone", "scopes": scopes });
    let (status, made) = server.owner("POST", "/v1/keys", &[], Some(made)).await;
    assert_eq!(status, StatusCode::OK, "{made}");
    made["key"].as_str().unwrap().into()
}

#[tokio::test]
async fn what_one_device_remembers_the_others_have_too() {
    let server = Server::start();
    let (status, _) = server.get(LOOK).await;
    assert_eq!(status, StatusCode::NOT_FOUND);

    let key = server.key.clone();
    let (status, first) = server.put(LOOK, &key, json!({ "value": look() })).await;
    assert_eq!(status, StatusCode::OK, "{first}");
    assert_eq!(first["id"], "personal.look");
    assert_eq!(first["object"], "state");
    assert_eq!(first["value"], look());
    assert_eq!(first["version"], 1);
    assert!(first["updated_at"].as_i64().unwrap() > 0, "{first}");

    // Another device reads the very same, also after the server started again.
    let phone = device(&server, &["*:read"]).await;
    let server = server.restart().await;
    let (status, read) = server
        .send(Method::GET, LOOK, Some(&phone), Body::empty())
        .await;
    assert_eq!((status, &read), (StatusCode::OK, &first));

    // A list says what there is and which version, and that's enough to know what to read again.
    let (_, _) = server
        .put("/v1/states/a", &key, json!({ "value": 1 }))
        .await;
    let (_, list) = server.get("/v1/states?order=asc").await;
    assert_eq!(list["data"].as_array().unwrap().len(), 2, "{list}");
    let known = json!({
        "id": "personal.look", "object": "state", "version": 1, "updated_at": first["updated_at"],
    });
    assert_eq!(list["data"][0], known);

    let (status, gone) = server.delete(LOOK).await;
    assert_eq!((status, &gone["deleted"]), (StatusCode::OK, &json!(true)));
    let (status, _) = server.delete(LOOK).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}

/// The server knows no kinds of states, so whatever a client comes up with later is kept as well.
#[tokio::test]
async fn a_state_can_be_anything() {
    let server = Server::start();
    let key = server.key.clone();
    let word = &scenario()["chat.hello"];
    for (id, value) in [
        ("a", json!(null)),
        ("a.b:c_d-9", json!(word)),
        ("list", json!([1, 2.5, false, { "deep": [[]] }])),
        ("later", json!({ "states": { "new": { "of": word } } })),
    ] {
        let path = format!("/v1/states/{id}");
        let (status, kept) = server.put(&path, &key, json!({ "value": value })).await;
        assert_eq!(status, StatusCode::OK, "{kept}");
        assert_eq!(server.get(&path).await.1["value"], value);
    }
}

#[tokio::test]
async fn a_patch_changes_only_what_it_names() {
    let server = Server::start();
    let patch = |value: Value| json!({ "value": value });
    let (status, new) = server.post(LOOK, patch(look())).await;
    assert_eq!((status, &new["value"]), (StatusCode::OK, &look()));

    let more = json!({ "states": { "asleep": { "since": 2 } }, "seconds": null });
    let (_, both) = server.post(LOOK, patch(more.clone())).await;
    let mut wanted = look();
    wanted.as_object_mut().unwrap().remove("seconds");
    wanted["states"]["asleep"] = json!({ "since": 2 });
    assert_eq!((&both["value"], &both["version"]), (&wanted, &json!(2)));

    // Saying it again is no change, so nobody is told of one.
    let (_, same) = server.post(LOOK, patch(more)).await;
    assert_eq!(same, both);
}

#[tokio::test]
async fn nobody_overwrites_what_they_havent_read() {
    let server = Server::start();
    let key = server.key.clone();
    let write = |value: i64, version: i64| json!({ "value": value, "version": version });
    let (status, _) = server.put(LOOK, &key, write(1, 0)).await;
    assert_eq!(status, StatusCode::OK);

    // Two devices know version 1, and both want to change it. The second hears that it's too late.
    let (status, _) = server.put(LOOK, &key, write(2, 1)).await;
    assert_eq!(status, StatusCode::OK);
    for late in [
        server.put(LOOK, &key, write(3, 1)).await,
        server.post(LOOK, write(3, 0)).await,
    ] {
        assert_eq!(late.0, StatusCode::CONFLICT);
        let message = late.1["error"]["message"].as_str().unwrap();
        assert!(message.contains("version 2"), "{message}");
    }
    assert_eq!(server.get(LOOK).await.1["value"], 2);
    let (status, _) = server.put("/v1/states/other", &key, write(1, 4)).await;
    assert_eq!(status, StatusCode::CONFLICT);
}

#[tokio::test]
async fn what_cant_be_kept_is_refused() {
    let server = Server::start();
    let key = server.key.clone();
    let long = "a".repeat(201);
    for (id, body, says) in [
        ("a%20b", json!({ "value": 1 }), "ID of a state"),
        ("caf%C3%A9", json!({ "value": 1 }), "ID of a state"),
        (long.as_str(), json!({ "value": 1 }), "up to 200"),
        ("a", json!({}), "value"),
        ("a", json!({ "value": "a".repeat(1 << 20) }), "1 MB"),
    ] {
        let path = format!("/v1/states/{id}");
        let (status, refused) = server.put(&path, &key, body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{id}");
        let message = refused["error"]["message"].as_str().unwrap();
        assert!(message.contains(says), "{message}");
    }
    assert_eq!(server.get("/v1/states").await.1["data"], json!([]));
}

#[tokio::test]
async fn a_key_that_only_looks_changes_no_state() {
    let server = Server::start();
    let (looks, files) = (
        device(&server, &["*:read"]).await,
        device(&server, &["shared:write", "uploads:write"]).await,
    );
    let value = json!({ "value": 1 });
    assert_eq!(server.put(LOOK, &looks, value.clone()).await.0, 403);
    assert_eq!(server.put(LOOK, &files, value.clone()).await.0, 403);
    let writes = device(&server, &["agents:write"]).await;
    assert_eq!(server.put(LOOK, &writes, value).await.0, 200);
    for (key, status) in [(looks, 200), (files, 403)] {
        let read = server.send(Method::GET, LOOK, Some(&key), Body::empty());
        assert_eq!(read.await.0, status);
    }
}
