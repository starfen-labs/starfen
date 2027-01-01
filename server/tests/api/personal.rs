//! The Personal Agent, with a stand-in for OpenAI.

use std::{fs, os::unix::fs::symlink, path::PathBuf, sync::Arc, time::Duration};

use axum::http::StatusCode;
use jiff::{Timestamp, ToSpan};
use scenarios::scenario;
use serde_json::{Value, json};
use starfen::{
    objects::{Item, here},
    store::Store,
};
use tempfile::TempDir;
use tokio::time::sleep;

use super::{
    openai::{OpenAi, account, breaks_off, calls, declines, refuses, says, stuck, thinks},
    server::{Server, filled, folder, id, read},
};

/// A server where the user signed in, where the agent said hello, and where it got a light model for
/// what it does on its own.
pub async fn ready() -> (OpenAi, Server) {
    ready_in(folder()).await
}

/// The same in a folder where something may be already.
pub async fn ready_in(dir: Arc<TempDir>) -> (OpenAi, Server) {
    let (openai, server) = signed_in(dir).await;
    pick(&server, "chatgpt", &["models.fast"]).await;
    let both = ["models.strong", "models.fast"].map(|one| &scenario()[one]);
    let lines = json!({ "settings": { "strong": both, "fast": both[1..] } });
    let (status, agent) = server.post("/v1/models/personal", lines).await;
    assert_eq!(status, StatusCode::OK, "{agent}");
    (openai, server)
}

/// The user lets it use these models of a place too, by what the scenario calls them.
pub async fn pick(server: &Server, place: &str, roles: &[&str]) {
    let (_, agent) = server.get("/v1/models/personal").await;
    let mut models = agent["settings"]["models"].as_array().unwrap().clone();
    let (_, places) = server.get("/v1/providers").await;
    let mut places = places["data"].as_array().unwrap().iter();
    let place = places.find(|one| one["id"] == place).unwrap();
    for role in roles {
        let mut offers = place["models"].as_array().unwrap().iter();
        let offer = offers.find(|one| one["id"] == scenario()[*role]).unwrap();
        let (model, name) = (&offer["id"], &offer["name"]);
        let id = format!("{}/{}", id(place), id(offer));
        models.push(json!({ "id": id, "provider": place["id"], "model": model, "name": name }));
    }
    let body = json!({ "settings": { "models": models } });
    let (status, agent) = server.post("/v1/models/personal", body).await;
    assert_eq!(status, StatusCode::OK, "{agent}");
}

/// A server where the user only signed in, and where the agent said hello.
async fn signed_in(dir: Arc<TempDir>) -> (OpenAi, Server) {
    let openai = OpenAi::start().await;
    let server = Server::start_with(dir, &openai.address);
    openai.answers([vec![says(&scenario()["chat.greeting"])]]);

    let (_, begun) = server
        .post("/v1/providers/chatgpt/sign-in", json!({}))
        .await;
    let back = openai.agree(begun["url"].as_str().unwrap(), account("owner.email"));
    let (status, headers, _) = server.file("GET", &back, &[]).await;
    assert_eq!(
        (status, &headers["location"]),
        (StatusCode::SEE_OTHER, &"/".parse().unwrap())
    );
    until(&server, |items| items.len() == 1).await;
    (openai, server)
}

/// What clients see of its home, once that is so.
pub async fn until(server: &Server, is_so: impl Fn(&[Value]) -> bool) -> Vec<Value> {
    let home = server.get("/v1/models/personal?notifies=true").await.1["conversation"].clone();
    let path = format!(
        "/v1/conversations/{}/items?order=asc&limit=100",
        home.as_str().unwrap()
    );
    for _ in 0..500 {
        let items = server.get(&path).await.1["data"]
            .as_array()
            .unwrap()
            .clone();
        let agent = server
            .get(&format!("/v1/conversations/{}", home.as_str().unwrap()))
            .await
            .1;
        if agent["agent"]["status"] == "idle" && is_so(&items) {
            return items;
        }
        sleep(Duration::from_millis(20)).await;
    }
    panic!("it never happened: {:#}", server.get(&path).await.1);
}

/// Say something to it, and wait for the response.
pub async fn say(server: &Server, text: &str) -> Value {
    let home = server.get("/v1/models/personal?notifies=true").await.1["conversation"].clone();
    let request = json!({ "model": "personal", "conversation": home, "input": text });
    let (status, response) = server.post("/v1/responses", request).await;
    assert_eq!(
        (status, &response["status"]),
        (StatusCode::OK, &json!("completed")),
        "{response:#}"
    );
    response
}

/// Say something to it, and read along until it writes. Returns the ID of the response.
async fn begin(server: &Server, text: &str) -> String {
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let request =
        json!({ "model": "personal", "conversation": home, "input": text, "background": true });
    let response = server.post("/v1/responses", request).await.1;
    let mut events = server.follow(id(&response), "").await;
    events.until("response.output_text.delta").await;
    id(&response).to_owned()
}

/// Say yes to what the last response asks for.
pub async fn agree(server: &Server, response: &Value, always: bool) -> Value {
    let yes = json!({ "approve": true, "always": always });
    answer(server, response, yes).await.1
}

/// Answer what the last response of any agent asks for.
pub async fn answer(server: &Server, response: &Value, mut answer: Value) -> (StatusCode, Value) {
    let ask = response["output"].as_array().unwrap().last().unwrap();
    assert_eq!(ask["type"], "mcp_approval_request", "{response:#}");
    answer["type"] = json!("mcp_approval_response");
    answer["approval_request_id"] = ask["id"].clone();
    let request = json!({ "model": response["model"], "previous_response_id": response["id"], "input": [answer] });
    server.post("/v1/responses", request).await
}

/// The folder with what it knows.
pub fn home(server: &Server) -> PathBuf {
    server.dir.path().join("agents/personal/home")
}

/// The file with what it learned.
pub const MEMORY: &str = "memory/timeline/MEMORY.md";

/// The file with its notes of a day, such as 1 for yesterday.
pub fn notes(ago: i32) -> String {
    let day = here().date().checked_sub(ago.days()).unwrap();
    format!("memory/timeline/{day}.md")
}

/// What comes first in a request to OpenAI.
pub fn head(asked: &Value) -> &str {
    let first = &asked["input"][0];
    assert_eq!(first["role"], "developer", "{first}");
    first["content"][0]["text"].as_str().unwrap()
}

/// All messages in a request after that, without the time when they came.
pub fn messages(asked: &Value) -> Vec<String> {
    let items = asked["input"].as_array().unwrap()[1..].iter();
    let messages = items.filter(|item| item["type"] == "message");
    let last = |item: &Value| item["content"].as_array().unwrap().last().cloned();
    let texts = messages.map(|item| last(item).unwrap()["text"].as_str().unwrap().to_owned());
    texts.collect()
}

#[tokio::test]
async fn after_signing_in_it_says_hello() {
    let (openai, server) = signed_in(folder()).await;
    let (_, models) = server.get("/v1/models").await;
    assert_eq!(models["data"][0]["id"], "personal");
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["models"][0]["model"], &scenario()["models.strong"]);
    assert_eq!(
        agent["models"][0]["efforts"],
        json!(["low", "medium", "high"])
    );
    // OpenAI begins with this one, and nobody says which one is light. So it's for everything.
    let settings = &agent["settings"];
    let strong = json!([filled("chatgpt/{models.strong}")]);
    assert_eq!(agent["models"].as_array().unwrap().len(), 1);
    assert_eq!((&settings["strong"], &settings["fast"]), (&strong, &strong));
    assert_eq!(settings["effort"], "medium");

    let (_, providers) = server.get("/v1/providers").await;
    assert_eq!(providers["data"][0]["status"], "ready");
    assert_eq!(providers["data"][0]["account"], &scenario()["owner.email"]);
    assert!(
        !providers.to_string().contains("at-1"),
        "tokens stay on the server"
    );

    let asked = &openai.asked()[0];
    assert_eq!(asked["model"], &scenario()["models.strong"]);
    assert!(head(asked).contains("You're new here"));

    // Nobody else can end up in here with an address that they made up.
    let (status, ..) = server
        .file("GET", "/auth/callback?code=x&state=y", &[])
        .await;
    assert_eq!(status, StatusCode::SEE_OTHER);
    assert_eq!(
        server.get("/v1/providers").await.1["data"][0]["status"],
        "ready"
    );
}

#[tokio::test]
async fn a_client_can_wait_for_the_user_itself() {
    let openai = OpenAi::start().await;
    let server = Server::start_with(folder(), &openai.address);
    let begin = async |body: Value| server.post("/v1/providers/chatgpt/sign-in", body).await;
    let page = async |body: Value| begin(body).await.1["url"].as_str().unwrap().to_owned();
    let back =
        |port: &str| format!("&redirect_uri=http%3A%2F%2F127.0.0.1%3A{port}%2Fauth%2Fcallback&");
    assert!(page(json!({})).await.contains(&back("7827")));
    let waits = page(json!({ "port": 52100 })).await;
    assert!(waits.contains(&back("52100")), "{waits}");
    assert_eq!(begin(json!({ "port": 0 })).await.0, StatusCode::BAD_REQUEST);

    // It brings what the browser asked it for.
    let back = openai.agree(&waits, account("owner.email"));
    server.file("GET", &back, &[]).await;
    let shown = server.get("/v1/providers").await.1;
    assert_eq!(shown["data"][0]["status"], "ready");
}

