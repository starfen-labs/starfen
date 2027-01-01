//! Computers, with a stand-in for Lima. Agents use them, and the user can take over.

use std::{fs, time::Duration};

use axum::http::StatusCode;
use base64::{Engine, prelude::BASE64_STANDARD as BASE64};
use scenarios::scenario;
use serde_json::{Value, json};
use tokio::time::sleep;

use super::{
    openai::{OpenAi, calls, says},
    personal::{ready, say},
    screen::{Screen, Viewer},
    server::{Events, Server, filled, id, read},
};

/// A server with a computer that's on.
async fn with_computer() -> (OpenAi, Server, Screen, String) {
    let (openai, server) = ready().await;
    let (screen, path) = turn_on(&server).await;
    (openai, server, screen, path)
}

/// Make the Personal Agent's own computer, and wait until it's on.
pub async fn turn_on(server: &Server) -> (Screen, String) {
    fs::create_dir(server.dir.path().join("computers")).unwrap();
    let screen = Screen::at(&server.dir.path().join("computers/screen.sock"));
    let own = json!({ "agent": "personal" });
    let (status, computer) = server.post("/v1/computers", own).await;
    assert_eq!(status, StatusCode::OK, "{computer}");
    let path = format!("/v1/computers/{}", id(&computer));
    until(server, &path, "running").await;
    (screen, path)
}

async fn until(server: &Server, path: &str, status: &str) -> Value {
    for _ in 0..500 {
        let computer = server.get(path).await.1;
        if computer["status"] == status {
            return computer;
        }
        sleep(Duration::from_millis(20)).await;
    }
    panic!("it never happened: {:#}", server.get(path).await.1);
}

async fn give(server: &Server, path: &str, by: &str) {
    let path = format!("{path}/control");
    let (_, computer) = server.post(&path, json!({ "by": by })).await;
    assert_eq!(computer["controlled_by"], by, "{computer}");
}

/// The computer that the Personal Agent has, as it says so itself.
async fn own(server: &Server) -> Value {
    server.get("/v1/models/personal").await.1["computer"].clone()
}

/// What the model got back from the last tool that it used.
fn last_result(openai: &OpenAi) -> Value {
    let asked = openai.asked().pop().unwrap();
    let mut items = asked["input"].as_array().unwrap().iter().rev();
    let result = items.find(|item| item["type"] == "function_call_output");
    result.unwrap()["output"].clone()
}

#[tokio::test]
async fn the_first_computer_is_prepared_and_the_next_one_is_a_copy() {
    let (openai, server, _screen, path) = with_computer().await;
    let (_, computer) = server.get(&path).await;
    assert_eq!(computer["name"], "Computer");
    assert_eq!(computer["image"], "debian-desktop");
    assert_eq!(computer["stops_after"]["minutes"], 30);

    // The connection broke off in the middle of the image, and still all of it is there.
    let lima = server.dir.path().join("computers/lima");
    let id = path.rsplit('/').next().unwrap();
    let settings: Value =
        serde_json::from_str(&read(&lima.join(id).join("settings.json"))).unwrap();
    let image = settings["images"][0]["location"].as_str().unwrap();
    assert_eq!(fs::read(image).unwrap(), super::openai::debian());
    assert_eq!(
        (
            &settings["mounts"],
            &settings["networkOpts"]["hostLoopback"]
        ),
        (&json!([]), &json!(false))
    );

    let (_, second) = server
        .post("/v1/computers", json!({ "image": "debian-desktop" }))
        .await;
    assert_eq!(second["name"], "Computer 2");
    let second = format!("/v1/computers/{}", super::server::id(&second));
    until(&server, &second, "running").await;
    let told = read(&lima.join("told"));
    let count = |word: &str| told.lines().filter(|line| line.starts_with(word)).count();
    assert_eq!((count("create"), count("clone")), (1, 2), "{told}");

    // The agent has the one that was made for it. It hears of no other, and can't name one.
    assert_eq!(own(&server).await, id);
    say(&server, &scenario()["chat.computers"]).await;
    let asked = openai.asked().pop().unwrap();
    assert!(!asked.to_string().contains("Computer 2"), "{asked}");
    let mut groups = asked["tools"].as_array().unwrap().iter();
    let group = groups.find(|group| group["name"] == "starfen_computer");
    let tools = group.unwrap()["tools"].as_array().unwrap();
    assert_eq!(tools.len(), 7, "{tools:?}");
    for tool in tools {
        let takes = &tool["parameters"]["properties"];
        assert_eq!(takes["computer"], Value::Null, "{tool}");
    }
    // The user can give it another one.
    let other = second.rsplit('/').next().unwrap();
    let choice = json!({ "settings": { "computer": other } });
    server.post("/v1/models/personal", choice).await;
    assert_eq!(own(&server).await, other);

    // Once it's off, the agent turns it on when it needs it.
    server.post(&format!("{second}/stop"), json!({})).await;
    until(&server, &second, "stopped").await;
    openai.answers([vec![calls("computer", "run", json!({ "command": "date" }))]]);
    let response = say(&server, &scenario()["chat.time_there"]).await;
    assert_eq!(response["output"][0]["status"], "completed", "{response:#}");
    assert_eq!(server.get(&second).await.1["status"], "running");

    server.post(&format!("{path}/stop"), json!({})).await;
    until(&server, &path, "stopped").await;
    assert_eq!(server.delete(&second).await.0, StatusCode::OK);
    assert_eq!(server.get(&second).await.0, StatusCode::NOT_FOUND);
    // Its own one is gone, and it doesn't take the one that's left.
    assert_eq!(own(&server).await, Value::Null);
    let (_, all) = server.get("/v1/computers").await;
    assert_eq!(all["data"].as_array().unwrap().len(), 1);

    let (status, error) = server
        .post("/v1/computers", json!({ "image": "windows" }))
        .await;
    assert_eq!(
        (status, &error["error"]["param"]),
        (StatusCode::BAD_REQUEST, &json!("image"))
    );
}

