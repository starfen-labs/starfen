//! `/v1/conversations` and the items in them.

use std::fs;

use axum::{
    body::Body,
    http::{Method, StatusCode},
};
use scenarios::scenario;
use serde_json::{Value, json};

use crate::server::{Server, id};

fn texts(list: &Value) -> Vec<&str> {
    let items = list["data"].as_array().unwrap().iter();
    items
        .map(|item| item["content"][0]["text"].as_str().unwrap())
        .collect()
}

#[tokio::test]
async fn a_conversation_from_start_to_finish() {
    let server = Server::start();
    let request = json!({
        "metadata": { "title": "Trip" },
        "items": [{ "role": "user", "content": "Hello" }],
    });
    let (status, created) = server.post("/v1/conversations", request).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(created["object"], "conversation");
    assert!(created["created_at"].as_i64().unwrap() > 1_700_000_000);
    assert_eq!(created["metadata"], json!({ "title": "Trip" }));

    let path = format!("/v1/conversations/{}", created["id"].as_str().unwrap());
    assert_eq!(server.get(&path).await, (StatusCode::OK, created.clone()));

    let change = json!({ "metadata": { "title": "Trip to Kyoto" } });
    let (_, updated) = server.post(&path, change).await;
    assert_eq!(updated["metadata"]["title"], "Trip to Kyoto");
    assert_eq!(updated["id"], created["id"]);

    let (status, deleted) = server.delete(&path).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(deleted["object"], "conversation.deleted");
    assert_eq!(deleted["deleted"], true);

    for gone in [
        server.get(&path).await,
        server.get(&format!("{path}/items")).await,
        server.delete(&path).await,
        server.post(&path, json!({ "metadata": {} })).await,
    ] {
        assert_eq!(gone.0, StatusCode::NOT_FOUND, "{}", gone.1);
    }
}

#[tokio::test]
async fn only_an_empty_folder_goes_with_its_conversation() {
    let server = Server::start();
    for is_empty in [true, false] {
        let request = json!({ "metadata": { "agent": "personal" } });
        let (_, created) = server.post("/v1/conversations", request).await;
        let path = format!("/v1/conversations/{}", id(&created));
        server.get(&path).await;
        let folder = server.folder(&created);
        assert!(folder.is_dir());
        if !is_empty {
            fs::write(folder.join(&scenario()["files.page"]), "Hello").unwrap();
        }
        server.delete(&path).await;
        assert_eq!(folder.is_dir(), !is_empty);
    }
}

