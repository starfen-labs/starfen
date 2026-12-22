//! The Personal Agent, with a stand-in for OpenAI.

use std::{fs, path::PathBuf, sync::Arc, time::Duration};

use axum::http::StatusCode;
use jiff::{Timestamp, ToSpan};
use scenarios::scenario;
use serde_json::{Value, json};
use starfen::objects::here;
use tokio::time::sleep;

use super::{
    openai::{OpenAi, account, breaks_off, calls, declines, refuses, says, stuck, thinks},
    server::{Server, filled, folder, id, read},
};

/// A server where the user signed in, and where the agent said hello.
pub async fn ready() -> (OpenAi, Server) {
    let openai = OpenAi::start().await;
    let server = Server::start_with(folder(), &openai.address);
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
    let ask = response["output"].as_array().unwrap().last().unwrap();
    assert_eq!(ask["type"], "mcp_approval_request", "{response:#}");
    let yes = json!([{ "type": "mcp_approval_response", "approval_request_id": ask["id"], "approve": true, "always": always }]);
    let request =
        json!({ "model": "personal", "previous_response_id": response["id"], "input": yes });
    server.post("/v1/responses", request).await.1
}

/// The folder with what it knows.
fn home(server: &Server) -> PathBuf {
    server.dir.path().join("agents/personal/home")
}

/// The file with its notes of a day, such as 1 for yesterday.
fn notes(ago: i32) -> String {
    let day = here().date().checked_sub(ago.days()).unwrap();
    format!("memory/{day}.md")
}

/// What comes first in a request to OpenAI.
fn head(asked: &Value) -> &str {
    let first = &asked["input"][0];
    assert_eq!(first["role"], "developer", "{first}");
    first["content"][0]["text"].as_str().unwrap()
}

/// All messages in a request after that, without the time when they came.
fn messages(asked: &Value) -> Vec<String> {
    let items = asked["input"].as_array().unwrap()[1..].iter();
    let messages = items.filter(|item| item["type"] == "message");
    let last = |item: &Value| item["content"].as_array().unwrap().last().cloned();
    let texts = messages.map(|item| last(item).unwrap()["text"].as_str().unwrap().to_owned());
    texts.collect()
}

#[tokio::test]
async fn after_signing_in_it_says_hello() {
    let (openai, server) = ready().await;
    let (_, models) = server.get("/v1/models").await;
    assert_eq!(models["data"][0]["id"], "personal");
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["models"][0]["model"], &scenario()["models.strong"]);
    assert_eq!(
        agent["models"][0]["efforts"],
        json!(["low", "medium", "high"])
    );
    assert_eq!(agent["models"][1]["model"], &scenario()["models.fast"]);
    assert_eq!(agent["settings"]["effort"], "medium");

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

    // Someone else comes in beside them, and brings their best model.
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

    // The plan it came with stays as it is. Changed into a plan for once, it would be gone after that.
    let tonight = json!({ "id": "tidy", "title": &scenario()["plans.tidy_title"], "task": &scenario()["plans.tidy"], "at": "2099-01-01 23:00" });
    openai.answers([
        vec![calls("automation", "plan", tonight)],
        vec![says(&scenario()["chat.separately"])],
    ]);
    let response = say(&server, &scenario()["chat.tidy_tonight"]).await;
    assert_eq!(response["output"][0]["status"], "failed", "{response:#}");
    let heard = openai.asked().pop().unwrap().to_string();
    assert!(heard.contains("stays as it is"), "{heard}");
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["automations"]["tidy"]["when"], "Every day at 4:30");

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
async fn the_user_chooses_when_it_tidies_up() {
    let (_openai, server) = ready().await;
    let tidy = async |change: Value| {
        let body = json!({ "automations": { "tidy": change } });
        server.post("/v1/models/personal", body).await
    };
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["automations"]["tidy"]["at"], "04:30");

    let (status, agent) = tidy(json!({ "at": "3:05" })).await;
    assert_eq!(status, StatusCode::OK, "{agent}");
    let (_, agent) = server.get("/v1/models/personal").await;
    let moved = &agent["automations"]["tidy"];
    assert_eq!(
        (&moved["at"], &moved["when"]),
        (&json!("03:05"), &json!("Every day at 3:05"))
    );
    assert_eq!(moved["on"], true, "{moved}");
    let next = Timestamp::from_second(moved["next"].as_i64().unwrap()).unwrap();
    let next = next.to_zoned_datetime(here().time_zone().clone());
    assert_eq!((next.hour(), next.minute()), (3, 5));

    // Only to a time of day, and only that one.
    for at in ["25:00", "noon", ""] {
        let (status, error) = tidy(json!({ "at": at })).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{error}");
    }
    let body = json!({ "automations": { "other": { "at": "03:00" } } });
    let (status, error) = server.post("/v1/models/personal", body).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{error}");

    // Switched off, it keeps its time.
    tidy(json!({ "on": false })).await;
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["automations"]["tidy"]["on"], false);
    assert_eq!(agent["automations"]["tidy"]["at"], "03:05");
}

