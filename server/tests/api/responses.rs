//! `/v1/responses`, and the agent that works on them.

use std::{fs, path::Path, sync::Arc, time::Duration};

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};
use tokio::time::sleep;

use crate::server::{Server, id, read, request};

fn kinds(list: &Value) -> Vec<&str> {
    let items = list.as_array().unwrap().iter();
    items.map(|item| item["type"].as_str().unwrap()).collect()
}

/// What the agent said in a response.
fn said(response: &Value) -> &str {
    let output = response["output"].as_array().unwrap();
    let last = output.last().expect("no output");
    last["content"][0]["text"].as_str().unwrap()
}

/// How often the agent of a conversation was started.
fn starts(server: &Server, conversation: &Value) -> usize {
    server.heard(conversation).matches("started:").count()
}

/// An input that answers requests for permission.
fn answers(answers: &[(&Value, bool)]) -> Value {
    let answer = |(request, approve): &(&Value, bool)| {
        json!({
            "type": "mcp_approval_response",
            "approval_request_id": request["id"],
            "approve": approve,
            "reason": if *approve { Value::Null } else { json!(scenario()["chat.refusal"]) },
        })
    };
    answers.iter().map(answer).collect()
}

#[tokio::test]
async fn an_agent_answers() {
    let server = Server::start();
    let response = server.ask("say hello", json!({})).await;
    assert_eq!(response["status"], "completed");
    assert_eq!(response["model"], "claude-code");
    assert_eq!(response["error"], Value::Null);
    assert_eq!(kinds(&response["output"]), ["message"]);
    assert_eq!(said(&response), "hello");
    let usage = json!({
        "input_tokens": 123,
        "input_tokens_details": { "cached_tokens": 100, "cache_write_tokens": 20 },
        "output_tokens": 9,
        "output_tokens_details": { "reasoning_tokens": 4 },
        "total_tokens": 132,
    });
    assert_eq!(response["usage"], usage);

    let path = format!("/v1/responses/{}", id(&response));
    assert_eq!(server.get(&path).await, (StatusCode::OK, response));
    assert_eq!(server.delete(&path).await.0, StatusCode::OK);
    assert_eq!(server.get(&path).await.0, StatusCode::NOT_FOUND);
    assert_eq!(server.delete(&path).await.0, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn events_tell_the_whole_story() {
    let server = Server::start();
    let events = server.ask_and_follow("think", json!({})).await.rest().await;
    let expected = [
        "response.created",
        "response.in_progress",
        "response.output_item.added",
        "response.reasoning_summary_part.added",
        "response.reasoning_summary_text.delta",
        "response.reasoning_summary_text.delta",
        "response.reasoning_summary_text.done",
        "response.reasoning_summary_part.done",
        "response.output_item.done",
        "response.output_item.added",
        "response.content_part.added",
        "response.output_text.delta",
        "response.output_text.delta",
        "response.output_text.done",
        "response.content_part.done",
        "response.output_item.done",
        "response.completed",
    ];
    assert_eq!(kinds(&json!(events)), expected);
    for (number, event) in events.iter().enumerate() {
        assert_eq!(event["sequence_number"], number);
    }
    assert_eq!(events[6]["text"], scenario()["work.thought"]);
    let delta = |index: usize| events[index]["delta"].as_str().unwrap();
    assert_eq!(delta(11).to_owned() + delta(12), scenario()["work.answer"]);
    let response = &events[16]["response"];
    assert_eq!(response["output"][0], events[8]["item"]);
    assert_eq!(response["output"][1], events[15]["item"]);
    let path = format!("/v1/responses/{}", id(response));
    assert_eq!(server.get(&path).await.1, *response);
}

#[tokio::test]
async fn an_agent_keeps_running() {
    let server = Server::start();
    let first = server.ask("say one", json!({})).await;
    let conversation = &first["conversation"];
    let more = json!({ "conversation": conversation });
    server.ask("say two", more).await;
    let more = json!({ "conversation": id(conversation) });
    let third = server.ask("say three", more).await;
    let more = json!({ "previous_response_id": third["id"] });
    let fourth = server.ask("say four", more).await;
    assert_eq!(fourth["conversation"], *conversation);
    assert_eq!(fourth["previous_response_id"], third["id"]);
    assert_eq!(said(&fourth), "four");
    assert_eq!(starts(&server, conversation), 1);

    let old = request("say five", json!({ "previous_response_id": first["id"] }));
    let (status, body) = server.post("/v1/responses", old).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(body["error"]["param"], "previous_response_id");
}

#[tokio::test]
async fn an_agent_goes_on_after_a_restart_of_the_server() {
    let server = Server::start();
    let first = server.ask("say one", json!({})).await;
    let conversation = &first["conversation"];
    let server = server.restart().await;
    assert!(server.heard(conversation).ends_with("left\n"));

    let more = json!({ "conversation": conversation });
    let second = server.ask("say two", more.clone()).await;
    assert_eq!(said(&second), "two");
    let heard = server.heard(conversation);
    assert_eq!(heard.matches("--resume=").count(), 1, "{heard}");

    // When the agent has lost its session, say so once, and then start over.
    for file in fs::read_dir(server.folder(conversation)).unwrap() {
        let file = file.unwrap();
        if file.file_name().to_string_lossy().starts_with("session-") {
            fs::remove_file(file.path()).unwrap();
        }
    }
    let server = server.restart().await;
    let third = server.ask("say three", more.clone()).await;
    assert_eq!(third["status"], "failed");
    let message = third["error"]["message"].as_str().unwrap();
    assert!(message.contains("no longer has this"), "{message}");
    let fourth = server.ask("say four", more).await;
    assert_eq!(said(&fourth), "four");
}

#[tokio::test]
async fn an_agent_can_start_by_itself() {
    let server = Server::start();
    let first = server.ask("later", json!({})).await;
    assert_eq!(said(&first), "Started.");
    let conversation = &first["conversation"];
    let waits = |agent: &Value| agent["background"][0]["description"] == "Waits";
    let agent = server.until(conversation, waits).await;
    assert_eq!(agent["status"], "idle");
    let task = &agent["background"][0];
    assert!(
        task["status"] == "in_progress" && task["started_at"].is_i64(),
        "{task}"
    );
    assert_eq!(task["kind"], "command", "{task}");

    fs::write(server.folder(conversation).join("done"), "").unwrap();
    let is_new = |agent: &Value| agent["response"] != first["id"];
    let agent = server.until(conversation, is_new).await;
    assert_eq!(agent["background"], json!([]));
    let events = server.follow(agent["response"].as_str().unwrap(), "").await;
    let second = events.rest().await.pop().unwrap()["response"].take();
    assert_eq!(said(&second), &scenario()["work.finished"]);
    assert_eq!(second["previous_response_id"], first["id"]);
}

#[tokio::test]
async fn permission_is_asked_and_given() {
    let server = Server::start();
    let first = server.ask("run ls", json!({})).await;
    assert_eq!(first["status"], "completed");
    assert_eq!(
        kinds(&first["output"]),
        ["mcp_call", "mcp_approval_request"]
    );
    assert_eq!(first["output"][0]["status"], "incomplete");
    let ask = &first["output"][1];
    assert_eq!(ask["server_label"], "claude-code");
    assert_eq!(ask["name"], "Bash");
    assert_eq!(ask["arguments"], "{\"command\":\"ls\"}");
    let waiting = |agent: &Value| agent["status"] == "waiting";
    server.until(&first["conversation"], waiting).await;

    let more = json!({ "previous_response_id": first["id"] });
    let second = server.ask(answers(&[(ask, true)]), more).await;
    assert_eq!(second["status"], "completed");
    assert_eq!(kinds(&second["output"]), ["mcp_call", "message"]);
    let call = &second["output"][0];
    assert_eq!(call["id"], first["output"][0]["id"], "it's the same call");
    assert_eq!(call["status"], "completed");
    assert_eq!(call["arguments"], ask["arguments"]);
    assert_eq!(call["output"], "ran ls");
    assert_eq!(call["approval_request_id"], ask["id"]);
    assert_eq!(said(&second), "Done.");
}

#[tokio::test]
async fn a_response_can_come_without_what_its_calls_gave_back() {
    let server = Server::start();
    let first = server.ask("run ls", json!({})).await;
    let more = json!({ "conversation": first["conversation"] });
    let answer = answers(&[(&first["output"][1], true)]);
    let whole = server.ask(answer, more).await;
    assert_eq!(whole["output"][0]["output"], "ran ls");
    let mut light = whole.clone();
    light["output"][0]["output"] = Value::Null;
    let path = format!("/v1/responses/{}", id(&whole));
    assert_eq!(server.get(&path).await.1, whole);
    assert_eq!(server.get(&format!("{path}?omit=output")).await.1, light);

    // Its stream has the call by itself, and once more at the end.
    let mut events = server.follow(id(&whole), "").await.rest().await;
    let done = |event: &Value| event["item"]["output"] == "ran ls";
    let done = events.iter().position(done).unwrap();
    events[done]["item"]["output"] = Value::Null;
    events.last_mut().unwrap()["response"] = light;
    let stream = server.follow(id(&whole), "&omit=output").await;
    assert_eq!(stream.rest().await, events);
    let (status, _) = server.get(&format!("{path}?omit=status")).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn permission_can_be_refused() {
    let server = Server::start();
    let first = server.ask("run rm", json!({})).await;
    let more = json!({ "conversation": first["conversation"] });
    let answer = answers(&[(&first["output"][1], false)]);
    let second = server.ask(answer, more).await;
    assert_eq!(kinds(&second["output"]), ["message"]);
    let heard = server.heard(&first["conversation"]);
    let instead = format!("instead: {}", &scenario()["chat.refusal"]);
    assert!(heard.contains(&instead), "{heard}");
}

#[tokio::test]
async fn a_message_instead_of_an_answer_decides_nothing() {
    let server = Server::start();
    let first = server.ask("run ls", json!({})).await;
    let more = json!({ "conversation": first["conversation"] });
    let second = server.ask(&scenario()["chat.more"], more.clone()).await;
    assert_eq!(said(&second), "Done.");
    let heard = server.heard(&first["conversation"]);
    assert!(heard.contains("\"behavior\":\"deny\""), "{heard}");
    assert!(heard.contains("neither a yes nor a no"), "{heard}");
    let instead = format!("said this first: {}", &scenario()["chat.more"]);
    assert!(heard.contains(&instead), "{heard}");

    // What was asked is over with that, so nothing old can be allowed later.
    let late = request(answers(&[(&first["output"][1], true)]), more);
    let (status, body) = server.post("/v1/responses", late).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
}

#[tokio::test]
async fn requests_made_together_are_answered_together() {
    let server = Server::start();
    let first = server.ask("run both", json!({})).await;
    let output = first["output"].as_array().unwrap();
    let [one, two] = &output[2..] else {
        panic!("{first}")
    };
    let more = json!({ "conversation": first["conversation"] });
    for incomplete in [
        answers(&[(one, true)]),
        answers(&[(one, true), (one, true)]),
        answers(&[(one, true), (two, true), (two, true)]),
    ] {
        let request = request(incomplete, more.clone());
        let (status, body) = server.post("/v1/responses", request).await;
        assert_eq!(status, StatusCode::BAD_REQUEST);
        let message = body["error"]["message"].as_str().unwrap();
        assert!(message.contains(id(two)), "{message}");
    }
    let answer = answers(&[(one, true), (two, false)]);
    let second = server.ask(answer, more).await;
    assert_eq!(kinds(&second["output"]), ["mcp_call", "message"]);
    assert_eq!(second["output"][0]["output"], "ran one");
}

#[tokio::test]
async fn the_user_can_choose() {
    let server = Server::start();
    let tools = json!([{ "type": "function", "name": "ask_user" }]);
    let first = server.ask("choose", json!({ "tools": tools })).await;
    assert_eq!(kinds(&first["output"]), ["mcp_call", "function_call"]);
    let ask = &first["output"][1];
    assert_eq!(ask["name"], "ask_user");
    let given = ask["arguments"].as_str().unwrap();
    let (question, options) = (
        &scenario()["choice.question"],
        scenario().list("choice.options"),
    );
    assert!(given.contains(question), "{given}");

    let output = json!({ "answers": { question: options[1] } }).to_string();
    let answer = json!([{
        "type": "function_call_output", "call_id": ask["call_id"], "output": output,
    }]);
    let more = json!({ "conversation": first["conversation"], "tools": tools });
    let second = server.ask(answer, more).await;
    assert_eq!(said(&second), "Thanks.");
    let heard = server.heard(&first["conversation"]);
    let expected = format!("\"answers\":{{\"{question}\":\"{}\"}}", options[1]);
    assert!(heard.contains(&expected), "{heard}");

    // A client that can't show choices isn't left waiting.
    let other = server.ask("choose", json!({})).await;
    assert_eq!(said(&other), "Thanks.");
    let heard = server.heard(&other["conversation"]);
    assert!(heard.contains("Ask in plain words"), "{heard}");
}

#[tokio::test]
async fn compacting_is_shown() {
    let server = Server::start();
    let events = server.ask_and_follow("compact", json!({})).await;
    let events = events.rest().await;
    let mut added = events
        .iter()
        .filter(|event| event["type"] == "response.output_item.added");
    assert_eq!(added.next().unwrap()["item"]["status"], "in_progress");
    assert!(added.next().is_none(), "It sums up once.");
    let response = &events.last().unwrap()["response"];
    let item = &response["output"][0];
    assert_eq!(
        (&item["type"], &item["status"]),
        (&json!("compaction"), &json!("completed"))
    );
    assert_eq!(item["tokens"], json!({ "before": 900, "after": 90 }));
    assert_eq!(item["summary"][0]["text"], scenario()["chat.summary"]);
}

#[tokio::test]
async fn a_lost_connection_misses_nothing() {
    let server = Server::start();
    let background = json!({ "background": true });
    let mut events = server.ask_and_follow("run ls", background).await;
    let response = events.next().await.unwrap()["response"].clone();
    let last = events.next().await.unwrap();
    assert_eq!(last["sequence_number"], 1);
    drop(events);

    let rest = server.follow(id(&response), "&starting_after=1").await;
    let rest = rest.rest().await;
    assert_eq!(rest[0]["sequence_number"], 2);
    assert_eq!(rest.last().unwrap()["type"], "response.completed");
    let all = server.follow(id(&response), "").await.rest().await;
    assert_eq!(all[2..], rest);
}

#[tokio::test]
async fn background_work_goes_on_alone() {
    let server = Server::start();
    let response = server.ask("say done", json!({ "background": true })).await;
    assert_eq!(response["status"], "in_progress");
    server.follow(id(&response), "").await.rest().await;
    let path = format!("/v1/responses/{}", id(&response));
    let (_, response) = server.get(&path).await;
    assert_eq!(response["status"], "completed");
    assert_eq!(said(&response), "done");
}

#[tokio::test]
async fn leaving_stops_the_agent() {
    let server = Server::start();
    let mut events = server.ask_and_follow("wait", json!({})).await;
    let response = events.next().await.unwrap()["response"].clone();
    events.until("response.output_text.delta").await;
    drop(events);
    server.follow(id(&response), "").await.rest().await;
    let path = format!("/v1/responses/{}", id(&response));
    assert_eq!(server.get(&path).await.1["status"], "cancelled");

    // It only stopped working. The next message reaches the same one.
    let more = json!({ "conversation": response["conversation"] });
    assert_eq!(said(&server.ask("say hi", more).await), "hi");
    assert_eq!(starts(&server, &response["conversation"]), 1);
}

#[tokio::test]
async fn leaving_with_an_open_question_changes_nothing() {
    let server = Server::start();
    let events = server.ask_and_follow("run ls", json!({})).await;
    let first = events.rest().await.pop().unwrap()["response"].take();
    sleep(Duration::from_millis(50)).await;
    let more = json!({ "conversation": first["conversation"] });
    let answer = answers(&[(&first["output"][1], true)]);
    assert_eq!(said(&server.ask(answer, more).await), "Done.");
}

#[tokio::test]
async fn cancelling_keeps_what_was_done() {
    let server = Server::start();
    let background = json!({ "background": true });
    let mut events = server.ask_and_follow("wait", background).await;
    let response = events.next().await.unwrap()["response"].clone();
    events.until("response.output_text.delta").await;

    let cancel = format!("/v1/responses/{}/cancel", id(&response));
    let (status, cancelled) = server.post(&cancel, json!({})).await;
    assert_eq!(status, StatusCode::OK);
    assert_eq!(cancelled["status"], "cancelled");
    assert_eq!(cancelled["output"][0]["status"], "incomplete");
    assert_eq!(said(&cancelled), "Working");
    let last = events.rest().await.pop().unwrap();
    assert_eq!(last["type"], "response.incomplete");
    assert_eq!(last["response"], cancelled);

    // Once it's over, there's nothing to cancel.
    let (status, again) = server.post(&cancel, json!({})).await;
    assert_eq!((status, again), (StatusCode::OK, cancelled));
    let missing = server.post("/v1/responses/resp_0/cancel", json!({}));
    assert_eq!(missing.await.0, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn cancelling_instead_of_an_answer_means_no() {
    let server = Server::start();
    let first = server.ask("run ls", json!({})).await;
    let cancel = format!("/v1/responses/{}/cancel", id(&first));
    let (_, same) = server.post(&cancel, json!({})).await;
    assert_eq!(same, first, "that response was over already");
    let heard = server.heard(&first["conversation"]);
    assert!(heard.contains("\"behavior\":\"deny\""), "{heard}");
    assert!(heard.contains("\"interrupt\""), "{heard}");

    let more = json!({ "conversation": first["conversation"] });
    let second = server.ask("say hi", more).await;
    assert_eq!(kinds(&second["output"]), ["message"]);
    assert_eq!(said(&second), "hi");
    assert_eq!(starts(&server, &first["conversation"]), 1);
}

#[tokio::test]
async fn the_user_can_say_more_while_an_agent_works() {
    let server = Server::start();
    let background = json!({ "background": true });
    let mut events = server.ask_and_follow("listen", background.clone()).await;
    let first = events.next().await.unwrap()["response"].clone();
    events.until("response.output_text.done").await;
    let more = json!({ "conversation": first["conversation"] });
    let second = server.ask(&scenario()["chat.more"], more.clone()).await;
    assert_eq!(said(&second), &scenario()["chat.more"]);
    assert_eq!(second["previous_response_id"], first["id"]);
    let first = events.until("response.incomplete").await["response"].clone();
    assert_eq!(said(&first), &scenario()["work.listening"]);
    assert_eq!(first["status"], "incomplete");
    assert_eq!(first["incomplete_details"]["reason"], "steered");

    // It can be done before it hears that. Then nothing was cut short.
    let mut nap = more.clone();
    nap["background"] = json!(true);
    let first = server.ask("nap", nap).await;
    let second = server.ask("say hi", more).await;
    assert_eq!(said(&second), "hi");
    let path = format!("/v1/responses/{}", id(&first));
    let (_, first) = server.get(&path).await;
    assert_eq!(first["status"], "completed");
    assert_eq!(said(&first), &scenario()["work.awake"]);
    assert_eq!(starts(&server, &first["conversation"]), 1);
}

#[tokio::test]
async fn a_question_on_the_side_neither_waits_nor_stays() {
    let server = Server::start();
    let background = json!({ "background": true });
    let mut events = server.ask_and_follow("wait", background).await;
    let work = events.next().await.unwrap()["response"].clone();
    events.until("response.output_text.delta").await;

    // It comes with what was asked on the side before, since nobody keeps that but the client.
    let words = scenario();
    let input = json!([
        { "role": "user", "content": &words["chat.hello"] },
        { "role": "assistant", "content": &words["chat.here"] },
        { "role": "user", "content": &words["chat.aside"] },
    ]);
    let conversation = &work["conversation"];
    let aside = json!({ "conversation": conversation, "background": true, "store": false });
    let aside = server.ask(input, aside).await;
    server.follow(id(&aside), "").await.rest().await;
    let path = |response: &Value| format!("/v1/responses/{}", id(response));
    let (_, aside) = server.get(&path(&aside)).await;
    assert_eq!(aside["status"], "completed");
    assert_eq!(said(&aside), &words["chat.aside_answer"]);
    let before = json!([{ "question": &words["chat.hello"], "response": &words["chat.here"] }]);
    let heard = server.heard(conversation);
    assert!(heard.contains(&before.to_string()), "{heard}");

    // The agent still works on the same, and the conversation doesn't know of the question.
    assert_eq!(server.get(&path(&work)).await.1["status"], "in_progress");
    let items = format!("/v1/conversations/{}/items", id(conversation));
    let (_, items) = server.get(&items).await;
    assert!(!items.to_string().contains(&words["chat.aside"]), "{items}");
    let path = format!("/v1/conversations/{}", id(conversation));
    let (_, conversation) = server.get(&path).await;
    assert_eq!(conversation["agent"]["response"], work["id"]);
}

#[tokio::test]
async fn a_long_command_makes_way_for_the_user() {
    let server = Server::start();
    let mut events = server
        .ask_and_follow("build", json!({ "background": true }))
        .await;
    let first = events.next().await.unwrap()["response"].clone();
    let conversation = &first["conversation"];
    events.until("response.output_item.added").await;
    let more = json!({ "conversation": conversation });
    let second = server.ask(&scenario()["chat.more"], more).await;
    assert_eq!(said(&second), &scenario()["chat.more"]);
    let heard = server.heard(conversation);
    let moves = heard
        .lines()
        .filter(|line| line.contains("background_tasks"));
    let moves: Vec<_> = moves.collect();
    assert_eq!(moves.len(), 1, "{heard}");
    assert!(moves[0].contains(r#""tool_use_id":"build1""#), "{heard}");
    let is_behind = |agent: &Value| agent["background"][0]["id"] == "t2";
    server.until(conversation, is_behind).await;
}

#[tokio::test]
async fn what_runs_in_the_background_tells_what_it_wrote() {
    let server = Server::start();
    let first = server.ask("serve", json!({})).await;
    let conversation = &first["conversation"];
    let is_behind = |agent: &Value| agent["background"][0]["status"] == "in_progress";
    server.until(conversation, is_behind).await;
    let path = format!("/v1/conversations/{}/background/t3", id(conversation));
    let (_, task) = server.get(&path).await;
    assert_eq!(task["output"], "ready\n", "{task}");
    assert_eq!(task["description"], "Serves");
    assert_eq!(task["command"], "serve");
    // Its list doesn't say what it is, but a task with a command is one.
    assert_eq!(task["kind"], "command");

    // It ends with an error. That stays until the user takes it away.
    let folder = server.folder(conversation);
    fs::write(folder.join("t3.output"), "ready\nout of luck\n").unwrap();
    fs::write(folder.join("done"), "").unwrap();
    let is_broken = |agent: &Value| agent["background"][0]["status"] == "failed";
    server.until(conversation, is_broken).await;
    let (_, task) = server.get(&path).await;
    assert_eq!(task["output"], "ready\nout of luck\n", "{task}");
    let (_, gone) = server.delete(&path).await;
    assert_eq!(gone["deleted"], true, "{gone}");
    let is_gone = |agent: &Value| agent["background"] == json!([]);
    server.until(conversation, is_gone).await;
    let (status, _) = server.get(&path).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn a_helper_in_the_background_tells_what_it_does() {
    let (server, s) = (Server::start(), scenario());
    let first = server.ask("help", json!({})).await;
    let conversation = &first["conversation"];
    let is_behind = |agent: &Value| agent["background"][0]["kind"] == "agent";
    let agent = server.until(conversation, is_behind).await;
    assert_eq!(agent["background"][0]["description"], s["work.helper"]);
    let path = format!("/v1/conversations/{}/background/h1", id(conversation));
    let (_, task) = server.get(&path).await;
    assert_eq!(task["status"], "in_progress", "{task}");
    assert_eq!(task["asked"], s["work.subtask"]);
    assert_eq!(task["output"], s["work.helper_says"]);
    let steps = task["steps"].as_array().unwrap();
    assert_eq!(steps.len(), 1, "{task}");
    assert_eq!(steps[0]["type"], "read");
    assert_eq!(steps[0]["about"], s["files.sheet"]);
    assert_eq!(steps[0]["status"], "in_progress");

    // It's done, and leaves the list. Who still looks at it reads what it found.
    fs::write(server.folder(conversation).join("done"), "").unwrap();
    let is_gone = |agent: &Value| agent["background"] == json!([]);
    server.until(conversation, is_gone).await;
    let mut task = server.get(&path).await.1;
    for _ in 0..100 {
        if task["status"] == "completed" {
            break;
        }
        sleep(Duration::from_millis(20)).await;
        task = server.get(&path).await.1;
    }
    assert_eq!(task["status"], "completed", "{task}");
    assert_eq!(task["kind"], "agent");
    assert_eq!(task["asked"], s["work.subtask"]);
    assert_eq!(task["output"], s["work.helper_found"]);
    assert_eq!(task["steps"][0]["status"], "completed");
}

#[tokio::test]
async fn a_helper_that_fails_stays_until_it_is_taken_away() {
    let (server, s) = (Server::start(), scenario());
    let first = server.ask("say hi", json!({})).await;
    let conversation = &first["conversation"];
    // This one is older: its list doesn't say what a task is, only how the task began does.
    let folder = server.folder(conversation);
    fs::write(folder.join("old"), "").unwrap();
    server
        .ask("help", json!({ "conversation": conversation }))
        .await;
    let is_behind = |agent: &Value| agent["background"][0]["kind"] == "agent";
    server.until(conversation, is_behind).await;
    // What it said before the line that tells how it began isn't lost.
    let path = format!("/v1/conversations/{}/background/h1", id(conversation));
    let (_, task) = server.get(&path).await;
    assert_eq!(task["output"], s["work.helper_says"], "{task}");
    assert_eq!(task["asked"], s["work.subtask"]);

    fs::write(folder.join("broken"), "").unwrap();
    fs::write(folder.join("done"), "").unwrap();
    let is_broken = |agent: &Value| agent["background"][0]["status"] == "failed";
    let agent = server.until(conversation, is_broken).await;
    assert_eq!(agent["background"][0]["kind"], "agent");
    let (_, task) = server.get(&path).await;
    assert_eq!(task["output"], s["work.helper_found"], "{task}");
    let (_, gone) = server.delete(&path).await;
    assert_eq!(gone["deleted"], true, "{gone}");
}

#[tokio::test]
async fn a_helper_can_be_stopped_alone() {
    let server = Server::start();
    let first = server.ask("say hi", json!({})).await;
    let conversation = &first["conversation"];
    // This one stays at work until it's told to stop.
    fs::write(server.folder(conversation).join("stays"), "").unwrap();
    server
        .ask("help", json!({ "conversation": conversation }))
        .await;
    let is_behind = |agent: &Value| agent["background"][0]["kind"] == "agent";
    server.until(conversation, is_behind).await;
    let path = format!("/v1/conversations/{}/background/h1", id(conversation));
    let (_, gone) = server.delete(&path).await;
    assert_eq!(gone["deleted"], true, "{gone}");
    let is_gone = |agent: &Value| agent["background"] == json!([]);
    let agent = server.until(conversation, is_gone).await;
    // Only the helper was told to stop. Nothing is left of it, and the agent itself goes on.
    assert_eq!(agent["status"], "idle", "{agent}");
    let heard = server.heard(conversation);
    let stops: Vec<_> = heard
        .lines()
        .filter(|line| line.contains("stop_task"))
        .collect();
    assert_eq!(stops.len(), 1, "{heard}");
    assert!(stops[0].contains(r#""task_id":"h1""#), "{heard}");
    let (status, _) = server.get(&path).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert_eq!(starts(&server, conversation), 1);
}

#[tokio::test]
async fn a_change_does_not_end_what_goes_on_in_the_background() {
    let server = Server::start();
    let first = server.ask("later", json!({})).await;
    let conversation = &first["conversation"];
    let is_behind = |agent: &Value| agent["background"][0]["id"] == "t1";
    server.until(conversation, is_behind).await;

    let path = format!("/v1/conversations/{}", id(conversation));
    let more = tempfile::tempdir().unwrap();
    let with = |permissions: &str, folder: Option<&Path>| {
        let mut metadata = json!({ "permissions": permissions, "model": "big" });
        if let Some(folder) = folder {
            metadata["folders"] = json!(folder);
        }
        json!({ "metadata": metadata })
    };
    // One folder more is fine, and so is full access: it hears of both while it runs.
    let (status, now) = server
        .post(&path, with("full-access", Some(more.path())))
        .await;
    assert_eq!(status, StatusCode::OK, "{now}");
    assert_eq!(starts(&server, conversation), 1);

    // With one folder less, it would have to start again.
    let (status, error) = server.post(&path, with("full-access", None)).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{error}");
    assert_eq!(error["error"]["code"], "background_in_progress");
    let message = error["error"]["message"].as_str().unwrap();
    assert!(message.contains("background: Waits."), "{message}");
    let (_, now) = server.get(&path).await;
    assert_eq!(now["metadata"]["folders"], json!(more.path()), "{now}");

    fs::write(server.folder(conversation).join("done"), "").unwrap();
    let is_over = |agent: &Value| agent["background"] == json!([]) && agent["status"] == "idle";
    server.until(conversation, is_over).await;
    let (status, now) = server.post(&path, with("full-access", None)).await;
    assert_eq!(status, StatusCode::OK, "{now}");
    let more = json!({ "conversation": conversation });
    assert_eq!(said(&server.ask("say hi", more).await), "hi");
    assert_eq!(starts(&server, conversation), 2);
}

#[tokio::test]
async fn a_conversation_has_one_response_at_a_time() {
    let server = Server::start();
    let background = json!({ "background": true });
    let response = server.ask("wait", background).await;
    let more = json!({ "conversation": response["conversation"] });
    let second = request("/compact", more.clone());
    let (status, body) = server.post("/v1/responses", second).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(body["error"]["code"], "conversation_locked");

    // Others don't have to wait.
    assert_eq!(said(&server.ask("say hi", json!({})).await), "hi");
    let cancel = format!("/v1/responses/{}/cancel", id(&response));
    server.post(&cancel, json!({})).await;
    assert_eq!(said(&server.ask("say hi", more).await), "hi");
}

#[tokio::test]
async fn failures_are_explained() {
    let server = Server::start();
    let response = server.ask("crash", json!({})).await;
    assert_eq!(response["status"], "failed");
    assert_eq!(response["error"]["code"], "server_error");
    let message = response["error"]["message"].as_str().unwrap();
    assert!(message.ends_with("out of luck"), "{message}");

    // Whoever only looks at the list hears of it too, until something new is asked for.
    let (_, all) = server.get("/v1/conversations").await;
    assert_eq!(all["data"][0]["agent"]["error"], response["error"]);
    let more = json!({ "conversation": response["conversation"] });
    assert_eq!(said(&server.ask("say hi", more).await), "hi");
    let (_, all) = server.get("/v1/conversations").await;
    assert!(all["data"][0]["agent"].get("error").is_none(), "{all}");
}

#[tokio::test]
async fn what_an_agent_cannot_do_is_refused() {
    let server = Server::start();
    let url = scenario().fill("https://{hosts.service}/{files.picture}");
    let part = json!({ "type": "input_image", "image_url": url });
    let image = json!([{ "role": "user", "content": [part] }]);
    let result = json!([{ "type": "function_call_output", "call_id": "1", "output": "" }]);
    let answer = json!([{
        "type": "mcp_approval_response", "approval_request_id": "mcpr_1", "approve": true,
    }]);
    let hi = || json!("say hi");
    let format = json!({ "format": { "type": "json_object" } });
    for (param, input, more) in [
        ("input", json!(" "), json!({})),
        ("input", json!([]), json!({})),
        ("input", image, json!({})),
        ("input", result, json!({})),
        ("input", answer, json!({})),
        (
            "instructions",
            hi(),
            json!({ "instructions": scenario()["agent.soul"] }),
        ),
        ("text", hi(), json!({ "text": format })),
        (
            "tools",
            hi(),
            json!({ "tools": [{ "type": "web_search" }] }),
        ),
        ("conversation", hi(), json!({ "conversation": "conv_0" })),
        (
            "previous_response_id",
            hi(),
            json!({ "previous_response_id": "resp_0" }),
        ),
    ] {
        let request = request(input, more);
        let (status, body) = server.post("/v1/responses", request.clone()).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{request}");
        assert_eq!(body["error"]["param"], param, "{request} {body}");
    }
    let (_, conversations) = server.get("/v1/conversations").await;
    assert_eq!(conversations["data"], json!([]), "nothing half-made");
}

#[tokio::test]
async fn deleting_a_conversation_sends_its_agent_away() {
    let server = Server::start();
    let background = json!({ "background": true });
    for input in ["wait", "run ls", "say hi"] {
        let mut events = server.ask_and_follow(input, background.clone()).await;
        let response = events.next().await.unwrap()["response"].clone();
        events.until("response.output_item.added").await;
        let path = format!("/v1/conversations/{}", id(&response["conversation"]));
        assert_eq!(server.delete(&path).await.0, StatusCode::OK);
        // Its folder is in the Trash by now.
        let left = format!("/v1/workspaces/{}", id(&response["conversation"]));
        let left = server.get(&left).await.1["path"].take();
        let heard = read(&Path::new(left.as_str().unwrap()).join("heard"));
        assert!(heard.ends_with("left\n"), "{input}: {heard}");
    }
}

#[tokio::test]
async fn stopping_the_server_sends_every_agent_away() {
    let server = Server::start();
    let working = server.ask("wait", json!({ "background": true })).await;
    let waiting = server.ask("run ls", json!({})).await;
    let events = server.follow(id(&working), "").await;
    let server = server.restart().await;
    let last = events.rest().await.pop().unwrap();
    assert_eq!(last["response"]["status"], "cancelled");
    for conversation in [&working["conversation"], &waiting["conversation"]] {
        let heard = server.heard(conversation);
        assert!(heard.ends_with("left\n"), "{heard}");
        let more = json!({ "conversation": conversation });
        assert_eq!(said(&server.ask("say hi", more).await), "hi");
    }
}

#[tokio::test]
async fn an_agent_that_does_not_listen_is_replaced() {
    let server = Server::start();
    let background = json!({ "background": true });
    let mut events = server.ask_and_follow("ignore", background).await;
    let response = events.next().await.unwrap()["response"].clone();
    events.until("response.output_text.done").await;
    let cancel = format!("/v1/responses/{}/cancel", id(&response));
    let (_, response) = server.post(&cancel, json!({})).await;
    assert_eq!(response["status"], "cancelled");
    assert_eq!(said(&response), "Working");
    let heard = server.heard(&response["conversation"]);
    assert!(heard.ends_with("cleaned up\n"), "{heard}");

    let more = json!({ "conversation": response["conversation"] });
    assert_eq!(said(&server.ask("say hi", more).await), "hi");
}

#[tokio::test]
async fn an_agent_works_where_and_how_its_conversation_says() {
    let server = Server::start();
    let folder = Arc::new(tempfile::tempdir().unwrap());
    let mut metadata = json!({
        "agent": "claude-code",
        "workspace": folder.path(),
        "permissions": "auto-accept-edits",
        "model": "big",
    });
    let body = json!({ "metadata": metadata });
    let (_, conversation) = server.post("/v1/conversations", body).await;
    let more = json!({ "conversation": conversation["id"] });
    server.ask("say hi", more.clone()).await;
    let heard = || read(&folder.path().join("heard"));
    assert!(heard().contains("--permission-mode acceptEdits"));
    assert!(heard().contains("--model=big"));

    // All of that can change while it runs.
    let path = format!("/v1/conversations/{}", id(&conversation));
    metadata["model"] = json!("small");
    metadata["effort"] = json!("low");
    metadata["permissions"] = json!("plan");
    let (_, changed) = server.post(&path, json!({ "metadata": metadata })).await;
    assert_eq!(changed["metadata"]["model"], "small");
    assert!(changed["metadata"]["session"].is_string(), "it's kept");
    let is_changed = |agent: &Value| agent["model"] == "Small" && agent["effort"] == "low";
    server.until(&conversation, is_changed).await;
    assert!(heard().contains("\"mode\":\"plan\""), "{}", heard());
    assert_eq!(heard().matches("started:").count(), 1);

    // An effort in a request counts only for that one.
    let mut once = more.clone();
    once["reasoning"] = json!({ "effort": "max" });
    server.ask("say hi", once).await;
    assert!(heard().contains("\"effortLevel\":\"max\""));
    let (_, kept) = server.get(&path).await;
    assert_eq!(kept["metadata"]["effort"], "low");
    server.ask("say hi", more.clone()).await;
    let efforts = heard();
    let efforts: Vec<_> = efforts.match_indices("\"effortLevel\":\"low\"").collect();
    assert_eq!(efforts.len(), 2);

    // So can full access: it was started so that it takes that later.
    metadata["permissions"] = json!("full-access");
    server.post(&path, json!({ "metadata": metadata })).await;
    server.ask("say hi", more.clone()).await;
    assert!(heard().contains("\"mode\":\"bypassPermissions\""));
    assert_eq!(heard().matches("started:").count(), 1);
    assert!(heard().contains("--allow-dangerously-skip-permissions"));

    // In another folder, it starts again, and goes on where it was.
    let other = tempfile::tempdir().unwrap();
    let session = changed["metadata"]["session"].as_str().unwrap();
    fs::write(other.path().join(format!("session-{session}")), "").unwrap();
    metadata["workspace"] = json!(other.path());
    server.post(&path, json!({ "metadata": metadata })).await;
    server.ask("say hi", more).await;
    let started = read(&other.path().join("heard"));
    assert!(
        started.contains("--permission-mode bypassPermissions"),
        "{started}"
    );
    assert!(
        started.contains(&format!("--resume={session}")),
        "{started}"
    );
}

#[tokio::test]
async fn full_access_counts_while_it_works_and_what_it_asked_still_waits() {
    let server = Server::start();
    let first = server.ask("run ls", json!({})).await;
    let conversation = &first["conversation"];
    let waiting = |agent: &Value| agent["status"] == "waiting";
    server.until(conversation, waiting).await;

    let path = format!("/v1/conversations/{}", id(conversation));
    let all = json!({ "metadata": { "permissions": "full-access" } });
    let (status, now) = server.post(&path, all).await;
    assert_eq!(status, StatusCode::OK, "{now}");
    for _ in 0..500 {
        if server.heard(conversation).contains("bypassPermissions") {
            break;
        }
        sleep(Duration::from_millis(10)).await;
    }
    assert!(server.heard(conversation).contains("bypassPermissions"));
    // Only the user answers what it asked before.
    let (_, now) = server.get(&path).await;
    assert_eq!(now["agent"]["status"], "waiting", "{now}");
    let more = json!({ "previous_response_id": first["id"] });
    let second = server
        .ask(answers(&[(&first["output"][1], true)]), more)
        .await;
    assert_eq!(said(&second), "Done.");

    // From then on, it doesn't ask.
    let more = json!({ "conversation": conversation });
    let third = server.ask("run rm", more).await;
    assert_eq!(kinds(&third["output"]), ["mcp_call", "message"], "{third}");
    assert_eq!(third["output"][0]["output"], "ran rm");
    assert_eq!(starts(&server, conversation), 1);
}

#[tokio::test]
async fn an_agent_that_does_not_take_full_access_goes_on_as_it_was() {
    let server = Server::start();
    let folder = tempfile::tempdir().unwrap();
    fs::write(folder.path().join("no-full-access"), "").unwrap();
    let mut metadata = json!({
        "agent": "claude-code",
        "workspace": folder.path(),
        "permissions": "auto-accept-edits",
    });
    let body = json!({ "metadata": metadata });
    let (_, conversation) = server.post("/v1/conversations", body).await;
    let more = json!({ "conversation": conversation["id"] });
    server.ask("say hi", more.clone()).await;

    let path = format!("/v1/conversations/{}", id(&conversation));
    metadata["permissions"] = json!("full-access");
    server.post(&path, json!({ "metadata": metadata })).await;
    let mut now = Value::Null;
    for _ in 0..500 {
        now = server.get(&path).await.1["metadata"]["permissions"].take();
        if now == "auto-accept-edits" {
            break;
        }
        sleep(Duration::from_millis(10)).await;
    }
    assert_eq!(now, "auto-accept-edits");
    let asked = server.ask("run ls", more).await;
    let asks = ["mcp_call", "mcp_approval_request"];
    assert_eq!(kinds(&asked["output"]), asks, "{asked}");
}
