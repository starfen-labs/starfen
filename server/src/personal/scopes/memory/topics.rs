//! Remembering by topic: a file for each, with a title that says what's in it. The agent sees the
//! titles, and opens what it needs.

use anyhow::Result;

use super::{Way, Wording, folder};
use crate::personal::{
    context::without_title,
    files::{Files, IDENTITY, SOUL, USER},
};

const FOLDER: &str = "memory/topics";

/// The topic that Starfen begins, if the user lets it get to know them.
const WORK: &str = "memory/topics/work.md";

/// How many topics it sees. The others only come up if it looks for something.
const SEEN: usize = 60;

/// How many letters the name of a topic can have.
const LONGEST: usize = 60;

/// How many letters of a title it sees.
const SHOWN: usize = 120;

pub struct Topics;

static WORDING: Wording = Wording {
    read: "Read one of your files, such as a topic that has to do with what the user wants.",
    example: "Such as `memory/topics/garden.md`.",
    files: "- `memory/topics/garden.md`, for example: everything new, in a file for each topic, such \
        as a person, a project, or a place. If it belongs to none that's there, make one: with a \
        short name, and with a title as the first line of `new` that says what's in it, such as \
        `# The garden, and what grows where`.\n\
        - `USER.md`: who the user is, what they like, who matters to them.\n\
        - `IDENTITY.md`: your own name, vibe, and emoji.\n\
        - `SOUL.md`: who you are and how you talk. Change it only when the user wants you to be \
        different.",
    summing_up: "First use `edit` to add what will still matter in a month and isn't written down \
        yet to the topics that it belongs to. Often that's nothing.",
    tidying: "go through the topics that changed since the last time. Merge those that are about \
        the same, split one that's about too much, make long ones shorter, and drop what's no \
        longer true. If a title doesn't say any longer what's in its file, change it. What's about \
        the user belongs into `USER.md`.",
    kept: "all topics in `memory/topics`",
};

impl Way for Topics {
    fn id(&self) -> &str {
        "topics"
    }

    fn name(&self) -> &str {
        "Topics"
    }

    fn about(&self) -> &str {
        "A file for each topic. It opens the ones that it needs."
    }

    fn folder(&self) -> &str {
        FOLDER
    }

    fn open(&self, files: &Files) -> Result<()> {
        folder::open(FOLDER, files)
    }

    fn wording(&self) -> &Wording {
        &WORDING
    }

    /// Which topics there are. With too many, it's those that changed last.
    fn recent(&self, files: &Files) -> Vec<String> {
        let mut names = latest(files);
        let others = names.len().saturating_sub(SEEN);
        names.truncate(SEEN);
        // In this order, all of it stays the same for long.
        names.sort_unstable();
        let lines = names.iter().map(|name| match title(&files.read(name)) {
            Some(title) => format!("- `{name}`: {title}"),
            None => format!("- `{name}`"),
        });
        let lines: Vec<_> = lines.collect();
        if lines.is_empty() {
            return vec!["# Your topics\n\nThere are none yet.".into()];
        }
        let more = match others {
            0 => String::new(),
            more => format!("\n\nThere are {more} more. `recall` finds what's in them."),
        };
        vec![format!(
            "# Your topics\n\nYou only see their titles here. Before you answer, open those that \
             have to do with it.\n\n{}{more}",
            lines.join("\n")
        )]
    }

    fn notes(&self, files: &Files) -> Vec<String> {
        latest(files)
    }

    fn work(&self) -> (&str, Option<&str>) {
        (WORK, Some("# What the user is busy with"))
    }

    /// A new one can have any name that works everywhere. What the user puts there is its own too.
    fn own(&self, name: &str, files: &Files) -> Result<(), String> {
        if is_topic(name) || latest(files).iter().any(|one| one == name) {
            return Ok(());
        }
        Err(format!(
            "'{name}' can't be one of your files. There are `{USER}`, `{IDENTITY}`, `{SOUL}`, and a \
             file for each topic, such as `{FOLDER}/garden.md`: right in that folder, and with a \
             name of up to {LONGEST} letters."
        ))
    }

    fn room(&self, _: &str) -> usize {
        5_000
    }

    /// Without a title of its own, a new one is called like its file.
    fn beginning(&self, name: &str, new: &str) -> String {
        match title(new) {
            Some(_) => String::new(),
            None => format!("# {}", topic(name).unwrap_or(name)),
        }
    }

    fn empty(&self, name: &str) -> Option<&str> {
        let empty = "There's no such topic. `recall` may find it in another one.";
        topic(name).map(|_| empty)
    }

