//! The Personal Agent with Claude, from Anthropic. The stand-in for that panics if it gets anything
//! that the real one would refuse.

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};

use super::{
    anthropic::{KEY, calls, ends, fails, refuses, says, thinks},
    computers::turn_on,
    openai::{self, OpenAi},
    personal::{self, MEMORY, pick, say, until},
    server::{Server, folder, id},
};

/// The user adds Anthropic, with their key for it.
pub async fn add(openai: &OpenAi, server: &Server, key: &str) -> (StatusCode, Value) {
    let place =
        json!({ "name": "Claude", "url": format!("{}/anthropic", openai.address), "key": key });
    server.post("/v1/providers", place).await
}

/// A server that only has Claude, and where it said hello.
async fn ready() -> (OpenAi, Server) {
    let openai = OpenAi::start().await;
    let server = Server::start_with(folder(), &openai.address);
    openai.anthropic.answers([vec![says("Hello!")]]);
    let (status, provider) = add(&openai, &server, KEY).await;
    assert_eq!(status, StatusCode::OK, "{provider}");
    assert!(!provider.to_string().contains(KEY));

    // Nobody says which one to begin with, so the user does. The old one is on its way out.
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(
        (&agent["ready"], &agent["models"]),
        (&json!(false), &json!([]))
    );
    let offers = provider["models"].as_array().unwrap().iter();
    let offers: Vec<_> = offers.map(id).collect();
    let roles = ["light", "top", "strong", "before"].map(|one| format!("anthropic.{one}"));
    assert_eq!(offers, roles.map(|role| &scenario()[&*role]));
    let both = ["anthropic.strong", "anthropic.light"];
    pick(&server, id(&provider), &both).await;
    until(&server, |items| items.len() == 1).await;
    let both = both.map(|role| &scenario()[role]);
    let lines = json!({ "settings": { "strong": both, "fast": both[1..] } });
    server.post("/v1/models/personal", lines).await;
    (openai, server)
}

/// The same as a request to the agent, but it may go wrong. Returns what's wrong.
pub async fn trouble(server: &Server, text: &str) -> Value {
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let request = json!({ "model": "personal", "conversation": home, "input": text });
    let (_, response) = server.post("/v1/responses", request).await;
    assert_eq!(response["status"], "failed", "{response:#}");
    response["error"]["message"].clone()
}

/// Everything in a request that the model thought before.
fn thoughts(asked: &Value) -> Vec<&str> {
    let messages = asked["messages"].as_array().unwrap().iter();
    let blocks = messages.flat_map(|message| message["content"].as_array().unwrap());
    blocks
        .filter_map(|block| block["thinking"].as_str())
        .collect()
}

#[tokio::test]
async fn it_thinks_with_claude_if_the_user_has_a_key() {
    let (openai, server) = ready().await;
    let (status, error) = add(&openai, &server, "wrong").await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{error}");

    let (_, agent) = server.get("/v1/models/personal").await;
    let models = agent["models"].as_array().unwrap().iter();
    let models: Vec<_> = models.map(|one| [&one["model"], &one["name"]]).collect();
    assert_eq!(
        models,
        [
            [
                &scenario()["anthropic.strong"],
                &scenario()["anthropic.strong_name"]
            ],
            [
                &scenario()["anthropic.light"],
                &scenario()["anthropic.light_name"]
            ]
        ]
    );
    assert_eq!(
        agent["models"][0]["efforts"],
        json!(["low", "medium", "high", "xhigh", "max"])
    );

    // It can look at what it thought until it's done.
    let claude = &openai.anthropic;
    let read = |file: &str| calls("memory", "read", json!({ "file": file }));
    claude.answers([
        vec![
            thinks(&scenario()["thoughts.first"]),
            says(&scenario()["chat.look"]),
            calls("memory", "recall", json!({ "query": "name" })),
        ],
        vec![
            thinks(&scenario()["thoughts.second"]),
            json!({ "type": "redacted_thinking" }),
            read("USER.md"),
            read(MEMORY),
        ],
        vec![
            thinks(&scenario()["thoughts.third"]),
            says(&scenario()["chat.unknown"]),
        ],
    ]);
    let response = say(&server, &scenario()["chat.name_question"]).await;
    let output = response["output"].as_array().unwrap().iter();
    let kinds: Vec<_> = output.map(|item| item["type"].as_str().unwrap()).collect();
    let expected = [
        "reasoning",
        "message",
        "mcp_call",
        "reasoning",
        "mcp_call",
        "mcp_call",
        "reasoning",
        "message",
    ];
    assert_eq!(kinds, expected, "{response:#}");
    assert_eq!(
        response["output"][0]["summary"][0]["text"],
        &scenario()["thoughts.first"]
    );
    assert_eq!(response["output"][2]["name"], "recall");
    let usage = &response["usage"];
    assert_eq!(
        [
            &usage["input_tokens"],
            &usage["input_tokens_details"]["cached_tokens"],
            &usage["output_tokens"],
            &usage["output_tokens_details"]["reasoning_tokens"],
        ],
        [300, 180, 60, 15]
    );
    let asked = claude.asked();
    let [hello, first, _, third] = &asked[..] else {
        panic!("{}", asked.len())
    };
    assert_eq!(
        thoughts(third),
        [
            &scenario()["thoughts.first"],
            &scenario()["thoughts.second"]
        ]
    );
    assert!(third.to_string().contains("\"redacted_thinking\""));
    assert_eq!(third["output_config"]["effort"], "medium");
    let head = hello["system"][0]["text"].as_str().unwrap();
    assert!(
        head.contains("\n- `memory__*`: What you know beyond"),
        "{head}"
    );

    // After that, only what was said and done is left.
    say(&server, &scenario()["chat.name_answer"]).await;
    let last = claude.asked().pop().unwrap();
    assert!(thoughts(&last).is_empty());
    assert_eq!(
        (&last["system"], &last["tools"]),
        (&first["system"], &first["tools"])
    );

    // It can't use tools for a question on the side, but it used some before.
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let aside = json!({ "model": "personal", "conversation": home, "input": &scenario()["chat.aside"], "store": false });
    claude.answers([vec![
        thinks("Easy."),
        says(&scenario()["chat.aside_answer"]),
    ]]);
    let (_, response) = server.post("/v1/responses", aside).await;
    assert!(
        response["output"]
            .to_string()
            .contains(&scenario()["chat.aside_answer"]),
        "{response:#}"
    );
    let last = claude.asked().pop().unwrap();
    assert_eq!(last["tool_choice"], json!({ "type": "none" }));
    assert_eq!(last["tools"][0]["name"], "memory__read");
}

