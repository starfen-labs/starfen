//! What the user decided about this computer, and the work that the Personal Agent gives to others
//! there.

use std::{fs, sync::Arc, time::Duration};

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};
use tempfile::TempDir;
use tokio::time;

use super::{
    openai::{OpenAi, calls, says},
    personal::{agree, ready, say},
    server::{Server, filled, folder, id, request},
};

/// Let Claude Code take work, in a folder of the user that has another one called `shop`.
async fn lead(server: &Server) -> Arc<TempDir> {
    let code = folder();
    fs::create_dir(code.path().join(&scenario()["folders.site"])).unwrap();
    let led =
        json!({ "led": true, "about": &scenario()["work.about"], "model": "big", "effort": "low" });
    let patch = json!({ "agents": { "claude-code": led }, "folders": [code.path()] });
    let (status, machine) = server.post("/v1/machine", patch).await;
    assert_eq!(status, StatusCode::OK, "{machine}");
    code
}

fn give(task: &str) -> Value {
    let work = json!({ "agent": "claude-code", "title": &scenario()["work.title"], "task": task, "folder": &scenario()["folders.site"] });
    calls("agents", "give", work)
}

/// The conversation where the Personal Agent always is.
async fn home(server: &Server) -> Value {
    json!({ "id": server.get("/v1/models/personal").await.1["conversation"] })
}

/// What's known about a conversation.
async fn conversation(server: &Server, id: &Value) -> Value {
    let path = format!("/v1/conversations/{}", id.as_str().unwrap());
    server.get(&path).await.1
}

/// What's new for the model in a request.
fn news(asked: &Value) -> String {
    let last = asked["input"].as_array().unwrap().iter().rev();
    last.take(4).map(Value::to_string).collect()
}

/// Wait until the model read this, right in the middle of something or because it woke up for that.
async fn until_it_reads(openai: &OpenAi, words: &str) -> String {
    for _ in 0..500 {
        let asked = openai.asked();
        let mut asked = asked.iter().rev().map(news);
        if let Some(asked) = asked.find(|asked| asked.contains(words)) {
            return asked;
        }
        time::sleep(Duration::from_millis(20)).await;
    }
    panic!("it never read that: {:#?}", openai.asked().last());
}

#[tokio::test]
async fn the_user_decides_what_this_computer_has() {
    let server = Server::start();
    let (_, machine) = server.get("/v1/machine").await;
    let claude = &machine["agents"]["claude-code"];
    assert_eq!(claude["name"], "Claude Code");
    assert_eq!(claude["installed"], true);
    assert_eq!(claude["modes"][0]["id"], "approval-required");
    assert_eq!(
        (&claude["on"], &claude["led"]),
        (&json!(true), &json!(false))
    );
    assert!(machine["agents"]["personal"].is_null(), "{machine}");
    assert!(machine["others"].is_array());

    for wrong in [
        json!({ "agents": { "nobody": { "led": true } } }),
        json!({ "agents": { "claude-code": { "led": "yes" } } }),
        json!({ "agents": { "claude-code": { "permissions": "all" } } }),
        json!({ "folders": ["/not/here"] }),
        json!({ "at_once": 0 }),
    ] {
        let (status, _) = server.post("/v1/machine", wrong.clone()).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{wrong}");
    }
    assert_eq!(server.get("/v1/machine").await.1, machine);

    // One that's switched off is gone for everyone, also after a restart.
    let response = server.ask("wait", json!({ "background": true })).await;
    let off = json!({ "agents": { "claude-code": { "on": false } } });
    server.post("/v1/machine", off).await;
    let response = format!("/v1/responses/{}", id(&response));
    while server.get(&response).await.1["status"] != "cancelled" {
        time::sleep(Duration::from_millis(20)).await;
    }
    let server = server.restart().await;
    let (_, models) = server.get("/v1/models").await;
    assert!(!models.to_string().contains("claude-code"), "{models}");
    let (status, answer) = server
        .post("/v1/responses", request("say hi", json!({})))
        .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert!(answer.to_string().contains("switched off"), "{answer}");
    let back = json!({ "agents": { "claude-code": null } });
    server.post("/v1/machine", back).await;
    server.ask("say hi", json!({})).await;
}