#[tokio::test]
async fn items_are_completed_and_kept_in_order() {
    let server = Server::start();
    let path = server.conversation(&["one"]).await;
    let more = json!({ "items": [
        { "role": "assistant", "content": "two", "phase": "final_answer" },
        { "type": "function_call_output", "call_id": "call_1", "output": "three" },
    ]});
    let (status, added) = server.post(&format!("{path}/items"), more).await;
    assert_eq!(status, StatusCode::OK);

    let message = &added["data"][0];
    assert!(message["id"].as_str().unwrap().starts_with("msg_"));
    assert_eq!(message["type"], "message");
    assert_eq!(message["status"], "completed");
    assert_eq!(message["phase"], "final_answer", "other fields are kept");
    let content = json!([
        { "type": "output_text", "text": "two", "annotations": [], "logprobs": [] }
    ]);
    assert_eq!(message["content"], content);
    let output = &added["data"][1];
    assert_eq!(output["call_id"], "call_1");

    let (_, newest) = server.get(&format!("{path}/items")).await;
    assert_eq!(newest["data"][0], *output);
    let (_, oldest) = server.get(&format!("{path}/items?order=asc")).await;
    assert_eq!(oldest["data"][0]["content"][0]["text"], "one");
    assert_eq!(oldest["first_id"], oldest["data"][0]["id"]);
    assert_eq!(oldest["last_id"], output["id"]);

    let one = format!("{path}/items/{}", output["id"].as_str().unwrap());
    assert_eq!(server.get(&one).await.1, *output);
    let (status, conversation) = server.delete(&one).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(conversation["object"], "conversation");
    assert_eq!(server.get(&one).await.0, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn lists_come_in_pages() {
    let server = Server::start();
    let path = server.conversation(&["1", "2", "3", "4", "5"]).await;
    let mut seen = Vec::new();
    let mut after = String::new();
    loop {
        let address = format!("{path}/items?order=asc&limit=2{after}");
        let (status, page) = server.get(&address).await;
        assert_eq!(status, StatusCode::OK);
        seen.extend(texts(&page).into_iter().map(str::to_owned));
        if page["has_more"] == false {
            break;
        }
        after = format!("&after={}", page["last_id"].as_str().unwrap());
    }
    assert_eq!(seen, ["1", "2", "3", "4", "5"]);

    let other = server.conversation(&["other"]).await;
    let (_, all) = server.get("/v1/conversations").await;
    let ids: Vec<_> = all["data"].as_array().unwrap().iter().collect();
    assert!(other.ends_with(ids[0]["id"].as_str().unwrap()));
    assert!(path.ends_with(ids[1]["id"].as_str().unwrap()));

    let (_, foreign) = server.get(&format!("{other}/items")).await;
    let foreign = foreign["last_id"].as_str().unwrap();
    for query in [
        "limit=0",
        "limit=101",
        "limit=x",
        "order=up",
        &format!("after={foreign}"),
    ] {
        let (status, body) = server.get(&format!("{path}/items?{query}")).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{query} {body}");
    }
}

#[tokio::test]
async fn bad_requests_explain_themselves() {
    let server = Server::start();
    let pairs = |count: usize, length: usize| {
        let pair = |index| (format!("key{index}"), json!("x".repeat(length)));
        json!({ "metadata": (0..count).map(pair).collect::<serde_json::Map<_, _>>() })
    };
    assert_eq!(
        server.post("/v1/conversations", pairs(16, 512)).await.0,
        StatusCode::OK
    );

    let message = |content: Value| json!({ "items": [{ "role": "user", "content": content }] });
    for body in [
        pairs(17, 1),
        pairs(1, 513),
        json!({ "metadata": { "count": 1 } }),
        json!({ "items": ["hello"] }),
        json!({ "items": [{ "role": "stranger", "content": "hi" }] }),
        message(json!(null)),
        message(json!([{ "text": "a part without a type" }])),
        json!({ "items": vec![json!({ "role": "user", "content": "hi" }); 21] }),
    ] {
        let (status, answer) = server.post("/v1/conversations", body.clone()).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(answer["error"]["type"], "invalid_request_error");
        assert!(!answer["error"]["message"].as_str().unwrap().is_empty());
    }
    let broken = Body::from("{");
    let (status, answer) = server
        .send(Method::POST, "/v1/conversations", Some(&server.key), broken)
        .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(answer["error"]["type"], "invalid_request_error");

    let (_, all) = server.get("/v1/conversations").await;
    assert_eq!(
        all["data"].as_array().unwrap().len(),
        1,
        "nothing half-made"
    );
}

#[tokio::test]
async fn an_agent_tells_about_itself() {
    let server = Server::start();
    let body = json!({ "metadata": { "agent": "claude-code" } });
    let (status, conversation) = server.post("/v1/conversations", body).await;
    assert_eq!(status, StatusCode::OK, "{conversation}");
    assert_eq!(conversation["agent"]["status"], "idle");
    // Its settings come last.
    let is_complete = |agent: &Value| agent["effort"] == "high";
    let agent = server.until(&conversation, is_complete).await;
    let s = scenario();
    let expected = json!({
        "name": "claude-code",
        "status": "idle",
        "response": null,
        "background": [],
        "version": "9.9.9",
        "model": "Normal",
        "models": [{
            "id": "big", "name": "Big", "description": "", "efforts": ["low", "high"],
            "is_default": false,
        }],
        "effort": "high",
        "context": { "used": 1200, "limit": 200_000 },
        "skills": [{ "name": s["commands.first"], "description": s["commands.first_about"] }],
        "mcp_servers": [{ "name": "files", "status": "connected", "tools": 2 }],
        "instructions": [{ "path": "/home/CLAUDE.md", "tokens": 40 }],
        "commands": [
            { "name": s["commands.first"], "description": s["commands.first_about"], "hint": s["commands.first_hint"], "aliases": [] },
            { "name": s["commands.second"], "description": s["commands.second_about"], "hint": "", "aliases": [s["commands.second_alias"]] },
        ],
        "quota": { "plan": "", "limits": [], "day": [], "week": [], "cost": 0.0 },
        "workspace": server.folder(&conversation),
        "folders": [],
    });
    assert_eq!(agent, expected, "and nothing about the user's account");
    // It also has the files that the user gives agents, but that's no news to the user.
    let given = format!("--add-dir={}", server.dir.path().join("files").display());
    assert!(server.heard(&conversation).contains(&given));

    let (_, all) = server.get("/v1/conversations").await;
    let expected =
        json!({ "name": "claude-code", "status": "idle", "response": null, "background": [] });
    assert_eq!(all["data"][0]["agent"], expected);

    // After a restart of the server it's asleep, until a client gets it ready.
    let server = server.restart().await;
    let path = format!("/v1/conversations/{}", id(&conversation));
    assert_eq!(server.get(&path).await.1["agent"]["status"], "asleep");
    let (_, awake) = server.post(&path, json!({})).await;
    assert_eq!(awake["agent"]["status"], "idle");
}

#[tokio::test]
async fn an_agent_tells_how_much_of_the_plan_is_used_up() {
    let server = Server::start();
    let body = json!({ "metadata": { "agent": "claude-code" } });
    let (_, conversation) = server.post("/v1/conversations", body).await;
    let path = format!("/v1/conversations/{}", id(&conversation));
    let (_, found) = server.get(&format!("{path}?include=agent.quota")).await;
    let session = |used: f64| json!({ "window": "session", "model": null, "used": used, "resets_at": 1_797_333_000 });
    let big = json!({ "window": "week", "model": "Big", "used": 47.0, "resets_at": null });
    let expected = json!({
        "plan": "max",
        "limits": [session(79.5), big],
        "day": [{ "share": 95.0, "advice": "Rest more", "detail": "run /clear" }],
        "week": [],
        "cost": 0.5,
    });
    assert_eq!(found["agent"]["quota"], expected);

    // With each answer come newer numbers for some of it.
    let more = json!({ "conversation": conversation["id"] });
    server.ask("say hi", more).await;
    let is_newer = |agent: &Value| agent["quota"]["limits"] == json!([session(25.0), big]);
    server.until(&conversation, is_newer).await;

    let (status, _) = server.get(&format!("{path}?include=everything")).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn an_agent_needs_a_place_to_work() {
    let server = Server::start();
    for wrong in [
        json!({ "agent": "claude" }),
        json!({ "agent": "claude-code", "workspace": "somewhere" }),
        json!({ "agent": "claude-code", "workspace": "/not/here" }),
        json!({ "agent": "claude-code", "permissions": "everything" }),
    ] {
        let body = json!({ "metadata": wrong });
        let (status, body) = server.post("/v1/conversations", body).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{wrong}");
        assert_eq!(body["error"]["param"], "metadata");
    }
    let (_, all) = server.get("/v1/conversations").await;
    assert_eq!(all["data"], json!([]), "nothing half-made");
}

#[tokio::test]
async fn the_history_comes_from_the_agent() {
    let server = Server::start();
    let place = server.dir.path().join("garden");
    fs::create_dir_all(&place).unwrap();
    fs::write(place.join("session-s1"), "").unwrap(); // So that the agent knows it too.
    let metadata = json!({ "agent": "claude-code", "session": "s1", "workspace": place });
    let body = json!({ "metadata": metadata });
    let (_, conversation) = server.post("/v1/conversations", body).await;
    let path = format!("/v1/conversations/{}/items", id(&conversation));
    assert_eq!(server.get(&path).await.1["data"], json!([]));

    let user = |id: &str, content: Value| json!({ "type": "user", "uuid": id, "message": { "role": "user", "content": content } });
    let agent = |content: Value| json!({ "type": "assistant", "message": { "id": "msg_1", "content": [content] } });
    let call = json!({ "type": "tool_use", "id": "toolu_1", "name": "Bash", "input": { "command": "ls" } });
    let s = scenario();
    let result =
        json!({ "type": "tool_result", "tool_use_id": "toolu_1", "content": s["files.plan"] });
    let mut hidden = user("u9", json!(s["work.subtask"]));
    hidden["isSidechain"] = json!(true);
    let mut summary = user("u5", json!(s["work.summary"]));
    summary["isCompactSummary"] = json!(true);
    let lines = [
        json!({ "type": "session-owner", "accountUuid": "private" }),
        user(
            "u1",
            json!([{ "type": "text", "text": s["chat.question"] }]),
        ),
        agent(json!({ "type": "text", "text": s["chat.look"] })),
        agent(call),
        hidden,
        user("u2", json!([result])),
        user("u3", json!("<task-notification>Done.</task-notification>")),
        json!({ "type": "system", "subtype": "compact_boundary", "uuid": "c1", "compactMetadata": { "preTokens": 900, "postTokens": 90 } }),
        summary,
        user("u4", json!("<command-name>/compact</command-name>")),
    ];
    let folder = server.dir.path().join("claude/projects/somewhere");
    fs::create_dir_all(&folder).unwrap();
    let text: String = lines.iter().map(|line| format!("{line}\n")).collect();
    fs::write(folder.join("s1.jsonl"), text + "{\"type\":\"us").unwrap();

    let (_, items) = server.get(&format!("{path}?order=asc")).await;
    let items = items["data"].as_array().unwrap();
    let ids: Vec<_> = items.iter().map(id).collect();
    assert_eq!(ids, ["u1", "msg_1_0", "toolu_1", "u4", "c1"]);
    assert_eq!(items[0]["content"][0]["text"], s["chat.question"]);
    assert_eq!(items[1]["content"][0]["text"], s["chat.look"]);
    assert_eq!(items[2]["output"], s["files.plan"]);
    assert_eq!(items[3]["content"][0]["text"], "/compact");
    assert_eq!(items[4]["summary"][0]["text"], s["work.summary"]);
    assert_eq!(items[4]["tokens"], json!({ "before": 900, "after": 90 }));

    let (_, page) = server.get(&format!("{path}?limit=2&after=u4")).await;
    assert_eq!(page["data"], json!([items[2], items[1]]));
    assert_eq!(page["has_more"], true);
    let one = format!("{path}/toolu_1");
    assert_eq!(server.get(&one).await.1, items[2]);

    // It's the agent's, so nothing can be added here. But it can go back to before something that
    // the user said.
    let more = json!({ "items": [{ "role": "user", "content": "hi" }] });
    assert_eq!(server.post(&path, more).await.0, StatusCode::BAD_REQUEST);
    assert_eq!(server.delete(&one).await.0, StatusCode::NOT_FOUND);
    let (status, conversation) = server.delete(&format!("{path}/u4")).await;
    assert_eq!(status, StatusCode::OK, "{conversation}");
    let (_, left) = server.get(&format!("{path}?order=asc")).await;
    assert_eq!(
        left["data"],
        json!([items[0], items[1], items[2], items[4]])
    );
}

#[tokio::test]
async fn an_agent_only_takes_an_empty_conversation() {
    let server = Server::start();
    let more = |path: &str| json!({ "conversation": path.rsplit('/').next().unwrap() });
    let empty = server.conversation(&[]).await;
    server.ask("say hi\nand more", more(&empty)).await;
    let (_, conversation) = server.get(&empty).await;
    assert_eq!(conversation["metadata"]["agent"], "claude-code");
    assert_eq!(conversation["metadata"]["title"], "say hi");

    let full = server.conversation(&["Hello"]).await;
    let request = crate::server::request("say hi", more(&full));
    let (status, body) = server.post("/v1/responses", request).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(body["error"]["param"], "conversation");
}

#[tokio::test]
async fn conversations_survive_a_restart() {
    let server = Server::start();
    let path = server.conversation(&["remember me"]).await;
    let server = server.restart().await;
    let (status, items) = server.get(&format!("{path}/items")).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(texts(&items), ["remember me"]);
}
