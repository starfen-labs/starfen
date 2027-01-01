//! `/v1/computers`: virtual machines on the server's computer, and `/v1/images`: what they begin
//! with. OpenAI has containers instead, which have no screen. So these look alike, but not more.

use std::{future::Future, sync::Arc};

use axum::{
    Extension, Json,
    extract::{
        State,
        ws::{Message, WebSocket, WebSocketUpgrade},
    },
    http::header::{CACHE_CONTROL, CONTENT_TYPE},
    response::{IntoResponse, Response},
};
use serde::Deserialize;
use serde_json::{Value, json};
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::UnixStream,
    sync::watch,
};
use tracing::debug;

use super::{
    Result,
    auth::{Caller, PLAIN},
    error::Error,
    extract::{Body, Path},
};
use crate::{
    computers::{Computer, Computers, Folder, Gate, Hand, Shape, screen::Act},
    keys::{
        Keys,
        scope::{self, Area, Level},
    },
    objects::Invalid,
    personal::{self, Personal},
    working::Working,
};

pub async fn images(State(computers): State<Arc<Computers>>) -> Json<Value> {
    Json(json!({ "object": "list", "data": computers.images() }))
}

pub async fn list(State(computers): State<Arc<Computers>>) -> Json<Value> {
    let all = computers.all();
    let all: Vec<_> = all.iter().map(|one| computers.show(one)).collect();
    Json(json!({ "object": "list", "data": all }))
}

#[derive(Deserialize)]
pub struct New {
    name: Option<String>,
    /// The ID of an image, or the address of another one.
    image: Option<String>,
    /// What should be different from what new ones get: `cpus`, `memory_gb`, or `disk_gb`.
    size: Option<Value>,
    /// Whose own it is from then on: `personal`. Without that, it's nobody's, and no agent uses it.
    agent: Option<String>,
}

/// Make a computer and start it. This answers at once, and the computer tells how far it is.
pub async fn create(
    State(computers): State<Arc<Computers>>,
    State(personal): State<Arc<Personal>>,
    Extension(caller): Extension<Caller>,
    Body(new): Body<New>,
) -> Result<Json<Value>> {
    let (name, image) = (new.name.as_deref(), new.image.as_deref());
    let computer = match new.agent.as_deref() {
        None => computers.create(name, image, new.size)?,
        Some(personal::ID) => {
            // Which one is its own is one of its settings, so this takes what changing those takes.
            if !caller.scopes.allow(Area::Settings, Level::Manage) {
                return Err(Error::scope(&scope::written(Area::Settings, Level::Manage)));
            }
            personal.make_computer(name, image, new.size)?
        }
        Some(other) => {
            let message = format!("'{other}' can't have a computer. Only `personal` can.");
            return Err(Invalid::new("agent", message).into());
        }
    };
    Ok(Json(computers.show(&computer)))
}

pub async fn retrieve(
    State(computers): State<Arc<Computers>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    let computer = find(&computers, &id)?;
    Ok(Json(computers.show(&computer)))
}

#[derive(Deserialize)]
pub struct Change {
    name: Option<String>,
    /// Only what should be different. It is, once the computer starts again.
    size: Option<Value>,
    /// All folders of this computer that it should see. It does, once it starts again.
    folders: Option<Vec<Shown>>,
}

#[derive(Deserialize)]
pub struct Shown {
    path: String,
    /// Whether it may change what's in there.
    #[serde(default)]
    writable: bool,
}

pub async fn update(
    State(computers): State<Arc<Computers>>,
    State(working): State<Arc<Working>>,
    Extension(caller): Extension<Caller>,
    Path(id): Path<String>,
    Body(change): Body<Change>,
) -> Result<Json<Value>> {
    // A computer can read what it's shown, and change it if it may. So who shows it a folder of
    // this computer decides about the files here, and not only about computers.
    if change.folders.is_some() && !caller.scopes.allow(Area::Host, Level::Manage) {
        return Err(Error::scope(&scope::written(Area::Host, Level::Manage)));
    }
    let computer = find(&computers, &id)?;
    if let Some(folders) = change.folders {
        let folders = folders.into_iter().map(|one| {
            let path = working.folder_to_show(&one.path)?;
            Ok(Folder {
                path,
                writable: one.writable,
            })
        });
        let folders = folders.collect::<Result<_, Invalid>>()?;
        computers.show_folders(&computer, folders)?;
    }
    if let Some(size) = change.size {
        computers.resize(&computer, size)?;
    }
    if let Some(name) = change.name {
        computers.rename(&computer, &name)?;
    }
    Ok(Json(computers.show(&computer)))
}

#[derive(Deserialize)]
pub struct Back {
    /// When the copy was taken, as in its `backups`.
    backup: i64,
}

/// Put a copy of its disk back. It has to be off. What's on it now is copied first.
pub async fn restore(
    State(computers): State<Arc<Computers>>,
    Path(id): Path<String>,
    Body(back): Body<Back>,
) -> Result<Json<Value>> {
    let computer = find(&computers, &id)?;
    computers.restore(&computer, back.backup)?;
    Ok(Json(computers.show(&computer)))
}

