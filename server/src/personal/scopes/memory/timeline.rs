//! Remembering in order of time: what's new goes into the day's notes, and tidying up takes what
//! matters to `MEMORY.md` and `USER.md`. It sees the last two days' notes, and opens older.

use std::{fs, io, os::unix::fs::symlink, path::Path};

use anyhow::{Context, Result};
use jiff::civil::Date;

use super::{Way, Wording, folder};
use crate::{
    objects::here,
    personal::{
        context::without_title,
        files::{Files, IDENTITY, SOUL, USER},
    },
};

const FOLDER: &str = "memory/timeline";

/// What it learned.
const MEMORY: &str = "memory/timeline/MEMORY.md";

pub struct Timeline;

static WORDING: Wording = Wording {
    read: "Read one of your files, such as the notes of a day that you don't see here.",
    example: "Such as `memory/timeline/2026-12-31.md`.",
    files: "- `memory/timeline/2026-12-31.md`, with the date of today: everything new.\n\
        - `USER.md`: who the user is, what they like, who matters to them.\n\
        - `memory/timeline/MEMORY.md`: what else you will need again. What will clearly matter for \
        a long time can go there at once.\n\
        - `IDENTITY.md`: your own name, vibe, and emoji.\n\
        - `SOUL.md`: who you are and how you talk.\n\
        Change `USER.md` only to correct or forget something, or when you tidy up, and `SOUL.md` \
        only when the user wants you to be different.",
    summing_up: "First use `edit` to add what will still matter in a month and isn't written down \
        yet to the notes of today. Often that's nothing.",
    tidying: "go through your notes since the last time. Take over what's about the user into \
        `USER.md`, and what else will matter later into `memory/timeline/MEMORY.md`. Merge what's \
        there twice, and drop what's no longer true. The notes stay as they are.",
    kept: "`memory/timeline/MEMORY.md`, with what isn't in there yet from the notes of the last days",
};

impl Way for Timeline {
    fn id(&self) -> &str {
        "timeline"
    }

    fn name(&self) -> &str {
        "Timeline"
    }

    fn about(&self) -> &str {
        "Notes of each day, and one file for what will matter later."
    }

    fn folder(&self) -> &str {
        FOLDER
    }

    fn open(&self, files: &Files) -> Result<()> {
        folder::open(FOLDER, files)?;
        folder::begin(MEMORY, files)
    }

    fn wording(&self) -> &Wording {
        &WORDING
    }

    fn head(&self) -> &[(&str, &str)] {
        &[("What you learned", MEMORY)]
    }

    fn work(&self) -> (&str, Option<&str>) {
        (MEMORY, None)
    }

    /// The notes of the day before, and of today.
    fn recent(&self, files: &Files) -> Vec<String> {
        let mut parts = Vec::new();
        for name in recent_notes() {
            let text = files.read(&name);
            let text = without_title(&text);
            if !text.is_empty() {
                parts.push(format!("# Your notes: `{name}`\n\n{text}"));
            }
        }
        parts
    }

    fn notes(&self, files: &Files) -> Vec<String> {
        notes(files)
    }

    /// It can take notes of any day, but that's the only way to get another file.
    fn own(&self, name: &str, files: &Files) -> Result<(), String> {
        let is_own =
            name == MEMORY || day_of(name).is_some() || notes(files).iter().any(|one| one == name);
        if is_own {
            return Ok(());
        }
        Err(format!(
            "You have no file '{name}'. There are `{USER}`, `{MEMORY}`, `{IDENTITY}`, `{SOUL}`, and the \
             notes of each day, such as `{}`.",
            notes_of(here().date())
        ))
    }

    fn room(&self, name: &str) -> usize {
        match name {
            MEMORY => 5_000,
            _ => 20_000,
        }
    }

    fn beginning(&self, name: &str, _: &str) -> String {
        if name == MEMORY {
            return folder::STARTER.trim_end().into();
        }
        day_of(name)
            .map(|day| format!("# {day}"))
            .unwrap_or_default()
    }

    /// Nothing can be written down for later days.
    fn check(&self, name: &str) -> Result<(), String> {
        let today = here().date();
        match day_of(name).is_some_and(|day| day > today) {
            true => Err(format!(
                "That day is still to come. What's new goes into `{}`.",
                notes_of(today)
            )),
            false => Ok(()),
        }
    }

    /// Each new line of today says when.
    fn time(&self, name: &str) -> Option<String> {
        let now = here();
        let is_today = day_of(name) == Some(now.date());
        is_today.then(|| now.strftime("%H:%M").to_string())
    }

    fn empty(&self, name: &str) -> Option<&str> {
        let empty = "There are no notes of that day. `reread` may still show what was said then.";
        day_of(name).map(|_| empty)
    }
}

