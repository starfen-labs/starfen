//! A stand-in for OpenAI that signs a user in, and whose model says what a test tells it.
//! `/plain` is any server that speaks the same way, `/anthropic` is Anthropic, `/debian` an image.

use std::{
    collections::VecDeque,
    io,
    sync::{Arc, Mutex},
    time::Duration,
};

use aws_lc_rs::{
    digest::{SHA512, digest},
    rand::SystemRandom,
    rsa::{KeyPair, KeySize},
    signature::{KeyPair as _, RSA_PKCS1_SHA256},
};
use axum::{
    Form, Json, Router,
    body::Body,
    extract::State,
    http::{
        HeaderMap, StatusCode,
        header::{CONTENT_LENGTH, CONTENT_TYPE, ETAG, IF_RANGE, RANGE, RETRY_AFTER},
    },
    response::{IntoResponse, Response},
    routing::{get, post},
};
use base64::{Engine, prelude::BASE64_URL_SAFE_NO_PAD as BASE64};
use futures_util::{StreamExt, stream};
use scenarios::scenario;
use serde::Deserialize;
use serde_json::{Value, json};
use tokio::{net::TcpListener, time::sleep};

use super::anthropic::Anthropic;

/// The groups of tools that OpenAI keeps for itself, as listed in the source of Codex.
const RESERVED: [&str; 14] = [
    "api_tool",
    "browser",
    "computer",
    "container",
    "file_search",
    "functions",
    "image_gen",
    "multi_tool_use",
    "python",
    "python_user_visible",
    "submodel_delegator",
    "terminal",
    "tool_search",
    "web",
];

pub struct OpenAi {
    pub address: String,
    pub anthropic: Anthropic,
    shared: Arc<Shared>,
}

struct Shared {
    address: String,
    key: KeyPair,
    nonce: Mutex<String>,
    /// Who signed in last, and everyone whose tokens don't count any longer.
    who: Mutex<String>,
    gone: Mutex<Vec<String>>,
    /// What each answer consists of. After the last one, it only says "Okay.".
    script: Mutex<VecDeque<Vec<Value>>>,
    asked: Mutex<Vec<Value>>,
}

impl OpenAi {
    pub async fn start() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = format!("http://{}", listener.local_addr().unwrap());
        let shared = Arc::new(Shared {
            address: address.clone(),
            key: KeyPair::generate(KeySize::Rsa2048).unwrap(),
            nonce: Mutex::default(),
            who: Mutex::default(),
            gone: Mutex::default(),
            script: Mutex::default(),
            asked: Mutex::default(),
        });
        let anthropic = Anthropic::default();
        let router = Router::new()
            .route("/.well-known/jwks.json", get(keys))
            .route("/api/accounts/oauth/token", post(tokens))
            .route("/api/accounts/oauth/revoke", post(revoke))
            .route("/v1/models", get(models))
            .route("/v1/responses", post(respond))
            .route("/plain/v1/models", get(plain_models))
            .route("/plain/v1/responses", post(respond_plainly))
            .route("/debian/SHA512SUMS", get(debian_sums))
            .route("/debian/{name}", get(debian_image))
            .with_state(shared.clone())
            .nest("/anthropic/v1", anthropic.router());
        tokio::spawn(async move { axum::serve(listener, router).await.unwrap() });
        Self {
            address,
            anthropic,
            shared,
        }
    }

    /// What the model does each time it's asked.
    pub fn answers(&self, script: impl IntoIterator<Item = Vec<Value>>) {
        self.shared.script.lock().unwrap().extend(script);
    }

    /// Everything that the model was asked, the oldest first.
    pub fn asked(&self) -> Vec<Value> {
        self.shared.asked.lock().unwrap().clone()
    }

    /// Everyone whose tokens don't count any longer.
    pub fn gone(&self) -> Vec<String> {
        self.shared.gone.lock().unwrap().clone()
    }

    /// Someone signs in at this page, and agrees. Returns where that leads them.
    /// Who it is, is what comes before the `@` of an email address in the scenario.
    pub fn agree(&self, page: &str, who: &str) -> String {
        let (address, query) = page.split_once('?').unwrap();
        assert_eq!(address, format!("{}/api/accounts/authorize", self.address));
        let find = |name: &str| {
            let mut parts = query.split('&').filter_map(|part| part.split_once('='));
            parts.find(|(key, _)| *key == name).unwrap().1.to_owned()
        };
        *self.shared.nonce.lock().unwrap() = find("nonce");
        assert!(find("redirect_uri").ends_with("%2Fauth%2Fcallback"));
        *self.shared.who.lock().unwrap() = who.into();
        let state = find("state");
        format!("/auth/callback?code=code-1&client_id=oaiapp_{who}&state={state}")
    }
}