#[tokio::test]
async fn the_agent_uses_only_the_computer_that_is_its_own() {
    let (openai, server) = ready().await;
    fs::create_dir(server.dir.path().join("computers")).unwrap();
    let _screen = Screen::at(&server.dir.path().join("computers/screen.sock"));

    // One that's made for nobody is nobody's, so the agent has none.
    let (_, nobodys) = server.post("/v1/computers", json!({})).await;
    let nobodys = id(&nobodys).to_owned();
    until(&server, &format!("/v1/computers/{nobodys}"), "running").await;
    assert_eq!(own(&server).await, Value::Null);
    openai.answers([vec![calls("computer", "run", json!({ "command": "date" }))]]);
    say(&server, &scenario()["chat.time_there"]).await;
    assert_eq!(last_result(&openai), "You have none yet. Start it first.");

    // What it sets up by itself is its own from then on.
    openai.answers([vec![calls("computer", "start", json!({}))]]);
    say(&server, &scenario()["chat.time_there"]).await;
    let made = own(&server).await.as_str().unwrap().to_owned();
    assert_ne!(made, nobodys);
    let made_at = format!("/v1/computers/{made}");
    assert_eq!(
        until(&server, &made_at, "running").await["name"],
        "Computer 2"
    );

    // It has one at most, and nobody else has one.
    for (whose, says) in [
        ("personal", "It has a computer of its own already."),
        (
            "someone",
            "'someone' can't have a computer. Only `personal` can.",
        ),
    ] {
        let (status, error) = server
            .post("/v1/computers", json!({ "agent": whose }))
            .await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{error}");
        assert_eq!(
            (&error["error"]["param"], &error["error"]["message"]),
            (&json!("agent"), &json!(says))
        );
    }
    let (_, all) = server.get("/v1/computers").await;
    assert_eq!(all["data"].as_array().unwrap().len(), 2);

    // A home from before computers were anyone's doesn't say whose they are. There, the oldest one
    // was the agent's own, and it still is.
    let path = server.dir.path().join("agents/personal/settings.json");
    let mut settings: Value = serde_json::from_str(&read(&path)).unwrap();
    assert_eq!(settings["computer"], *made);
    settings.as_object_mut().unwrap().remove("computer");
    fs::write(&path, settings.to_string()).unwrap();
    let server = server.restart().await;
    assert_eq!(own(&server).await, *nobodys);

    // One that says that it has none keeps none.
    let none = json!({ "settings": { "computer": null } });
    server.post("/v1/models/personal", none).await;
    let settings: Value = serde_json::from_str(&read(&path)).unwrap();
    assert!(settings.as_object().unwrap().contains_key("computer"));
    let server = server.restart().await;
    assert_eq!(own(&server).await, Value::Null);

    // Whoever switches its computer off takes the tools for one away. So it never makes one.
    let offered = || openai.asked().pop().unwrap()["tools"].to_string();
    let guide = "A Linux computer of your own";
    say(&server, &scenario()["chat.time_there"]).await;
    assert!(offered().contains("starfen_computer") && offered().contains(guide));
    let off = json!({ "settings": { "scopes": { "computer": { "on": false } } } });
    server.post("/v1/models/personal", off).await;
    say(&server, &scenario()["chat.time_there"]).await;
    let now = offered();
    assert!(
        !now.contains("starfen_computer") && !now.contains(guide),
        "{now}"
    );
}

#[tokio::test]
async fn only_one_at_a_time_uses_the_mouse() {
    let (openai, server, screen, path) = with_computer().await;
    let click = json!({ "actions": [{ "type": "click", "x": 7, "y": 8 }] });
    let actions = format!("{path}/actions");
    assert_eq!(
        server.post(&actions, click.clone()).await.0,
        StatusCode::CONFLICT
    );
    assert!(!screen.did().iter().any(|did| did.contains("mouse 1")));
    give(&server, &path, "user").await;
    assert_eq!(server.post(&actions, click.clone()).await.0, StatusCode::OK);
    assert_eq!(
        screen.did(),
        ["mouse 0 at 7 8", "mouse 1 at 7 8", "mouse 0 at 7 8"]
    );

    // The agent knows that at once. What doesn't need the screen comes later by itself.
    openai.answers([
        vec![calls("computer", "act", click)],
        vec![calls("computer", "run", json!({ "command": "echo hi" }))],
        vec![says(&scenario()["chat.waiting"])],
        vec![calls("computer", "look", json!({}))],
    ]);
    let before = openai.asked().len();
    let work = say(&server, &scenario()["chat.click"]);
    let user = async {
        sleep(Duration::from_millis(600)).await;
        assert_eq!(openai.asked().len(), before + 3, "it waits");
        assert!(!screen.did().iter().any(|did| did.contains("mouse 1")));
        let soon = last_result(&openai).as_str().unwrap().to_owned();
        let words = "The user is at your computer right now. Once they give it back, this runs";
        assert!(soon.starts_with(words), "{soon}");
        give(&server, &path, "agent").await;
    };
    let (response, ()) = tokio::join!(work, user);
    let [click, run] = [0, 1].map(|n| response["output"][n].clone());
    assert_eq!(click["status"], "failed");
    let reason = click["error"]["content"][0]["text"].as_str().unwrap();
    assert!(reason.starts_with("The user is at your"), "{reason}");
    assert_eq!(
        click["action"]["computer"],
        path.rsplit('/').next().unwrap()
    );
    let wrote = run["output"].as_str().unwrap();
    assert!(wrote.starts_with("ran echo hi in computer_"), "{run}");
    assert!(!screen.did().iter().any(|did| did.contains("mouse 1")));

    // It sees the screen next to what came of it. The conversation only remembers that it did.
    let seen = last_result(&openai);
    assert_eq!(seen[1]["type"], "input_image", "{seen}");
    assert!(
        seen[1]["image_url"]
            .as_str()
            .unwrap()
            .starts_with("data:image/png;base64,")
    );
    say(&server, "Thanks.").await;
    let asked = openai.asked().pop().unwrap().to_string();
    assert!(!asked.contains("data:image") && asked.contains("There was a picture"));
}