#[tokio::test]
async fn a_sign_in_survives_a_restart() {
    let openai = OpenAi::start().await;
    let folder = Arc::new(tempfile::tempdir().unwrap());
    let server = Server::start_with(folder.clone(), &openai.address);
    let path = "/v1/providers/chatgpt/sign-in";
    let begun = server.post(path, json!({})).await.1;
    let back = openai.agree(begun["url"].as_str().unwrap(), account("owner.email"));
    drop(server);

    let server = Server::start_with(folder, &openai.address);
    let all = async || server.get("/v1/providers").await.1;
    let unknown = "/auth/callback?code=x&state=y";
    server.file("GET", unknown, &[]).await;
    let shown = all().await;
    assert_eq!(
        (&shown["data"], &shown["problem"]),
        (
            &json!([]),
            &json!("That sign-in doesn't count any longer. Try again.")
        )
    );

    // The browser may load the last page twice.
    for _ in 0..2 {
        server.file("GET", &back, &[]).await;
        let shown = all().await;
        let chatgpt = &shown["data"][0];
        assert_eq!(
            (&chatgpt["id"], &chatgpt["status"], &chatgpt["problem"]),
            (&json!("chatgpt"), &json!("ready"), &json!(null))
        );
        assert_eq!(shown["problem"], json!(null));
    }
}

#[tokio::test]
async fn each_chatgpt_account_is_a_source_of_its_own() {
    let (openai, server) = ready().await;
    let another = async || {
        let path = "/v1/providers/chatgpt/sign-in";
        let begun = server.post(path, json!({ "another": true })).await.1;
        begun["url"].as_str().unwrap().to_owned()
    };
    let all = async || server.get("/v1/providers").await.1;
    let shown = |all: &Value| -> Vec<[Value; 3]> {
        let data = all["data"].as_array().unwrap().iter();
        let shown = data.map(|one| [&one["name"], &one["account"], &one["status"]]);
        shown.map(|one| one.map(Value::clone)).collect()
    };
    let someone = [
        json!("ChatGPT"),
        json!(&scenario()["owner.email"]),
        json!("ready"),
    ];
    let (first, second) = (another().await, another().await);

    // Saying no there changes nothing here.
    server.file("GET", &declines(&first), &[]).await;
    let now = all().await;
    assert_eq!(shown(&now), std::slice::from_ref(&someone));
    assert_eq!(
        now["problem"],
        "You said no to ChatGPT, so nothing changed."
    );
    assert_eq!(
        say(&server, &scenario()["chat.still_there"]).await["output"][0]["content"][0]["text"],
        "Okay."
    );

    // Someone else comes in beside them, and brings the model that it begins with.
    let back = openai.agree(&second, account("owner.work_email"));
    server.file("GET", &back, &[]).await;
    let now = all().await;
    let other = [
        json!("ChatGPT 2"),
        json!(&scenario()["owner.work_email"]),
        json!("ready"),
    ];
    assert_eq!(shown(&now), [someone.clone(), other.clone()]);
    assert_eq!(now["problem"], json!(null));
    let id = now["data"][1]["id"].as_str().unwrap().to_owned();
    assert!(id.starts_with("prov_"), "{id}");
    let (_, agent) = server.get("/v1/models/personal").await;
    let models = agent["models"].as_array().unwrap().iter();
    let labels: Vec<_> = models.map(|one| one["label"].as_str().unwrap()).collect();
    let labels_now = [
        filled("{models.strong} · ChatGPT"),
        &scenario()["models.fast"],
        filled("{models.strong} · ChatGPT 2"),
    ];
    assert_eq!(labels, labels_now);
    assert_eq!(
        agent["models"][2]["id"],
        format!("{id}/{}", &scenario()["models.strong"])
    );

    // The agent knows that model by where it's from.
    let switch = json!({ "model": filled("chatgpt-2/{models.strong}") });
    openai.answers([vec![calls("models", "use", switch)]]);
    say(&server, &scenario()["chat.other_one"]).await;
    let asked = openai.asked().pop().unwrap().to_string();
    assert!(
        asked.contains(filled("From here on, it's `chatgpt-2/{models.strong}`")),
        "{asked}"
    );

    // The same account can't come in twice.
    let again = another().await;
    let back = openai.agree(&again, account("owner.email"));
    server.file("GET", &back, &[]).await;
    let now = all().await;
    assert_eq!(shown(&now), [someone.clone(), other.clone()]);
    assert_eq!(
        now["problem"],
        "That account is here already, as “ChatGPT”."
    );
    assert!(openai.gone().is_empty(), "{:?}", openai.gone());

    // Signing out leaves it there. After that, it can go.
    let path = format!("/v1/providers/{id}");
    let (_, out) = server.delete(&path).await;
    assert_eq!(
        (&out["deleted"], &out["revoked"]),
        (&json!(false), &json!(true))
    );
    let signed_out = [other[0].clone(), other[1].clone(), json!("signed-out")];
    assert_eq!(shown(&all().await), [someone.clone(), signed_out]);
    assert_eq!(openai.gone(), [account("owner.work_email")]);
    let (_, gone) = server.delete(&path).await;
    assert_eq!(gone["deleted"], true);
    assert_eq!(shown(&all().await), [someone]);
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["models"].as_array().unwrap().len(), 2);
    let (status, _) = server.post(&format!("{path}/sign-in"), json!({})).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn what_came_of_a_call_stays_with_it_if_the_model_counts_from_one_again() {
    let (openai, server) = ready().await;
    let lines = ["memory.known", "memory.likes"].map(|line| format!("- {}", &scenario()[line]));
    for line in &lines {
        let mut call = calls("memory", "edit", json!({ "file": "USER.md", "new": line }));
        call["call_id"] = json!("call_0");
        openai.answers([vec![call], vec![says("Okay.")]]);
        say(&server, &scenario()["chat.note_this"]).await;
    }
    let items = until(&server, |items| items.len() == 7).await;
    let written = items.iter().filter(|item| item["type"] == "mcp_call");
    let written: Vec<_> = written
        .map(|call| call["action"]["changes"][0]["diff"].clone())
        .collect();
    assert_eq!(written, lines.map(|line| json!(format!("+{line}"))));
}

#[tokio::test]
async fn it_remembers_and_plans() {
    let (openai, server) = ready().await;
    openai.answers([
        vec![
            thinks(&scenario()["thoughts.matters"]),
            calls(
                "memory",
                "edit",
                json!({ "file": notes(0), "new": filled("- Name: {owner.name}") }),
            ),
            calls(
                "automation",
                "plan",
                json!({ "title": "News", "task": &scenario()["plans.news"], "cron": "0 8 * * 1-5" }),
            ),
        ],
        vec![says(&scenario()["chat.nice"])],
    ]);
    let response = say(&server, filled("I'm {owner.name}. {chat.morning_news}")).await;
    let kinds: Vec<_> = response["output"]
        .as_array()
        .unwrap()
        .iter()
        .map(|item| item["type"].as_str().unwrap())
        .collect();
    assert_eq!(kinds, ["reasoning", "mcp_call", "mcp_call", "message"]);
    assert_eq!(
        response["output"][1]["action"]["changes"][0]["diff"],
        filled("+- Name: {owner.name}")
    );
    let written = read(&home(&server).join(notes(0)));
    let (title, line) = written.split_once("\n- ").unwrap();
    assert!(notes(0).contains(title.trim_start_matches("# ")));
    let (time, thing) = line.split_once(' ').unwrap();
    assert!(
        time.len() == 5 && thing == filled("Name: {owner.name}\n"),
        "{written}"
    );

    // What's kept is what the stream showed.
    let items = until(&server, |items| items.len() == 6).await;
    let ids = |items: &[Value]| -> Vec<_> { items.iter().map(|item| item["id"].clone()).collect() };
    assert_eq!(
        ids(&items[2..]),
        ids(response["output"].as_array().unwrap())
    );

    let (_, agent) = server.get("/v1/models/personal").await;
    let (id, plan) = agent["automations"]
        .as_object()
        .unwrap()
        .iter()
        .next_back()
        .unwrap();
    assert_eq!(
        (&plan["title"], &plan["when"]),
        (&json!("News"), &json!("On weekdays at 8:00"))
    );
    let next = plan["next"].as_i64().unwrap();
    // A calendar gets all the times of a week or a month. It's the same clock that wakes it up.
    assert!(plan["times"].is_null(), "only if a client asks for them");
    let week = async |from: i64, to: i64| {
        let path = format!("/v1/models/personal?from={from}&to={to}");
        server.get(&path).await
    };
    let now = here().timestamp().as_second();
    let days = 24 * 60 * 60;
    let (status, agent) = week(now - 7 * days, now + 7 * days).await;
    assert_eq!(status, StatusCode::OK, "{agent}");
    let times = agent["automations"][id]["times"].as_array().unwrap();
    assert_eq!((times.len(), &times[0]), (5, &json!(next)), "{times:?}");
    for (from, to) in [(now, now), (now, now + 101 * days), (i64::MIN, i64::MAX)] {
        let (status, answer) = week(from, to).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{answer}");
    }
    let (status, _) = server.get("/v1/models/personal?from=1").await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    // The model hears what came of its calls, and gets its thoughts back.
    let asked = &openai.asked()[2];
    let input = asked["input"].as_array().unwrap();
    assert!(
        input
            .iter()
            .any(|item| item["encrypted_content"] == "secret")
    );
    assert!(input.iter().any(|item| item["output"] == "Written down."));
    assert!(
        input
            .iter()
            .all(|item| !item.to_string().contains("\"system\""))
    );

    // It doesn't know the time that was put before its words, and that stays.
    let correct = json!({ "file": notes(0), "old": filled("- Name: {owner.name}"), "new": filled("- Name: {owner.nickname}") });
    openai.answers([
        vec![calls("memory", "edit", correct)],
        vec![says(filled("{owner.nickname}, then."))],
    ]);
    say(&server, filled("No, {owner.nickname}.")).await;
    let corrected = read(&home(&server).join(notes(0)));
    assert_eq!(
        corrected,
        written.replace(&scenario()["owner.name"], &scenario()["owner.nickname"])
    );

    // The user can take it away again.
    let (_, agent) = server
        .post(
            "/v1/models/personal",
            json!({ "automations": { id: null } }),
        )
        .await;
    assert!(agent["automations"].get(id).is_none());
}

