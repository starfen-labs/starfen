//! Who answers if one of the Personal Agent's models can't, and what the user sees of that.

use std::{fs, time::Duration};

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};
use tokio::time::sleep;

use super::{
    anthropic::{self, KEY},
    openai::{OpenAi, account, calls, cut, is_used_up, refuses, says},
    personal::{pick, ready, say, until},
    providers::{add, trouble},
    server::{Server, filled, folder, id},
};

/// Only who took over from whom, and what was said. A model is known by its provider and its own
/// ID, and here only the second counts.
fn story(items: &[Value]) -> Vec<String> {
    let lines = items.iter().filter_map(|item| {
        let text = |name: &str| item[name].as_str().unwrap_or_default();
        let model = |name: &str| {
            let (_, model) = text(name).split_once('/').expect("a provider and a model");
            model.to_owned()
        };
        match text("type") {
            "starfen:model_switch" => {
                assert_eq!(item["status"], "completed");
                let (from, to, reason) = (model("from"), model("to"), text("reason"));
                Some(format!("{from} > {to}: {reason}"))
            }
            "message" => Some(item["content"][0]["text"].as_str().unwrap().to_owned()),
            _ => None,
        }
    });
    lines.collect()
}

/// Say something to it. Returns what came of that.
async fn ask(server: &Server, text: &str) -> Vec<String> {
    story(say(server, text).await["output"].as_array().unwrap())
}

/// Who was asked since the first so many times.
fn asked(openai: &OpenAi, after: usize) -> Vec<String> {
    let asked = openai.asked().into_iter().skip(after);
    asked
        .map(|one| one["model"].as_str().unwrap().to_owned())
        .collect()
}

async fn set(server: &Server, settings: Value) {
    let body = json!({ "settings": settings });
    let (status, agent) = server.post("/v1/models/personal", body).await;
    assert_eq!(status, StatusCode::OK, "{agent}");
}

/// The user adds Anthropic, and picks its strong model.
async fn add_claude(openai: &OpenAi, server: &Server) {
    let (status, provider) = add(openai, server, KEY).await;
    assert_eq!(status, StatusCode::OK, "{provider}");
    pick(server, id(&provider), &["anthropic.strong"]).await;
}

#[tokio::test]
async fn the_next_one_takes_over_until_the_first_one_is_back() {
    let (openai, server) = ready().await;
    let (big, mini) = (filled("{models.strong}"), filled("{models.fast}"));

    // There's nothing left in the middle of a turn. The next one goes on right there.
    let recall = calls("memory", "recall", json!({ "query": "tea" }));
    openai.answers([
        vec![says(&scenario()["chat.look"]), recall],
        is_used_up(3),
        vec![says(&scenario()["chat.memory_answer"])],
    ]);
    let switch = filled("{models.strong} > {models.fast}: usage_limit");
    let first = [
        &scenario()["chat.look"],
        switch,
        &scenario()["chat.memory_answer"],
    ];
    assert_eq!(
        ask(&server, &scenario()["chat.memory_question"]).await,
        first
    );
    // Nobody asks the first one while it rests.
    assert_eq!(ask(&server, "Sure?").await, ["Okay."]);
    assert_eq!(asked(&openai, 1), [big, big, mini, mini]);

    // What the user says next is the test. If it still can't answer, there's nothing new to say.
    sleep(Duration::from_secs(3)).await;
    openai.answers([is_used_up(0)]);
    assert_eq!(ask(&server, "Really?").await, ["Okay."]);
    assert_eq!(asked(&openai, 5), [big, mini]);
    let back = [
        filled("{models.fast} > {models.strong}: recovered"),
        "Okay.",
    ];
    assert_eq!(ask(&server, &scenario()["chat.again"]).await, back);
    let long = "Tell me about tea. ".repeat(300);
    assert_eq!(ask(&server, &long).await, ["Okay."]);
    assert_eq!(asked(&openai, 7), [big, big]);

    // Someone else can also sum up, or answer something on the side. Nobody has to know that.
    openai.answers([is_used_up(0), vec![says(&scenario()["chat.memory_answer"])]]);
    assert!(ask(&server, "/compact").await.is_empty());
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let aside = json!({ "model": "personal", "conversation": home, "input": &scenario()["chat.memory_question"], "store": false });
    openai.answers([is_used_up(0), vec![says(&scenario()["chat.answer"])]]);
    let (_, response) = server.post("/v1/responses", aside).await;
    assert_eq!(
        story(response["output"].as_array().unwrap()),
        [&scenario()["chat.answer"]]
    );
    assert_eq!(asked(&openai, 9), [big, mini, big, mini]);

    // It stays in the conversation. After a restart, everyone is worth a try again, but the user
    // knows already who answers.
    openai.answers([is_used_up(60)]);
    assert_eq!(ask(&server, "Hm.").await, [switch, "Okay."]);
    let server = server.restart().await;
    openai.answers([is_used_up(60)]);
    assert_eq!(ask(&server, "Still?").await, ["Okay."]);
    let server = server.restart().await;
    assert_eq!(ask(&server, "Hello").await, back);
    assert_eq!(asked(&openai, 13), [big, mini, big, mini, big]);
    let items = story(&until(&server, |_| true).await);
    let switches = items.iter().filter(|line| line.contains(" > "));
    let switches: Vec<_> = switches.collect();
    assert_eq!(switches, [switch, back[0], switch, back[0]], "{items:?}");
    let has_seen_it = |one: &Value| one.to_string().contains("model_switch");
    assert!(!openai.asked().iter().any(has_seen_it), "it's for clients");
}