#[tokio::test]
async fn the_screen_has_the_shape_of_a_phone_only_while_its_the_users_turn() {
    let (openai, server, screen, path) = with_computer().await;
    let did = async |wanted: &[&str]| {
        let mut all = Vec::new();
        for _ in 0..200 {
            all.extend(screen.did());
            if all.len() >= wanted.len() {
                break;
            }
            sleep(Duration::from_millis(20)).await;
        }
        assert_eq!(all, wanted);
    };
    let mut phone = Viewer::of(&server, &path).await;
    phone.shape(500, 820).await;
    sleep(Duration::from_millis(100)).await;
    did(&[]).await;
    give(&server, &path, "user").await;
    did(&["1000 by 1640"]).await;
    phone.shape(500, 840).await;
    did(&["1000 by 1680"]).await;
    let told = || fs::read_to_string(server.dir.path().join("computers/lima/told")).unwrap();
    assert!(told().ends_with("drawn 2\n"), "{}", told());

    // The agent sees it as it always was, also right after that.
    openai.answers([vec![calls("computer", "look", json!({}))]]);
    give(&server, &path, "agent").await;
    say(&server, &scenario()["chat.book"]).await;
    did(&["1280 by 800"]).await;
    assert!(told().ends_with("drawn 1\n"), "{}", told());
    let seen = last_result(&openai).to_string();
    let picture = seen.split("base64,").nth(1).unwrap();
    let head = BASE64.decode(&picture[..32]).unwrap();
    assert_eq!(head[16..24], [0, 0, 5, 0, 0, 0, 3, 32]);

    // What a phone asked for counts again in the next turn, until it wants nothing more, or another
    // one does.
    give(&server, &path, "user").await;
    did(&["1000 by 1680"]).await;
    phone.say(0x81, b"null").await;
    did(&["1280 by 800"]).await;
    phone.shape(500, 860).await;
    did(&["1000 by 1720"]).await;
    let mut other = Viewer::of(&server, &path).await;
    other.shape(700, 900).await;
    did(&["1400 by 1800"]).await;
    drop(phone);
    sleep(Duration::from_millis(100)).await;
    did(&[]).await;
    drop(other);
    did(&["1280 by 800"]).await;
}

#[tokio::test]
async fn the_user_does_what_only_they_can_do() {
    let (openai, server, screen, path) = with_computer().await;
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let ask = json!({ "model": "personal", "conversation": home, "input": &scenario()["chat.mail"], "tools": [{ "type": "function", "name": "ask_user" }] });
    let hand_over = || {
        vec![calls(
            "computer",
            "hand_over",
            json!({ "reason": "Sign in here" }),
        )]
    };

    openai.answers([hand_over()]);
    let (_, response) = server.post("/v1/responses", ask.clone()).await;
    let call = response["output"].as_array().unwrap().last().unwrap();
    assert_eq!(
        (&call["type"], &call["name"]),
        (&json!("function_call"), &json!("ask_user"))
    );
    assert_eq!(call["action"]["computer"], path.rsplit('/').next().unwrap());
    let (_, computer) = server.get(&path).await;
    assert_eq!(
        (&computer["controlled_by"], &computer["request"]),
        (&json!("user"), &json!("Sign in here"))
    );
    let keys = json!({ "actions": [{ "type": "type", "text": "ab\n" }] });
    server.post(&format!("{path}/actions"), keys).await;
    assert_eq!(screen.did(), ["key 61", "key 62", "key ff0d"]);

    let answer = json!({ "answers": { "Sign in here": "I'm done" } }).to_string();
    let answer =
        json!([{ "type": "function_call_output", "call_id": call["call_id"], "output": answer }]);
    let mut next = ask.clone();
    next["input"] = answer;
    let (_, response) = server.post("/v1/responses", next).await;
    assert_eq!(response["status"], "completed", "{response:#}");
    assert!(
        last_result(&openai)[0]["text"]
            .as_str()
            .unwrap()
            .starts_with("They're done.")
    );
    let (_, computer) = server.get(&path).await;
    assert_eq!(
        (&computer["controlled_by"], &computer["request"]),
        (&json!("agent"), &Value::Null)
    );

    // They can also give it back wherever they see it. And if they stop the agent, it's free again.
    openai.answers([
        hand_over(),
        vec![says(&scenario()["chat.see"])],
        hand_over(),
    ]);
    server.post("/v1/responses", ask.clone()).await;
    give(&server, &path, "agent").await;
    for _ in 0..200 {
        if openai.asked().len() > 5 {
            break;
        }
        sleep(Duration::from_millis(20)).await;
    }
    assert!(
        last_result(&openai)[0]["text"]
            .as_str()
            .unwrap()
            .starts_with("They're done.")
    );
    sleep(Duration::from_millis(100)).await;
    let (_, response) = server.post("/v1/responses", ask).await;
    assert_eq!(server.get(&path).await.1["controlled_by"], "user");
    let cancel = format!("/v1/responses/{}/cancel", id(&response));
    server.post(&cancel, json!({})).await;
    sleep(Duration::from_millis(100)).await;
    assert_eq!(server.get(&path).await.1["controlled_by"], "agent");
}