#[tokio::test]
async fn every_plan_can_be_changed_and_called_off() {
    let (openai, server) = ready().await;
    let change = async |id: &str, change: Value| {
        let body = json!({ "automations": { id: change } });
        server.post("/v1/models/personal", body).await
    };
    let does = async |tool: &str, input: Value| {
        openai.answers([
            vec![calls("automation", tool, input)],
            vec![says(&scenario()["chat.got_it"])],
        ]);
        let response = say(&server, &scenario()["chat.tidy_nightly"]).await;
        assert_eq!(response["output"][0]["status"], "completed", "{response:#}");
        server.get("/v1/models/personal").await.1["automations"].clone()
    };
    // Nothing is planned until someone wants that.
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["automations"], json!({}));
    assert!(head(&openai.asked()[0]).contains("# Your plans\n\nThere are none yet."));

    let nightly = json!({ "title": &scenario()["plans.tidy_title"], "task": &scenario()["plans.tidy"], "cron": "30 4 * * *" });
    let plans = does("plan", nightly).await;
    let (id, plan) = plans.as_object().unwrap().iter().next().unwrap();
    let parts: Vec<_> = plan.as_object().unwrap().keys().collect();
    assert_eq!(
        parts,
        ["title", "task", "when", "cron", "on", "next", "last"]
    );
    assert_eq!(plan["when"], "Every day at 4:30");

    // The user changes what it's called, what it's for, and when it comes.
    let earlier =
        json!({ "title": "News", "task": &scenario()["plans.news"], "cron": "5 3 * * *" });
    let (status, agent) = change(id, earlier.clone()).await;
    assert_eq!(status, StatusCode::OK, "{agent}");
    let plan = &agent["automations"][id];
    for (part, new) in earlier.as_object().unwrap() {
        assert_eq!(&plan[part], new, "{plan}");
    }
    let next = Timestamp::from_second(plan["next"].as_i64().unwrap()).unwrap();
    let next = next.to_zoned_datetime(here().time_zone().clone());
    assert_eq!((next.hour(), next.minute()), (3, 5));

    // If anything is wrong, nothing changes.
    for wrong in [
        json!({ "title": "Tea", "cron": "tomorrow" }),
        json!({ "title": "Tea", "at": "2020-01-01 08:00" }),
        json!({ "title": "Tea", "at": "2099-01-01 08:00", "cron": "0 8 * * *" }),
        json!({ "title": "Tea", "task": " " }),
        json!({ "title": "Tea", "next": 1 }),
    ] {
        let (status, error) = change(id, wrong).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{error}");
        assert_eq!(error["error"]["param"], "automations", "{error}");
    }
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(&agent["automations"][id], plan);

    // Switched off, it keeps its time, and doesn't come.
    change(id, json!({ "on": false })).await;
    let now = here().timestamp().as_second();
    let day = format!("from={now}&to={}", now + 24 * 60 * 60);
    let (_, agent) = server.get(&format!("/v1/models/personal?{day}")).await;
    let off = &agent["automations"][id];
    assert_eq!((&off["times"], &off["on"]), (&json!([]), &json!(false)));
    assert_eq!(off["cron"], "5 3 * * *");

    // The agent changes it as well, but it can't switch it on again.
    let once = json!({ "id": id, "title": "Tea", "task": &scenario()["plans.remind"], "at": "2099-01-01 23:00" });
    let plans = does("plan", once).await;
    assert_eq!(
        [&plans[id]["title"], &plans[id]["when"], &plans[id]["cron"]],
        [&json!("Tea"), &json!("Once"), &Value::Null]
    );
    assert_eq!(plans[id]["on"], false);
    assert_eq!(does("cancel", json!({ "id": id })).await, json!({}));

    // What the user takes away stays away.
    let again = json!({ "title": "News", "task": &scenario()["plans.news"], "cron": "0 8 * * *" });
    let plans = does("plan", again).await;
    let id = plans.as_object().unwrap().keys().next().unwrap();
    let (_, agent) = change(id, Value::Null).await;
    assert_eq!(agent["automations"], json!({}));
    let server = server.restart().await;
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["automations"], json!({}));
}

#[tokio::test]
async fn it_corrects_and_forgets_what_it_wrote_down() {
    let (openai, server) = ready().await;
    let (home, old) = (home(&server), notes(3));
    let day = "# Some day\n- 14:05 Interview 12/22 14:00\n- 20:10 A friend recommended Deep Work\n";
    fs::write(home.join(&old), day).unwrap();
    let memory = "# Memory\n\n- Expenses are due before the 25th\n- Interview 12/22 14:00\n";
    fs::write(home.join(MEMORY), memory).unwrap();
    let edit = |input: Value| calls("memory", "edit", input);

    openai.answers([
        vec![edit(
            json!({ "file": MEMORY, "old": "12/22", "new": "12/23" }),
        )],
        vec![says("Done.")],
    ]);
    say(&server, &scenario()["memory.event"]).await;
    assert_eq!(read(&home.join(MEMORY)), memory.replace("12/22", "12/23"));

    // It finds out where that is, also in old notes, and takes it out there.
    openai.answers([
        vec![calls("memory", "recall", json!({ "query": "interview" }))],
        vec![
            edit(json!({ "file": MEMORY, "old": "Interview 12/23 14:00" })),
            edit(json!({ "file": old, "old": "- 14:05 Interview 12/22 14:00" })),
        ],
        vec![says("Forgotten.")],
    ]);
    let response = say(&server, &scenario()["memory.forget"]).await;
    let found = response["output"][0]["output"].as_str().unwrap();
    for line in [
        format!("{MEMORY}: - Interview 12/23 14:00"),
        format!("{old}: - 14:05 Interview 12/22 14:00"),
    ] {
        assert!(found.lines().any(|one| one == line), "{found}");
    }
    assert_eq!(
        read(&home.join(MEMORY)),
        "# Memory\n\n- Expenses are due before the 25th\n"
    );
    let left = "# Some day\n- 20:10 A friend recommended Deep Work\n";
    assert_eq!(read(&home.join(&old)), left);

    // What was said is still there.
    let items = until(&server, |items| items.len() == 9).await;
    assert_eq!(items[1]["content"][0]["text"], &scenario()["memory.event"]);

    // It only sees the latest notes by itself, and opens the others. The names are always the same.
    openai.answers([
        vec![
            calls("memory", "read", json!({ "file": old })),
            calls("memory", "read", json!({ "file": notes(5) })),
        ],
        vec![says(&scenario()["memory.that_day"])],
    ]);
    let response = say(&server, &scenario()["memory.what_happened"]).await;
    let [first, second] = [0, 1].map(|at| response["output"][at]["output"].as_str().unwrap());
    assert_eq!(first, left.trim());
    assert!(second.starts_with("There are no notes of that day."));
    let head = head(&openai.asked().pop().unwrap()).to_owned();
    assert!(
        head.contains(&format!("`{MEMORY}`\n\n- Expenses are due before the 25th"))
            && !head.contains("Deep Work")
    );
}

