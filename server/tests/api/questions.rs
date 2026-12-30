//! What the Personal Agent asked, and the user hadn't answered when Starfen ended, such as with the
//! app: it asks that again, and then the turn goes on.

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};

use super::{
    openai::{OpenAi, calls, says},
    personal::{home as home_folder, messages, notes, ready, until},
    server::{Server, filled, id, read},
};

async fn home(server: &Server) -> Value {
    server.get("/v1/models/personal").await.1["conversation"].take()
}

/// The response that asks something, once it does.
pub async fn asking(server: &Server) -> Value {
    let home = json!({ "id": home(server).await });
    let is_so = |agent: &Value| agent["status"] == "waiting";
    let agent = server.until(&home, is_so).await;
    let path = format!("/v1/responses/{}", agent["response"].as_str().unwrap());
    server.get(&path).await.1
}

fn last(response: &Value) -> &Value {
    response["output"].as_array().unwrap().last().unwrap()
}

/// Say something from a client that can show choices.
async fn say(server: &Server, input: impl Into<Value>) -> Value {
    let tools = json!([{ "type": "function", "name": "ask_user" }]);
    let input = input.into();
    let request = json!({ "model": "personal", "conversation": home(server).await, "input": input, "tools": tools });
    let (status, response) = server.post("/v1/responses", request).await;
    assert_eq!(status, StatusCode::OK, "{response:#}");
    response
}

fn answer(asked: &Value, approve: bool) -> Value {
    json!([{ "type": "mcp_approval_response", "approval_request_id": asked["id"], "approve": approve }])
}

/// It needs a permission for this.
fn write(name: &str) -> Value {
    let s = scenario();
    let skill =
        json!({ "name": name, "description": &s["skill.report"], "text": &s["skill.brief"] });
    calls("skills", "write", skill)
}

fn has(server: &Server, skill: &str) -> bool {
    let skills = server.dir.path().join("agents/personal/skills");
    skills.join(skill).exists()
}

/// What came of the calls, as the model read that last.
fn results(openai: &OpenAi) -> Vec<String> {
    let asked = openai.asked().pop().unwrap();
    let input = asked["input"].as_array().unwrap().iter();
    let outputs = input.filter(|item| item["type"] == "function_call_output");
    let outputs = outputs.map(|item| item["output"].as_str().unwrap().to_owned());
    outputs.collect()
}

#[tokio::test]
async fn a_permission_is_asked_for_again() {
    let s = scenario();
    let words = &s["chat.again"];
    for (says_so, decided) in [
        (None, words),
        (Some(false), "The user said no."),
        (Some(true), ""),
    ] {
        let (openai, server) = ready().await;
        openai.answers([vec![write("report")]]);
        let first = say(&server, &s["chat.remember_report"]).await;
        let before = until_known(&server).await;

        // It doesn't matter how often that happens.
        let server = server.restart().await;
        asking(&server).await;
        let server = server.restart().await;
        let again = asking(&server).await;
        let (first, asked) = (last(&first), last(&again));
        assert_eq!(asked["type"], "mcp_approval_request", "{again:#}");
        for part in ["name", "arguments", "action", "always", "mcp_call_id"] {
            assert_eq!(asked[part], first[part], "{part}");
        }
        assert!(!has(&server, "report"));
        // Nobody else sees that it kept this.
        assert_eq!(until_known(&server).await, before);

        openai.answers([vec![says(&s["chat.learned"])]]);
        let next = match says_so {
            Some(approve) => say(&server, answer(asked, approve)).await,
            None => say(&server, words).await,
        };
        assert_eq!(last(&next)["content"][0]["text"], s["chat.learned"]);
        assert_eq!(has(&server, "report"), says_so == Some(true));

        // The model reads it as if nothing had been in between.
        let [result] = &results(&openai)[..] else {
            panic!("{:#?}", results(&openai))
        };
        assert!(result.contains(decided), "{result}");
        let read = openai.asked().pop().unwrap();
        let said = messages(&read).pop().unwrap();
        assert!(said.ends_with(&s["chat.remember_report"]), "{said}");

        // That's answered, so nothing asks again.
        let server = server.restart().await;
        let known = until(&server, |_| true).await;
        let kinds = known.iter().map(|item| item["type"].as_str().unwrap());
        let kinds: Vec<_> = kinds.filter(|kind| *kind != "message").collect();
        let approval = ["mcp_approval_request", "mcp_approval_response", "mcp_call"];
        assert_eq!(kinds, approval);
    }
}