#[tokio::test]
async fn the_user_does_not_have_to_wait_for_a_long_command() {
    let (openai, server, _screen, _) = with_computer().await;
    openai.answers([
        vec![calls("computer", "run", json!({ "command": "sleep 4" }))],
        vec![says(&scenario()["chat.still_runs"])],
        vec![says(&scenario()["chat.now_done"])],
    ]);
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let begin =
        json!({ "model": "personal", "conversation": home, "input": "Sleep.", "background": true });
    let (_, first) = server.post("/v1/responses", begin).await;
    let mut events = server.follow(id(&first), "").await;
    events.until("response.mcp_call_arguments.done").await;

    // It goes on, and belongs to the next response from there.
    let response = say(&server, &scenario()["chat.how_going"]).await;
    let (_, first) = server.get(&format!("/v1/responses/{}", id(&first))).await;
    assert_eq!(first["status"], "incomplete");
    assert_eq!(first["output"][0]["status"], "incomplete");
    let output = response["output"].as_array().unwrap();
    assert_eq!(output[0]["id"], first["output"][0]["id"]);
    let came = output[0]["output"].as_str().unwrap();
    assert!(came.starts_with("ran sleep 4 in computer_"), "{came}");
    let said: Vec<_> = output[1..]
        .iter()
        .map(|item| item["content"][0]["text"].as_str().unwrap())
        .collect();
    assert_eq!(
        said,
        [&scenario()["chat.still_runs"], &scenario()["chat.now_done"]]
    );

    // It knew that right away, and heard the rest once it was there.
    let asked = openai.asked();
    let [.., before, after] = &asked[..] else {
        panic!("{asked:#?}")
    };
    let (before, after) = (before["input"].to_string(), after["input"].to_string());
    assert!(before.contains("It still runs") && !before.contains("This is done now"));
    assert!(after.contains("This is done now: sleep 4"), "{after}");

    // What's kept says the same.
    let items = format!("/v1/conversations/{}/items", home.as_str().unwrap());
    let (_, items) = server.get(&items).await;
    let mut items = items["data"].as_array().unwrap().iter();
    let call = items.find(|item| item["type"] == "mcp_call").unwrap();
    assert_eq!(call, &output[0]);
}

#[tokio::test]
async fn the_agent_wakes_up_when_something_in_the_background_is_over() {
    let (openai, server, _screen, path) = with_computer().await;
    let command = json!({ "command": "sleep 4", "background": true });
    openai.answers([
        vec![calls("computer", "run", command)],
        vec![says(&scenario()["chat.on_its_way"])],
        vec![says(&scenario()["chat.arrived"])],
    ]);
    let response = say(&server, &scenario()["chat.get_it"]).await;
    let call = &response["output"][0];
    let now = call["output"].as_str().unwrap();
    assert!(now.starts_with("It runs in the background now"), "{now}");
    assert!(now.contains("` ends it. What it writes goes into /tmp/run-"));

    // The agent is done, and the command still runs. So the computer stays on.
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let home = json!({ "id": home });
    let task = |agent: &Value| agent["background"][0].clone();
    let agent = server.until(&home, |agent| task(agent)["id"] == call["id"]);
    let agent = agent.await;
    assert_eq!(agent["status"], "idle");
    let task = task(&agent);
    assert_eq!(
        (&task["description"], &task["status"]),
        (&json!("sleep 4"), &json!("in_progress"))
    );
    assert!(task["started_at"].is_i64(), "{task}");
    assert!(call["action"]["started_at"].is_null(), "{call}");
    assert!(server.get(&path).await.1["stops_after"].is_null());

    // Nobody says anything, and still it comes back with that.
    let is_over = |agent: &Value| {
        agent["response"] != response["id"]
            && agent["status"] == "idle"
            && agent["background"][0]["status"] == "scheduled"
    };
    server.until(&home, is_over).await;
    let items = format!("/v1/conversations/{}/items", id(&home));
    let (_, items) = server.get(&items).await;
    let items = items["data"].as_array().unwrap();
    assert_eq!(
        items[0]["content"][0]["text"],
        &scenario()["chat.arrived"],
        "{items:#?}"
    );
    let first = items.iter().find(|item| item["id"] == call["id"]).unwrap();
    let wrote = first["output"].as_str().unwrap();
    assert!(wrote.starts_with("ran sleep 4 in computer_"), "{first}");
    let asked = openai.asked().pop().unwrap()["input"].to_string();
    assert!(asked.contains("there's news about something that you began"));
    assert!(asked.contains("This is done now: sleep 4"), "{asked}");
    assert_eq!(server.get(&path).await.1["stops_after"]["minutes"], 30);
}