/// Take it away, with all that's in it.
pub async fn delete(
    State(computers): State<Arc<Computers>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    computers.remove(&find(&computers, &id)?)?;
    Ok(Json(
        json!({ "id": id, "object": "computer.deleted", "deleted": true }),
    ))
}

pub async fn start(
    State(computers): State<Arc<Computers>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    let computer = find(&computers, &id)?;
    computers.start(&computer)?;
    Ok(Json(computers.show(&computer)))
}

pub async fn stop(
    State(computers): State<Arc<Computers>>,
    Path(id): Path<String>,
) -> Result<Json<Value>> {
    let computer = find(&computers, &id)?;
    computers.stop(&computer)?;
    Ok(Json(computers.show(&computer)))
}

#[derive(Deserialize)]
pub struct Turn {
    by: Hand,
}

/// Say whose turn it is. If it's the user's, the agent waits.
pub async fn control(
    State(computers): State<Arc<Computers>>,
    Path(id): Path<String>,
    Body(turn): Body<Turn>,
) -> Result<Json<Value>> {
    let computer = find(&computers, &id)?;
    computer.give(turn.by);
    Ok(Json(computers.show(&computer)))
}

#[derive(Deserialize)]
pub struct Acts {
    actions: Vec<Act>,
}

/// Do something on the screen for the user. The actions are the same as in OpenAI's own tool for
/// computers. Text can be in any language, which a keyboard alone can't do.
pub async fn act(
    State(computers): State<Arc<Computers>>,
    Path(id): Path<String>,
    Body(acts): Body<Acts>,
) -> Result<Json<Value>> {
    let computer = find(&computers, &id)?;
    let acted = computers.act_for_user(&computer, &acts.actions).await;
    match acted.map_err(no_screen)? {
        true => Ok(Json(computers.show(&computer))),
        false => Err(Error::conflict("It's the agent's turn. Take over first.")),
    }
}

/// What's on the screen now, as a PNG.
pub async fn picture(
    State(computers): State<Arc<Computers>>,
    Path(id): Path<String>,
) -> Result<Response> {
    let computer = find(&computers, &id)?;
    let picture = computers.look(&computer).await.map_err(no_screen)?;
    Ok((
        [(CONTENT_TYPE, "image/png"), (CACHE_CONTROL, "no-store")],
        picture,
    )
        .into_response())
}

/// The screen itself, live. It speaks VNC over a WebSocket, so clients such as noVNC can show it. A
/// text is a [`Shape`] that it should have in the user's turn, or `null` if it should be as it is.
pub async fn screen(
    State(computers): State<Arc<Computers>>,
    State(keys): State<Arc<Keys>>,
    Extension(caller): Extension<Caller>,
    Path(id): Path<String>,
    client: WebSocketUpgrade,
) -> Result<Response> {
    let computer = find(&computers, &id)?;
    let screen = computers.connect(&computer).await.map_err(no_screen)?;
    let client = client.protocols([PLAIN]);
    Ok(client.on_upgrade(async move |client| {
        // A device that isn't let in anymore stops watching too.
        let gone = async {
            match &caller.key {
                Some(key) => keys.gone(key).await,
                None => std::future::pending().await,
            }
        };
        let (wish, wishes) = watch::channel(None);
        tokio::spawn({
            let computer = computer.clone();
            async move { computers.follow(&computer, wishes).await }
        });
        if let Err(error) = show(client, &computer, screen, wish, gone).await {
            debug!("someone stopped watching {}: {error:#}", computer.id);
        }
    }))
}

/// Keep going until either side is gone, or `gone` ends.
async fn show(
    mut client: WebSocket,
    computer: &Arc<Computer>,
    mut screen: UnixStream,
    wish: watch::Sender<Option<Shape>>,
    gone: impl Future<Output = ()>,
) -> anyhow::Result<()> {
    let _someone = computer.watch();
    let (mut hands, mut gate) = (computer.hands(), Gate::default());
    let mut pixels = vec![0; 1 << 18];
    tokio::pin!(gone);
    loop {
        tokio::select! {
            () = &mut gone => return Ok(()),
            size = screen.read(&mut pixels) => match size? {
                0 => return Ok(()),
                size => {
                    let pixels = pixels[..size].to_vec();
                    client.send(Message::Binary(pixels.into())).await?;
                }
            },
            message = client.recv() => match message {
                Some(Ok(Message::Text(shape))) => {
                    wish.send_replace(serde_json::from_str(&shape)?);
                }
                Some(Ok(Message::Binary(bytes))) => {
                    let passed = gate.pass(&bytes, computer.hand() == Hand::User)?;
                    if passed.is_use {
                        computer.touch();
                    }
                    screen.write_all(&passed.bytes).await?;
                }
                Some(Ok(Message::Close(_))) | None => return Ok(()),
                Some(other) => drop(other?),
            },
            changed = hands.changed() => {
                changed?;
                if *hands.borrow_and_update() != Hand::User {
                    screen.write_all(&gate.let_go()).await?;
                }
            }
        }
    }
}

fn find(computers: &Computers, id: &str) -> Result<Arc<Computer>> {
    let missing = || Error::not_found(format!("No computer found with id '{id}'."));
    computers.get(id).ok_or_else(missing)
}

fn no_screen(error: anyhow::Error) -> Error {
    Error::conflict(format!("{error:#}."))
}
