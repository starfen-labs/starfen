//! The folders of conversations that came without one: nobody has to tidy them up, and nothing in
//! them is lost.

use std::{
    fs::{self, File},
    path::{Path, PathBuf},
    time::{Duration, SystemTime},
};

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};

use super::server::{Server, TRASH, id, read};

const DAY: u64 = 24 * 60 * 60;

/// Work that has a name, and something in its folder. Returns its conversation.
async fn work(server: &Server) -> Value {
    let response = server.ask("say hello", json!({})).await;
    let path = address(&response["conversation"]);
    let named = json!({ "metadata": { "title": &scenario()["work.title"] } });
    let (status, conversation) = server.post(&path, named).await;
    assert_eq!(status, StatusCode::OK, "{conversation}");
    assert!(server.folder(&conversation).join("heard").is_file());
    conversation
}

fn address(conversation: &Value) -> String {
    format!("/v1/conversations/{}", id(conversation))
}

fn workspace(conversation: &Value) -> String {
    format!("/v1/workspaces/{}", id(conversation))
}

/// Say more to its agent.
async fn go_on(server: &Server, conversation: &Value) {
    let more = json!({ "conversation": id(conversation) });
    let response = server.ask("say more", more).await;
    assert_eq!(response["status"], "completed", "{response:#}");
}

/// As if nobody used a folder for that many days.
fn age(folder: &Path, days: u64) {
    let then = SystemTime::now() - Duration::from_secs(days * DAY);
    let files = fs::read_dir(folder).unwrap().map(|one| one.unwrap().path());
    for one in files.chain([folder.to_owned()]) {
        File::open(one).unwrap().set_modified(then).unwrap();
    }
}

/// Everyone's agent is asleep afterwards, as it is once nobody said anything for a while.
async fn a_day_later(server: Server) -> Server {
    let server = server.restart().await;
    server.working.tidy_workspaces().await;
    server
}

fn in_trash(server: &Server) -> PathBuf {
    let title = &scenario()["work.title"];
    let trash = server.dir.path().join(TRASH);
    trash.join(format!("{title} (Starfen)"))
}

#[tokio::test]
async fn the_one_that_was_used_last_comes_first() {
    let server = Server::start();
    let (first, second) = (work(&server).await, work(&server).await);
    let server = a_day_later(server).await;
    let listed = || async {
        let (_, all) = server.get("/v1/workspaces").await;
        let ids = all["data"].as_array().unwrap().iter();
        ids.map(|one| id(one).to_owned()).collect::<Vec<_>>()
    };
    age(&server.folder(&first), 2);
    age(&server.folder(&second), 9);
    assert_eq!(listed().await, [id(&first), id(&second)]);
    age(&server.folder(&first), 20);
    assert_eq!(listed().await, [id(&second), id(&first)]);
}