#[tokio::test]
async fn the_user_can_stop_one_command_or_let_it_go_on_in_the_background() {
    let (openai, server, _screen, _) = with_computer().await;
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let sleeps = |seconds: u32| {
        let command = format!("sleep {seconds}");
        vec![calls("computer", "run", json!({ "command": command }))]
    };
    let begin = async || {
        let request = json!({ "model": "personal", "conversation": home, "input": "Go.", "background": true });
        let (_, response) = server.post("/v1/responses", request).await;
        let mut events = server.follow(id(&response), "").await;
        loop {
            let event = events.until("response.mcp_call_arguments.done").await;
            if event["action"]["started_at"].is_i64() {
                let call = event["item_id"].as_str().unwrap();
                let task = format!(
                    "/v1/conversations/{}/background/{call}",
                    home.as_str().unwrap()
                );
                return (events, task);
            }
        }
    };
    let end = |events: Vec<Value>| events.last().unwrap()["response"].clone();

    openai.answers([sleeps(60), vec![says(&scenario()["chat.all_right"])]]);
    let (events, task) = begin().await;
    assert_eq!(server.delete(&task).await.0, StatusCode::OK);
    let response = end(events.rest().await);
    assert_eq!(response["status"], "completed");
    let reason = &response["output"][0]["error"]["content"][0]["text"];
    let reason = reason.as_str().unwrap();
    assert!(reason.starts_with("The user stopped this."), "{reason}");
    assert_eq!(server.delete(&task).await.0, StatusCode::NOT_FOUND);

    openai.answers([sleeps(90), vec![says(&scenario()["chat.take_time"])]]);
    let (events, task) = begin().await;
    assert_eq!(server.post(&task, json!({})).await.0, StatusCode::OK);
    let response = end(events.rest().await);
    assert_eq!(response["status"], "completed");
    let now = response["output"][0]["output"].as_str().unwrap();
    assert!(now.starts_with("The user let this go on"), "{now}");
    let home = json!({ "id": home });
    let background = |agent: &Value| agent["background"][0]["description"].clone();
    server
        .until(&home, |agent| background(agent) == "sleep 90")
        .await;

    // If the user stops it, they know that already. The agent hears it the next time.
    let before = openai.asked().len();
    assert_eq!(server.delete(&task).await.0, StatusCode::OK);
    server
        .until(&home, |agent| background(agent) != "sleep 90")
        .await;
    sleep(Duration::from_millis(200)).await;
    assert_eq!(openai.asked().len(), before);
    let (_, call) = server.get(&task.replace("background", "items")).await;
    assert_eq!(call["status"], "failed", "{call}");
    say(&server, "Thanks.").await;
    let asked = openai.asked().pop().unwrap()["input"].to_string();
    assert!(asked.contains("This is over now, but it didn't work: sleep 90"));
}

#[tokio::test]
async fn commands_wait_while_the_user_has_the_computer() {
    let (openai, server, _screen, path) = with_computer().await;
    let run = |command: Value| vec![calls("computer", "run", command)];
    openai.answers([
        run(json!({ "command": "sleep 60", "background": true })),
        run(json!({ "command": "sleep 5", "seconds": 60 })),
        vec![says(&scenario()["chat.waits_for_you"])],
        vec![says(&scenario()["chat.now_done"])],
    ]);
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let request =
        json!({ "model": "personal", "conversation": home, "input": "Go.", "background": true });
    let (_, response) = server.post("/v1/responses", request).await;
    let mut events = server.follow(id(&response), "").await;
    // The next time that something is different about when this one began.
    let began = async |events: &mut Events| loop {
        let event = events.until("response.mcp_call_arguments.done").await;
        if event["action"]["about"] == "sleep 5" {
            return event["action"]["started_at"].clone();
        }
    };
    while began(&mut events).await.is_null() {}
    let home = json!({ "id": home });
    let is = async |status: &str| {
        let task = |agent: &Value| agent["background"][0].clone();
        let agent = server.until(&home, |agent| task(agent)["status"] == status);
        let task = task(&agent.await);
        assert_eq!(task["description"], "sleep 60");
        assert_eq!(task["started_at"].is_i64(), status == "in_progress");
    };
    is("in_progress").await;

    // The agent doesn't wait for that, and can say so.
    give(&server, &path, "user").await;
    assert!(began(&mut events).await.is_null());
    let said = events.until("response.output_text.done").await;
    assert_eq!(said["text"], &scenario()["chat.waits_for_you"]);
    let heard = last_result(&openai);
    let heard = heard.as_str().unwrap();
    assert!(heard.starts_with("The user took over your computer, so this waits."));
    is("queued").await;

    give(&server, &path, "agent").await;
    assert!(began(&mut events).await.is_i64());
    is("in_progress").await;
    let events = events.rest().await;
    let output = &events.last().unwrap()["response"]["output"];
    let came = output[1]["output"].as_str().unwrap();
    assert!(came.starts_with("ran sleep 5 in computer_"), "{output:#}");
    assert_eq!(
        output[3]["content"][0]["text"],
        &scenario()["chat.now_done"]
    );
}

#[tokio::test]
async fn what_ran_when_starfen_ended_is_not_forgotten() {
    let (openai, server, _screen, _) = with_computer().await;
    let command = json!({ "command": "sleep 60", "background": true });
    openai.answers([
        vec![calls("computer", "run", command)],
        vec![says(&scenario()["chat.on_its_way"])],
    ]);
    say(&server, &scenario()["chat.get_it"]).await;

    // It can't go on without Starfen. The agent hears that the next time, and only once.
    let server = server.restart().await;
    for _ in 0..2 {
        say(&server, "And?").await;
        let asked = openai.asked().pop().unwrap()["input"].to_string();
        let words = "because Starfen was restarted: sleep 60";
        assert_eq!(asked.matches(words).count(), 1, "{asked}");
    }
}