#[tokio::test]
async fn it_finds_what_it_wrote_down_however_often_that_was_said() {
    let (openai, server) = ready().await;
    let memory = "# Memory\n\n- Interview 12/22 14:00\n";
    fs::write(home(&server).join(MEMORY), memory).unwrap();
    for _ in 0..20 {
        say(&server, &scenario()["memory.event_question"]).await;
    }
    let query = json!({ "query": &scenario()["memory.event_query"] });
    openai.answers([
        vec![calls("memory", "recall", query)],
        vec![says("Forgotten.")],
    ]);
    let response = say(&server, "Forget that").await;
    let found = response["output"][0]["output"].as_str().unwrap();
    let (first, rest) = found.split_once('\n').unwrap();
    assert_eq!(first, format!("{MEMORY}: - Interview 12/22 14:00"));
    let question = &scenario()["memory.event_question"];
    assert_eq!(rest.matches(question).count(), 20, "{rest}");
    assert!(!found.contains("More exact words"), "{found}");

    // If more has these words than it gets, it hears that. Otherwise it would take this for all.
    let lines: Vec<_> = (1..=25).map(|at| format!("- Interview {at}")).collect();
    let memory = format!("# Memory\n\n{}\n", lines.join("\n"));
    fs::write(home(&server).join(MEMORY), memory).unwrap();
    openai.answers([
        vec![calls("memory", "recall", json!({ "query": "interview" }))],
        vec![says("OK.")],
    ]);
    let response = say(&server, &scenario()["memory.which_next"]).await;
    let found = response["output"][0]["output"].as_str().unwrap();
    let lines: Vec<_> = found.lines().collect();
    assert_eq!(lines.len(), 20 + 20 + 1, "{found}");
    assert_eq!(lines[19], format!("{MEMORY}: - Interview 20"));
    assert_eq!(
        lines[40],
        "(5 more lines in your files have these words, and more was said with them. More exact \
         words find that.)"
    );
}

#[tokio::test]
async fn it_only_changes_its_own_files() {
    let (openai, server) = ready().await;
    let home = home(&server);
    let all = || {
        let files = ["IDENTITY.md", MEMORY, "../settings.json"];
        let files = files.map(|name| read(&home.join(name)));
        let notes = fs::read_dir(home.join("memory/timeline")).unwrap();
        (files, notes.count())
    };
    let before = all();
    let names = [
        "../settings.json",
        "memory/timeline/../../../settings.json",
        "/etc/hosts",
        "MEMORY.md",
        filled("memory/timeline/{agent.topic}"),
        &notes(-1),
        "",
    ];
    for name in names {
        let call = |tool: &str| calls("memory", tool, json!({ "file": name, "new": "- Hm" }));
        openai.answers([
            vec![call("edit"), call("read")],
            vec![says(&scenario()["chat.cant"])],
        ]);
        let response = say(&server, &scenario()["chat.try_that"]).await;
        assert_eq!(response["output"][0]["status"], "failed", "{response:#}");
        // It may look at a day without notes.
        let status = match name == notes(-1) {
            true => "completed",
            false => "failed",
        };
        assert_eq!(response["output"][1]["status"], status, "{response:#}");
    }
    assert_eq!(all(), before);

    // If the user puts a file there, it's one of its own.
    fs::write(
        home.join(filled("memory/timeline/{agent.topic}")),
        "- Dune\n",
    )
    .unwrap();
    let add = json!({ "file": filled("memory/timeline/{agent.topic}"), "new": "Emma" });
    openai.answers([vec![calls("memory", "edit", add)], vec![says("Sure.")]]);
    say(&server, &scenario()["memory.too"]).await;
    assert_eq!(
        read(&home.join(filled("memory/timeline/{agent.topic}"))),
        "- Dune\n- Emma\n"
    );
}

#[tokio::test]
async fn it_becomes_what_the_user_wants() {
    let (openai, server) = ready().await;
    let soul = home(&server).join("SOUL.md");
    let before = read(&soul);
    let change = json!({ "file": "SOUL.md", "old": "Calm, warm", "new": "Playful, warm" });
    openai.answers([
        vec![calls("memory", "read", json!({ "file": "SOUL.md" }))],
        vec![calls("memory", "edit", change)],
        vec![says(&scenario()["chat.pleasure"])],
    ]);
    let response = say(&server, &scenario()["chat.playful"]).await;
    assert_eq!(response["output"][0]["output"], before.trim());
    let after = before.replace("Calm, warm", "Playful, warm");
    assert!(after != before && read(&soul) == after);

    // It's the same one everywhere.
    let metadata = json!({ "metadata": { "agent": "personal" } });
    let (_, other) = server.post("/v1/conversations", metadata).await;
    let request = json!({ "model": "personal", "conversation": other["id"], "input": "Hi" });
    server.post("/v1/responses", request).await;
    let asked = openai.asked().pop().unwrap();
    assert!(head(&asked).contains("`SOUL.md`") && head(&asked).contains("- Playful, warm, and"));
}

#[tokio::test]
async fn it_wakes_up_by_itself() {
    let (openai, server) = ready().await;
    let soon = jiff::ZonedDateTime::now()
        .checked_add(jiff::SignedDuration::from_secs(2))
        .unwrap();
    openai.answers([
        vec![calls(
            "automation",
            "plan",
            json!({ "title": "Tea", "task": &scenario()["plans.remind"], "at": soon.timestamp().to_string() }),
        )],
        vec![says(&scenario()["chat.will"])],
        vec![
            says(&scenario()["plans.want_tea"]),
            calls(
                "contact",
                "tell",
                json!({ "text": &scenario()["plans.tea_ready"], "asked_for": true }),
            ),
        ],
        vec![says("Done.")],
    ]);
    say(&server, &scenario()["chat.remind_tea"]).await;

    let items = until(&server, |items| {
        items.iter().any(|item| item["action"]["type"] == "wake")
    })
    .await;
    let woke = items
        .iter()
        .position(|item| item["action"]["type"] == "wake")
        .unwrap();
    assert_eq!(items[woke]["action"]["about"], "Tea");
    // What it wrote to itself isn't a message.
    let kinds: Vec<_> = items[woke + 1..]
        .iter()
        .map(|item| item["type"].as_str().unwrap())
        .collect();
    assert_eq!(kinds, ["reasoning", "message", "reasoning"]);
    assert_eq!(
        items[woke + 2]["content"][0]["text"],
        &scenario()["plans.tea_ready"]
    );
    // The user didn't bring this about, so it's the fast one.
    assert_eq!(openai.asked()[3]["model"], &scenario()["models.fast"]);
    assert_eq!(openai.asked()[3]["reasoning"]["effort"], "medium");
    // It came only once.
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["automations"], json!({}));
}

#[tokio::test]
async fn it_chooses_its_model_unless_the_user_did() {
    let (openai, server) = ready().await;
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let path = format!("/v1/conversations/{}", home.as_str().unwrap());
    // What it thought with last, and whether it could have changed that.
    let last = || {
        let asked = openai.asked().pop().unwrap();
        let mut tools = asked["tools"].as_array().unwrap().iter();
        let can_switch = tools.any(|tool| tool["name"] == "starfen_models");
        let effort = asked["reasoning"]["effort"].clone();
        (asked["model"].clone(), effort, can_switch)
    };
    let with = |model: &str, effort: &str, can_switch| (json!(model), json!(effort), can_switch);
    let switch = |input: Value| vec![calls("models", "use", input)];

    // The user brought this about, so it begins with the strong one, and can change that.
    say(&server, "Hello").await;
    assert_eq!(last(), with(&scenario()["models.strong"], "medium", true));
    openai.answers([switch(json!({ "model": "fast", "effort": "low" }))]);
    say(&server, "Read all of these").await;
    assert_eq!(last(), with(&scenario()["models.fast"], "low", true));
    openai.answers([switch(json!({ "effort": "high" }))]);
    say(&server, &scenario()["chat.should_move"]).await;
    assert_eq!(last(), with(&scenario()["models.strong"], "high", true));
    say(&server, "Thanks").await;
    assert_eq!(last(), with(&scenario()["models.strong"], "medium", true));

    // The user decides which one that is, and how much it thinks at first.
    let set = async |settings: Value| {
        let body = json!({ "settings": settings });
        server.post("/v1/models/personal", body).await
    };
    let (status, error) = set(json!({ "effort": "a lot" })).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{error}");
    let (status, error) = set(json!({ "strong": [&scenario()["models.old"]] })).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{error}");
    set(json!({ "strong": [&scenario()["models.fast"]], "effort": "high" })).await;
    say(&server, "Hello").await;
    assert_eq!(last(), with(&scenario()["models.fast"], "high", true));

    // An effort in a request counts only for that one.
    let request = json!({ "model": "personal", "conversation": home, "input": "Hello", "reasoning": { "effort": "low" } });
    server.post("/v1/responses", request).await;
    assert_eq!(last(), with(&scenario()["models.fast"], "low", true));
    say(&server, "Hello").await;
    assert_eq!(last(), with(&scenario()["models.fast"], "high", true));
    set(json!({ "strong": [&scenario()["models.strong"], &scenario()["models.fast"]] })).await;

    // What the user chose for the conversation stays. It can still decide the rest.
    let choose = async |metadata: Value| {
        server.post(&path, json!({ "metadata": metadata })).await;
    };
    choose(json!({ "agent": "personal", "model": "strong" })).await;
    openai.answers([switch(json!({ "model": "fast", "effort": "low" }))]);
    say(&server, "Hello").await;
    assert_eq!(last(), with(&scenario()["models.strong"], "low", true));
    choose(json!({ "agent": "personal", "model": "strong", "effort": "medium" })).await;
    say(&server, "Hello").await;
    assert_eq!(last(), with(&scenario()["models.strong"], "medium", false));

    // A model that's gone, or a word that nobody knows, is as good as none.
    choose(json!({ "agent": "personal", "model": "gone", "effort": "ultra" })).await;
    say(&server, "Hello").await;
    assert_eq!(last(), with(&scenario()["models.strong"], "high", true));
}

