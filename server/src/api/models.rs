//! `/v1/models`. To a client, every agent looks like a model. What people call it, and all else that
//! a client needs to show it, is there too, so no client has to know any agent by name.

use std::sync::Arc;

use axum::{
    Extension, Json,
    extract::State,
    http::{HeaderMap, header::ACCEPT_LANGUAGE},
};
use serde::Deserialize;
use serde_json::{Value, json};

use super::{
    Result,
    auth::Caller,
    error::Error,
    extract::{Body, Path, Query},
};
use crate::{
    keys::scope::{Area, Level},
    objects::Invalid,
    personal::{self, Personal},
    working::{Working, agent::About},
};

#[derive(Deserialize)]
pub struct Details {
    workspace: Option<String>,
    /// What to add, because it takes longer to find out. OpenAI's SDKs write it as a list.
    #[serde(alias = "include[]")]
    include: Option<String>,
    /// The time that a calendar shows, in Unix time: from here, and until before that.
    from: Option<i64>,
    to: Option<i64>,
    /// The client shows a notification when the Personal Agent speaks up. While one does that, the
    /// computer itself shows none.
    #[serde(default)]
    notifies: bool,
}

impl Details {
    /// The longest time that a calendar can ask for at once, in seconds.
    const LONGEST: i64 = 100 * 24 * 60 * 60;

    /// The time that it shows, if the client has a calendar.
    fn period(&self) -> Result<Option<(i64, i64)>, Invalid> {
        match (self.from, self.to) {
            (None, None) => Ok(None),
            (Some(from), Some(to)) if (1..=Self::LONGEST).contains(&to.saturating_sub(from)) => {
                Ok(Some((from, to)))
            }
            _ => {
                let message = "This goes together with 'to', which comes later, by up to 100 days.";
                Err(Invalid::new("from", message))
            }
        }
    }
}

/// The agents this computer has.
pub async fn list(State(working): State<Arc<Working>>) -> Json<Value> {
    let models: Vec<_> = working.agents().into_iter().map(model).collect();
    Json(json!({ "object": "list", "data": models }))
}

/// Also says where it worked before, or its sessions in a `workspace`, or what `include` asks for. The
/// Personal Agent has all that the user can change, and when it wakes up between `from` and `to`.
pub async fn retrieve(
    State(working): State<Arc<Working>>,
    State(personal): State<Arc<Personal>>,
    Extension(caller): Extension<Caller>,
    headers: HeaderMap,
    Path(id): Path<String>,
    Query(query): Query<Details>,
) -> Result<Json<Value>> {
    let Some(about) = working.agents().into_iter().find(|about| about.id == id) else {
        let message = format!("There is no agent called '{id}' on this computer.");
        return Err(Error::not_found(message));
    };
    let mut model = model(about);
    if id == personal::ID {
        // Which language to speak, and that the computer needn't show notifications, is said by a
        // client that takes part. One that only looks changes nothing.
        if caller.scopes.allow(Area::Agents, Level::Write) {
            let language = headers.get(ACCEPT_LANGUAGE).and_then(|it| it.to_str().ok());
            personal.is_seen(language, query.notifies);
        }
        let mut shown = personal.view()?;
        if let Some((from, to)) = query.period()? {
            for (id, times) in personal.times(from, to)? {
                shown["automations"][id]["times"] = json!(times);
            }
        }
        return Ok(Json(with(model, shown)));
    }
    match (query.include.as_deref(), query.workspace) {
        (Some("models"), _) => model["models"] = json!(working.models(&id).await?),
        (Some("quota"), _) => model["quota"] = json!(working.quota(&id).await?),
        (Some(_), _) => {
            let message = "What to include is either 'models' or 'quota'.";
            return Err(Invalid::new("include", message).into());
        }
        (None, None) => model["workspaces"] = json!(working.workspaces(&id).await),
        (None, Some(folder)) => {
            model["sessions"] = json!(working.sessions_in(&id, &folder).await?);
        }
    }
    Ok(Json(model))
}

/// `POST /v1/models/{model}`: change something about the Personal Agent. The body has only what
/// should be different, as in RFC 7396: its `settings`, or its `automations` by ID.
pub async fn update(
    State(working): State<Arc<Working>>,
    State(personal): State<Arc<Personal>>,
    Path(id): Path<String>,
    Body(patch): Body<Value>,
) -> Result<Json<Value>> {
    if id != personal::ID {
        let message = "Only the Personal Agent has settings here. Others keep their own.";
        return Err(Invalid::new("model", message).into());
    }
    personal.change(patch)?;
    // If it was asleep, it may have something to do now.
    working.open(&personal.home()?)?;
    let agents = working.agents();
    let about = agents.iter().find(|about| about.id == id);
    let model = about.map(|about| model(about)).unwrap_or_default();
    Ok(Json(with(model, personal.view()?)))
}

fn with(mut model: Value, more: Value) -> Value {
    if let (Some(model), Value::Object(mut more)) = (model.as_object_mut(), more) {
        model.append(&mut more);
    }
    model
}

fn model(about: &About) -> Value {
    let mut model = json!(about);
    model["object"] = json!("model");
    model["created"] = json!(0);
    model
}
