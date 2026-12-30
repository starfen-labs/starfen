//! What a client does itself when the Personal Agent calls it.

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};

use super::{
    openai::{OpenAi, calls, says},
    personal::{ready, say, until},
    server::{Server, request},
};

/// What an app offers: the agent draws how it looks there.
fn offer() -> Value {
    json!([{
        "type": "function",
        "name": "set_look",
        "description": &scenario()["app.look"],
        "parameters": {
            "type": "object",
            "properties": { "svg": { "type": "string" } },
            "required": ["svg"],
        },
    }])
}

fn look() -> Value {
    json!({ "svg": &scenario()["agent.look"] })
}

/// A request to the agent in its home, from a client that offers that.
async fn asks(server: &Server, input: impl Into<Value>) -> Value {
    let home = server.get("/v1/models/personal").await.1["conversation"].clone();
    json!({ "model": "personal", "conversation": home, "input": input.into(), "tools": offer() })
}

/// What the client's functions are for the model: the tools of one more group.
fn offered(asked: &Value) -> Vec<Value> {
    let mut groups = asked["tools"].as_array().unwrap().iter();
    let group = groups.find(|group| group["name"] == "starfen_client");
    group.map_or_else(Vec::new, |group| group["tools"].as_array().unwrap().clone())
}

/// What the model got back from the last tool that it used.
fn last_result(openai: &OpenAi) -> String {
    let asked = openai.asked().pop().unwrap();
    let mut items = asked["input"].as_array().unwrap().iter().rev();
    let result = items.find(|item| item["type"] == "function_call_output");
    result.unwrap()["output"].to_string()
}

fn kinds(response: &Value) -> Vec<&str> {
    let items = response["output"].as_array().unwrap().iter();
    items.map(|item| item["type"].as_str().unwrap()).collect()
}

#[tokio::test]
async fn a_client_does_what_it_offers() {
    let (openai, server) = ready().await;
    openai.answers([
        vec![calls("client", "set_look", look())],
        vec![says(&scenario()["chat.like_it"])],
    ]);
    let ask = asks(&server, &scenario()["chat.new_look"]).await;
    let (status, first) = server.post("/v1/responses", ask.clone()).await;
    assert_eq!(status, StatusCode::OK, "{first:#}");

    // The model knows the function by what the app says about it.
    let known = offered(&openai.asked().pop().unwrap());
    assert_eq!(known.len(), 1, "{known:?}");
    assert_eq!(known[0]["name"], "set_look");
    assert_eq!(known[0]["description"], &scenario()["app.look"]);
    assert_eq!(known[0]["parameters"]["required"], json!(["svg"]));

    // The response ends with the call, and the agent waits for what comes of it.
    assert_eq!(kinds(&first), ["mcp_call", "function_call"], "{first:#}");
    let call = &first["output"][1];
    assert_eq!(
        (&first["status"], &call["name"]),
        (&json!("completed"), &json!("set_look"))
    );
    let given: Value = serde_json::from_str(call["arguments"].as_str().unwrap()).unwrap();
    assert_eq!(given, look());
    let home = ask["conversation"].as_str().unwrap();
    let (_, conversation) = server.get(&format!("/v1/conversations/{home}")).await;
    assert_eq!(conversation["agent"]["status"], "waiting");

    let done = &scenario()["chat.look_drawn"];
    let output =
        json!([{ "type": "function_call_output", "call_id": call["call_id"], "output": done }]);
    let (_, second) = server
        .post("/v1/responses", asks(&server, output).await)
        .await;
    assert_eq!(kinds(&second), ["mcp_call", "message"], "{second:#}");
    assert_eq!(
        (&second["output"][0]["name"], &second["output"][0]["output"]),
        (&json!("set_look"), &json!(done))
    );
    assert_eq!(
        second["output"][1]["content"][0]["text"],
        &scenario()["chat.like_it"]
    );
    assert_eq!(last_result(&openai), json!(done).to_string());

    // The talk keeps the call with what came of it.
    let items = until(&server, |items| items.len() == 4).await;
    assert_eq!(
        (
            &items[2]["type"],
            &items[2]["name"],
            &items[2]["status"],
            &items[2]["output"]
        ),
        (
            &json!("mcp_call"),
            &json!("set_look"),
            &json!("completed"),
            &json!(done)
        )
    );
}