#[tokio::test]
async fn it_corrects_and_forgets_what_it_wrote_down() {
    let (openai, server) = ready().await;
    let (home, old) = (home(&server), notes(3));
    let day = "# Some day\n- 14:05 Interview 12/22 14:00\n- 20:10 A friend recommended Deep Work\n";
    fs::write(home.join(&old), day).unwrap();
    let memory = "# Memory\n\n- Expenses are due before the 25th\n- Interview 12/22 14:00\n";
    fs::write(home.join("MEMORY.md"), memory).unwrap();
    let edit = |input: Value| calls("memory", "edit", input);

    openai.answers([
        vec![edit(
            json!({ "file": "MEMORY.md", "old": "12/22", "new": "12/23" }),
        )],
        vec![says("Done.")],
    ]);
    say(&server, &scenario()["memory.event"]).await;
    assert_eq!(
        read(&home.join("MEMORY.md")),
        memory.replace("12/22", "12/23")
    );

    // It finds out where that is, also in old notes, and takes it out there.
    openai.answers([
        vec![calls("memory", "recall", json!({ "query": "interview" }))],
        vec![
            edit(json!({ "file": "MEMORY.md", "old": "Interview 12/23 14:00" })),
            edit(json!({ "file": old, "old": "- 14:05 Interview 12/22 14:00" })),
        ],
        vec![says("Forgotten.")],
    ]);
    let response = say(&server, &scenario()["memory.forget"]).await;
    let found = response["output"][0]["output"].as_str().unwrap();
    for line in [
        "MEMORY.md: - Interview 12/23 14:00".to_owned(),
        format!("{old}: - 14:05 Interview 12/22 14:00"),
    ] {
        assert!(found.lines().any(|one| one == line), "{found}");
    }
    assert_eq!(
        read(&home.join("MEMORY.md")),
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
        head.contains("`MEMORY.md`\n\n- Expenses are due before the 25th")
            && !head.contains("Deep Work")
    );
}

