//! `/v1/files`, as OpenAI defines it, plus one addition: a file also says where it is, because
//! agents and people open it there.

use std::sync::Arc;

use axum::{
    Json,
    extract::{Multipart, Request, State, multipart::MultipartRejection},
    response::Response,
};
use serde_json::{Value, json};
use tokio::{fs, io::AsyncWriteExt, task::spawn_blocking};

use super::{
    Result,
    error::Error,
    extract::{Path, Query},
    files,
    paging::{self, List, Paging},
};
use crate::{
    objects::Invalid,
    store::Listing,
    working::{Working, uploads::File},
};

/// Takes `file` and `purpose`, as a form. The file can be as large as at OpenAI.
pub async fn create(
    State(working): State<Arc<Working>>,
    form: Result<Multipart, MultipartRejection>,
) -> Result<Json<Value>> {
    let invalid = |message: String| Error::from(Invalid::new("file", message));
    let mut form = form.map_err(|rejection| invalid(rejection.body_text()))?;
    let uploads = working.uploads();
    let (mut purpose, mut file) = (None, None);
    while let Some(mut field) = form
        .next_field()
        .await
        .map_err(|e| invalid(e.body_text()))?
    {
        match field.name() {
            Some("purpose") => {
                purpose = Some(field.text().await.map_err(|e| invalid(e.body_text()))?);
            }
            Some("file") => {
                let name = field.file_name().unwrap_or("File").to_owned();
                let incoming = uploads.incoming()?;
                let writing = fs::File::create(incoming.path()).await;
                let mut writing = files::writer(writing.map_err(anyhow::Error::from)?);
                while let Some(part) = field.chunk().await.map_err(|e| invalid(e.body_text()))? {
                    writing
                        .write_all(&part)
                        .await
                        .map_err(anyhow::Error::from)?;
                }
                writing.flush().await.map_err(anyhow::Error::from)?;
                file = Some((incoming, name));
            }
            _ => {}
        }
    }
    let (incoming, name) = file.ok_or_else(|| invalid("Send the file as 'file'.".into()))?;
    let purpose = purpose
        .as_deref()
        .map(str::trim)
        .filter(|it| !it.is_empty());
    let purpose = purpose.ok_or_else(|| {
        Invalid::new(
            "purpose",
            "Say what it's for in 'purpose', such as 'user_data'.",
        )
    })?;
    let (all, incoming) = (working.clone(), Arc::new(incoming));
    let same = incoming.clone();
    let shared = spawn_blocking(move || all.uploads().share(&same)).await;
    shared.map_err(anyhow::Error::from)?;
    Ok(Json(uploads.keep(&incoming, &name, purpose)?.object()))
}

pub async fn list(
    State(working): State<Arc<Working>>,
    Query(paging): Query<Paging>,
) -> Result<Json<List<Value>>> {
    let files = working.uploads().list(&paging.up_to(1_000)?)?;
    paging::list(files.map(|Listing { data, has_more }| Listing {
        data: data.iter().map(File::object).collect::<Vec<_>>(),
        has_more,
    }))
}

pub async fn retrieve(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    Ok(Json(find(&working, &id)?.object()))
}

pub async fn content(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
    request: Request,
) -> Result<Response> {
    files::read(&find(&working, &id)?.path, request).await
}

pub async fn delete(
    State(working): State<Arc<Working>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    if !working.uploads().delete(&id)? {
        return Err(missing(&id));
    }
    Ok(Json(json!({ "id": id, "object": "file", "deleted": true })))
}

fn find(working: &Working, id: &str) -> Result<File> {
    working.uploads().find(id)?.ok_or_else(|| missing(id))
}

fn missing(id: &str) -> Error {
    Error::not_found(format!("There's no file '{id}'. It may have been deleted."))
}
