//! `/v1/introduction`: how the Personal Agent gets to know the user at once, from what other agents
//! on this computer know about them. OpenAI's API has no place for this.

use std::{convert::Infallible, sync::Arc};

use axum::{
    Extension, Json,
    extract::State,
    http::{HeaderMap, header::ACCEPT_LANGUAGE},
    response::{
        IntoResponse, Response,
        sse::{Event, KeepAlive, Sse},
    },
};
use futures_util::stream;
use serde::Deserialize;
use serde_json::{Value, json};
use tokio::{
    sync::mpsc::{UnboundedReceiver, unbounded_channel},
    task::JoinHandle,
};

use super::{
    Error, Result,
    auth::Caller,
    extract::{Body, Query},
};
use crate::{
    keys::scope::{self, Area, Level},
    objects::Invalid,
    personal::{Line, News, Personal, providers::Trouble},
    working::Working,
};

#[derive(Deserialize)]
pub struct Look {
    /// The client introduces the user now, so the agent doesn't say hello before that's over.
    #[serde(default)]
    begins: bool,
    /// Also as `include[]`, the way OpenAI's clients write it.
    #[serde(alias = "include[]")]
    include: Option<String>,
}

/// Whether they know each other. With `include=agents`, which looks at every program, also which
/// ones there are, whether the user is signed in there, and what each knows about them.
pub async fn retrieve(
    State(personal): State<Arc<Personal>>,
    Extension(caller): Extension<Caller>,
    Query(look): Query<Look>,
) -> Result<Json<Value>> {
    if look.begins {
        // Who can't introduce the user holds up nothing, and is told so before it shows them how.
        if !caller.scopes.allow(Area::Settings, Level::Manage) {
            return Err(Error::scope(&scope::written(Area::Settings, Level::Manage)));
        }
        personal.hold_back();
    }
    match look.include.as_deref() {
        None => Ok(Json(personal.introduced()?)),
        Some("agents") => Ok(Json(personal.introduction().await?)),
        Some(_) => {
            let message = "What to include can only be 'agents'.";
            Err(Invalid::new("include", message).into())
        }
    }
}

#[derive(Deserialize)]
pub struct Read {
    /// The IDs of what the user lets it read.
    sources: Vec<String>,
}

/// Read that, and sum it up. The user waits for it, so each thing comes as an event as soon as it's
/// known. Nothing is kept. If the client leaves, that's the end of it.
pub async fn create(
    State(personal): State<Arc<Personal>>,
    headers: HeaderMap,
    Body(read): Body<Read>,
) -> Response {
    let language = headers.get(ACCEPT_LANGUAGE).and_then(|it| it.to_str().ok());
    personal.is_seen(language, false);
    personal.hold_back();
    let (report, news) = unbounded_channel();
    let work = tokio::spawn(async move { personal.get_to_know(&read.sources, &report).await });
    let events = stream::unfold(Some(Work { news, work }), async |work| {
        let mut work = work?;
        let (event, work) = match work.news.recv().await {
            Some(news) => (show(news), Some(work)),
            None => (work.ends().await, None),
        };
        let kind = event["type"].as_str().unwrap_or_default();
        let event = Event::default().event(kind).data(event.to_string());
        Some((Ok::<_, Infallible>(event), work))
    });
    let events = Sse::new(events).keep_alive(KeepAlive::default());
    events.into_response()
}

/// It ends with the connection.
struct Work {
    news: UnboundedReceiver<News>,
    work: JoinHandle<Result<(), Trouble>>,
}

impl Work {
    async fn ends(&mut self) -> Value {
        let result = (&mut self.work).await;
        let message = match result {
            Ok(Ok(())) => return json!({ "type": "introduction.completed" }),
            Ok(Err(trouble)) => trouble.to_string(),
            Err(_) => "Something went wrong on the server.".into(),
        };
        json!({ "type": "introduction.failed", "error": { "message": message } })
    }
}

impl Drop for Work {
    fn drop(&mut self) {
        self.work.abort();
    }
}

fn show(news: News) -> Value {
    match news {
        News::Read(agent) => json!({ "type": "introduction.read", "agent": agent }),
        News::Thinks(model) => json!({ "type": "introduction.thinking", "model": model }),
        News::Found(line) => json!({ "type": "introduction.line", "line": line }),
    }
}

#[derive(Deserialize)]
pub struct Keep {
    lines: Vec<Line>,
}

/// These are right, says the user, so the agent writes them down and says hello. With none at all,
/// it begins without knowing anything.
pub async fn keep(
    State(working): State<Arc<Working>>,
    State(personal): State<Arc<Personal>>,
    Body(keep): Body<Keep>,
) -> Result<Json<Value>> {
    personal.introduce(&keep.lines)?;
    working.open(&personal.home()?)?;
    Ok(Json(personal.introduced()?))
}