    fn has_title(&self, name: &str) -> bool {
        topic(name).is_some()
    }

    /// With nothing left but its title, there's no topic.
    fn is_over(&self, name: &str, text: &str) -> bool {
        topic(name).is_some() && without_title(text).is_empty()
    }
}

/// All topics, those that changed last before the others.
fn latest(files: &Files) -> Vec<String> {
    let mut names = folder::all(FOLDER, files);
    names.sort_by_cached_key(|name| (-folder::changed_at(name, files), name.clone()));
    names
}

/// What a file is called, if it's in the folder of the topics.
fn topic(name: &str) -> Option<&str> {
    let file = name.strip_prefix(FOLDER)?.strip_prefix('/')?;
    file.strip_suffix(".md")
}

/// Whether a new topic can be called like this.
fn is_topic(name: &str) -> bool {
    let is_fine = |letter: char| !letter.is_control() && !matches!(letter, '/' | '\\' | ':');
    topic(name).is_some_and(|topic| {
        (1..=LONGEST).contains(&topic.chars().count())
            && !topic.starts_with('.')
            && topic.trim() == topic
            && topic.chars().all(is_fine)
    })
}

/// What the first line says is in a file, if it does.
fn title(text: &str) -> Option<String> {
    let title = text.trim_start().lines().next()?.strip_prefix("# ")?.trim();
    let shown: String = title.chars().take(SHOWN).collect();
    match shown.len() < title.len() {
        true => Some(format!("{}…", shown.trim_end())),
        false => Some(shown).filter(|title| !title.is_empty()),
    }
}

#[cfg(test)]
mod tests {
    use std::{
        fs::File,
        time::{Duration, SystemTime},
    };

    use scenarios::scenario;

    use super::*;

    #[test]
    fn a_topic_can_be_called_anything_that_works_everywhere() {
        let works = |topic: &str| is_topic(&format!("{FOLDER}/{topic}.md"));
        let long = "x".repeat(LONGEST);
        for topic in ["tea", "Mia's café", "a.b", &long] {
            assert!(works(topic), "{topic}");
        }
        let too_long = format!("{long}x");
        for topic in [
            "", ".tea", "..", "a/b", "../tea", "a\\b", "a:b", "a\nb", " tea", "tea ", &too_long,
        ] {
            assert!(!works(topic), "{topic:?}");
        }
        for name in ["memory/topics/{folders.project}", "{folders.project}.md"] {
            assert!(!is_topic(&scenario().fill(name)), "{name}");
        }
    }

    #[test]
    fn the_first_line_says_what_is_in_a_topic() {
        assert_eq!(
            title("\n# Tea, and where from\n- Green").unwrap(),
            "Tea, and where from"
        );
        for text in ["", "- Green\n# Tea", "## Tea", "#Tea", "# "] {
            assert_eq!(title(text), None, "{text}");
        }
        let long = title(&format!("# {}", "x".repeat(SHOWN + 1))).unwrap();
        assert_eq!(long, format!("{}…", "x".repeat(SHOWN)));
    }

    #[test]
    fn what_it_sees_of_its_topics_stays_the_same_for_long() {
        let dir = tempfile::tempdir().unwrap();
        let files = Files::open(dir.path(), "personal").unwrap();
        Topics.open(&files).unwrap();
        assert_eq!(
            Topics.recent(&files),
            ["# Your topics\n\nThere are none yet."]
        );
        let name = |at: usize| format!("{FOLDER}/{at:02}.md");
        let change = |at: usize, time: usize| {
            files.write(&name(at), "- Tea").unwrap();
            let time = SystemTime::UNIX_EPOCH + Duration::from_secs(time as u64);
            File::open(files.path(&name(at)))
                .unwrap()
                .set_modified(time)
                .unwrap();
        };
        for at in 0..SEEN + 2 {
            change(at, 100 + at);
        }
        let seen = Topics.recent(&files);
        let lines: Vec<_> = seen[0]
            .lines()
            .filter(|line| line.starts_with("- "))
            .collect();
        let expected: Vec<_> = (2..SEEN + 2)
            .map(|at| format!("- `{}`", name(at)))
            .collect();
        assert_eq!(
            lines, expected,
            "the two that nobody changed for the longest time are left out"
        );
        assert!(seen[0].ends_with("There are 2 more. `recall` finds what's in them."));

        // Something new in one that's there already is no news here.
        change(7, 1_000);
        assert_eq!(Topics.recent(&files), seen);
        assert_eq!(Topics.notes(&files)[0], name(7));
    }
}
