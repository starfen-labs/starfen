//! What the ways have in common: each has a folder for its files, called by its ID, next to those
//! of the others. None of them puts anything anywhere else.

use std::{
    fs,
    time::{SystemTime, UNIX_EPOCH},
};

use anyhow::{Context, Result};

use crate::personal::files::Files;

/// What a file begins with that has what the agent learned.
pub const STARTER: &str = include_str!("../../starters/MEMORY.md");

/// Makes sure that a folder is there.
pub fn open(folder: &str, files: &Files) -> Result<()> {
    let path = files.path(folder);
    fs::create_dir_all(&path).with_context(|| format!("can't create {}", path.display()))
}

/// The same for the file in it that has what the agent learned.
pub fn begin(name: &str, files: &Files) -> Result<()> {
    let path = files.path(name);
    if !path.exists() {
        let written = files.write(name, STARTER);
        written.with_context(|| format!("can't write {}", path.display()))?;
    }
    Ok(())
}

/// All Markdown files in a folder, by the names that [`Files`] takes, in no order.
pub fn all(folder: &str, files: &Files) -> Vec<String> {
    let found = fs::read_dir(files.path(folder))
        .into_iter()
        .flatten()
        .flatten();
    let names = found.filter_map(|file| file.file_name().into_string().ok());
    let names = names.filter(|name| name.ends_with(".md") && !name.starts_with('.'));
    names.map(|name| format!("{folder}/{name}")).collect()
}

/// When a file was last changed, in Unix time. 0 if it isn't there.
pub fn changed_at(name: &str, files: &Files) -> i64 {
    let changed = fs::metadata(files.path(name)).and_then(|about| about.modified());
    let changed = changed
        .unwrap_or(SystemTime::UNIX_EPOCH)
        .duration_since(UNIX_EPOCH);
    changed.map_or(0, |time| time.as_secs().cast_signed())
}