#[tokio::test]
async fn it_takes_the_strong_one_as_soon_as_the_user_says_something() {
    let (openai, server) = ready().await;
    let soon = jiff::Timestamp::now() + jiff::SignedDuration::from_secs(2);
    let plan =
        json!({ "title": "Look", "task": &scenario()["plans.news"], "at": soon.to_string() });
    openai.answers([
        vec![calls("automation", "plan", plan)],
        vec![says(&scenario()["chat.will"])],
        vec![stuck(thinks(&scenario()["thoughts.any"]))],
    ]);
    say(&server, &scenario()["chat.later"]).await;
    let models = async |count: usize| -> Vec<Value> {
        for _ in 0..500 {
            if openai.asked().len() >= count {
                break;
            }
            sleep(Duration::from_millis(20)).await;
        }
        let asked = openai.asked();
        asked[3..].iter().map(|one| one["model"].clone()).collect()
    };
    assert_eq!(models(4).await, [&scenario()["models.fast"]]);

    // The user comes first. After that, it looks for news again.
    say(&server, "Hello").await;
    assert_eq!(
        models(6).await,
        [
            &scenario()["models.fast"],
            &scenario()["models.strong"],
            &scenario()["models.fast"]
        ]
    );
}

#[tokio::test]
async fn it_keeps_to_what_the_user_switched_off() {
    let (openai, server) = ready().await;
    let off = json!({ "settings": { "scopes": { "memory": { "level": "look" }, "automation": { "on": false } } } });
    let (status, _) = server.post("/v1/models/personal", off).await;
    assert_eq!(status, StatusCode::OK);
    openai.answers([
        vec![
            calls(
                "memory",
                "edit",
                json!({ "file": "USER.md", "new": filled("- Name: {owner.name}") }),
            ),
            calls(
                "automation",
                "plan",
                json!({ "title": "News", "task": "Look.", "cron": "0 8 * * *" }),
            ),
            // There's no such tool.
            calls("contact", "show", json!({ "title": "News" })),
        ],
        vec![says(&scenario()["chat.cant"])],
    ]);
    let response = say(&server, filled("I'm {owner.name}.")).await;
    for call in &response["output"].as_array().unwrap()[..3] {
        assert_eq!(call["status"], "failed", "{call}");
    }
    assert_eq!(response["output"][2]["action"]["about"], "show");
    assert!(
        !fs::read_to_string(server.dir.path().join("USER.md"))
            .unwrap()
            .contains(&scenario()["owner.name"])
    );
    let tools = openai.asked()[1]["tools"].to_string();
    assert!(tools.contains("recall") && !tools.contains("\"edit\"") && !tools.contains("cron"));

    // If the user wants to be asked, it waits for an answer. But nobody has to decide about something
    // that can't work.
    server
        .post(
            "/v1/models/personal",
            json!({ "settings": { "scopes": { "memory": { "level": "ask" } } } }),
        )
        .await;
    openai.answers([
        vec![calls(
            "memory",
            "edit",
            json!({ "file": "USER.md", "old": filled("- Name: {owner.nickname}") }),
        )],
        vec![calls(
            "memory",
            "edit",
            json!({ "file": "USER.md", "new": filled("- Name: {owner.name}") }),
        )],
        vec![says(&scenario()["chat.got_it"])],
    ]);
    let response = say(&server, &scenario()["chat.again"]).await;
    assert_eq!(response["output"][0]["status"], "failed", "{response:#}");
    let response = agree(&server, &response, false).await;
    assert_eq!(
        response["output"][0]["output"], "Written down.",
        "{response:#}"
    );
}

#[tokio::test]
async fn any_server_that_speaks_the_same_way_will_do() {
    let openai = OpenAi::start().await;
    let server = Server::start_with(Arc::new(tempfile::tempdir().unwrap()), &openai.address);
    let place = |key: &str| json!({ "name": "My server", "url": format!("{}/plain", openai.address), "key": key });
    let (status, body) = server.post("/v1/providers", place("wrong")).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");

    openai.answers([
        vec![says("Hello!")],
        vec![calls("memory", "recall", json!({ "query": "name" }))],
    ]);
    let (status, provider) = server.post("/v1/providers", place("sk-test")).await;
    assert_eq!(status, StatusCode::OK, "{provider}");
    assert!(!provider.to_string().contains("sk-test"));
    until(&server, |items| items.len() == 1).await;
    say(&server, &scenario()["chat.name_question"]).await;
    // It can be the one for everything.
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["models"].as_array().unwrap().len(), 1);
    assert_eq!(agent["models"][0]["model"], "qwen");
    let settings = &agent["settings"];
    let qwen = json!([agent["models"][0]["id"]]);
    assert_eq!((&settings["strong"], &settings["fast"]), (&qwen, &qwen));

    let asked = &openai.asked()[2];
    assert_eq!(asked["model"], "qwen");
    let names: Vec<_> = asked["tools"]
        .as_array()
        .unwrap()
        .iter()
        .map(|tool| tool["name"].as_str().unwrap())
        .collect();
    assert!(names.contains(&"memory__recall"), "{names:?}");
    // It has no groups, so it reads before all else what each of them is for.
    let head = asked["instructions"].as_str().unwrap();
    assert!(head.contains("\n\n# Your tools\n\n"), "{head}");
    assert!(
        head.contains("\n- `memory__*`: What you know beyond"),
        "{head}"
    );

    let (_, removed) = server
        .delete(&format!(
            "/v1/providers/{}",
            provider["id"].as_str().unwrap()
        ))
        .await;
    assert_eq!(removed["deleted"], true);
    assert_eq!(server.get("/v1/models/personal").await.1["ready"], false);
}

#[tokio::test]
async fn what_a_model_read_once_stays_the_same() {
    let (openai, server) = ready().await;
    let edit = json!({ "file": MEMORY, "new": filled("- {memory.likes}.") });
    openai.answers([
        vec![calls("memory", "edit", edit)],
        vec![says(&scenario()["chat.keep_in_mind"])],
    ]);
    say(&server, &scenario()["chat.like_tea"]).await;
    say(&server, &scenario()["chat.memory_question"]).await;
    let asked = openai.asked();
    let [first, .., last] = &asked[1..] else {
        panic!("{}", asked.len())
    };
    let begins = |long: &Value, short: &Value| {
        let (long, short) = (long["input"].as_array(), short["input"].as_array());
        long.unwrap().starts_with(short.unwrap())
    };
    assert!(begins(last, first), "{first:#}\n{last:#}");
    assert_eq!(first["tools"], last["tools"]);

    // If the user changes something about it, it has to know.
    let soul = server.dir.path().join("agents/personal/home/SOUL.md");
    fs::write(soul, "# Soul\n\nTalks like a pirate.\n").unwrap();
    say(&server, "Hello").await;
    let last = openai.asked().pop().unwrap();
    assert!(
        head(&last).contains(&scenario()["memory.soul"])
            && head(&last).contains(filled("{memory.likes}."))
    );
}