#[tokio::test]
async fn it_only_goes_back_to_thoughts_that_still_fit() {
    let (openai, server) = ready().await;
    let _screen = turn_on(&server).await;
    let claude = &openai.anthropic;
    let look = |n: usize| {
        let thought = thinks(&format!("Look {n}"));
        vec![thought, calls("computer", "look", json!({}))]
    };
    claude.answers((1..=12).map(look));
    claude.answers([vec![says(&scenario()["chat.seen"])]]);
    say(&server, &scenario()["chat.watch"]).await;
    let asked = claude.asked();
    let pictures = |asked: &Value| asked.to_string().matches("\"image\"").count();
    let all = |numbers: &[usize]| -> Vec<_> {
        let thoughts = numbers.iter().map(|n| format!("Look {n}"));
        thoughts.collect()
    };
    let [.., before, after, next, last] = &asked[..] else {
        panic!("{}", asked.len())
    };
    assert_eq!(pictures(before), 9);
    assert_eq!(thoughts(before), all(&[1, 2, 3, 4, 5, 6, 7, 8, 9]));
    // Older pictures are gone now. Only the first thought came before all of them.
    assert_eq!(pictures(after), 3);
    assert_eq!(thoughts(after), all(&[1]));
    assert_eq!(thoughts(next), all(&[1, 11]));
    assert_eq!(thoughts(last), all(&[1, 11, 12]));
}

#[tokio::test]
async fn it_goes_on_after_it_was_stopped_between_two_calls() {
    let (openai, server) = ready().await;
    let _screen = turn_on(&server).await;
    let read = |file: &str| calls("memory", "read", json!({ "file": file }));
    let sleep = calls("computer", "run", json!({ "command": "sleep 4" }));
    openai
        .anthropic
        .answers([vec![read("USER.md"), sleep, read(MEMORY)]]);
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let request =
        json!({ "model": "personal", "conversation": home, "input": "Hm.", "background": true });
    let (_, response) = server.post("/v1/responses", request).await;
    let mut events = server.follow(id(&response), "").await;
    events.until("response.mcp_call.completed").await;
    let cancel = format!("/v1/responses/{}/cancel", id(&response));
    let (_, stopped) = server.post(&cancel, json!({})).await;
    assert_eq!(stopped["status"], "cancelled");
    say(&server, &scenario()["chat.dismiss"]).await;
}