#[tokio::test]
async fn another_place_takes_over_if_one_has_nothing_left() {
    let (openai, server) = ready().await;
    add_claude(&openai, &server).await;
    let claude = &openai.anthropic;

    // It may be used now, but it only takes over if the user wants that.
    let (_, agent) = server.get("/v1/models/personal").await;
    let strong = json!([
        filled("chatgpt/{models.strong}"),
        filled("chatgpt/{models.fast}")
    ]);
    assert_eq!(agent["settings"]["strong"], strong, "{agent:#}");
    let strong = [
        filled("{models.strong}"),
        filled("{models.fast}"),
        filled("{anthropic.strong}"),
    ];
    set(&server, json!({ "strong": strong })).await;

    // Maybe only one of its models is at a limit, so each of them is asked once.
    openai.answers([is_used_up(600), is_used_up(600)]);
    claude.answers([vec![anthropic::says(&scenario()["chat.here"])]]);
    let expected = [
        filled("{models.strong} > {anthropic.strong}: usage_limit"),
        &scenario()["chat.here"],
    ];
    assert_eq!(ask(&server, "Hello").await, expected);
    assert_eq!(ask(&server, "Good.").await, ["Okay."]);
    assert_eq!(asked(&openai, 1), strong[..2]);

    let credit = "Your credit balance is too low to access the Anthropic API.";
    claude.answers([anthropic::refuses(400, "invalid_request_error", credit)]);
    openai.answers([is_used_up(600), is_used_up(600)]);
    assert_eq!(
        trouble(&server, &scenario()["chat.hello"]).await,
        filled(
            "Nobody can answer right now.\n{models.strong} and {models.fast} reached their limit. \
             {anthropic.strong_name} has no credits left.\nManage usage: \
             https://chatgpt.com/settings/usage\nAdd credits: https://console.anthropic.com/settings/billing"
        )
    );
    // All of them rest now. But maybe the user did something about it, so it's worth a try.
    let expected = [
        filled("{anthropic.strong} > {models.strong}: recovered"),
        "Okay.",
    ];
    assert_eq!(ask(&server, &scenario()["chat.again"]).await, expected);
    assert_eq!((openai.asked().len(), claude.asked().len()), (6, 3));
}

#[tokio::test]
async fn what_it_does_by_itself_stays_out_of_the_talk() {
    let (openai, server) = ready().await;
    set(
        &server,
        json!({ "fast": [filled("{models.fast}"), filled("{models.strong}")] }),
    )
    .await;
    let plan = |title: &str| {
        let soon = jiff::Timestamp::now() + jiff::SignedDuration::from_secs(2);
        let plan = json!({ "title": title, "task": "Look.", "at": soon.to_string() });
        vec![calls("automation", "plan", plan)]
    };
    openai.answers([
        plan("One"),
        vec![says(&scenario()["chat.will"])],
        is_used_up(0),
        vec![says(&scenario()["chat.nothing_new"])],
    ]);
    say(&server, &scenario()["chat.later"]).await;
    let woke = |items: &[Value]| {
        let wakes = items.iter().filter(|item| item["action"]["type"] == "wake");
        let titles = wakes.map(|item| item["action"]["about"].as_str().unwrap().to_owned());
        titles.collect::<Vec<_>>()
    };
    let items = until(&server, |items| woke(items) == ["One"]).await;
    assert_eq!(
        asked(&openai, 3),
        [filled("{models.fast}"), filled("{models.strong}")]
    );
    assert!(story(&items).iter().all(|line| !line.contains(" > ")));

    // If nobody can, it comes again later. The user doesn't have to know that either.
    openai.answers([plan("Two"), vec![says(&scenario()["chat.will"])]]);
    say(&server, &scenario()["chat.again"]).await;
    openai.answers([is_used_up(600), is_used_up(600)]);
    let before = until(&server, |_| openai.asked().len() == 9).await;
    assert_eq!(
        asked(&openai, 7),
        [filled("{models.fast}"), filled("{models.strong}")]
    );
    assert_eq!(woke(&before), ["One"]);
    assert_eq!(story(&before).last().unwrap(), &scenario()["chat.will"]);
}