#[tokio::test]
async fn it_finds_what_it_wrote_down_however_often_that_was_said() {
    let (openai, server) = ready().await;
    let memory = "# Memory\n\n- Interview 12/22 14:00\n";
    fs::write(home(&server).join("MEMORY.md"), memory).unwrap();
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
    assert_eq!(first, "MEMORY.md: - Interview 12/22 14:00");
    let question = &scenario()["memory.event_question"];
    assert_eq!(rest.matches(question).count(), 20, "{rest}");
    assert!(!found.contains("More exact words"), "{found}");

    // If more has these words than it gets, it hears that. Otherwise it would take this for all.
    let lines: Vec<_> = (1..=25).map(|at| format!("- Interview {at}")).collect();
    let memory = format!("# Memory\n\n{}\n", lines.join("\n"));
    fs::write(home(&server).join("MEMORY.md"), memory).unwrap();
    openai.answers([
        vec![calls("memory", "recall", json!({ "query": "interview" }))],
        vec![says("OK.")],
    ]);
    let response = say(&server, &scenario()["memory.which_next"]).await;
    let found = response["output"][0]["output"].as_str().unwrap();
    let lines: Vec<_> = found.lines().collect();
    assert_eq!(lines.len(), 20 + 20 + 1, "{found}");
    assert_eq!(lines[19], "MEMORY.md: - Interview 20");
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
        let files = ["IDENTITY.md", "MEMORY.md", "../settings.json"];
        let files = files.map(|name| read(&home.join(name)));
        (files, fs::read_dir(home.join("memory")).unwrap().count())
    };
    let before = all();
    let names = [
        "../settings.json",
        "memory/../../settings.json",
        "/etc/hosts",
        filled("memory/{agent.topic}"),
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
    fs::write(home.join(filled("memory/{agent.topic}")), "- Dune\n").unwrap();
    let add = json!({ "file": filled("memory/{agent.topic}"), "new": "Emma" });
    openai.answers([vec![calls("memory", "edit", add)], vec![says("Sure.")]]);
    say(&server, &scenario()["memory.too"]).await;
    assert_eq!(
        read(&home.join(filled("memory/{agent.topic}"))),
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
async fn it_tidies_up_what_it_has_not_seen_yet() {
    let openai = OpenAi::start().await;
    let dir = folder();
    let home = dir.path().join("agents/personal/home");
    fs::create_dir_all(home.join("memory")).unwrap();
    for ago in [1, 3, 9] {
        fs::write(home.join(notes(ago)), format!("- Tea {ago}\n")).unwrap();
    }
    // The last time was four days ago, because the computer was off.
    let now = here().timestamp().as_second();
    let soon = jiff::Timestamp::from_second(now + 3).unwrap();
    let plans = json!({
        "automations": [{
            // The words it came with until 2026-12-21.
            "id": "tidy", "title": "Tidy up its memory", "task": "Go through your notes since the last time. Take over what's about the user into `USER.md`, and what else will matter later into `MEMORY.md`. Merge what's there twice, and drop what's no longer true. The notes stay as they are. The user doesn't need to hear about this.",
            "when": { "at": soon.to_string() }, "exact": true, "next": now + 3, "last": now - 4 * 86_400,
        }],
        "woke_at": now,
        "spoke_at": now,
    });
    let path = dir.path().join("agents/personal/automations.json");
    fs::write(path, plans.to_string()).unwrap();
    // These settings are from when each use had a model of its own.
    let settings = json!({ "effort": { "min": "low", "max": "xhigh" }, "uses": { "memory": { "model": "strong", "effort": "high" } } });
    let path = dir.path().join("agents/personal/settings.json");
    fs::write(path, settings.to_string()).unwrap();
    let server = Server::start_with(dir, &openai.address);
    let edit = |input: Value| calls("memory", "edit", input);
    openai.answers([
        vec![says("Hello!")],
        vec![calls("memory", "read", json!({ "file": notes(3) }))],
        vec![
            edit(json!({ "file": "USER.md", "new": filled("- {memory.likes}") })),
            edit(json!({ "file": "MEMORY.md", "new": "- Buy more tea" })),
            edit(json!({ "file": notes(3), "old": "- Tea 3" })),
            edit(json!({ "file": notes(1), "old": "Tea", "new": "Coffee" })),
        ],
        vec![says("Done.")],
    ]);
    let begun = server.post("/v1/providers/chatgpt/sign-in", json!({}));
    let back = openai.agree(
        begun.await.1["url"].as_str().unwrap(),
        account("owner.email"),
    );
    server.file("GET", &back, &[]).await;
    until(&server, |items| {
        items.iter().any(|item| item["action"]["type"] == "wake")
    })
    .await;

    let asked = &openai.asked()[1];
    assert_eq!(asked["model"], &scenario()["models.fast"]);
    assert!(head(asked).contains(&format!("`{}`\n\n- Tea 1", notes(1))));
    let task = messages(asked).pop().unwrap();
    assert!(
        task.contains(&format!("read them first: {}\n", notes(3))),
        "{task}"
    );
    assert!(
        task.contains("Then look ahead, and plan any check-ins"),
        "{task}"
    );
    assert!(read(&server.dir.path().join("USER.md")).ends_with(filled("\n- {memory.likes}\n")));
    assert!(read(&home.join("MEMORY.md")).ends_with("\n- Buy more tea\n"));

    // Its notes are still there, whatever it tried.
    let [three, one] = [3, 1].map(|ago| read(&home.join(notes(ago))));
    assert_eq!((&*three, &*one), ("- Tea 3\n", "- Tea 1\n"));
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
    assert_eq!(agent["automations"].as_object().unwrap().len(), 1);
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
    let edit = json!({ "file": "MEMORY.md", "new": filled("- {memory.likes}.") });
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
    assert_eq!(agent["automations"].as_object().unwrap().len(), 1);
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
