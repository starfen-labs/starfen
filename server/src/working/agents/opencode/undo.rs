//! Puts files back the way they were. OpenCode keeps a copy of them from before each of its steps,
//! but only in a Git repository, and only of what is in its folder.

use std::path::Path;

use anyhow::{Context, Result, bail};
use serde_json::{Value, json};

use super::{
    history::{Said, find},
    list,
    server::Http,
    text,
};

/// Put back what it changed since a message, and tell which files that are. With `only_look`, just
/// tell.
pub async fn undo(
    http: &Http,
    session: &str,
    message: &str,
    only_look: bool,
) -> Result<Vec<String>> {
    let said = Said::all(http, session).await?;
    let place = find(&said.messages, message).context("That message is no longer there.")?;
    let since = &said.messages[place..];
    let asked: Vec<_> = since.iter().filter(|one| is_user(one)).collect();
    let newest = asked.last().context("That message is no longer there.")?;
    let path = format!(
        "/api/session/{session}/diff?from={message}&to={}",
        text(&newest["id"])
    );
    let changes = http.get(&path).await?;
    let root = root(&said.folder);
    let files = list(&changes).map(|change| root.join(text(&change["file"])));
    let files = files.map(|file| file.to_string_lossy().into_owned());
    let files: Vec<_> = files.collect();
    if files.is_empty() && since.iter().any(has_changed) {
        bail!("OpenCode can only put files back that are in its folder, in a Git repository.");
    }
    if only_look || files.is_empty() {
        return Ok(files);
    }
    // It would also forget what was said since then. That's not what the user wants here, so let
    // that happen to a copy.
    let copy = text(&http.copy(session, None).await?["id"]);
    let put_back = async {
        let said = Said::all(http, &copy).await?;
        let mut same = said.messages.iter().rev().filter(|one| is_user(one));
        let message = same.nth(asked.len() - 1);
        let message = message.context("The copy isn't complete.")?;
        let message = json!({ "messageID": message["id"], "files": true });
        let path = format!("/api/session/{copy}/revert/stage");
        anyhow::Ok(http.post(&path, message).await?)
    };
    let done = put_back.await;
    http.delete(&format!("/api/session/{copy}")).await?;
    done?;
    Ok(files)
}

fn is_user(message: &Value) -> bool {
    message["type"] == "user"
}

/// The folder that OpenCode counts from: the one with the whole repository.
fn root(folder: &Path) -> &Path {
    let mut folders = folder.ancestors();
    let root = folders.find(|folder| folder.join(".git").exists());
    root.unwrap_or(folder)
}

/// Whether a message changed a file.
fn has_changed(message: &Value) -> bool {
    let tools = ["edit", "write", "patch", "apply_patch"];
    list(&message["content"]).any(|part| {
        let is_edit = tools.iter().any(|tool| part["name"] == *tool);
        is_edit && part["state"]["status"] == "completed"
    })
}