#[tokio::test]
async fn it_can_pass_something_on_to_another_model() {
    let (openai, server) = personal::ready().await;
    let (status, provider) = add(&openai, &server, KEY).await;
    assert_eq!(status, StatusCode::OK, "{provider}");
    pick(&server, id(&provider), &["anthropic.strong"]).await;
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(
        agent["models"][2]["model"],
        &scenario()["anthropic.strong"],
        "{agent:#}"
    );

    let claude = &openai.anthropic;
    let switch = |model: &str| json!({ "model": model });
    openai.answers([
        vec![
            openai::thinks(&scenario()["thoughts.hand_over"]),
            openai::calls("models", "use", switch(&scenario()["anthropic.strong"])),
        ],
        vec![openai::says(&scenario()["chat.helped"])],
    ]);
    claude.answers([
        vec![
            thinks(&scenario()["thoughts.recall"]),
            calls("memory", "recall", json!({ "query": "tea" })),
        ],
        vec![thinks("Nothing."), calls("models", "use", switch("strong"))],
    ]);
    say(&server, &scenario()["chat.memory_question"]).await;
    let (first, asked) = (claude.asked(), openai.asked());
    assert!(thoughts(&first[0]).is_empty());
    assert_eq!(thoughts(&first[1]), [&scenario()["thoughts.recall"]]);
    let [.., before, after] = &asked[..] else {
        panic!("{}", asked.len())
    };
    let (before, after) = (before["input"].as_array(), after["input"].as_array());
    assert!(after.unwrap().starts_with(before.unwrap()));
    let calls = after.unwrap().iter();
    let calls = calls.filter(|item| item["type"] == "function_call");
    let calls: Vec<_> = calls
        .map(|call| call["namespace"].as_str().unwrap())
        .collect();
    assert_eq!(
        calls,
        ["starfen_models", "starfen_memory", "starfen_models"]
    );
}

#[tokio::test]
async fn each_source_has_a_name_of_its_own() {
    let (openai, server) = personal::ready().await;
    let (_, claude) = add(&openai, &server, KEY).await;
    let path = format!("/v1/providers/{}", claude["id"].as_str().unwrap());
    assert_eq!(claude["name"], "Claude");

    // The same models with the same key are there once.
    let (status, error) = add(&openai, &server, KEY).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    let said = &error["error"]["message"];
    assert_eq!(said, "That's here already, as “Claude”.");

    let (status, renamed) = server.patch(&path, json!({ "name": " My Claude " })).await;
    assert_eq!(
        (status, &renamed["name"]),
        (StatusCode::OK, &json!("My Claude"))
    );
    for (name, wrong) in [
        ("chatgpt", "“ChatGPT” has that name already."),
        ("a/b", "A name can't have a “/” in it."),
        (&"a".repeat(61), "A name has up to 60 letters."),
    ] {
        let (status, error) = server.patch(&path, json!({ "name": name })).await;
        assert_eq!(status, StatusCode::BAD_REQUEST);
        assert_eq!(error["error"]["message"], wrong);
    }
    // Without a name, it's where it is.
    let (_, renamed) = server.patch(&path, json!({ "name": "" })).await;
    assert_eq!(renamed["name"], "127.0.0.1");
    let (status, _) = server
        .patch("/v1/providers/nobody", json!({ "name": "A" }))
        .await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn it_knows_what_is_wrong_with_claude() {
    let (openai, server) = ready().await;
    let claude = &openai.anthropic;

    // It's busy, before it answers or in the middle of that. Nothing was said yet.
    let busy = ("overloaded_error", "Overloaded");
    claude.answers([
        refuses(529, busy.0, busy.1),
        vec![thinks("Hm."), fails(busy.0, busy.1)],
        vec![says(&scenario()["chat.here"])],
    ]);
    let response = say(&server, &scenario()["chat.hello"]).await;
    let last = response["output"].as_array().unwrap().last().unwrap();
    assert_eq!(last["content"][0]["text"], &scenario()["chat.here"]);

    // It doesn't take something back, so it goes on without that.
    let kind = "invalid_request_error";
    claude.answers([
        vec![
            thinks(&scenario()["thoughts.need"]),
            calls("memory", "read", json!({ "file": "USER.md" })),
        ],
        refuses(400, kind, "messages.1.content.0: Invalid `signature`"),
        vec![calls("memory", "read", json!({ "file": MEMORY }))],
    ]);
    say(&server, &scenario()["chat.memory_question"]).await;
    let asked = claude.asked();
    let [.., whole, simple, last] = &asked[..] else {
        panic!("{}", asked.len())
    };
    assert_eq!(thoughts(whole), [&scenario()["thoughts.need"]]);
    assert!(thoughts(simple).is_empty() && simple.get("thinking").is_none());
    assert_eq!(thoughts(last), [&scenario()["thoughts.need"]]);

    // Nobody can do more about these than tell the user.
    let credit = "Your credit balance is too low to access the Anthropic API. Please go to Plans & Billing to upgrade or purchase credits.";
    let no = || refuses(400, kind, credit);
    claude.answers([no(), no()]);
    assert_eq!(
        trouble(&server, "Hello").await,
        scenario().fill(
            "Nobody can answer right now.\n{anthropic.strong_name} and {anthropic.light_name} have no \
             credits left.\nAdd credits: https://console.anthropic.com/settings/billing"
        )
    );
    claude.answers([vec![
        says("This is"),
        ends("refusal", &scenario()["chat.stopped"]),
    ]]);
    assert_eq!(
        trouble(&server, "Hello").await,
        format!(
            "The model's own rules stopped the answer. {}",
            &scenario()["chat.stopped"]
        )
    );

    // That was its answer, as far as it came. So now it's the user's turn again.
    say(&server, &scenario()["chat.again"]).await;
}
