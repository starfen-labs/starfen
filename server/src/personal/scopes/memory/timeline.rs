//! Remembering in order of time: what's new goes into the day's notes, and once a day what
//! matters goes to `MEMORY.md` and `USER.md`. It sees the last two days' notes, and opens older.

use std::{
    fs,
    path::Path,
    time::{SystemTime, UNIX_EPOCH},
};

use anyhow::{Context, Result};
use jiff::{Timestamp, ToSpan, civil::Date};

use super::{Way, Wording};
use crate::{
    objects::{here, zone},
    personal::{
        context::without_title,
        files::{Files, IDENTITY, SOUL, USER},
    },
};

/// What it learned.
const MEMORY: &str = "MEMORY.md";

const STARTER: &str = include_str!("../../starters/MEMORY.md");

/// For how many days its notes count as new. After that, nobody tidies them up any longer.
const NEW: i32 = 31;

pub struct Timeline;

static WORDING: Wording = Wording {
    read: "Read one of your files, such as the notes of a day that you don't see here.",
    example: "Such as `memory/2026-12-31.md`.",
    files: "- `memory/2026-12-31.md`, with the date of today: everything new.\n\
        - `USER.md`: who the user is, what they like, who matters to them.\n\
        - `MEMORY.md`: what else you will need again. What will clearly matter for a long time can \
        go there at once.\n\
        - `IDENTITY.md`: your own name, vibe, and emoji.\n\
        - `SOUL.md`: who you are and how you talk.\n\
        Change `USER.md` only to correct or forget something, or when you tidy up, and `SOUL.md` \
        only when the user wants you to be different.",
    summing_up: "First use `edit` to add what will still matter in a month and isn't written down \
        yet to the notes of today. Often that's nothing.",
    tidying: "Go through your notes since the last time. Take over what's about the user into \
        `USER.md`, and what else will matter later into `MEMORY.md`. Merge what's there twice, and \
        drop what's no longer true. The notes stay as they are. Then look ahead, and plan any \
        check-ins that are missing. The user doesn't need to hear about this.",
};

impl Way for Timeline {
    fn open(&self, files: &Files) -> Result<()> {
        let folder = files.path("memory");
        fs::create_dir_all(&folder)
            .with_context(|| format!("can't create {}", folder.display()))?;
        let path = files.path(MEMORY);
        if !path.exists() {
            files
                .write(MEMORY, STARTER)
                .with_context(|| format!("can't write {}", path.display()))?;
        }
        Ok(())
    }

    fn wording(&self) -> &Wording {
        &WORDING
    }

    fn head(&self) -> &[(&str, &str)] {
        &[("What you learned", MEMORY)]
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

    fn beginning(&self, name: &str) -> String {
        if name == MEMORY {
            return STARTER.trim_end().into();
        }
        day_of(name)
            .map(|day| format!("# {day}"))
            .unwrap_or_default()
    }

    /// Nothing can be written down for later days, and a tidy only adds to the notes.
    fn check(&self, name: &str, old: Option<&str>, is_tidying: bool) -> Result<(), String> {
        let Some(day) = day_of(name) else {
            return Ok(());
        };
        if is_tidying && old.is_some() {
            return Err("When you tidy up, your notes stay as they are.".into());
        }
        let today = here().date();
        if day > today {
            return Err(format!(
                "That day is still to come. What's new goes into `{}`.",
                notes_of(today)
            ));
        }
        Ok(())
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

    fn has_news(&self, files: &Files, since: i64) -> bool {
        !notes_since(files, since).is_empty()
    }

    fn tidy(&self, files: &Files, since: i64) -> String {
        // It always sees the latest ones. If it couldn't wake up for some days, there are more.
        let mut unseen = notes_since(files, since);
        unseen.retain(|name| !recent_notes().contains(name));
        unseen.reverse();
        if unseen.is_empty() {
            return WORDING.tidying.into();
        }
        format!(
            "{}\n\nYou don't see these here, so read them first: {}",
            WORDING.tidying,
            unseen.join(", ")
        )
    }
}

/// The file with the notes of a day.
fn notes_of(day: Date) -> String {
    format!("memory/{day}.md")
}

/// The day that a file has the notes of, if it's one of those.
fn day_of(name: &str) -> Option<Date> {
    let day = name.strip_prefix("memory/")?.strip_suffix(".md")?;
    let day = day.parse().ok()?;
    (notes_of(day) == name).then_some(day)
}

/// The notes that it always has in mind: of the day before, and of today.
fn recent_notes() -> [String; 2] {
    let today = here().date();
    [today.yesterday().unwrap_or(today), today].map(notes_of)
}

/// All of its notes, the newest first.
fn notes(files: &Files) -> Vec<String> {
    let found = fs::read_dir(files.path("memory"))
        .into_iter()
        .flatten()
        .flatten();
    let names = found.filter_map(|file| file.file_name().into_string().ok());
    let names = names.filter(|name| name.ends_with(".md"));
    let mut names: Vec<_> = names.map(|name| format!("memory/{name}")).collect();
    names.sort_unstable_by(|a, b| b.cmp(a));
    names
}

/// The notes that it took since then, the newest first. `after` is Unix time. If it corrects
/// something in older ones, that isn't new.
fn notes_since(files: &Files, after: i64) -> Vec<String> {
    let today = here().date();
    let first = Timestamp::from_second(after).unwrap_or_default();
    let first = first.to_zoned_datetime(zone()).date();
    let days = (0..NEW).filter_map(|ago| today.checked_sub(ago.days()).ok());
    days.take_while(|day| *day >= first)
        .map(notes_of)
        .filter(|name| changed_at(&files.path(name)) > after)
        .collect()
}

fn changed_at(path: &Path) -> i64 {
    let changed = fs::metadata(path).and_then(|about| about.modified());
    let changed = changed
        .unwrap_or(SystemTime::UNIX_EPOCH)
        .duration_since(UNIX_EPOCH);
    changed.map_or(0, |time| time.as_secs().cast_signed())
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;
    use crate::objects::now;

    /// A day that has notes.
    const DAY: &str = "2026-12-19";

    #[test]
    fn only_what_it_took_down_since_then_is_new() {
        let home = tempfile::tempdir().unwrap();
        let files = Files::open(home.path(), "personal").unwrap();
        Timeline.open(&files).unwrap();
        let today = here().date();
        let notes = |ago: i32| notes_of(today.checked_sub(ago.days()).unwrap());
        for ago in [0, 1, 3, 5] {
            files.write(&notes(ago), "- Tea").unwrap();
        }
        // It was corrected just now, but that day was over the last time.
        let since = now() - 4 * 24 * 60 * 60;
        assert_eq!(notes_since(&files, since), [0, 1, 3].map(notes));
        assert!(notes_since(&files, now() + 60).is_empty());
        assert_eq!(notes_since(&files, 0).len(), 4);
    }

    #[test]
    fn the_notes_of_a_day_have_only_one_name() {
        let day = |name: &str| day_of(name).map(|day| day.to_string());
        assert_eq!(day(&format!("memory/{DAY}.md")), Some(DAY.into()));
        for name in [
            format!("{DAY}.md").as_str(),
            "memory/2026-12-19",
            &format!("memory/{}.md", DAY.replace('-', "")),
            &format!("memory/{DAY}T{}.md", "08:00"),
            &format!("memory/../{DAY}.md"),
            &scenario().fill("memory/{agent.topic}"),
        ] {
            assert_eq!(day(name), None, "{name}");
        }
    }
}