#[tokio::test]
async fn everything_new_begins_with_the_model_that_the_user_chose() {
    let server = Server::start();
    // The agent itself says what there is. It needs no conversation for that.
    let (_, claude) = server.get("/v1/models/claude-code?include=models").await;
    assert_eq!(claude["models"][0]["id"], "big", "{claude}");
    assert_eq!(claude["models"][0]["efforts"], json!(["low", "high"]));
    let (_, all) = server.get("/v1/conversations").await;
    assert_eq!(all["data"], json!([]));
    let (status, _) = server
        .get("/v1/models/claude-code?include=everything")
        .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    let chosen = json!({ "agents": { "claude-code": { "model": "big", "effort": "low" } } });
    server.post("/v1/machine", chosen).await;
    for (wanted, model, effort) in [
        (json!({}), json!("big"), json!("low")),
        // What someone wants for only this one counts more.
        (json!({ "model": "small" }), json!("small"), Value::Null),
        (json!({ "effort": "high" }), json!("big"), json!("high")),
        // This isn't new, so it stays the way it was.
        (json!({ "session": "old" }), Value::Null, Value::Null),
    ] {
        let mut metadata = wanted.clone();
        metadata["agent"] = json!("claude-code");
        let new = json!({ "metadata": metadata });
        let (_, window) = server.post("/v1/conversations", new).await;
        assert_eq!(window["metadata"]["model"], model, "{wanted}");
        assert_eq!(window["metadata"]["effort"], effort, "{wanted}");
    }

    // The same without opening a window first, and its program hears about it.
    let response = server.ask("say hi", json!({})).await;
    let window = conversation(&server, &response["conversation"]["id"]).await;
    assert_eq!(window["metadata"]["model"], "big");
    let heard = server.heard(&window);
    assert!(heard.contains("--model=big --effort=low"), "{heard}");
}

#[tokio::test]
async fn it_gives_work_and_hears_what_comes_of_it() {
    let (openai, server) = ready().await;
    openai.answers([vec![says(&scenario()["chat.nobody"])]]);
    say(&server, &scenario()["chat.delegate"]).await;
    let asked = openai.asked().pop().unwrap();
    assert!(asked.to_string().contains("doesn't let you give them work"));
    assert!(!asked["tools"].to_string().contains("starfen_agents"));

    // The user sees all that the other one gets to know, and where it goes.
    let code = lead(&server).await;
    openai.answers([vec![give("listen")], vec![says(&scenario()["chat.on_it"])]]);
    let response = say(&server, &scenario()["chat.again"]).await;
    let asked = openai.asked().pop().unwrap();
    assert!(news(&asked).contains(filled("`claude-code`: Claude Code. {work.about}")));
    let ask = &response["output"].as_array().unwrap().last().unwrap()["action"];
    assert_eq!(ask["about"], filled("Claude Code: {work.title}\n\nlisten"));
    let reason = ask["reason"].as_str().unwrap();
    assert!(
        reason.contains(filled("/{folders.site}. It asks before")),
        "{reason}"
    );
    assert!(ask["conversation"].is_null());

    let response = agree(&server, &response, true).await;
    let call = &response["output"][0];
    let work = call["action"]["conversation"].clone();
    let output = call["output"].as_str().unwrap();
    assert!(output.contains("It's at work now"), "{output}");
    assert!(output.contains(work.as_str().unwrap()), "{output}");
    let window = conversation(&server, &work).await;
    let metadata = &window["metadata"];
    assert_eq!(metadata["given_by"], "personal");
    assert_eq!(metadata["title"], &scenario()["work.title"]);
    assert_eq!(metadata["permissions"], "approval-required");
    assert_eq!(metadata["model"], "big");
    assert_eq!(metadata["effort"], "low");
    assert!(
        metadata["workspace"]
            .as_str()
            .unwrap()
            .ends_with(filled("/{folders.site}"))
    );
    let home = home(&server).await;
    let agent = server.until(&home, |agent| agent["status"] == "idle").await;
    let task = &agent["background"][0];
    assert_eq!(task["description"], filled("Claude Code: {work.title}"));
    assert_eq!(task["conversation"], work);

    // It's still at it, so it hears more right there. What comes of that wakes the one who gave it.
    let more = json!({ "work": work, "text": filled("say {work.news}") });
    openai.answers([
        vec![calls("agents", "say", more)],
        vec![says(&scenario()["chat.told"])],
        vec![says(&scenario()["chat.built"])],
    ]);
    let response = say(&server, &scenario()["chat.pass_on"]).await;
    let reason = &response["output"].as_array().unwrap().last().unwrap()["action"]["reason"];
    assert!(
        reason
            .as_str()
            .unwrap()
            .starts_with(filled("For “{work.title}”, in "))
    );
    let response = agree(&server, &response, false).await;
    assert_eq!(response["output"][0]["status"], "completed", "{response:#}");
    let heard = until_it_reads(
        &openai,
        filled("This is done now: Claude Code: {work.title}"),
    )
    .await;
    assert!(heard.contains(&scenario()["work.news"]), "{heard}");

    // Something can go on in its background. Once that's over, it may have more to say.
    openai.answers([
        vec![give("later")],
        vec![says(&scenario()["chat.on_it"])],
        vec![says(&scenario()["chat.done_too"])],
    ]);
    say(&server, &scenario()["chat.longer"]).await;
    let heard = until_it_reads(&openai, "this still goes on there: Waits").await;
    assert!(heard.contains("Started."), "{heard}");
    fs::write(code.path().join(filled("{folders.site}/done")), "").unwrap();
    until_it_reads(&openai, &scenario()["work.finished"]).await;
}

