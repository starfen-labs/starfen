//! What the user decided when an agent asked: it stays in the conversation, whoever the agent is.

use std::fs;

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};

use super::{
    openai::{calls, says},
    personal::ready,
    server::{Server, id, request},
    sessions::user,
};

/// The items of a conversation, from pages of this size, in both orders.
async fn items(server: &Server, conversation: &str, limit: usize) -> Vec<Value> {
    let mut both = Vec::new();
    for order in ["asc", "desc"] {
        let path = format!("/v1/conversations/{conversation}/items?order={order}&limit={limit}");
        let mut found: Vec<Value> = Vec::new();
        loop {
            let after = found.last().map(|last| format!("&after={}", id(last)));
            let path = format!("{path}{}", after.unwrap_or_default());
            let (status, page) = server.get(&path).await;
            assert_eq!(status, StatusCode::OK, "{page}");
            found.extend(page["data"].as_array().unwrap().iter().cloned());
            if page["has_more"] == false {
                break;
            }
        }
        both.push(found);
    }
    let (newest, oldest) = (both.pop().unwrap(), both.pop().unwrap());
    let turned: Vec<_> = newest.into_iter().rev().collect();
    assert_eq!(turned, oldest);
    oldest
}

/// Their kinds, but not of what was said.
fn kinds(items: &[Value]) -> Vec<&str> {
    let kinds = items.iter().map(|item| item["type"].as_str().unwrap());
    kinds.filter(|kind| *kind != "message").collect()
}

fn of<'a>(items: &'a [Value], kind: &str) -> Vec<&'a Value> {
    items.iter().filter(|item| item["type"] == kind).collect()
}

fn answer(request: &Value, more: Value) -> Value {
    let mut answer =
        json!({ "type": "mcp_approval_response", "approval_request_id": request["id"] });
    answer
        .as_object_mut()
        .unwrap()
        .extend(more.as_object().unwrap().clone());
    json!([answer])
}

#[tokio::test]
async fn with_the_personal_agent() {
    let (openai, server) = ready().await;
    let s = scenario();
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let ask = async |input: Value| {
        let tools = json!([{ "type": "function", "name": "ask_user" }]);
        let request =
            json!({ "model": "personal", "conversation": home, "input": input, "tools": tools });
        let (_, response) = server.post("/v1/responses", request).await;
        let last = response["output"].as_array().unwrap().last().cloned();
        last.unwrap()
    };
    let write = |text: &str| {
        let skill = json!({ "name": "report", "description": &s["skill.report"], "text": text });
        [
            vec![calls("skills", "write", skill)],
            vec![says(&s["chat.learned"])],
        ]
    };
    // Yes, then no with a reason, and then a choice.
    openai.answers(write(&s["skill.brief"]));
    let yes = ask(json!(s["chat.remember_report"])).await;
    ask(answer(&yes, json!({ "approve": true }))).await;
    openai.answers(write(&s["skill.briefer"]));
    let no = ask(json!(s["chat.even_shorter"])).await;
    ask(answer(
        &no,
        json!({ "approve": false, "reason": s["chat.refusal"] }),
    ))
    .await;
    let options = s.list("choice.options");
    let labels: Vec<_> = options.iter().map(|one| json!({ "label": one })).collect();
    let question = json!({ "question": s["choice.question"], "options": labels });
    openai.answers([
        vec![calls("contact", "ask", question)],
        vec![says(&s["chat.learned"])],
    ]);
    let choice = ask(json!(s["chat.question"])).await;
    let chosen = json!({ "answers": { &s["choice.question"]: options[1] } }).to_string();
    let output =
        json!({ "type": "function_call_output", "call_id": choice["id"], "output": chosen });
    ask(json!([output])).await;

    let home = home.as_str().unwrap();
    let all = items(&server, home, 100).await;
    let approval = ["mcp_approval_request", "mcp_approval_response", "mcp_call"];
    let chose = ["function_call", "function_call_output", "mcp_call"];
    assert_eq!(kinds(&all), [approval, approval, chose].concat());
    // The requests are as they were.
    assert_eq!(of(&all, "mcp_approval_request"), [&yes, &no]);
    assert_eq!(of(&all, "function_call"), [&choice]);
    let calls = of(&all, "mcp_call");
    for (call, request) in calls.iter().zip([&yes, &no, &choice]) {
        assert_eq!(request["mcp_call_id"], call["id"]);
    }
    let approvals: Vec<_> = calls
        .iter()
        .map(|call| &call["approval_request_id"])
        .collect();
    assert_eq!(approvals, [&yes["id"], &no["id"], &Value::Null]);
    let answers = of(&all, "mcp_approval_response");
    let told = |answer: &Value| (answer["approve"].clone(), answer["reason"].clone());
    assert_eq!(told(answers[0]), (json!(true), Value::Null));
    assert_eq!(told(answers[1]), (json!(false), json!(s["chat.refusal"])));
    assert!(answers.iter().all(|answer| answer["at"].is_i64()));
    assert_eq!(of(&all, "function_call_output")[0]["output"], chosen);

    // Page by page it's the same, and each can be asked for by itself, also after a restart.
    assert_eq!(items(&server, home, 1).await, all);
    let server = server.restart().await;
    assert_eq!(items(&server, home, 3).await, all);
    for item in &all {
        let path = format!("/v1/conversations/{home}/items/{}", id(item));
        assert_eq!(server.get(&path).await, (StatusCode::OK, item.clone()));
    }
}