/// They change their mind there instead.
pub fn declines(page: &str) -> String {
    let (_, state) = page.split_once("&state=").unwrap();
    let state = state.split('&').next().unwrap();
    format!("/auth/callback?error=access_denied&state={state}")
}

pub fn says(text: &str) -> Value {
    json!({ "type": "message", "role": "assistant", "phase": "final_answer", "content": [{ "type": "output_text", "text": text }] })
}

pub fn thinks(text: &str) -> Value {
    json!({ "type": "reasoning", "summary": [{ "type": "summary_text", "text": text }], "encrypted_content": "secret" })
}

pub fn calls(scope: &str, tool: &str, input: Value) -> Value {
    json!({ "type": "function_call", "namespace": format!("starfen_{scope}"), "name": tool, "arguments": input.to_string() })
}

/// It never gets to the end of this.
pub fn stuck(mut item: Value) -> Value {
    item["stuck"] = json!(true);
    item
}

/// It doesn't even begin to answer.
pub fn refuses(code: &str) -> Vec<Value> {
    vec![json!({ "type": "refusal", "code": code })]
}

/// The user's plan has nothing left, and it says for how many seconds that stays like this.
pub fn is_used_up(seconds: i64) -> Vec<Value> {
    let code = "subscription_sharing_usage_limit_exceeded";
    vec![json!({ "type": "refusal", "code": code, "wait": seconds })]
}

/// Who signs in with the email address of this key in the scenario, as `agree` takes it.
pub fn account(key: &str) -> &'static str {
    scenario()[key].split_once('@').unwrap().0
}

/// The connection is gone right after these words, and before the item is done.
pub fn cut(mut item: Value) -> Value {
    item["cut"] = json!(true);
    item
}

/// The connection is gone here.
pub fn breaks_off() -> Value {
    json!({ "type": "end" })
}

/// What's in Debian's image here.
pub fn debian() -> Vec<u8> {
    (0..200_000_u32).map(|n| (n % 251) as u8).collect()
}

async fn debian_sums() -> String {
    let sum = digest(&SHA512, &debian());
    let sum: String = sum
        .as_ref()
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect();
    let names =
        ["arm64", "amd64"].map(|arch| format!("{sum}  debian-13-genericcloud-{arch}.qcow2\n"));
    names.concat()
}

/// The connection is gone after the first half. Whoever wants the rest has to say where to go on.
async fn debian_image(headers: HeaderMap) -> Response {
    let all = debian();
    let tag = [(ETAG, "\"one\"")];
    if let Some(range) = headers.get(RANGE) {
        assert_eq!(headers[IF_RANGE], "\"one\"");
        let from = range.to_str().unwrap().trim_start_matches("bytes=");
        let from: usize = from.trim_end_matches('-').parse().unwrap();
        return (StatusCode::PARTIAL_CONTENT, tag, all[from..].to_vec()).into_response();
    }
    let size = [(CONTENT_LENGTH, all.len().to_string())];
    let half = stream::iter([Ok(all[..all.len() / 2].to_vec())]);
    let end = stream::once(async {
        sleep(Duration::from_millis(50)).await;
        Err(io::Error::other("gone"))
    });
    (tag, size, Body::from_stream(half.chain(end))).into_response()
}

async fn keys(State(shared): State<Arc<Shared>>) -> Json<Value> {
    let key = shared.key.public_key();
    let encode = |part: &[u8]| BASE64.encode(part);
    Json(json!({ "keys": [{
        "kty": "RSA", "use": "sig", "alg": "RS256", "kid": "key-1",
        "n": encode(key.modulus().big_endian_without_leading_zero()),
        "e": encode(key.exponent().big_endian_without_leading_zero()),
    }] }))
}

