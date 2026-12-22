//! What OpenCode remembers: its sessions, and what was said in them. It tells that without opening a
//! session, so this also works while another OpenCode is busy in there.

use std::path::{Path, PathBuf};

use anyhow::Result;
use serde_json::Value;
use tokio::time::timeout;

use super::{
    ABOUT, info, list, message,
    reader::Reader,
    server::{Http, Refusal, Server, WAIT},
    text,
};
use crate::{
    objects::{Item, Response, Status},
    working::{
        agent::{Past, Step},
        live::Live,
        writer::Writer,
    },
};

/// How many sessions to look at, and how many of a folder to list.
const ALL: usize = 500;
const RECENT: usize = 50;

/// How many messages of a session to read.
const ENOUGH: usize = 800;

/// The folders of its sessions, newest first.
pub async fn workspaces(program: &Path) -> Result<Vec<PathBuf>> {
    let mut folders = Vec::new();
    for session in all(program).await? {
        let folder = PathBuf::from(text(&session["directory"]));
        if !folders.contains(&folder) {
            folders.push(folder);
        }
    }
    Ok(folders)
}

/// The newest sessions in a folder.
pub async fn sessions(program: &Path, folder: &Path) -> Result<Vec<Past>> {
    let folder = folder.canonicalize().unwrap_or_else(|_| folder.into());
    let all = all(program).await?.into_iter();
    let here = all.filter(|session| Path::new(&text(&session["directory"])) == folder);
    let past = here.filter_map(|session| {
        let updated_at = session["time"]["updated"].as_i64()? / 1000;
        Past::new(text(&session["id"]), session["title"].as_str()?, updated_at)
    });
    Ok(past.take(RECENT).collect())
}

/// The sessions in all folders, newest first, without those of helpers.
async fn all(program: &Path) -> Result<Vec<Value>> {
    let server = Server::visit(program).await?;
    let path = format!("/experimental/session?roots=true&limit={ALL}");
    let sessions = timeout(WAIT, server.http.get(&path)).await;
    server.leave();
    Ok(list(&sessions??).cloned().collect())
}

/// What was said in a session, oldest first, or only what came before the message `until`.
pub async fn read(program: &Path, session: &str, until: Option<&str>) -> Result<Vec<Item>> {
    let server = Server::visit(program).await?;
    let look = async {
        let http = &server.http;
        let (messages, settings) = tokio::try_join!(messages(http, session), http.get("/config"))?;
        // Looking at the commands starts the user's servers, so only do that if it can matter.
        let commands = match messages.iter().any(message::is_long) {
            true => http.get("/command").await?,
            false => Value::Null,
        };
        Ok((messages, settings, commands))
    };
    let found = timeout(WAIT, look).await;
    server.leave();
    let (mut messages, settings, commands): (Vec<_>, _, _) = match found? {
        Err(refusal) if Refusal::is_lost(&refusal) => return Ok(Vec::new()),
        found => found?,
    };
    if let Some(end) = until.and_then(|message| find(&messages, message)) {
        messages.truncate(end);
    }
    let reader = Reader::new(info::prefixes(&settings));
    Ok(items(reader, &messages, &commands))
}

/// The messages of a session, oldest first.
pub async fn messages(http: &Http, session: &str) -> Result<Vec<Value>, Refusal> {
    let path = format!("/session/{session}");
    let messages = format!("{path}/message?limit={ENOUGH}");
    let (session, messages) = tokio::try_join!(http.get(&path), http.get(&messages))?;
    let mut messages: Vec<_> = list(&messages).cloned().collect();
    // The user went back in a terminal. What came after that is still there, but it doesn't count.
    let end = session["revert"]["messageID"].as_str();
    if let Some(end) = end.and_then(|message| find(&messages, message)) {
        messages.truncate(end);
    }
    Ok(messages)
}

/// The place of a message.
pub fn find(messages: &[Value], message: &str) -> Option<usize> {
    let mut messages = messages.iter();
    messages.position(|one| one["info"]["id"] == message)
}

fn items(mut reader: Reader, messages: &[Value], commands: &Value) -> Vec<Item> {
    let mut writer = Writer::new(Response::new("", ABOUT.id, ""), Live::new("", ""));
    for message in messages {
        let info = &message["info"];
        if info["role"] == "user"
            && let Some(message) = message::read(message, commands)
        {
            writer.add_item(message);
        }
        reader.begin(info);
        let mut steps: Vec<_> = list(&message["parts"])
            .flat_map(|part| reader.read(part))
            .collect();
        steps.extend(reader.finish(info));
        // Unless the user stopped it, that's all that is left of a turn that didn't work out.
        let error = &info["error"];
        if let Some(delta) = error["data"]["message"].as_str()
            && error["name"] != "MessageAbortedError"
        {
            let id = format!("error-{}", text(&info["id"]));
            let delta = delta.to_owned();
            let done = Step::TextDone { id: id.clone() };
            steps.extend([Step::Text { id, delta }, done]);
        }
        for step in steps {
            writer.write(step);
        }
    }
    writer.end(Status::Completed);
    let items = writer.response.output.into_iter();
    items.map(Item::stored).collect()
}