#[tokio::test]
async fn it_hears_when_only_the_user_can_help() {
    let (openai, server) = ready().await;
    let _code = lead(&server).await;
    openai.answers([vec![give("run ls")], vec![says(&scenario()["chat.on_it"])]]);
    let response = say(&server, &scenario()["chat.look_at"]).await;
    let response = agree(&server, &response, false).await;
    let work = response["output"][0]["action"]["conversation"].clone();
    let home = home(&server).await;
    let waits =
        |agent: &Value| agent["status"] == "idle" && agent["background"][0]["status"] == "waiting";
    server.until(&home, waits).await;

    // Often the user answers by themselves. After a while, it's worth a word.
    let more = json!({ "work": work, "text": &scenario()["chat.yes"] });
    openai.answers([
        vec![calls("agents", "say", more)],
        vec![says(&scenario()["chat.needs_you"])],
    ]);
    time::pause();
    time::advance(Duration::from_secs(31)).await;
    time::resume();
    let heard = until_it_reads(&openai, "only the user can give").await;
    assert!(heard.contains("can't go on without the user"), "{heard}");
    server.until(&home, waits).await;

    // They say yes, in the window where it waits.
    openai.answers([vec![says(&scenario()["chat.looked"])]]);
    let window = conversation(&server, &work).await;
    let asks = window["agent"]["response"].as_str().unwrap();
    let asks = server.get(&format!("/v1/responses/{asks}")).await.1;
    let ask = asks["output"].as_array().unwrap().last().unwrap()["id"].clone();
    let yes =
        json!([{ "type": "mcp_approval_response", "approval_request_id": ask, "approve": true }]);
    server
        .ask(yes, json!({ "previous_response_id": asks["id"] }))
        .await;
    until_it_reads(
        &openai,
        filled("This is done now: Claude Code: {work.title}"),
    )
    .await;
}

#[tokio::test]
async fn it_goes_only_as_far_as_the_user_allows() {
    let (openai, server) = ready().await;
    let code = lead(&server).await;
    let all = json!({ "folders": [code.path(), server.dir.path()], "at_once": 1 });
    server.post("/v1/machine", all).await;

    // The user doesn't have to say no to any of these.
    let to = |agent: &str, folder: &str, task: &str| {
        let work = json!({ "agent": agent, "title": "Something", "task": task, "folder": folder });
        vec![calls("agents", "give", work)]
    };
    openai.answers([
        to("personal", &scenario()["folders.site"], "say hi"),
        to("claude-code", "/etc", "say hi"),
        to("claude-code", "workspaces", "say hi"),
        to("claude-code", &scenario()["folders.site"], "/clear"),
        vec![calls("agents", "look", json!({ "work": "conv_made_up" }))],
        vec![says(&scenario()["chat.none_works"])],
    ]);
    let response = say(&server, &scenario()["chat.try_all"]).await;
    let failed = response["output"].as_array().unwrap().iter();
    let failed = failed.filter(|item| item["status"] == "failed");
    assert_eq!(failed.count(), 5, "{response:#}");

    // Only so much of it goes on at the same time. The user can stop it, and then nobody has to
    // hear about it.
    openai.answers([
        vec![give("wait")],
        vec![give("wait")],
        vec![says(&scenario()["chat.one_will_do"])],
    ]);
    let response = say(&server, &scenario()["chat.twice"]).await;
    let response = agree(&server, &response, true).await;
    let calls = response["output"].as_array().unwrap();
    assert_eq!(calls[0]["status"], "completed", "{response:#}");
    assert!(
        calls[1]["error"].to_string().contains("The user allows 1"),
        "{response:#}"
    );
    let home = home(&server).await;
    let stop = format!(
        "/v1/conversations/{}/background/{}",
        id(&home),
        id(&calls[0])
    );
    let (status, _) = server.delete(&stop).await;
    assert_eq!(status, StatusCode::OK);
    let is_over = |agent: &Value| agent["background"][0]["status"] == "scheduled";
    let agent = server.until(&home, is_over).await;
    assert_eq!(agent["response"], response["id"]);
    let window = conversation(&server, &calls[0]["action"]["conversation"]).await;
    assert_eq!(window["agent"]["status"], "idle");

    // If Starfen is restarted in between, it knows that this broke off, and that it can go on.
    openai.answers([vec![give("wait")], vec![says(&scenario()["chat.on_it"])]]);
    say(&server, &scenario()["chat.once_more"]).await;
    let server = server.restart().await;
    openai.answers([vec![says(&scenario()["chat.know"])]]);
    say(&server, &scenario()["chat.how_far"]).await;
    let asked = openai.asked().pop().unwrap().to_string();
    let broke_off = filled("because Starfen was restarted: Claude Code: {work.title}");
    assert!(asked.contains(broke_off), "{asked}");
    assert!(asked.contains("still knows all about it"), "{asked}");
}
