//! Puts files back the way they were. Codex can't do that, it only goes back in what was said. But
//! it remembers each of its changes, so they can be taken back one by one, beginning with the last.

use std::{collections::BTreeMap, fs, io::ErrorKind};

use anyhow::{Context, Result, bail};
use serde_json::Value;

use super::{
    history,
    server::{Host, Server},
    text,
};

/// The files it changed, and what should be in them. `None` if there should be no such file.
type Files = BTreeMap<String, Option<String>>;

/// Put back what it changed since a message, and tell which files that are. With `only_look`, just
/// tell. If anyone else changed one of them since then, this does nothing.
pub async fn undo(
    host: &Host,
    thread: &str,
    message: &str,
    only_look: bool,
) -> Result<Vec<String>> {
    let mut server = Server::visit(host).await?;
    let turns = history::turns(&mut server, thread).await;
    server.leave();
    let turns = turns?;
    let first = history::find(&turns, message).context("That message is no longer there.")?;
    let files = before(&turns[first..])?;
    if !only_look {
        for (path, content) in &files {
            match content {
                Some(content) => fs::write(path, content),
                None => fs::remove_file(path),
            }
            .with_context(|| format!("{path} couldn't be put back."))?;
        }
    }
    Ok(files.into_keys().collect())
}

/// What was in the files before these turns.
fn before(turns: &[Value]) -> Result<Files> {
    let items = turns.iter().flat_map(|turn| turn["items"].as_array());
    let patches = items.flatten().filter(|item| {
        // Those the user refused, or that didn't work, changed nothing.
        item["type"] == "fileChange" && item["status"] == "completed"
    });
    let changes = patches.flat_map(|patch| patch["changes"].as_array());
    let changes: Vec<_> = changes.flatten().collect();
    let mut files = Files::new();
    for change in changes.into_iter().rev() {
        take_back(&mut files, change)?;
    }
    // A file that came and went is no different now.
    files.retain(|path, content| read(path).is_ok_and(|now| now != *content));
    Ok(files)
}

fn take_back(files: &mut Files, change: &Value) -> Result<()> {
    let (path, diff) = (text(&change["path"]), text(&change["diff"]));
    let place = change["kind"]["move_path"].as_str().unwrap_or(&path);
    let now = match files.get(place) {
        Some(content) => content.clone(),
        None => read(place)?,
    };
    let before = match (change["kind"]["type"].as_str(), now) {
        (Some("add"), Some(now)) if now == diff => None,
        (Some("delete"), None) => Some(diff),
        (Some("update"), Some(now)) if let Some(before) = revert(&now, &diff) => Some(before),
        _ => bail!("{place} isn't the way Codex left it, so nothing was put back."),
    };
    files.insert(place.to_owned(), None);
    files.insert(path, before);
    Ok(())
}

fn read(path: &str) -> Result<Option<String>> {
    match fs::read_to_string(path) {
        Ok(content) => Ok(Some(content)),
        Err(error) if error.kind() == ErrorKind::NotFound => Ok(None),
        Err(error) => Err(error).with_context(|| format!("{path} can't be read.")),
    }
}

/// What was in a file before a change. `diff` is in the usual format, without a head. `None` if the
/// change isn't in there.
fn revert(now: &str, diff: &str) -> Option<String> {
    // Where each part begins, what was there before, and what's there now.
    let mut parts = Vec::new();
    let mut rows = diff.split_inclusive('\n').peekable();
    while let Some(row) = rows.next() {
        if row.starts_with("@@") {
            parts.push((place(row)?, Vec::new(), Vec::new()));
            continue;
        }
        let (_, old, new) = parts.last_mut()?;
        let (mark, mut line) = row.split_at_checked(1)?;
        if rows.next_if(|next| next.starts_with('\\')).is_some() {
            line = line.trim_end_matches('\n'); // Nothing comes after it, not even this.
        }
        if mark != "+" {
            old.push(line);
        }
        if mark != "-" {
            new.push(line);
        }
    }
    let mut lines: Vec<_> = now.split_inclusive('\n').collect();
    // From the last part to the first, so that the numbers of the lines stay right.
    for (start, old, new) in parts.into_iter().rev() {
        let place = start..start + new.len();
        if *lines.get(place.clone())? != *new {
            return None;
        }
        lines.splice(place, old);
    }
    Some(lines.concat())
}

/// How many lines come before a part, from its head, such as `@@ -2,3 +2,4 @@`.
fn place(head: &str) -> Option<usize> {
    let range = head.split_once('+')?.1.split(' ').next()?;
    let (start, count) = range.split_once(',').unwrap_or((range, "1"));
    let start: usize = start.parse().ok()?;
    // Without any lines of its own, it already says what comes before.
    if count == "0" {
        Some(start)
    } else {
        start.checked_sub(1)
    }
}

#[cfg(test)]
mod tests {
    use super::revert;

    #[test]
    fn takes_back_changes_only_if_they_are_there() {
        let diff =
            "@@ -1,3 +1,4 @@\n+zero\n one\n-two\n+TWO\n three\n@@ -8,2 +9 @@\n eight\n-nine\n";
        let now = "zero\none\nTWO\nthree\nfour\nfive\nsix\nseven\neight\n";
        let before = "one\ntwo\nthree\nfour\nfive\nsix\nseven\neight\nnine\n";
        assert_eq!(revert(now, diff).as_deref(), Some(before));
        assert_eq!(revert(&now.replace("TWO", "2"), diff), None);

        // Nothing at the end of the last line.
        let diff =
            "@@ -1 +1 @@\n-a\n\\ No newline at end of file\n+b\n\\ No newline at end of file\n";
        assert_eq!(revert("b", diff).as_deref(), Some("a"));
        // Everything was deleted.
        assert_eq!(
            revert("", "@@ -1,2 +0,0 @@\n-a\n-b\n").as_deref(),
            Some("a\nb\n")
        );
    }
}