#[tokio::test]
async fn the_agent_says_by_a_number_what_it_means() {
    let (openai, server, screen, _) = with_computer().await;
    let lima = server.dir.path().join("computers/lima");
    let part = |id: &str, role: &str, name: &str, at: [u32; 2]| json!({ "id": id, "corner": [1, 2], "at": at, "role": role, "name": name, "near": null, "value": null, "flags": [] });
    let parts = [
        part(":1.1 /a", "button", "Buy", [5, 6]),
        part(":1.1 /b", "entry", "Name", [5, 16]),
    ];
    let seen = json!({ "title": &scenario()["page.title"], "url": &scenario()["page.url"], "parts": parts });
    fs::write(lima.join("parts"), format!("{seen}\n")).unwrap();
    // It moved since then.
    fs::write(lima.join("corner"), "[11, 4]\n").unwrap();
    let act = |actions: Value| vec![calls("computer", "act", json!({ "actions": actions }))];

    openai.answers([
        vec![calls("computer", "look", json!({}))],
        act(json!([{ "type": "click", "part": 1 }, { "type": "type", "part": 2, "text": "a" }])),
    ]);
    let response = say(&server, &scenario()["chat.book"]).await;
    let list = filled(
        "In front is the page \"{page.title}\" at \"{page.url}\". What can be pressed or filled in, \
         with its number:\n1 button \"Buy\"\n2 entry \"Name\"",
    );
    let asked = openai.asked();
    let heard = asked[asked.len() - 2]["input"].to_string();
    assert!(
        heard.contains(&json!(list).to_string()[1..40]),
        "{heard:.2000}"
    );
    let heard = last_result(&openai)[0]["text"].as_str().unwrap().to_owned();
    let words = "Done. 1 was button \"Buy\", 2 was entry \"Name\".";
    assert_eq!(heard, format!("{words}\n\n{list}"));
    let did = screen.did();
    let pressed: Vec<_> = did.iter().filter(|did| !did.contains("mouse 0")).collect();
    assert_eq!(pressed, ["mouse 1 at 15 8", "mouse 1 at 15 18", "key 61"]);

    // People read names, and they don't need the list.
    let call = &response["output"][1];
    let about = "Click “Buy”, Type “a” into “Name”";
    assert_eq!(
        (&call["action"]["about"], &call["output"]),
        (&json!(about), &json!(words))
    );

    // What's gone isn't pressed, and nothing after it either.
    fs::write(lima.join("corner"), "null\n").unwrap();
    openai.answers([
        act(json!([{ "type": "click", "part": 1 }, { "type": "type", "text": "b" }])),
        act(json!([{ "type": "click", "part": 7 }])),
    ]);
    let response = say(&server, "Again.").await;
    let why = |n: usize| response["output"][n]["error"]["content"][0]["text"].clone();
    let gone = "You did 0 of 2 actions, and stopped there. The next part is gone, or is called \
                something else by now: 1 was button \"Buy\".";
    assert!(why(0).as_str().unwrap().starts_with(gone), "{}", why(0));
    assert!(
        why(1)
            .as_str()
            .unwrap()
            .starts_with("There was no 7 on your lists")
    );
    assert!(screen.did().is_empty());

    // Later, it only knows what it did. The numbers begin again by then.
    let server = server.restart().await;
    say(&server, "Thanks.").await;
    let asked = openai.asked().pop().unwrap()["input"].to_string();
    assert!(asked.contains("1 was button") && !asked.contains("What can be pressed"));
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let items = format!("/v1/conversations/{}/items", home.as_str().unwrap());
    let (_, items) = server.get(&items).await;
    let items = items["data"].as_array().unwrap();
    let first = items.iter().find(|item| item["id"] == call["id"]).unwrap();
    assert_eq!(first["action"]["about"], about);
}

