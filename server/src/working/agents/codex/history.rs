//! What Codex remembers: its threads, and what was said in them. It tells that without opening a
//! thread, so this also works while another Codex is busy in there.

use std::path::{Path, PathBuf};

use anyhow::Result;
use serde_json::{Value, json};

use super::{ABOUT, message, reader::Reader, server::Server, text, tools};
use crate::{
    objects::{Item, Response, Status},
    working::{
        agent::{Answer, Ask, Past, Step, Wants},
        live::Live,
        writer::Writer,
    },
};

/// How many turns of a thread to read, and how many at once.
const ENOUGH: usize = 400;
const PAGE: usize = 50;

/// How many threads to list.
const RECENT: usize = 50;

/// The folders of its threads, newest first.
pub async fn workspaces(program: &Path) -> Result<Vec<PathBuf>> {
    let mut folders = Vec::new();
    for thread in threads(program, json!({ "limit": 10 * RECENT })).await? {
        let folder = PathBuf::from(text(&thread["cwd"]));
        if !folders.contains(&folder) {
            folders.push(folder);
        }
    }
    Ok(folders)
}

/// The newest threads in a folder.
pub async fn sessions(program: &Path, folder: &Path) -> Result<Vec<Past>> {
    let folder = folder.canonicalize().unwrap_or_else(|_| folder.into());
    let threads = threads(program, json!({ "limit": RECENT, "cwd": folder })).await?;
    let past = |thread: &Value| {
        let title = thread["name"].as_str().or(thread["preview"].as_str())?;
        let updated_at = thread["updatedAt"].as_i64()?;
        Past::new(text(&thread["id"]), title, updated_at)
    };
    Ok(threads.iter().filter_map(past).collect())
}

async fn threads(program: &Path, mut params: Value) -> Result<Vec<Value>> {
    params["sortKey"] = json!("updated_at");
    params["useStateDbOnly"] = json!(true);
    let mut server = Server::visit(program).await?;
    let answer = server.ask("thread/list", params).await;
    server.leave();
    Ok(answer?["data"].as_array().cloned().unwrap_or_default())
}

/// What was said in a thread, oldest first, or only what came before the message `until`.
pub async fn read(program: &Path, thread: &str, until: Option<&str>) -> Result<Vec<Item>> {
    let mut server = Server::visit(program).await?;
    let turns = turns(&mut server, thread).await;
    server.leave();
    let mut turns = match turns {
        Err(error) if is_lost(&error.to_string()) => Vec::new(),
        turns => turns?,
    };
    // It can only go back to the beginning of a turn.
    if let Some(end) = until.and_then(|message| find(&turns, message)) {
        turns.truncate(end);
    }
    Ok(items(&turns))
}

/// Whether an error means that there's no such thread.
pub fn is_lost(error: &str) -> bool {
    ["not found", "no rollout"]
        .iter()
        .any(|sign| error.contains(sign))
}

/// The turns of a thread, oldest first.
pub async fn turns(server: &mut Server, thread: &str) -> Result<Vec<Value>> {
    let mut turns = Vec::new();
    let mut params = json!({
        "threadId": thread,
        "limit": PAGE,
        "sortDirection": "desc",
        "itemsView": "full",
    });
    loop {
        let mut page = server.ask("thread/turns/list", params.clone()).await?;
        if let Value::Array(page) = page["data"].take() {
            turns.extend(page);
        }
        params["cursor"] = page["nextCursor"].take();
        if params["cursor"].is_null() || turns.len() >= ENOUGH {
            break;
        }
    }
    turns.reverse();
    Ok(turns)
}

/// The place of the turn with this message.
pub fn find(turns: &[Value], message: &str) -> Option<usize> {
    turns.iter().position(|turn| {
        let mut items = turn["items"].as_array().into_iter().flatten();
        items.any(|item| item["type"] == "userMessage" && item["id"] == message)
    })
}

fn items(turns: &[Value]) -> Vec<Item> {
    let mut reader = Reader::default();
    let mut writer = Writer::new(Response::new("", ABOUT.id, ""), Live::new("", ""));
    let mut questions: Vec<Ask> = Vec::new();
    for turn in turns {
        let items = || turn["items"].as_array().into_iter().flatten();
        let review = items().find(|item| item["type"] == "enteredReviewMode");
        for item in items() {
            if item["type"] != "userMessage" {
                for step in reader.finish(item) {
                    writer.write(step);
                }
                continue;
            }
            // The user may have answered a question with that.
            if !questions.is_empty() {
                let ask = questions.remove(0);
                let answer = message::chosen(&ask, item).map_or(Answer::No(None), Answer::Chose);
                writer.write(tools::chosen(ask.call, &answer));
                if answer != Answer::No(None) {
                    continue;
                }
            }
            // For a review, it wrote that message itself.
            let message = match review {
                Some(review) => Some(message::review(item, review)),
                None => message::read(item),
            };
            if let Some(message) = message {
                writer.add_item(message);
            }
        }
        for ask in reader.asks.drain(..) {
            if ask.wants == Wants::Choice {
                questions.push(ask);
                continue;
            }
            writer.write(Step::CallDone {
                id: ask.call,
                output: String::new(),
                failed: false,
            });
        }
        // That's all that is left of a turn that didn't work out.
        if let Some(error) = turn["error"]["message"].as_str() {
            let id = format!("error-{}", text(&turn["id"]));
            writer.write(Step::Text {
                id: id.clone(),
                delta: error.into(),
            });
            writer.write(Step::TextDone { id });
        }
    }
    writer.end(Status::Completed);
    let items = writer.response.output.into_iter();
    items.map(Item::stored).collect()
}