#[tokio::test]
async fn it_is_the_same_whoever_chose_the_model() {
    let (openai, server) = ready().await;
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let path = format!("/v1/conversations/{}", home.as_str().unwrap());
    let choose = async |metadata: Value| {
        server.post(&path, json!({ "metadata": metadata })).await;
    };
    choose(json!({ "agent": "personal", "model": filled("{models.fast}") })).await;
    openai.answers([is_used_up(600)]);
    let expected = [
        filled("{models.fast} > {models.strong}: usage_limit"),
        "Okay.",
    ];
    assert_eq!(ask(&server, "Hello").await, expected);
    assert_eq!(
        asked(&openai, 1),
        [filled("{models.fast}"), filled("{models.strong}")]
    );

    // If the agent wants one that rests, it hears who goes on instead.
    choose(json!({ "agent": "personal" })).await;
    openai.answers([vec![calls("models", "use", json!({ "model": "fast" }))]]);
    let response = say(&server, &scenario()["chat.more"]).await;
    assert_eq!(
        response["output"][0]["output"],
        filled(
            "`fast` can't answer right now. From here on, it's `{models.strong}` with medium effort."
        )
    );
    assert_eq!(story(response["output"].as_array().unwrap()), ["Okay."]);
    assert_eq!(
        asked(&openai, 3),
        [filled("{models.strong}"), filled("{models.strong}")]
    );
}

#[tokio::test]
async fn how_long_someone_rests_depends_on_what_is_wrong() {
    let (openai, server) = ready().await;
    add_claude(&openai, &server).await;
    let claude = &openai.anthropic;

    // Nobody knows what this is, so it's only for this one time. It was asked once more before,
    // without its thoughts, in case that was it.
    openai.answers([refuses("what"), refuses("what")]);
    let expected = [filled("{models.strong} > {models.fast}: error"), "Okay."];
    assert_eq!(ask(&server, "One").await, expected);
    let last = openai.asked();
    let [first, again, other] = &last[last.len() - 3..] else {
        panic!("{}", last.len());
    };
    assert_eq!(first["include"], json!(["reasoning.encrypted_content"]));
    assert!(again["include"].is_null() && again["model"] == first["model"]);
    assert_eq!(other["model"], filled("{models.fast}"));
    let expected = [
        filled("{models.fast} > {models.strong}: recovered"),
        "Okay.",
    ];
    assert_eq!(ask(&server, "Two").await, expected);

    // It was busy twice.
    openai.answers([
        refuses("server_is_overloaded"),
        refuses("server_is_overloaded"),
    ]);
    let expected = [
        filled("{models.strong} > {models.fast}: unavailable"),
        "Okay.",
    ];
    assert_eq!(ask(&server, "Three").await, expected);
    assert_eq!(ask(&server, "Four").await, ["Okay."]);
    let last = [
        filled("{models.strong}"),
        filled("{models.strong}"),
        filled("{models.fast}"),
        filled("{models.fast}"),
    ];
    assert_eq!(asked(&openai, 5), last);

    // The key no longer works.
    let strong = [filled("{anthropic.strong}"), filled("{models.fast}")];
    set(&server, json!({ "strong": strong })).await;
    claude.answers([anthropic::refuses(401, "authentication_error", "No.")]);
    let expected = [
        filled("{anthropic.strong} > {models.fast}: wrong_key"),
        "Okay.",
    ];
    assert_eq!(ask(&server, "Five").await, expected);
    assert_eq!(ask(&server, "Six").await, ["Okay."]);
    assert_eq!(claude.asked().len(), 1);

    // The user signed out, so nobody else is left. That may also be someone who rests.
    set(&server, json!({ "strong": [filled("{models.fast}")] })).await;
    server.delete("/v1/providers/chatgpt").await;
    let expected = [
        filled("{models.fast} > {anthropic.strong}: signed_out"),
        "Okay.",
    ];
    assert_eq!(ask(&server, "Seven").await, expected);

    // Once they're back, it counts at once.
    let path = "/v1/providers/chatgpt/sign-in";
    let begun = server.post(path, json!({})).await.1;
    let back = openai.agree(begun["url"].as_str().unwrap(), account("owner.email"));
    server.file("GET", &back, &[]).await;
    let expected = [
        filled("{anthropic.strong} > {models.fast}: recovered"),
        "Okay.",
    ];
    assert_eq!(ask(&server, "Eight").await, expected);
}