#[tokio::test]
async fn a_computer_is_as_large_as_the_user_wants_and_copied_each_day() {
    let (_openai, server, _screen, first) = with_computer().await;
    let lima = server.dir.path().join("computers/lima");
    let id_of = |path: &str| path.rsplit('/').next().unwrap().to_owned();
    let (status, machine) = server
        .post(
            "/v1/machine",
            json!({ "time_zone": "Asia/Tokyo", "computers": { "size": { "cpus": 2, "memory_gb": 3 } } }),
        )
        .await;
    assert_eq!(status, StatusCode::OK, "{machine}");
    assert_eq!(machine["time_zone"], "Asia/Tokyo");
    let size = json!({ "cpus": 2, "memory_gb": 3, "disk_gb": 40 });
    assert_eq!(machine["computers"]["size"], size);
    assert_eq!(machine["computers"]["backups"]["at"], "03:00");

    // Nothing changes unless all of it can.
    for (wrong, param) in [
        (json!({ "computers": { "size": { "cpus": 1000 } } }), "size"),
        (json!({ "time_zone": "Mars/Olympus" }), "time_zone"),
        (
            json!({ "computers": { "backups": { "at": "late" } } }),
            "backups",
        ),
    ] {
        let mut wrong = wrong;
        wrong["at_once"] = json!(5);
        let (status, error) = server.post("/v1/machine", wrong).await;
        assert_eq!(
            (status, &error["error"]["param"]),
            (StatusCode::BAD_REQUEST, &json!(param))
        );
    }
    assert_eq!(server.get("/v1/machine").await.1["at_once"], 3);

    // A new one gets that, with what's different about it.
    let (_, second) = server
        .post("/v1/computers", json!({ "size": { "disk_gb": 60 } }))
        .await;
    assert_eq!(
        second["size"],
        json!({ "cpus": 2, "memory_gb": 3, "disk_gb": 60 })
    );
    let second = format!("/v1/computers/{}", id(&second));
    until(&server, &second, "running").await;
    let told = || read(&lima.join("told"));
    let edit = |size: &str, path: &str| format!("edit --tty=false {size} {}", id_of(path));
    assert!(
        told().contains(&edit("--cpus 2 --memory 3 --disk 60", &second)),
        "{}",
        told()
    );
    let (status, error) = server
        .post(&second, json!({ "size": { "disk_gb": 50 } }))
        .await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert!(error.to_string().contains("only grow"), "{error}");

    // One that's there already changes when it starts again.
    let (_, changed) = server
        .post(&first, json!({ "size": { "memory_gb": 6 } }))
        .await;
    assert_eq!(changed["size"]["memory_gb"], 6);
    assert!(!told().contains(&edit("--cpus 4 --memory 6", &first)));
    for path in [&first, &second] {
        server.post(&format!("{path}/stop"), json!({})).await;
        until(&server, path, "stopped").await;
    }
    server.post(&format!("{first}/start"), json!({})).await;
    until(&server, &first, "running").await;
    assert!(
        told().contains(&edit("--cpus 4 --memory 6 --disk 40", &first)),
        "{}",
        told()
    );
    server.post(&format!("{first}/stop"), json!({})).await;
    until(&server, &first, "stopped").await;

    // Each day at that time, it's copied once it's off. The first one was made long ago.
    let list = server.dir.path().join("computers/computers.json");
    let mut all: Value = serde_json::from_str(&read(&list)).unwrap();
    let long_ago = all[0]["created_at"].as_i64().unwrap() - 2 * 24 * 60 * 60;
    all[0]["created_at"] = json!(long_ago);
    fs::write(&list, all.to_string()).unwrap();
    let server = server.restart().await;
    let tokyo = jiff::tz::TimeZone::get("Asia/Tokyo").unwrap();
    let a_minute_ago = jiff::Timestamp::now() - jiff::SignedDuration::from_mins(1);
    let at = a_minute_ago
        .to_zoned_datetime(tokyo)
        .strftime("%H:%M")
        .to_string();
    let backups = json!({ "computers": { "backups": { "at": at } } });
    server.post("/v1/machine", backups).await;
    let mut copied = Value::Null;
    for _ in 0..200 {
        copied = server.get(&first).await.1;
        if copied["backups"]
            .as_array()
            .is_some_and(|all| !all.is_empty())
        {
            break;
        }
        sleep(Duration::from_millis(20)).await;
    }
    let taken = copied["backups"][0].clone();
    assert_eq!(copied["backups"].as_array().unwrap().len(), 1, "{copied}");
    assert_eq!(server.get(&second).await.1["backups"], json!([]));

    // It can go back to that, but only while it's off. What was on it is kept too.
    let disk = lima.join(id_of(&first)).join("disk");
    let before = read(&disk);
    fs::write(&disk, "broken").unwrap();
    server.post(&format!("{first}/start"), json!({})).await;
    until(&server, &first, "running").await;
    let restore = format!("{first}/restore");
    let (status, error) = server.post(&restore, json!({ "backup": taken })).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{error}");
    server.post(&format!("{first}/stop"), json!({})).await;
    until(&server, &first, "stopped").await;
    let (status, back) = server.post(&restore, json!({ "backup": taken })).await;
    assert_eq!(status, StatusCode::OK, "{back}");
    assert_eq!(read(&disk), before);
    assert_eq!(back["backups"].as_array().unwrap().len(), 2, "{back}");

    assert_eq!(server.delete(&first).await.0, StatusCode::OK);
    let copies = server.dir.path().join("computers/backups");
    for _ in 0..200 {
        if !copies.join(id_of(&first)).exists() {
            break;
        }
        sleep(Duration::from_millis(20)).await;
    }
    assert!(!copies.join(id_of(&first)).exists());
}

#[tokio::test]
async fn a_computer_gets_what_an_older_starfen_did_not_put_in() {
    let (_openai, server, _screen, path) = with_computer().await;
    server.post(&format!("{path}/stop"), json!({})).await;
    until(&server, &path, "stopped").await;
    let computers = server.dir.path().join("computers");
    let list = computers.join("computers.json");
    let mut all: Value = serde_json::from_str(&read(&list)).unwrap();
    all[0].as_object_mut().unwrap().remove("setup").unwrap();
    fs::write(&list, all.to_string()).unwrap();
    let server = server.restart().await;

    for _ in 0..2 {
        server.post(&format!("{path}/start"), json!({})).await;
        until(&server, &path, "running").await;
        server.post(&format!("{path}/stop"), json!({})).await;
        until(&server, &path, "stopped").await;
    }
    let told = read(&computers.join("lima/told"));
    let setups: Vec<_> = told
        .lines()
        .filter(|line| line.starts_with("setup"))
        .collect();
    assert_eq!(setups, ["setup desktop template", "setup desktop again"]);
}

#[tokio::test]
async fn what_no_computer_would_begin_with_does_not_stay() {
    let (_openai, server, _screen, path) = with_computer().await;
    let lima = server.dir.path().join("computers/lima");
    let names = || {
        let found = fs::read_dir(&lima).unwrap().map(|entry| entry.unwrap());
        let found = found.filter(|entry| entry.path().is_dir());
        let mut names: Vec<_> = found
            .map(|entry| entry.file_name().into_string().unwrap())
            .collect();
        names.sort();
        names
    };
    let usual = names();
    assert_eq!(usual.len(), 2, "{usual:?}");
    // An older Starfen got it ready in another way, and one ended in the middle of it.
    for old in ["base-desktop-00000000", "draft"] {
        fs::create_dir(lima.join(old)).unwrap();
        fs::write(lima.join(old).join("state"), "Stopped\n").unwrap();
    }
    let server = server.restart().await;
    for _ in 0..200 {
        if names() == usual {
            break;
        }
        sleep(Duration::from_millis(20)).await;
    }
    assert_eq!(names(), usual);
    assert_eq!(server.get(&path).await.0, StatusCode::OK);
}