#[tokio::test]
async fn the_user_can_have_it_summed_up() {
    let (openai, server) = ready().await;
    let long = "Tell me about tea. ".repeat(300);
    say(&server, &long).await;
    let chat = openai.asked().pop().unwrap();

    let edit = json!({ "file": notes(0), "new": filled("- {memory.likes}.") });
    let plan =
        json!({ "title": "Tea", "task": &scenario()["plans.make_tea"], "cron": "0 8 * * *" });
    openai.answers([
        vec![
            calls("memory", "edit", edit),
            calls("automation", "plan", plan),
        ],
        vec![says(&scenario()["memory.summary"])],
    ]);
    let response = say(&server, "/compact keep the kinds of tea").await;
    let [item] = &response["output"].as_array().unwrap()[..] else {
        panic!("{response:#}")
    };
    assert_eq!(
        (&item["type"], &item["summary"][0]["text"]),
        (&json!("compaction"), &json!(&scenario()["memory.summary"]))
    );
    assert!(item["tokens"]["before"].as_u64() > item["tokens"]["after"].as_u64());

    // It read the same as before. It could only use its memory, and the user didn't see that.
    let asked = openai.asked();
    let first = &asked[asked.len() - 2];
    assert_eq!(
        (head(first), &first["tools"]),
        (head(&chat), &chat["tools"])
    );
    assert!(
        messages(first)
            .last()
            .unwrap()
            .ends_with("keep the kinds of tea")
    );
    assert!(read(&home(&server).join(notes(0))).contains(filled("{memory.likes}.")));
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["automations"], json!({}));
    let items = until(&server, |items| items.len() == 4).await;
    assert_eq!(items[3]["id"], item["id"]);

    // It goes on with the summary.
    say(&server, &scenario()["chat.again"]).await;
    let last = openai.asked().pop().unwrap();
    assert!(
        head(&last).ends_with(&scenario()["memory.summary"])
            && head(&last).contains(filled("{memory.likes}."))
    );
    assert_eq!(messages(&last), [&scenario()["chat.again"]]);

    // There's only a little left, and after a fresh start nothing at all.
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let request = json!({ "model": "personal", "conversation": home, "input": "/compact" });
    let (_, response) = server.post("/v1/responses", request).await;
    assert_eq!(
        (&response["status"], &response["error"]["message"]),
        (&json!("failed"), &json!("There's nothing to sum up yet."))
    );
    say(&server, "/clear").await;
    say(&server, "Hello").await;
    let last = openai.asked().pop().unwrap();
    assert!(!head(&last).contains(&scenario()["memory.summary"]));
    assert_eq!(messages(&last), ["Hello"]);
}

#[tokio::test]
async fn a_long_conversation_is_summed_up_by_itself() {
    let (openai, server) = ready().await;
    let long = "tea ".repeat(15_000);
    openai.answers([
        vec![says("One.")],
        vec![says("Two.")],
        vec![says("Three.")],
        vec![says(&scenario()["memory.three_times"])],
    ]);
    let first = say(&server, &long).await;
    say(&server, &long).await;
    let third = say(&server, &long).await;
    let items = until(&server, |items| {
        items.last().unwrap()["type"] == "compaction"
    })
    .await;
    assert_eq!(items.len(), 8);
    assert_eq!(openai.asked().len(), 5);

    // A client that didn't notice can still go on from where it was.
    let request = |previous: &Value| json!({ "model": "personal", "previous_response_id": previous["id"], "input": "Thanks" });
    let (status, _) = server.post("/v1/responses", request(&first)).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    let (status, response) = server.post("/v1/responses", request(&third)).await;
    assert_eq!(status, StatusCode::OK, "{response}");
    let last = openai.asked().pop().unwrap();
    assert!(head(&last).ends_with(&scenario()["memory.three_times"]));
    assert_eq!(messages(&last), ["Thanks"]);
}

#[tokio::test]
async fn what_does_not_fit_makes_room_for_what_is_new() {
    let openai = OpenAi::start().await;
    let server = Server::start_with(Arc::new(tempfile::tempdir().unwrap()), &openai.address);
    let place = json!({ "url": format!("{}/plain/v1", openai.address), "key": "sk-test" });
    openai.answers([vec![says("Hello!")], vec![says("One.")]]);
    server.post("/v1/providers", place).await;
    until(&server, |items| items.len() == 1).await;
    let long = "tea ".repeat(2_500);
    say(&server, &long).await;

    // This model has little room. So before it answers, it sums up.
    openai.answers([
        vec![says(&scenario()["memory.about_tea"])],
        vec![says("Two.")],
    ]);
    let response = say(&server, &long).await;
    let output = response["output"].as_array().unwrap();
    assert_eq!(
        output[0]["summary"][0]["text"],
        &scenario()["memory.about_tea"]
    );
    assert_eq!(output[1]["content"][0]["text"], "Two.");
    let last = openai.asked().pop().unwrap();
    let head = last["instructions"].as_str().unwrap();
    assert!(
        head.contains("\n\nIt was about tea.\n\n# Your tools\n\n"),
        "{head}"
    );
    assert_eq!(last["input"].as_array().unwrap().len(), 1);
    // That was almost too much again, so it did the same afterwards.
    until(&server, |items| items.last().unwrap()["type"] == "message").await;
}

#[tokio::test]
async fn it_tries_again_when_that_can_help() {
    let (openai, server) = ready().await;
    say(&server, "One").await;
    say(&server, "Two").await;
    openai.answers([
        refuses("context_length_exceeded"),
        vec![thinks("Hm."), breaks_off()],
        vec![says("Three.")],
    ]);
    let response = say(&server, "Three").await;
    let last = response["output"].as_array().unwrap().last().unwrap();
    assert_eq!(last["content"][0]["text"], "Three.");
    let asked = openai.asked();
    let [.., whole, less, again] = &asked[..] else {
        panic!("{}", asked.len())
    };
    assert_eq!(messages(whole).len(), 7);
    assert!(messages(less).len() < 7 && messages(less).ends_with(&["Three".into()]));
    assert_eq!(less["input"], again["input"]);
}

#[tokio::test]
async fn what_was_said_can_be_found_again() {
    let (openai, server) = ready().await;
    openai.answers([vec![says(&scenario()["chat.tea_answer"])]]);
    say(&server, &scenario()["chat.which_tea"]).await;
    say(&server, "/clear").await;
    say(&server, "Good morning").await;
    let find = async |query: &str| {
        let (status, found) = server.get(&format!("/v1/search?query={query}")).await;
        assert_eq!(status, StatusCode::OK, "{found}");
        found["data"].as_array().unwrap().clone()
    };
    let found = find("TEA").await;
    assert_eq!(found.len(), 2, "{found:?}");
    assert_eq!(found[0]["role"], "assistant");
    assert_eq!(found[1]["text"], &scenario()["chat.which_tea"]);
    assert_eq!(found[1]["object"], "search.result");
    assert_eq!(find("tea%20drink").await.len(), 1);
    assert_eq!(find("caf%C3%A9").await.len(), 1);
    assert_eq!(find("coffee").await.len(), 0);
    let (status, _) = server.get("/v1/search?query=%20").await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    // It's at the same place in the conversation.
    let (home, id) = (&found[1]["conversation"], &found[1]["id"]);
    let home = home.as_str().unwrap();
    let path = format!("/v1/conversations/{home}/items/{}", id.as_str().unwrap());
    let (status, item) = server.get(&path).await;
    assert_eq!((status, &item["id"]), (StatusCode::OK, id));

    // The agent finds it too, and reads what else was said.
    let query = json!({ "query": "drink something" });
    openai.answers([vec![calls("memory", "recall", query)], vec![says("Yes.")]]);
    let response = say(&server, &scenario()["chat.asked_before"]).await;
    let output = response["output"][0]["output"].as_str().unwrap();
    let (time, _) = output
        .strip_prefix("The user, ")
        .and_then(|rest| rest.split_once(": "))
        .unwrap_or_else(|| panic!("{output}"));
    let time = json!({ "time": time });
    openai.answers([vec![calls("memory", "reread", time)], vec![says("Tea.")]]);
    let response = say(&server, &scenario()["chat.what_said"]).await;
    let output = response["output"][0]["output"].as_str().unwrap();
    assert!(output.contains("You: Green tea it is."), "{output}");

    // What's gone can't be found.
    server.delete(&format!("/v1/conversations/{home}")).await;
    assert_eq!(find("tea").await.len(), 0);
}

#[tokio::test]
async fn it_uses_skills_and_writes_them_if_the_user_agrees() {
    let (openai, server) = ready().await;
    let folder = server.dir.path().join("agents/personal/skills");
    let s = scenario();
    let (name, purpose, first) = (&s["skill.name"], &s["skill.use"], &s["skill.first"]);
    let skill =
        format!("---\nname: {name}\ndescription: {purpose}\nargument-hint: '[kind]'\n---\n{first}");
    fs::create_dir_all(folder.join(name)).unwrap();
    fs::write(folder.join(name).join("SKILL.md"), skill).unwrap();

    // It knows what there is, and the user can ask for one by name.
    openai.answers([vec![says(&scenario()["chat.heres_tea"])]]);
    let response = say(&server, &format!("/{name} green")).await;
    let call = &response["output"][0];
    assert_eq!(
        (&call["action"]["type"], &call["output"]),
        (&json!("skill"), &json!(first))
    );
    let asked = openai.asked().pop().unwrap();
    assert_eq!(*messages(&asked).last().unwrap(), format!("/{name} green"));
    assert!(asked["input"].to_string().contains(purpose));
    assert!(asked["input"].to_string().contains(first));
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let path = format!("/v1/conversations/{}", home.as_str().unwrap());
    let about = server.get(&path).await.1["agent"].clone();
    assert_eq!(about["skills"][0]["name"], *name);
    let last = about["commands"].as_array().unwrap().last().unwrap();
    assert_eq!(
        (&last["name"], &last["hint"]),
        (&json!(name), &json!("[kind]"))
    );

    // A new one needs the user's permission, until they say that it always may.
    let write = |text: &str| {
        let input =
            json!({ "name": "report", "description": &scenario()["skill.report"], "text": text });
        [
            vec![calls("skills", "write", input)],
            vec![says(&scenario()["chat.learned"])],
        ]
    };
    openai.answers(write(&scenario()["skill.brief"]));
    let response = say(&server, &scenario()["chat.remember_report"]).await;
    let ask = response["output"].as_array().unwrap().last().unwrap();
    let diff = ask["action"]["changes"][0]["diff"].as_str().unwrap();
    assert!(diff.contains("+Be brief."), "{ask:#}");
    assert!(!folder.join("report").exists());
    let response = agree(&server, &response, true).await;
    assert_eq!(response["status"], "completed", "{response:#}");
    openai.answers(write(&scenario()["skill.briefer"]));
    let response = say(&server, &scenario()["chat.even_shorter"]).await;
    assert_eq!(response["output"].as_array().unwrap().len(), 2);
    let written = fs::read_to_string(folder.join("report/SKILL.md")).unwrap();
    assert!(written.ends_with("\nBe very brief.\n"), "{written}");

    // They can take that back. It's also gone if the tool is no longer what it was.
    let (_, agent) = server.get("/v1/models/personal").await;
    let switch = &agent["settings"]["scopes"]["skills"]["always"];
    assert!(switch["write"].is_string(), "{agent:#}");
    let other = json!({ "settings": { "scopes": { "skills": { "always": { "write": "?" } } } } });
    server.post("/v1/models/personal", other).await;
    openai.answers(write(&scenario()["skill.long"]));
    let response = say(&server, "Longer.").await;
    let ask = response["output"].as_array().unwrap().last().unwrap();
    assert_eq!(ask["type"], "mcp_approval_request", "{response:#}");
}