#[tokio::test]
async fn nobody_says_again_what_was_already_there() {
    let (openai, server) = ready().await;
    openai.answers([vec![cut(says("Half of it is"))]]);
    let said = trouble(&server, "Tell me all of it").await;
    assert_eq!(said, "The answer broke off.");
    assert_eq!(asked(&openai, 1), [filled("{models.strong}")]);
    let expected = [
        filled("{models.strong} > {models.fast}: unavailable"),
        "Okay.",
    ];
    assert_eq!(ask(&server, "Go on").await, expected);
}

#[tokio::test]
async fn whoever_the_user_took_out_stays_out() {
    let (openai, server) = ready().await;
    add_claude(&openai, &server).await;
    let settings = async |server: &Server| {
        let (_, agent) = server.get("/v1/models/personal").await;
        agent["settings"].clone()
    };
    let all = [
        filled("{models.strong}"),
        filled("{models.fast}"),
        filled("{anthropic.strong}"),
    ];
    let mut now = settings(&server).await;
    let models = now["models"].as_array_mut().unwrap();
    assert_eq!(
        models.iter().map(|one| &one["model"]).collect::<Vec<_>>(),
        all
    );
    models.pop();

    // They keep the key, but for now, nobody should use it.
    set(&server, json!({ "models": models })).await;
    let server = server.restart().await;
    assert_eq!(settings(&server).await["models"], now["models"]);
    // So the next one who can't answer has nobody else.
    openai.answers([is_used_up(600), is_used_up(600)]);
    let said = trouble(&server, "Hello").await.to_string();
    assert!(
        said.contains(filled("{models.strong} and {models.fast} reached")),
        "{said}"
    );
    assert!(openai.anthropic.asked().is_empty());
}

#[tokio::test]
async fn settings_from_before_keep_what_the_user_chose() {
    let dir = folder();
    let write = |name: &str, data: Value| {
        let path = dir.path().join(name);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, data.to_string()).unwrap();
    };
    let list = |names: &[&str]| -> Vec<Value> {
        let new = |name: &&str| json!({ "id": name.to_lowercase(), "name": name, "about": "", "efforts": [], "context": 0 });
        names.iter().map(new).collect()
    };
    let one = |id: &str, provider: &str, model: &str| json!({ "id": id, "name": "Old", "about": "Old.", "provider": provider, "model": model });
    let place = json!({ "id": "prov_1", "name": "My server", "url": "http://127.0.0.1:9/v1" });
    write("providers.json", json!([place]));
    let up = |role: &str| scenario()[format!("models.{role}").as_str()].to_uppercase();
    let chatgpt = list(&[up("strong").as_str(), &up("named"), &up("fast")]);
    let other = list(&[up("other_strong").as_str(), &up("other")]);
    write(
        "models.json",
        json!({ "chatgpt": chatgpt, "prov_1": other }),
    );
    let models = [
        one("strong", "chatgpt", filled("{models.strong}")),
        one("fast", "prov_1", filled("{models.other}")),
        one(filled("{models.fast}"), "chatgpt", filled("{models.fast}")),
        one(
            &scenario()["models.named"].replace('.', "-"),
            "chatgpt",
            filled("{models.named}"),
        ),
        one(
            filled("{models.other_strong}"),
            "prov_1",
            filled("{models.other_strong}"),
        ),
    ];
    let settings = json!({ "effort": "high", "models": models });
    write("agents/personal/settings.json", settings);

    let server = Server::start_with(dir, "http://127.0.0.1:9");
    let (_, agent) = server.get("/v1/models/personal").await;
    let settings = &agent["settings"];
    let strong = json!([
        filled("chatgpt/{models.strong}"),
        filled("chatgpt/{models.fast}"),
        filled("prov_1/{models.other}")
    ]);
    assert_eq!(settings["strong"], strong, "{settings:#}");
    let fast = json!([filled("prov_1/{models.other}")]);
    assert_eq!(settings["fast"], fast);
    assert_eq!(settings["effort"], "high");
    let names = agent["models"].as_array().unwrap().iter();
    let names: Vec<_> = names.map(|one| one["name"].as_str().unwrap()).collect();
    let expected = ["strong", "other", "fast", "named", "other_strong"].map(up);
    assert_eq!(names, expected);
}
