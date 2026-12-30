//! `/v1/skills`: what the Personal Agent knows how to do, as OpenAI defines it. Each is a folder on
//! this computer, so there's only one version of it, but it can be put away for a while.

use std::sync::Arc;

use axum::{
    Json,
    extract::{
        Multipart, State,
        multipart::{MultipartError, MultipartRejection},
    },
    http::header::CONTENT_TYPE,
    response::{IntoResponse, Response},
};
use serde::Deserialize;
use serde_json::{Value, json};

use super::{
    Result,
    error::Error,
    extract::{Body, Path, Query},
    paging::{self, List, Paging},
};
use crate::{
    objects::Invalid,
    personal::{Bundle, Personal},
};

const ZIP: &str = "application/zip";

#[derive(Deserialize)]
pub struct Which {
    /// Those that were put away, in place of those that the agent has.
    #[serde(default)]
    put_away: bool,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Change {
    put_away: bool,
}

/// Without what they say: that's asked for one by one.
pub async fn list(
    State(personal): State<Arc<Personal>>,
    Query(which): Query<Which>,
    Query(paging): Query<Paging>,
) -> Result<Json<List<Value>>> {
    let all = personal.list_skills(which.put_away)?;
    let page = paging.up_to(1_000)?;
    paging::list(page.of(&all, |one| one["id"].as_str().unwrap_or_default()))
}

/// Takes a form with `files[]`, each with its path as its name, such as `packing/SKILL.md`, or with
/// all of them in one zip, as `files`.
pub async fn create(
    State(personal): State<Arc<Personal>>,
    form: Result<Multipart, MultipartRejection>,
) -> Result<Json<Value>> {
    let invalid = |message: String| Error::from(Invalid::new("files", message));
    let mut form = form.map_err(|rejection| invalid(rejection.body_text()))?;
    let (mut sent, mut are_packed) = (Vec::new(), true);
    let broken = |error: MultipartError| invalid(error.body_text());
    while let Some(field) = form.next_field().await.map_err(broken)? {
        if !matches!(field.name(), Some("files" | "files[]")) {
            continue;
        }
        let path = field.file_name().unwrap_or_default().to_owned();
        let is_zip = field.content_type() == Some(ZIP) || path.ends_with(".zip");
        are_packed &= is_zip && !path.contains('/');
        sent.push((path, field.bytes().await.map_err(broken)?.into()));
    }
    let bundle = match (are_packed, sent.len()) {
        (true, 1) => Bundle::unpack(sent.remove(0).1)?,
        _ => Bundle::new(sent)?,
    };
    show(&personal, &personal.add_skill(&bundle)?)
}

pub async fn retrieve(
    State(personal): State<Arc<Personal>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    show(&personal, &id)
}

/// Put a skill away, or bring it back. It has another ID after that.
pub async fn update(
    State(personal): State<Arc<Personal>>,
    Path(id): Path<String>,
    Body(change): Body<Change>,
) -> Result<Json<Value>> {
    let moved = match change.put_away {
        true => personal.put_skill_away(&id)?,
        false => personal.bring_skill_back(&id)?,
    };
    show(&personal, &moved.unwrap_or(id))
}

/// Delete a skill for good, once it was put away.
pub async fn delete(
    State(personal): State<Arc<Personal>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    if !personal.delete_skill(&id)? {
        return Err(missing(&id));
    }
    Ok(Json(
        json!({ "id": id, "object": "skill.deleted", "deleted": true }),
    ))
}

/// All of its files, in a zip.
pub async fn content(
    State(personal): State<Arc<Personal>>,
    Path(id): Path<String>,
) -> Result<Response> {
    let zip = personal.pack_skill(&id)?.ok_or_else(|| missing(&id))?;
    Ok(([(CONTENT_TYPE, ZIP)], zip).into_response())
}

fn show(personal: &Personal, id: &str) -> Result<Json<Value>> {
    Ok(Json(personal.show_skill(id)?.ok_or_else(|| missing(id))?))
}

fn missing(id: &str) -> Error {
    Error::not_found(format!("There's no skill '{id}'."))
}
