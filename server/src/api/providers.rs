//! `/v1/providers`: where the Personal Agent's models come from. OpenAI's API has no place for this.
//! Keys and tokens only ever go in here, and never come out again.

use std::{num::NonZeroU16, sync::Arc};

use axum::{
    Json,
    extract::State,
    http::{HeaderMap, header::HOST},
    response::Redirect,
};
use serde::Deserialize;
use serde_json::{Value, json};

use super::{
    Result,
    error::Error,
    extract::{Body, Path, Query},
};
use crate::personal::{Personal, providers::Callback};

/// Where OpenAI sends the user back to after signing in.
pub const CALLBACK: &str = "/auth/callback";

/// With what went wrong the last time that the user wanted to add a ChatGPT account.
pub async fn list(State(personal): State<Arc<Personal>>) -> Json<Value> {
    let (data, problem) = (personal.providers.list(), personal.providers.problem());
    Json(json!({ "object": "list", "data": data, "problem": problem }))
}

#[derive(Deserialize)]
pub struct Create {
    name: Option<String>,
    url: String,
    key: Option<String>,
    /// For a server that signed its certificate itself.
    insecure: Option<bool>,
}

/// Add an address that speaks OpenAI's Responses API, or the one of Anthropic. It has to answer with
/// a list of its models.
pub async fn create(
    State(personal): State<Arc<Personal>>,
    Body(new): Body<Create>,
) -> Result<Json<Value>> {
    let (name, key) = (new.name.unwrap_or_default(), new.key.unwrap_or_default());
    let insecure = new.insecure == Some(true);
    let id = personal
        .add_provider(&name, &new.url, &key, insecure)
        .await?;
    let mut all = personal.providers.list().into_iter();
    Ok(Json(all.find(|one| one["id"] == *id).unwrap_or_default()))
}

#[derive(Deserialize)]
pub struct Change {
    name: String,
}

/// Give a source another name. An empty one brings back the name that it had at first.
pub async fn update(
    State(personal): State<Arc<Personal>>,
    Path(id): Path<String>,
    Body(change): Body<Change>,
) -> Result<Json<Value>> {
    if personal.providers.rename(&id, &change.name)?.is_none() {
        return Err(not_found(&id));
    }
    let mut all = personal.providers.list().into_iter();
    Ok(Json(all.find(|one| one["id"] == *id).unwrap_or_default()))
}

/// Forget an address and its key, or sign out of a ChatGPT account. Once it's signed out, the
/// account goes too. `revoked` is `false` if OpenAI couldn't be told about that.
pub async fn delete(
    State(personal): State<Arc<Personal>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    let Some((is_gone, revoked)) = personal.remove_provider(&id).await? else {
        return Err(not_found(&id));
    };
    Ok(Json(json!({
        "id": id,
        "object": "provider.deleted",
        "deleted": is_gone,
        "revoked": revoked,
    })))
}

#[derive(Deserialize)]
pub struct SignIn {
    /// Sign in to an account that isn't there yet.
    another: Option<bool>,
    /// Where the client itself waits for the user to come back, on the computer with the browser. It
    /// then asks for the same address here.
    port: Option<NonZeroU16>,
}

/// Answers with the address of OpenAI's page where the user signs in to a ChatGPT account. Before
/// there's any, that's `chatgpt`.
pub async fn sign_in(
    State(personal): State<Arc<Personal>>,
    Path(id): Path<String>,
    headers: HeaderMap,
    Body(body): Body<SignIn>,
) -> Result<Json<Value>> {
    // It has to be the computer with the browser, as that sees it. Usually, it's this one.
    let host = headers.get(HOST).and_then(|host| host.to_str().ok());
    let own = || host?.rsplit_once(':')?.1.parse().ok();
    let port = body.port.map(NonZeroU16::get).or_else(own).unwrap_or(80);
    let callback = format!("http://127.0.0.1:{port}{CALLBACK}");
    let url = personal
        .providers
        .sign_in(&id, callback, body.another == Some(true))?;
    let Some(url) = url else {
        return Err(not_found(&id));
    };
    Ok(Json(json!({ "object": "provider.sign_in", "url": url })))
}

fn not_found(id: &str) -> Error {
    Error::not_found(format!("No provider found with id '{id}'."))
}

/// The user is back. If something went wrong, the list of providers says what.
pub async fn signed_in(
    State(personal): State<Arc<Personal>>,
    Query(back): Query<Callback>,
) -> Result<Redirect> {
    personal.signed_in(&back).await?;
    Ok(Redirect::to("/"))
}