#[tokio::test]
async fn with_a_working_agent() {
    let server = Server::start();
    let s = scenario();
    let last = |response: &Value| {
        response["output"]
            .as_array()
            .unwrap()
            .last()
            .unwrap()
            .clone()
    };
    let first = server.ask("run ls", json!({})).await;
    let more = json!({ "conversation": first["conversation"] });
    let ask = last(&first);
    let no = answer(
        &ask,
        json!({ "approve": false, "reason": s["chat.refusal"] }),
    );
    server.ask(no, more.clone()).await;

    // The agent only remembers that it didn't work.
    let conversation = id(&first["conversation"]);
    let path = format!("/v1/conversations/{conversation}");
    let session = server.get(&path).await.1["metadata"]["session"].clone();
    let call = json!({ "type": "tool_use", "id": ask["mcp_call_id"], "name": "Bash", "input": { "command": "ls" } });
    let result = json!({ "type": "tool_result", "tool_use_id": ask["mcp_call_id"], "content": "The user said no.", "is_error": true });
    let lines = [
        user("u1", "run ls"),
        json!({ "type": "assistant", "message": { "id": "msg_1", "content": [call] } }),
        user("u2", json!([result])),
    ];
    let folder = server.dir.path().join("claude/projects/somewhere");
    fs::create_dir_all(&folder).unwrap();
    let text: String = lines.iter().map(|line| format!("{line}\n")).collect();
    let file = folder.join(format!("{}.jsonl", session.as_str().unwrap()));
    fs::write(&file, &text).unwrap();

    let all = items(&server, conversation, 1).await;
    let expected = ["mcp_approval_request", "mcp_approval_response", "mcp_call"];
    assert_eq!(kinds(&all), expected);
    assert_eq!(of(&all, "mcp_approval_request"), [&ask]);
    let answer = of(&all, "mcp_approval_response")[0];
    assert_eq!(answer["reason"], s["chat.refusal"]);
    assert_eq!(of(&all, "mcp_call")[0]["approval_request_id"], ask["id"]);

    // Of a long session, the agent only reads the end. What was decided there is found all the
    // same.
    let kept = s["files.plan"].repeat(1 << 17);
    let kept = json!({ "type": "file-history-snapshot", "snapshot": kept });
    fs::remove_file(&file).unwrap();
    fs::write(&file, format!("{kept}\n").repeat(17) + &text).unwrap();
    assert_eq!(items(&server, conversation, 1).await, all);
}