#[tokio::test]
async fn a_skill_can_be_put_away_and_come_back() {
    let (openai, server) = ready().await;
    let folder = server.dir.path().join("agents/personal/skills");
    let s = scenario();
    let (name, more) = (&s["skill.name"], &s["skill.more"]);
    let skill = s.fill("---\ndescription: {skill.use}\n---\n{skill.first}");
    fs::create_dir_all(folder.join(name)).unwrap();
    fs::write(folder.join(name).join("SKILL.md"), skill).unwrap();
    fs::write(folder.join(name).join(more), "").unwrap();
    let list = async |query: &str| {
        let path = format!("/v1/skills?order=asc{query}");
        server.get(&path).await.1["data"].clone()
    };
    let end = |response: &Value| {
        response["output"]
            .as_array()
            .unwrap()
            .last()
            .unwrap()
            .clone()
    };

    // The agent writes one more, and then changes a part of it.
    let text = s.fill("- {skill.brief}\n- {skill.long}");
    let new = json!({ "name": "report", "description": &s["skill.report"], "text": text });
    openai.answers([
        vec![calls("skills", "write", new)],
        vec![says(&s["chat.learned"])],
    ]);
    let response = say(&server, &s["chat.remember_report"]).await;
    agree(&server, &response, false).await;
    let part = json!({ "name": "report", "old": &s["skill.long"] });
    openai.answers([
        vec![calls("skills", "write", part)],
        vec![says(&s["chat.learned"])],
    ]);
    let response = say(&server, &s["chat.even_shorter"]).await;
    let changes = end(&response)["action"]["changes"].clone();
    assert_eq!(changes[0]["diff"], s.fill("-- {skill.long}"), "{changes:#}");
    agree(&server, &response, false).await;
    // What it was can still be seen when it's no longer there.
    let items = until(&server, |_| true).await;
    let mut written = items.iter().filter(|item| item["name"] == "write");
    assert_eq!(written.next_back().unwrap()["action"]["changes"], changes);
    let written = fs::read_to_string(folder.join("report/SKILL.md")).unwrap();
    assert!(
        written.ends_with(&s.fill("\n\n- {skill.brief}\n")),
        "{written}"
    );

    // A plan needs it, and it's used once.
    let plan = json!({ "title": "Report", "task": "Use `report`.", "cron": "0 8 * * *" });
    let open = json!({ "name": "report" });
    openai.answers([
        vec![
            calls("automation", "plan", plan),
            calls("skills", "open", open.clone()),
        ],
        vec![says(&s["chat.will"])],
    ]);
    say(&server, &s["chat.later"]).await;
    let all = list("").await;
    let about = |one: &Value| {
        let written_by = one["written_by"].as_str().unwrap().to_owned();
        (
            one["id"].clone(),
            written_by,
            one["uses"].clone(),
            one["used_at"].is_i64(),
        )
    };
    let about: Vec<_> = all.as_array().unwrap().iter().map(about).collect();
    let expected = [
        (json!(name), "user".to_owned(), json!(0), false),
        (json!("report"), "agent".to_owned(), json!(1), true),
    ];
    assert_eq!(about, expected, "{all:#}");
    let plans = server.get("/v1/models/personal").await.1["automations"].clone();
    let plans: Vec<_> = plans.as_object().unwrap().keys().collect();
    assert_eq!(all[1]["automations"], json!(plans), "{all:#}");
    let (_, one) = server.get(&format!("/v1/skills/{name}")).await;
    assert_eq!(
        (&one["text"], &one["files"]),
        (&json!(&s["skill.first"]), &json!([more]))
    );

    // It can put one away if the user agrees, who hears what needs it. Then nothing is left of it
    // for the agent.
    openai.answers([
        vec![calls("skills", "remove", open.clone())],
        vec![says(&s["chat.got_it"])],
    ]);
    let response = say(&server, &s["chat.forget_report"]).await;
    let ask = end(&response);
    assert_eq!(ask["action"]["about"], "report (put away)", "{ask:#}");
    assert_eq!(
        ask["action"]["reason"], "Used in the plan “Report”.",
        "{ask:#}"
    );
    assert!(folder.join("report").exists());
    agree(&server, &response, false).await;
    assert!(!folder.join("report").exists());
    openai.answers([
        vec![calls("skills", "open", open)],
        vec![says(&s["chat.cant"])],
    ]);
    let response = say(&server, &s["chat.once_more"]).await;
    let error = &response["output"][0]["error"]["content"][0]["text"];
    assert_eq!(error, "There's no skill called 'report'.", "{response:#}");

    // The user finds it, with all that's known about it, and can bring it back.
    let away = list("&put_away=true").await[0].clone();
    let id = away["id"].as_str().unwrap();
    assert!(
        id.starts_with("report~") && away["put_away_at"].is_i64(),
        "{away:#}"
    );
    assert_eq!(
        (&away["name"], &away["uses"]),
        (&json!("report"), &json!(1))
    );
    let path = format!("/v1/skills/{id}");
    let (_, one) = server.get(&path).await;
    assert_eq!(one["text"], s.fill("- {skill.brief}"));
    let change =
        async |path: &str, put_away: bool| server.post(path, json!({ "put_away": put_away })).await;
    let (status, back) = change(&path, false).await;
    assert_eq!((status, &back["id"]), (StatusCode::OK, &json!("report")));
    assert_eq!(
        (&back["written_by"], &back["uses"]),
        (&json!("agent"), &json!(1))
    );
    assert!(back["put_away_at"].is_null() && folder.join("report/SKILL.md").exists());

    // Only what's put away can be deleted, and it takes no other one's place.
    let (status, _) = server.delete("/v1/skills/report").await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    let (_, away) = change("/v1/skills/report", true).await;
    let path = format!("/v1/skills/{}", away["id"].as_str().unwrap());
    // Nothing more happens the second time.
    assert_eq!(change(&path, true).await.1["id"], away["id"]);
    fs::create_dir_all(folder.join("report")).unwrap();
    assert_eq!(change(&path, false).await.0, StatusCode::BAD_REQUEST);
    let (status, gone) = server.delete(&path).await;
    assert_eq!(
        (status, &gone["object"]),
        (StatusCode::OK, &json!("skill.deleted"))
    );
    assert_eq!(list("&put_away=true").await, json!([]));
    for path in [&*path, "/v1/skills/..", "/v1/skills/.archive"] {
        assert_eq!(server.get(path).await.0, StatusCode::NOT_FOUND, "{path}");
        assert_eq!(change(path, false).await.0, StatusCode::NOT_FOUND, "{path}");
        assert_eq!(server.delete(path).await.0, StatusCode::NOT_FOUND, "{path}");
    }

    // Of one that's only a link, nothing but the link goes.
    let elsewhere = server.dir.path().join("elsewhere");
    fs::rename(folder.join(name), &elsewhere).unwrap();
    symlink(&elsewhere, folder.join(name)).unwrap();
    let (_, away) = change(&format!("/v1/skills/{name}"), true).await;
    assert_eq!(away["text"], json!(&s["skill.first"]));
    let path = format!("/v1/skills/{}", away["id"].as_str().unwrap());
    assert_eq!(server.delete(&path).await.0, StatusCode::OK);
    assert!(elsewhere.join("SKILL.md").exists() && list("").await == json!([]));

    // It hears that there are none any more.
    openai.answers([vec![says(&s["chat.cant"])]]);
    say(&server, &s["chat.once_more"]).await;
    let asked = openai.asked().pop().unwrap()["input"].to_string();
    let last = asked.rfind("# Your skills").map(|at| &asked[at..]);
    assert!(
        last.is_some_and(|text| text.contains("There are none yet.")),
        "{asked}"
    );
}