#[tokio::test]
async fn one_that_nobody_used_for_a_while_goes_and_comes_back() {
    let server = Server::start();
    let conversation = work(&server).await;
    let (folder, trash) = (server.folder(&conversation), in_trash(&server));
    let (_, one) = server.get(&workspace(&conversation)).await;
    assert_eq!(one["object"], "workspace");
    assert_eq!(one["id"], conversation["id"]);
    assert_eq!(one["name"], scenario()["work.title"]);
    assert_eq!(one["created_at"], conversation["created_at"]);
    assert_eq!(one["path"], folder.display().to_string());
    assert_eq!(
        (&one["status"], &one["kept"]),
        (&json!("idle"), &json!(false))
    );
    assert!(one["usage_bytes"].as_u64().unwrap() >= 4096, "{one}");
    let [used, goes] = ["last_active_at", "expires_at"].map(|time| one[time].as_u64().unwrap());
    assert_eq!(goes - used, 30 * DAY);

    // It has nothing to do, but it still runs there.
    age(&folder, 31);
    server.working.tidy_workspaces().await;
    assert!(folder.is_dir());
    age(&folder, 29);
    let server = a_day_later(server).await;
    assert!(folder.is_dir());
    age(&folder, 31);
    server.working.tidy_workspaces().await;
    assert!(!folder.exists());
    assert!(read(&trash.join("heard")).contains("say hello"));
    let (_, all) = server.get("/v1/workspaces").await;
    let one = &all["data"][0];
    assert_eq!(one["status"], "trashed");
    assert_eq!(one["path"], trash.display().to_string());
    assert!(
        one["trashed_at"].is_u64() && one["expires_at"].is_null(),
        "{one}"
    );
    assert!(one["usage_bytes"].as_u64().unwrap() >= 4096, "{one}");

    // Whoever only looks doesn't get it back, also when they have its agent ready.
    let (_, shown) = server.post(&address(&conversation), json!({})).await;
    assert_eq!(shown["agent"]["workspace_trashed_at"], one["trashed_at"]);
    assert_eq!(shown["agent"]["workspace"], folder.display().to_string());
    assert!(!folder.exists());
    go_on(&server, &conversation).await;
    let heard = server.heard(&conversation);
    assert!(
        heard.contains("say hello") && heard.contains("say more"),
        "{heard}"
    );
    assert!(!trash.exists());
    let (_, shown) = server.get(&address(&conversation)).await;
    assert!(shown["agent"]["workspace_trashed_at"].is_null());

    // Once the user emptied the Trash, there's nothing to get back, and it begins anew.
    let server = server.restart().await;
    age(&folder, 31);
    server.working.tidy_workspaces().await;
    fs::remove_dir_all(server.dir.path().join(TRASH)).unwrap();
    assert_eq!(server.get("/v1/workspaces").await.1["data"], json!([]));
    let (_, shown) = server.post(&address(&conversation), json!({})).await;
    assert!(shown["agent"]["workspace_trashed_at"].is_null());
    assert!(folder.is_dir() && !folder.join("heard").exists());
}

#[tokio::test]
async fn looking_makes_none_and_an_empty_one_goes() {
    let server = Server::start();
    let agent = json!({ "metadata": { "agent": "claude-code" } });
    let (_, conversation) = server.post("/v1/conversations", agent).await;
    let folder = server.folder(&conversation);
    let server = server.restart().await;
    // The stand-in writes down what it hears. Others leave nothing behind.
    fs::remove_dir_all(&folder).unwrap();
    fs::create_dir(&folder).unwrap();
    server.working.tidy_workspaces().await;
    assert!(!folder.exists());
    let (_, shown) = server.get(&address(&conversation)).await;
    assert_eq!(shown["agent"]["workspace"], folder.display().to_string());
    server.get("/v1/conversations").await;
    assert_eq!(server.get("/v1/workspaces").await.1["data"], json!([]));
    let (status, _) = server.get(&workspace(&conversation)).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert!(!folder.exists());
    assert!(!server.dir.path().join(TRASH).exists());
}

#[tokio::test]
async fn the_user_keeps_one_or_none_or_all() {
    let server = Server::start();
    let conversation = work(&server).await;
    let (folder, path) = (server.folder(&conversation), workspace(&conversation));
    let (status, one) = server.post(&path, json!({ "kept": true })).await;
    assert_eq!(status, StatusCode::OK, "{one}");
    assert_eq!(
        (&one["kept"], &one["expires_at"]),
        (&json!(true), &Value::Null)
    );
    age(&folder, 400);
    let server = a_day_later(server).await;
    assert!(folder.is_dir());

    let (_, one) = server.post(&path, json!({ "kept": false })).await;
    assert!(one["expires_at"].is_i64(), "{one}");
    let tidy = |tidy: Value| server.post("/v1/machine", json!({ "workspaces": tidy }));
    let (_, machine) = tidy(json!({ "on": false })).await;
    assert_eq!(
        machine["workspaces"],
        json!({ "on": false, "keep_days": 30 })
    );
    assert!(server.get(&path).await.1["expires_at"].is_null());
    server.working.tidy_workspaces().await;
    assert!(folder.is_dir());

    for wrong in [
        json!({ "keep_days": 0 }),
        json!({ "keep_days": 366 }),
        json!(7),
    ] {
        let (status, answer) = tidy(wrong).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{answer}");
    }
    age(&folder, 8);
    tidy(json!({ "on": true, "keep_days": 7 })).await;
    server.working.tidy_workspaces().await;
    assert!(!folder.exists());
}