/// Before there was more than one way, the files of this one were further up. `MEMORY.md` moves
/// last: if anything breaks off before that, the rest goes on the next time.
pub fn gather(files: &Files) -> Result<()> {
    let is_there = |path: &Path| fs::symlink_metadata(path).is_ok();
    let own = files.path(FOLDER);
    let (old, new) = (files.path("MEMORY.md"), files.path(MEMORY));
    if !is_there(&old) || is_there(&new) {
        return Ok(());
    }
    folder::open(FOLDER, files)?;
    let mut moves: Vec<_> = folder::all("memory", files)
        .iter()
        .map(|name| files.path(name))
        .filter(|path| !path.is_dir())
        .map(|path| (own.join(path.file_name().unwrap_or_default()), path))
        .collect();
    moves.push((new, old));
    for (to, from) in moves {
        if !is_there(&to) {
            shift(&from, &to).with_context(|| format!("can't move {}", from.display()))?;
        }
    }
    Ok(())
}

/// Move a file, also to another disk. If the user made it a link, what that leads to stays there.
fn shift(from: &Path, to: &Path) -> io::Result<()> {
    if let (Ok(target), Some(folder)) = (fs::read_link(from), from.parent()) {
        // From another folder, one that's relative would lead somewhere else.
        symlink(folder.join(target), to)?;
        return fs::remove_file(from);
    }
    fs::rename(from, to).or_else(|_| {
        fs::copy(from, to)?;
        fs::remove_file(from)
    })
}

/// The file with the notes of a day.
fn notes_of(day: Date) -> String {
    format!("{FOLDER}/{day}.md")
}

/// The day that a file has the notes of, if it's one of those.
fn day_of(name: &str) -> Option<Date> {
    let day = name.strip_prefix(FOLDER)?.strip_prefix('/')?;
    let day = day.strip_suffix(".md")?.parse().ok()?;
    (notes_of(day) == name).then_some(day)
}

/// The notes that it always has in mind: of the day before, and of today.
fn recent_notes() -> [String; 2] {
    let today = here().date();
    [today.yesterday().unwrap_or(today), today].map(notes_of)
}

/// All of its notes, the newest first.
fn notes(files: &Files) -> Vec<String> {
    let mut names = folder::all(FOLDER, files);
    names.retain(|name| name != MEMORY);
    names.sort_unstable_by(|a, b| b.cmp(a));
    names
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    /// A day that has notes.
    const DAY: &str = "2026-12-19";

    #[test]
    fn nothing_is_lost_on_the_way_to_its_folder() {
        let dir = tempfile::tempdir().unwrap();
        let files = Files::open(dir.path(), "personal").unwrap();
        let [moves, stays] = [DAY, "2026-12-18"].map(|day| format!("{day}.md"));
        let (topic, note) = (&scenario()["agent.topic"], &scenario()["files.note"]);
        let old = |name: &str| files.path(&format!("memory/{name}"));
        let new = |name: &str| files.read(&format!("{FOLDER}/{name}"));
        folder::open(FOLDER, &files).unwrap();
        files.write("MEMORY.md", "- Tea").unwrap();
        for name in [&moves, &stays] {
            fs::write(old(name), "old").unwrap();
        }
        // There's already one in its place.
        files.write(&format!("{FOLDER}/{stays}"), "new").unwrap();
        // The user keeps this one elsewhere.
        fs::write(files.path(note), "- Dune").unwrap();
        symlink(Path::new("..").join(note), old(topic)).unwrap();

        gather(&files).unwrap();
        let found = [new("MEMORY.md"), new(topic), new(&moves), new(&stays)];
        assert_eq!(found, ["- Tea", "- Dune", "old", "new"]);
        assert_eq!(fs::read_to_string(old(&stays)).unwrap(), "old");
        assert!(!old(&moves).exists() && !files.path("MEMORY.md").exists());
        assert!(!old(topic).is_symlink() && files.path(note).exists());

        // It's only for a home from before.
        files.write("MEMORY.md", "- Coffee").unwrap();
        gather(&files).unwrap();
        assert_eq!(
            [new("MEMORY.md"), files.read("MEMORY.md")],
            ["- Tea", "- Coffee"]
        );
    }

    #[test]
    fn the_notes_of_a_day_have_only_one_name() {
        let day = |name: &str| day_of(name).map(|day| day.to_string());
        assert_eq!(day(&format!("memory/timeline/{DAY}.md")), Some(DAY.into()));
        for name in [
            format!("{DAY}.md").as_str(),
            &format!("memory/{DAY}.md"),
            "memory/timeline/2026-12-19",
            &format!("memory/timeline/{}.md", DAY.replace('-', "")),
            &format!("memory/timeline/{DAY}T{}.md", "08:00"),
            &format!("memory/timeline/../{DAY}.md"),
            &scenario().fill("memory/timeline/{agent.topic}"),
        ] {
            assert_eq!(day(name), None, "{name}");
        }
    }
}