#[tokio::test]
async fn what_is_ready_for_new_computers_goes_if_none_comes() {
    let (_openai, server, _screen, first) = with_computer().await;
    let computers = server.dir.path().join("computers");
    let lima = computers.join("lima");
    let count = |word: &str| {
        let told = read(&lima.join("told"));
        told.lines().filter(|line| line.starts_with(word)).count()
    };
    // Starfen tidies up when it starts. By then, the newest computer is this many days old.
    let after = async |server: Server, days: i64, left: usize| {
        let list = computers.join("computers.json");
        let mut all: Value = serde_json::from_str(&read(&list)).unwrap();
        for one in all.as_array_mut().unwrap() {
            one["created_at"] = json!(starfen::objects::now() - days * 24 * 60 * 60);
        }
        fs::write(&list, all.to_string()).unwrap();
        // What an older Starfen got ready goes each time, so that says when it's done.
        fs::create_dir(lima.join("base-desktop-00000000")).unwrap();
        let server = server.restart().await;
        for _ in 0..200 {
            let names = fs::read_dir(&lima).unwrap();
            let names = names.map(|entry| entry.unwrap().file_name().into_string().unwrap());
            let ready: Vec<_> = names.filter(|name| name.starts_with("base-")).collect();
            if ready.len() == left && !ready.iter().any(|name| name.ends_with("-00000000")) {
                return server;
            }
            sleep(Duration::from_millis(20)).await;
        }
        panic!("it never happened: {}", read(&lima.join("told")));
    };
    let make = async |server: &Server| {
        let (_, computer) = server.post("/v1/computers", json!({})).await;
        let path = format!("/v1/computers/{}", id(&computer));
        until(server, &path, "running").await;
        path
    };

    let server = after(server, 13, 1).await;
    let second = make(&server).await;
    assert_eq!((count("create"), count("clone")), (1, 2));
    assert_eq!(server.delete(&second).await.0, StatusCode::OK);

    // The one that began with it has all of it, and the next one gets it ready again.
    let server = after(server, 15, 0).await;
    server.post(&format!("{first}/stop"), json!({})).await;
    until(&server, &first, "stopped").await;
    server.post(&format!("{first}/start"), json!({})).await;
    until(&server, &first, "running").await;
    let third = make(&server).await;
    assert_eq!((count("create"), count("clone")), (2, 3));

    // Without any computer, nobody needs it.
    for path in [first, third] {
        assert_eq!(server.delete(&path).await.0, StatusCode::OK);
    }
    after(server, 0, 0).await;
}

#[tokio::test]
#[cfg_attr(
    not(target_os = "macos"),
    ignore = "folders for tests are in /tmp there, which a computer has itself"
)]
async fn a_computer_sees_the_folders_that_the_user_chose() {
    let (_openai, server, _screen, path) = with_computer().await;
    // The files are where Starfen keeps them. Folders that the user chooses are where they really
    // are.
    let files = server.dir.path().join("files");
    let home = server.dir.path().canonicalize().unwrap();
    let told = || read(&home.join("computers/lima/told"));
    let mounts = |folders: Value| format!("--set=.mounts = {folders}");
    let usual = json!([{ "location": files, "mountPoint": files, "writable": false }]);
    assert!(told().contains(&mounts(usual)), "{}", told());
    let shown = json!([{ "path": files, "writable": false }]);
    assert_eq!(server.get(&path).await.1["folders"], shown);

    // Starfen's own folder, one with the user's keys in it, and folders inside each other can't be
    // in there.
    let taxes = home.join("workspaces/Taxes");
    fs::create_dir_all(&taxes).unwrap();
    let user = server.user.path();
    fs::create_dir(user.join(".ssh")).unwrap();
    for (folders, error) in [
        (json!([{ "path": home }]), "blocked"),
        (json!([{ "path": user }]), "blocked"),
        (
            json!([{ "path": home.join("workspaces") }, { "path": taxes }]),
            "overlap",
        ),
        (json!([{ "path": home.join("nowhere") }]), "no folder"),
    ] {
        let (status, body) = server.post(&path, json!({ "folders": folders })).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert!(
            body["error"]["message"].as_str().unwrap().contains(error),
            "{body}"
        );
    }

    // A change comes when it starts again.
    let folders = json!([{ "path": files }, { "path": taxes, "writable": true }]);
    let (status, body) = server.post(&path, json!({ "folders": folders })).await;
    assert_eq!(status, StatusCode::OK, "{body}");
    assert_eq!(
        body["folders"][1],
        json!({ "path": taxes, "writable": true })
    );
    let files = home.join("files");
    let changed = json!([
        { "location": files, "mountPoint": files, "writable": false },
        { "location": taxes, "mountPoint": taxes, "writable": true },
    ]);
    assert!(!told().contains(&mounts(changed.clone())));
    server.post(&format!("{path}/stop"), json!({})).await;
    until(&server, &path, "stopped").await;
    server.post(&format!("{path}/start"), json!({})).await;
    until(&server, &path, "running").await;
    assert!(told().contains(&mounts(changed)), "{}", told());
}