/// What clients see of its home, whatever it does now.
async fn until_known(server: &Server) -> Value {
    let home = home(server).await;
    let path = format!("/v1/conversations/{}/items", home.as_str().unwrap());
    server.get(&path).await.1["data"].take()
}

#[tokio::test]
async fn a_choice_is_there_again_with_what_was_left() {
    let (openai, server) = ready().await;
    let s = scenario();
    let options = s.list("choice.options");
    let labels: Vec<_> = options.iter().map(|one| json!({ "label": one })).collect();
    let question = json!({ "question": s["choice.question"], "options": labels });
    openai.answers([vec![calls("contact", "ask", question), write("report")]]);
    let first = say(&server, &s["chat.question"]).await;

    // No client is there yet that could show it, but one was.
    let server = server.restart().await;
    let again = asking(&server).await;
    assert_eq!(last(&again)["arguments"], last(&first)["arguments"]);
    let chosen = json!({ "answers": { &s["choice.question"]: options[1] } }).to_string();
    let output = json!([{ "type": "function_call_output", "call_id": last(&again)["id"], "output": chosen }]);
    let more = say(&server, output).await;

    // The next call of the same step needs a permission, and that can wait for the next time too.
    assert_eq!(last(&more)["type"], "mcp_approval_request", "{more:#}");
    let server = server.restart().await;
    let again = asking(&server).await;
    openai.answers([vec![says(&s["chat.learned"])]]);
    say(&server, answer(last(&again), true)).await;
    assert!(has(&server, "report"));
    let [choice, _written] = &results(&openai)[..] else {
        panic!("{:#?}", results(&openai))
    };
    assert_eq!(*choice, chosen);
}

#[tokio::test]
async fn what_the_user_stopped_does_not_come_back() {
    let (openai, server) = ready().await;
    let s = scenario();
    let stop = async |server: &Server, response: &Value| {
        let path = format!("/v1/responses/{}/cancel", id(response));
        let (status, body) = server.post(&path, json!({})).await;
        assert_eq!(status, StatusCode::OK, "{body}");
    };
    openai.answers([vec![write("report")]]);
    let first = say(&server, &s["chat.remember_report"]).await;
    stop(&server, &first).await;
    let server = server.restart().await;
    until(&server, |_| true).await;

    // It's the same with one that came back.
    openai.answers([vec![write("report")]]);
    say(&server, &s["chat.even_shorter"]).await;
    let server = server.restart().await;
    let again = asking(&server).await;
    stop(&server, &again).await;
    let server = server.restart().await;
    until(&server, |_| true).await;
    assert!(!has(&server, "report"));
    openai.answers([vec![says(&s["chat.learned"])]]);
    say(&server, &s["chat.again"]).await;
    assert_eq!(results(&openai), ["This was stopped.", "This was stopped."]);
}

/// The user wasn't there when it asked, but it's still about that.
#[tokio::test]
async fn an_automation_goes_on_too() {
    let (openai, server) = ready().await;
    let s = scenario();
    let soon = jiff::Timestamp::now() + jiff::SignedDuration::from_secs(1);
    let plan = json!({ "title": "Tea", "task": &s["plans.remind"], "at": soon.to_string() });
    let note = json!({ "file": notes(0), "new": filled("- {memory.likes}.") });
    openai.answers([
        vec![calls("automation", "plan", plan)],
        vec![says(&s["chat.will"])],
        vec![calls("memory", "edit", note)],
    ]);
    let asks = json!({ "settings": { "scopes": { "memory": { "level": "ask" } } } });
    server.post("/v1/models/personal", asks).await;
    say(&server, &s["chat.remind_tea"]).await;
    asking(&server).await;
    let woke = |items: &Value| {
        let items = items.as_array().unwrap().iter();
        items.filter(|item| item["name"] == "wake").count()
    };

    let server = server.restart().await;
    let again = asking(&server).await;
    let note = json!({ "text": &s["plans.tea_ready"], "asked_for": true });
    openai.answers([vec![calls("contact", "tell", note)], vec![says("Done.")]]);
    say(&server, answer(last(&again), true)).await;
    let known = until(&server, |items| {
        items.last().unwrap()["type"] == "reasoning"
    });
    let known = json!(known.await);
    let written = read(&home_folder(&server).join(notes(0)));
    assert!(written.contains(filled("{memory.likes}.")), "{written}");
    // It woke up once for that, and it's done.
    assert_eq!(woke(&known), 1, "{known:#}");
    let agent = server.get("/v1/models/personal").await.1;
    assert_eq!(agent["automations"], json!({}));
}