#[tokio::test]
async fn a_command_is_no_answer() {
    let (openai, server) = ready().await;
    let s = scenario();
    let skill = server.dir.path().join("agents/personal/skills/report");
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let say = async |input: Value| {
        let request = json!({ "model": "personal", "conversation": home, "input": input });
        server.post("/v1/responses", request).await
    };
    let input =
        json!({ "name": "report", "description": &s["skill.report"], "text": &s["skill.brief"] });
    let write = || vec![calls("skills", "write", input.clone())];
    let last = |response: &Value| {
        let output = response["output"].as_array().unwrap();
        output.last().unwrap().clone()
    };

    // One such as this has to wait, and what was asked can still be answered.
    openai.answers([write(), vec![says(&s["chat.learned"])]]);
    let ask = last(&say(json!(s["chat.remember_report"])).await.1);
    let (status, body) = say(json!("/compact")).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(body["error"]["code"], "conversation_locked");
    let (_, response) = say(answer(&ask, json!({ "approve": true }))).await;
    assert_eq!(last(&response)["content"][0]["text"], s["chat.learned"]);
    assert!(skill.exists());

    // Beginning afresh leaves nothing to answer. No model hears of that.
    openai.answers([write()]);
    let ask = last(&say(json!(s["chat.even_shorter"])).await.1);
    assert_eq!(ask["type"], "mcp_approval_request", "{ask:#}");
    let before = openai.asked().len();
    let (_, response) = say(json!(" /clear")).await;
    assert_eq!(response["status"], "completed", "{response:#}");
    assert_eq!(last(&response)["type"], "compaction", "{response:#}");
    assert_eq!(openai.asked().len(), before);
    let (status, _) = say(answer(&ask, json!({ "approve": true }))).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    openai.answers([vec![says(&s["chat.wont"])]]);
    say(json!(s["chat.again"])).await;
    let asked = openai.asked().pop().unwrap()["input"].to_string();
    assert!(!asked.contains(&s["chat.even_shorter"]), "{asked}");
}

#[tokio::test]
async fn a_command_is_no_answer_to_a_working_agent() {
    let server = Server::start();
    let first = server.ask("run ls", json!({})).await;
    let more = json!({ "conversation": first["conversation"] });
    let compact = request("/compact", more.clone());
    let (status, body) = server.post("/v1/responses", compact).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(body["error"]["code"], "conversation_locked");

    // A path can be what the user says instead.
    let path = scenario().fill("/{folders.site}/{files.page} first");
    let second = server.ask(&*path, more.clone()).await;
    assert_eq!(second["status"], "completed", "{second:#}");
    assert!(server.heard(&first["conversation"]).contains(&path));

    let third = server.ask("run ls", more.clone()).await;
    let asked = third["output"].as_array().unwrap().last().unwrap();
    assert_eq!(asked["type"], "mcp_approval_request", "{third:#}");
    let before = server.heard(&first["conversation"]).len();
    let last = server.ask("/clear", more).await;
    assert_eq!(last["status"], "completed", "{last:#}");
    let heard = server.heard(&first["conversation"]);
    let (no, clear) = heard[before..].split_once("/clear").unwrap();
    assert!(no.contains("\"behavior\":\"deny\""), "{no}");
    assert!(no.contains("\"interrupt\""), "{no}");
    assert!(!clear.contains("/clear"), "{clear}");
}

/// Whatever the user writes while an agent waits for them, it's neither a yes nor a no.
#[tokio::test]
async fn a_message_decides_nothing() {
    let (openai, server) = ready().await;
    let s = scenario();
    let skill = server.dir.path().join("agents/personal/skills/report");
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    let say = async |input: Value| {
        let request = json!({ "model": "personal", "conversation": home, "input": input });
        let (_, response) = server.post("/v1/responses", request).await;
        let output = response["output"].as_array().unwrap();
        output.last().unwrap().clone()
    };
    let input =
        json!({ "name": "report", "description": &s["skill.report"], "text": &s["skill.brief"] });
    let write = || vec![calls("skills", "write", input.clone())];

    openai.answers([write()]);
    let first = say(json!(s["chat.remember_report"])).await;
    assert_eq!(first["type"], "mcp_approval_request", "{first:#}");
    // This sounds like a yes. The agent can only ask again.
    openai.answers([write()]);
    let second = say(json!(s["chat.go_on"])).await;
    assert_eq!(second["type"], "mcp_approval_request", "{second:#}");
    assert_ne!(second["id"], first["id"]);
    assert!(!skill.exists());
    let heard = openai.asked().pop().unwrap()["input"].to_string();
    assert!(heard.contains("hasn't decided"), "{heard}");
    assert!(heard.contains(&s["chat.go_on"]), "{heard}");
    openai.answers([vec![says(&s["chat.learned"])]]);
    say(answer(&second, json!({ "approve": true }))).await;
    assert!(skill.exists());

    let all = items(&server, home.as_str().unwrap(), 100).await;
    let answers = of(&all, "mcp_approval_response");
    let told = |answer: &Value| {
        let told = ["approve", "undecided", "reason"];
        told.map(|name| answer[name].clone())
    };
    let words = json!(s["chat.go_on"]);
    assert_eq!(told(answers[0]), [json!(false), json!(true), words]);
    assert_eq!(told(answers[1]), [json!(true), Value::Null, Value::Null]);
}