#[derive(Deserialize)]
struct Grant {
    grant_type: String,
    client_id: String,
}

async fn tokens(State(shared): State<Arc<Shared>>, Form(grant): Form<Grant>) -> Json<Value> {
    let who = shared.who.lock().unwrap().clone();
    let client = format!("oaiapp_{who}");
    assert_eq!(
        (&*grant.grant_type, &grant.client_id),
        ("authorization_code", &client)
    );
    let nonce = shared.nonce.lock().unwrap().clone();
    let claims = json!({ "iss": shared.address, "aud": client, "sub": who, "email": format!("{who}@example.com"), "nonce": nonce, "exp": 4_000_000_000_u64 });
    let encode = |part: Value| BASE64.encode(part.to_string());
    let head = encode(json!({ "alg": "RS256", "typ": "JWT", "kid": "key-1" }));
    let text = format!("{head}.{}", encode(claims));
    let mut signature = vec![0; shared.key.public_modulus_len()];
    let random = SystemRandom::new();
    shared
        .key
        .sign(&RSA_PKCS1_SHA256, &random, text.as_bytes(), &mut signature)
        .unwrap();
    Json(json!({
        "access_token": "at-1",
        "refresh_token": "rt-1",
        "id_token": format!("{text}.{}", BASE64.encode(signature)),
        "expires_in": 3600,
        "scope": "openid profile email offline_access resource.invoke chatgpt.tokens.use.direct",
    }))
}

#[derive(Deserialize)]
struct Farewell {
    client_id: String,
}

async fn revoke(State(shared): State<Arc<Shared>>, Form(farewell): Form<Farewell>) {
    let who = farewell.client_id.trim_start_matches("oaiapp_").to_owned();
    shared.gone.lock().unwrap().push(who);
}

async fn models(headers: HeaderMap) -> Response {
    if headers["authorization"] != "Bearer at-1" {
        return StatusCode::UNAUTHORIZED.into_response();
    }
    // The last one is a mode of their own apps. Nobody can ask for it here.
    let efforts = ["low", "medium", "high", "ultra"].map(|effort| json!({ "effort": effort }));
    let model = |role: &str, place: u32, shown: &str| {
        let id = &scenario()[role];
        json!({ "slug": id, "display_name": id, "visibility": shown, "priority": place, "supported_reasoning_levels": efforts, "context_window": 400_000, "upgrade": null })
    };
    // What counts is their priority, and not who comes first here.
    Json(json!({ "models": [
        model("models.old", 0, "hide"),
        model("models.fast", 2, "list"),
        model("models.strong", 1, "list"),
    ] }))
    .into_response()
}

async fn plain_models(headers: HeaderMap) -> Response {
    if headers["authorization"] != "Bearer sk-test" {
        return StatusCode::UNAUTHORIZED.into_response();
    }
    Json(json!({ "object": "list", "data": [{ "id": "qwen", "max_model_len": 32_768 }] }))
        .into_response()
}

async fn respond(
    State(shared): State<Arc<Shared>>,
    headers: HeaderMap,
    Json(request): Json<Value>,
) -> Response {
    // Without this, it forgets everything at once.
    let key = request["prompt_cache_key"].as_str().unwrap();
    assert!(key.starts_with("conv_") && headers["session-id"] == key);
    // What OpenAI doesn't allow if the user's plan pays.
    for name in [
        "background",
        "conversation",
        "max_output_tokens",
        "metadata",
        "previous_response_id",
        "temperature",
        "truncation",
        "user",
    ] {
        assert!(request.get(name).is_none(), "{name} isn't allowed");
    }
    for tool in request["tools"].as_array().into_iter().flatten() {
        assert!(tool["type"] == "namespace", "{tool}");
        let group = tool["name"].as_str().unwrap_or_default();
        assert!(!RESERVED.contains(&group), "{group} is for OpenAI only");
    }
    answer(&shared, request)
}

async fn respond_plainly(
    State(shared): State<Arc<Shared>>,
    Json(request): Json<Value>,
) -> Response {
    for tool in request["tools"].as_array().into_iter().flatten() {
        assert!(
            tool["type"] == "function" && tool["name"].is_string(),
            "{tool}"
        );
    }
    answer(&shared, request)
}