#[tokio::test]
async fn what_a_client_offers_is_gone_with_it() {
    let (openai, server) = ready().await;
    openai.answers([vec![says(&scenario()["chat.here"])]]);
    let ask = asks(&server, &scenario()["chat.hello"]).await;
    server.post("/v1/responses", ask).await;
    assert_eq!(offered(&openai.asked().pop().unwrap()).len(), 1);

    // Another client has no such function, so the model doesn't hear of it, and can't call it.
    openai.answers([
        vec![calls("client", "set_look", look())],
        vec![says(&scenario()["chat.cant"])],
    ]);
    let response = say(&server, &scenario()["chat.new_look"]).await;
    assert_eq!(kinds(&response), ["mcp_call", "message"], "{response:#}");
    assert_eq!(response["output"][0]["status"], "failed");
    assert!(offered(&openai.asked().pop().unwrap()).is_empty());
    assert!(last_result(&openai).contains("There's no such tool."));
}

#[tokio::test]
async fn the_user_can_say_something_first() {
    let (openai, server) = ready().await;
    openai.answers([
        vec![calls("client", "set_look", look())],
        vec![says(&scenario()["chat.got_it"])],
    ]);
    let ask = asks(&server, &scenario()["chat.new_look"]).await;
    let (_, first) = server.post("/v1/responses", ask).await;
    assert_eq!(kinds(&first), ["mcp_call", "function_call"], "{first:#}");

    let words = &scenario()["chat.dismiss"];
    let (_, second) = server
        .post("/v1/responses", asks(&server, words).await)
        .await;
    assert_eq!(second["status"], "completed", "{second:#}");
    let heard = last_result(&openai);
    assert!(
        heard.contains("The app didn't do this") && heard.contains(words),
        "{heard}"
    );
}

#[tokio::test]
async fn it_waits_for_nothing_that_the_client_does_not_do() {
    let (openai, server) = ready().await;
    openai.answers([
        vec![calls("client", "see_look", json!({}))],
        vec![says(&scenario()["chat.cant"])],
    ]);
    let ask = asks(&server, &scenario()["chat.new_look"]).await;
    let (_, response) = server.post("/v1/responses", ask).await;
    assert_eq!(kinds(&response), ["mcp_call", "message"], "{response:#}");
    assert!(last_result(&openai).contains("There's no such tool."));
}

#[tokio::test]
async fn only_functions_can_be_offered() {
    let (_openai, server) = ready().await;
    let long = "a".repeat(49);
    let many: Vec<_> = (0..65)
        .map(|n| json!({ "type": "function", "name": format!("f{n}") }))
        .collect();
    for tools in [
        json!([{ "type": "web_search" }]),
        json!([{ "type": "function" }]),
        json!([{ "type": "function", "name": "set look" }]),
        json!([{ "type": "function", "name": long }]),
        json!([{ "type": "function", "name": "set_look", "description": 1 }]),
        json!([{ "type": "function", "name": "set_look", "parameters": "svg" }]),
        json!([{ "type": "function", "name": "set_look" }, { "type": "function", "name": "set_look" }]),
        json!(many),
    ] {
        let mut ask = asks(&server, &scenario()["chat.hello"]).await;
        ask["tools"] = tools;
        let (status, body) = server.post("/v1/responses", ask.clone()).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{ask}");
        assert_eq!(body["error"]["param"], "tools", "{ask} {body}");
    }

    // An agent that's a program of its own has the tools it came with, and says so.
    let (status, body) = server
        .post(
            "/v1/responses",
            request("say hi", json!({ "tools": offer() })),
        )
        .await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
    let message = body["error"]["message"].as_str().unwrap();
    assert!(
        message.contains("brings its own tools") && message.contains("set_look"),
        "{message}"
    );
}