#[tokio::test]
async fn the_user_moves_one_there_and_back() {
    let server = Server::start();
    let conversation = work(&server).await;
    let (folder, path) = (server.folder(&conversation), workspace(&conversation));
    let (status, deleted) = server.delete(&path).await;
    assert_eq!(status, StatusCode::OK);
    let gone = json!({ "id": conversation["id"], "object": "workspace.deleted", "deleted": true });
    assert_eq!(deleted, gone);
    assert!(!folder.exists() && in_trash(&server).is_dir());
    // Once more is no mistake, and the conversation is still there.
    assert_eq!(server.delete(&path).await.0, StatusCode::OK);
    assert_eq!(server.get(&address(&conversation)).await.0, StatusCode::OK);

    let restore = format!("{path}/restore");
    let (status, one) = server.post(&restore, json!({})).await;
    assert_eq!((status, &one["status"]), (StatusCode::OK, &json!("idle")));
    assert!(folder.join("heard").is_file());
    for unknown in ["conv_0", "..", "%2E%2E%2Fagents", "machine.json"] {
        let path = format!("/v1/workspaces/{unknown}");
        assert_eq!(server.delete(&path).await.0, StatusCode::NOT_FOUND);
    }
}

#[tokio::test]
async fn one_where_someone_works_stays() {
    let server = Server::start();
    let conversation = work(&server).await;
    let (folder, path) = (server.folder(&conversation), workspace(&conversation));
    let here = json!({ "workspace": folder, "agent": "claude-code" });
    let (_, other) = server
        .post("/v1/conversations", json!({ "metadata": here }))
        .await;
    let more = json!({ "conversation": id(&other), "background": true });
    let waiting = server.ask("wait", more).await;
    age(&folder, 31);
    let (_, one) = server.get(&path).await;
    assert_eq!(
        (&one["status"], &one["expires_at"]),
        (&json!("in_use"), &Value::Null)
    );
    let (status, refused) = server.delete(&path).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(refused["error"]["code"], "workspace_in_use");
    server.working.tidy_workspaces().await;
    assert!(folder.is_dir());

    // Also once it's done, it's still the folder of the other one.
    let cancel = format!("/v1/responses/{}/cancel", id(&waiting));
    server.post(&cancel, json!({})).await;
    server.delete(&address(&conversation)).await;
    assert!(folder.join("heard").is_file());
    server.delete(&address(&other)).await;
    assert!(
        folder.join("heard").is_file(),
        "its name isn't that of the other one"
    );
    age(&folder, 31);
    let server = a_day_later(server).await;
    assert!(!folder.exists());
    assert!(
        server
            .dir
            .path()
            .join(TRASH)
            .join("Starfen/heard")
            .is_file()
    );
}

#[tokio::test]
async fn what_deleted_work_leaves_is_in_the_trash() {
    let server = Server::start();
    let (empty, conversation) = (work(&server).await, work(&server).await);
    let server = server.restart().await;
    let folder = server.folder(&empty);
    fs::remove_dir_all(&folder).unwrap();
    fs::create_dir(&folder).unwrap();
    server.delete(&address(&empty)).await;
    assert!(!folder.exists() && !in_trash(&server).exists());

    server.delete(&address(&conversation)).await;
    assert!(!server.folder(&conversation).exists());
    assert!(in_trash(&server).join("heard").is_file());
    let (_, all) = server.get("/v1/workspaces").await;
    let one = &all["data"][0];
    assert_eq!(
        (&one["status"], &one["name"]),
        (&json!("trashed"), &Value::Null)
    );
}