fn answer(shared: &Shared, request: Value) -> Response {
    assert_eq!(
        (&request["store"], &request["stream"]),
        (&json!(false), &json!(true))
    );
    let input = request["input"].as_array().unwrap();
    assert!(
        input
            .iter()
            .all(|item| item["role"] != "system" && item.get("id").is_none())
    );
    let ids = |kind: &str| -> Vec<_> {
        let items = input.iter().filter(|item| item["type"] == kind);
        items.map(|item| item["call_id"].to_string()).collect()
    };
    assert_eq!(ids("function_call"), ids("function_call_output"));
    // A thought only comes back with what the model did right after it.
    for (at, item) in input.iter().enumerate() {
        let next = input.get(at + 1).unwrap_or(&Value::Null);
        let is_followed = ["reasoning", "function_call"]
            .contains(&next["type"].as_str().unwrap_or(""))
            || next["role"] == "assistant";
        assert!(
            item["type"] != "reasoning" || is_followed,
            "{item} before {next}"
        );
    }
    // And it's only sealed for whoever asks for that.
    let wanted = request["include"].as_array();
    let is_sealed = wanted.is_some_and(|all| all.contains(&json!("reasoning.encrypted_content")));
    shared.asked.lock().unwrap().push(request);
    let script = shared.script.lock().unwrap().pop_front();
    let mut items = script.unwrap_or_else(|| vec![says("Okay.")]);
    for item in items.iter_mut().filter(|_| !is_sealed) {
        if let Some(thought) = item.as_object_mut() {
            thought.remove("encrypted_content");
        }
    }
    if let Some(code) = items.first().and_then(|item| item["code"].as_str()) {
        let error = json!({ "error": { "code": code, "message": "No." } });
        let wait = items[0]["wait"].as_i64();
        let wait = wait.map(|seconds| [(RETRY_AFTER, seconds.to_string())]);
        return (StatusCode::BAD_REQUEST, wait, Json(error)).into_response();
    }
    let is_stuck = items.iter().any(|item| item["stuck"] == true);
    let events = stream::iter([Ok::<_, io::Error>(events(items, shared))]);
    let body = match is_stuck {
        true => Body::from_stream(events.chain(stream::pending())),
        false => Body::from_stream(events),
    };
    ([(CONTENT_TYPE, "text/event-stream")], body).into_response()
}

/// The events that make up an answer.
fn events(items: Vec<Value>, shared: &Shared) -> String {
    let mut events = Vec::new();
    let mut tell = |kind: &str, mut event: Value| {
        event["type"] = json!(kind);
        events.push(format!("event: {kind}\ndata: {event}\n\n"));
    };
    let count = shared.asked.lock().unwrap().len();
    for (index, mut item) in items.into_iter().enumerate() {
        if item == breaks_off() {
            return events.concat();
        }
        item["id"] = json!(format!("theirs_{index}"));
        if item["type"] == "function_call" && item["call_id"].is_null() {
            item["call_id"] = json!(format!("call_{count}_{index}"));
        }
        let mut begun = item.clone();
        for name in ["content", "summary"]
            .into_iter()
            .filter(|name| item[*name].is_array())
        {
            begun[name] = json!([]);
        }
        tell(
            "response.output_item.added",
            json!({ "output_index": index, "item": begun }),
        );
        let (kind, text) = match item["type"].as_str().unwrap() {
            "message" => ("response.output_text.delta", &item["content"][0]["text"]),
            "reasoning" => (
                "response.reasoning_summary_text.delta",
                &item["summary"][0]["text"],
            ),
            _ => ("response.function_call_arguments.delta", &item["arguments"]),
        };
        for delta in text.as_str().unwrap_or_default().split_inclusive(' ') {
            tell(kind, json!({ "output_index": index, "delta": delta }));
        }
        if item["stuck"] == true || item["cut"] == true {
            return events.concat();
        }
        tell(
            "response.output_item.done",
            json!({ "output_index": index, "item": item }),
        );
    }
    let usage = json!({ "input_tokens": 100, "output_tokens": 20, "total_tokens": 120 });
    tell(
        "response.completed",
        json!({ "response": { "status": "completed", "usage": usage } }),
    );
    events.concat()
}
