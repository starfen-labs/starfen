//! Puts files back the way they were. OpenCode keeps a copy of them from before each of its steps,
//! but only in a Git repository.

use std::collections::BTreeSet;

use anyhow::{Context, Result, bail};
use serde_json::{Value, json};

use super::{
    history::{find, messages},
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
    let said = messages(http, session).await?;
    let place = find(&said, message).context("That message is no longer there.")?;
    let parts = || said[place..].iter().flat_map(|one| list(&one["parts"]));
    let copies = parts().filter(|part| part["type"] == "patch");
    let files = copies.flat_map(|part| list(&part["files"])).map(text);
    let files: BTreeSet<_> = files.collect();
    let files: Vec<_> = files.into_iter().collect();
    if files.is_empty() && parts().any(has_changed) {
        bail!("OpenCode can only put files back in a Git repository.");
    }
    if only_look || files.is_empty() {
        return Ok(files);
    }
    // It would also forget what was said since then. That's not what the user wants here, so let
    // that happen to a copy.
    let copy = http.copy(session, None).await?;
    let put_back = async {
        let said = messages(http, &copy).await?;
        let message = said.get(place).context("The copy isn't complete.")?;
        let message = json!({ "messageID": message["info"]["id"] });
        let path = format!("/session/{copy}/revert");
        anyhow::Ok(http.post(&path, message).await?)
    };
    let done = put_back.await;
    http.delete(&copy).await?;
    done?;
    Ok(files)
}

/// Whether a part of a message changed a file.
fn has_changed(part: &Value) -> bool {
    let tools = ["edit", "write", "apply_patch"];
    let is_edit = tools.iter().any(|tool| part["tool"] == *tool);
    is_edit && part["state"]["status"] == "completed"
}