#[tokio::test]
async fn the_user_can_say_more_while_it_writes() {
    let (openai, server) = ready().await;
    let note = json!({ "file": "USER.md", "new": filled("- {memory.likes}") });
    openai.answers([
        vec![
            says(&scenario()["chat.let_me_see"]),
            calls("memory", "edit", note),
            thinks(&scenario()["thoughts.more"]),
            stuck(says(&scenario()["count.whole"])),
        ],
        vec![says(&scenario()["chat.wont"])],
    ]);
    let first = begin(&server, &scenario()["chat.count_long"]).await;
    let second = say(&server, &scenario()["chat.dont_write"]).await;
    assert_eq!(
        second["output"][0]["content"][0]["text"],
        &scenario()["chat.wont"]
    );
    assert_eq!(second["previous_response_id"], *first);

    // The first one ends where it was, the way OpenAI does that.
    let (_, first) = server.get(&format!("/v1/responses/{first}")).await;
    assert_eq!(
        (&first["status"], &first["incomplete_details"]["reason"]),
        (&json!("incomplete"), &json!("steered"))
    );
    let output = first["output"].as_array().unwrap();
    let ends: Vec<_> = output.iter().map(|item| item["status"].as_str()).collect();
    assert_eq!(
        ends,
        ["completed", "incomplete", "completed", "incomplete"].map(Some)
    );
    assert_eq!(
        output[1]["action"]["changes"][0]["diff"],
        filled("+- {memory.likes}")
    );
    assert_eq!(output[3]["content"][0]["text"], &scenario()["count.whole"]);
    let notes = fs::read_to_string(server.dir.path().join("USER.md")).unwrap();
    assert!(!notes.contains("tea"), "the user was faster");

    // It knows what it said and what it didn't do, and then what the user said.
    let asked = &openai.asked()[2];
    let input = asked["input"].as_array().unwrap();
    let last: Vec<_> = input[input.len() - 5..]
        .iter()
        .map(|item| (item["type"].as_str().unwrap(), item["role"].as_str()))
        .collect();
    assert_eq!(
        last,
        [
            ("message", Some("assistant")),
            ("function_call", None),
            ("message", Some("assistant")),
            ("function_call_output", None),
            ("message", Some("user")),
        ]
    );
    let told = input[input.len() - 2]["output"].as_str().unwrap();
    assert!(told.starts_with("You didn't do this"), "{told}");

    // What's kept looks the same to a client.
    let items = until(&server, |items| items.len() == 8).await;
    let ends: Vec<_> = items[2..6].iter().map(|item| &item["status"]).collect();
    assert_eq!(
        ends,
        ["completed", "incomplete", "completed", "incomplete"]
            .map(|end| json!(end))
            .iter()
            .collect::<Vec<_>>()
    );
}

#[tokio::test]
async fn stopping_it_also_stops_what_it_has_not_heard() {
    let (openai, server) = ready().await;
    openai.answers([
        vec![stuck(says(&scenario()["count.first"]))],
        vec![stuck(says(&scenario()["count.second"]))],
    ]);
    let first = begin(&server, "Count.").await;
    let second = begin(&server, &scenario()["chat.from_three"]).await;

    // What's for Starfen itself has to wait.
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let clear = json!({ "model": "personal", "conversation": home, "input": "/clear" });
    let (status, body) = server.post("/v1/responses", clear).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(body["error"]["code"], "conversation_locked");

    let cancel = format!("/v1/responses/{second}/cancel");
    let (_, stopped) = server.post(&cancel, json!({})).await;
    assert_eq!(stopped["status"], "cancelled");
    let (_, first) = server.get(&format!("/v1/responses/{first}")).await;
    assert_eq!(first["status"], "incomplete");
    let items = until(&server, |items| items.len() == 5).await;
    let texts = items[1..].iter().map(|item| &item["content"][0]["text"]);
    let texts: Vec<_> = texts.map(|text| text.as_str().unwrap()).collect();
    assert_eq!(
        texts,
        [
            "Count.",
            &scenario()["count.first"],
            &scenario()["chat.from_three"],
            &scenario()["count.second"]
        ]
    );
    assert_eq!(
        say(&server, &scenario()["chat.go_on"]).await["status"],
        "completed"
    );
}

/// All that clients see of a conversation, some at a time, in this order.
async fn all_pages(server: &Server, path: &str, order: &str, limit: usize) -> Vec<Value> {
    let mut all: Vec<Value> = Vec::new();
    loop {
        let after = all.last().map(|last| format!("&after={}", id(last)));
        let after = after.unwrap_or_default();
        let page = format!("{path}/items?order={order}&limit={limit}{after}");
        let (status, page) = server.get(&page).await;
        assert_eq!(status, StatusCode::OK, "{page}");
        all.extend_from_slice(page["data"].as_array().unwrap());
        if page["has_more"] == false {
            return all;
        }
        assert_eq!(page["data"].as_array().unwrap().len(), limit);
    }
}

#[tokio::test]
async fn a_long_conversation_is_read_from_its_end() {
    let (_openai, server) = ready().await;
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let home = home.as_str().unwrap();
    // Weeks of it: the user asks, or it wakes up by itself. Then it uses tools, and says something.
    let store = Store::open(&server.dir.path().join("starfen.db")).unwrap();
    let s = scenario();
    let says = |role: &str, words: &str| json!([{ "type": if role == "user" { "input_text" } else { "output_text" }, "text": words }]);
    for n in 0..60 {
        let is_alone = n % 3 == 2;
        let begins = match is_alone {
            true => json!({ "role": "developer", "wake": { "alone": true, "about": "Tea" } }),
            false => json!({ "role": "user", "content": says("user", &s["chat.question"]) }),
        };
        let mut items = vec![begins];
        items[0]["type"] = json!("message");
        for call in 0..n % 5 {
            let call = format!("call_{n}_{call}");
            items.push(json!({ "type": "reasoning", "summary": [{ "text": s["chat.look"] }] }));
            items.push(json!({ "type": "function_call", "call_id": call, "namespace": "memory", "name": "recall", "arguments": "{}" }));
            items.push(json!({ "type": "function_call_output", "call_id": call, "status": "completed", "output": s["files.plan"] }));
        }
        items.push(json!({ "type": "message", "role": "assistant", "content": says("assistant", &s["chat.answer"]) }));
        for (place, item) in items.iter_mut().enumerate() {
            item["id"] = json!(format!("made_{n}_{place}"));
        }
        let items: Vec<_> = items.into_iter().map(Item::stored).collect();
        store.add_items(home, &items).unwrap();
    }
    let path = format!("/v1/conversations/{home}");
    // From the beginning, there is no way around reading all of it.
    let mut expected = all_pages(&server, &path, "asc", 100).await;
    expected.reverse();
    assert_eq!(expected.len(), 1 + 60 * 2 + 2 * (12 * (1 + 2 + 3 + 4)));
    let thoughts = expected.iter().filter(|item| item["type"] == "reasoning");
    // What it writes while nobody is there is only for itself.
    assert_eq!(thoughts.count(), 12 * (1 + 2 + 3 + 4) + 20);
    for limit in [1, 3, 20, 100] {
        let found = all_pages(&server, &path, "desc", limit).await;
        assert_eq!(found, expected, "{limit} at a time");
    }
}

/// Says something to it, whatever comes of that. Returns the answer, and all that its conversation has then.
async fn tries(server: &Server, text: &str) -> (StatusCode, Value, Value) {
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let request = json!({ "model": "personal", "conversation": home, "input": text });
    let (status, body) = server.post("/v1/responses", request).await;
    let path = format!("/v1/conversations/{}/items", home.as_str().unwrap());
    (status, body, server.get(&path).await.1["data"].clone())
}

#[tokio::test]
async fn what_nobody_can_answer_isnt_taken() {
    // Without a model, the user's words would wait for nobody. Nothing of them stays behind.
    let server = Server::start();
    let (status, refused, kept) = tries(&server, &scenario()["chat.again"]).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{refused}");
    let error = &refused["error"];
    assert_eq!(
        (&error["code"], &error["param"]),
        (&json!("model_missing"), &json!("model"))
    );
    assert_eq!(
        error["message"],
        "It has no model to think with yet. Give it one first."
    );
    assert_eq!(kept, json!([]));
    // What's for Starfen itself needs nobody to think.
    let (status, done, _) = tries(&server, "/clear").await;
    assert_eq!(
        (status, &done["status"]),
        (StatusCode::OK, &json!("completed")),
        "{done}"
    );

    // The same once the only place it had is signed out.
    let (_openai, server) = ready().await;
    let before = tries(&server, "/clear").await.2;
    server.delete("/v1/providers/chatgpt").await;
    let (status, refused, kept) = tries(&server, &scenario()["chat.again"]).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{refused}");
    assert_eq!(refused["error"]["code"], "model_signed_out");
    assert_eq!(kept, before);
}
