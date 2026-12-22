//! What it remembers, in Markdown files. All but who it is and who the user is is up to its
//! [`Way`], and the tools are the same for every way. A correction, or forgetting, counts at once.

mod timeline;

pub use timeline::Timeline;

use std::{cmp::Reverse, ops::Range};

use anyhow::Result;
use futures_util::future::BoxFuture;
use jiff::civil::Time;
use serde_json::json;

use super::{Call, Outcome, Scope, Tool};
use crate::{
    personal::{
        ID, Personal, clock,
        files::{Files, IDENTITY, SOUL, USER, thing},
        settings::Level,
        turn::{Turn, lock},
    },
    store::{Found, Words},
    working::agent::{Action, Change, ChangeKind, Kind},
};

/// The scope, with the way that it remembers in.
pub struct Memory(pub &'static dyn Way);

/// One way to remember, which the agent asks at these points and knows nothing else about. File
/// names are as `Files` takes them. Every way has `SOUL.md`, `IDENTITY.md`, and `USER.md`.
pub trait Way: Send + Sync {
    /// Makes sure that its files are there, so that the user finds them.
    fn open(&self, files: &Files) -> Result<()>;

    /// What it says to the model, word for word.
    fn wording(&self) -> &Wording;

    /// Its files that the agent always has in mind, after the one about the user: a title and a
    /// name each.
    fn head(&self) -> &[(&str, &str)];

    /// What else the agent sees each time, in parts that can be different then.
    fn recent(&self, _files: &Files) -> Vec<String> {
        Vec::new()
    }

    /// Its other files, the newest first.
    fn notes(&self, _files: &Files) -> Vec<String> {
        Vec::new()
    }

    /// Whether a file is one of its own, or can become one, and if not, what the agent hears.
    fn own(&self, name: &str, files: &Files) -> Result<(), String>;

    /// How many letters fit in one of its files.
    fn room(&self, name: &str) -> usize;

    /// What one of its files begins with.
    fn beginning(&self, _name: &str) -> String {
        String::new()
    }

    /// Whether a change of any file is all right. `old` is the part that it changes, if any.
    fn check(&self, _name: &str, _old: Option<&str>, _is_tidying: bool) -> Result<(), String> {
        Ok(())
    }

    /// The time that each new line in a file begins with, if any.
    fn time(&self, _name: &str) -> Option<String> {
        None
    }

    /// What the agent hears when there's nothing in a file, if that's not the usual.
    fn empty(&self, _name: &str) -> Option<&str> {
        None
    }

    /// Whether anything is new since then, which is Unix time. Otherwise, there's nothing to tidy up.
    fn has_news(&self, files: &Files, since: i64) -> bool;

    /// What the agent does when it tidies up what's new since then.
    fn tidy(&self, _files: &Files, _since: i64) -> String {
        self.wording().tidying.into()
    }
}

/// What a way says to the model.
pub struct Wording {
    /// What `read` is for.
    pub read: &'static str,
    /// A file that `read` could take.
    pub example: &'static str,
    /// The files that `edit` can change, and what goes where.
    pub files: &'static str,
    /// What it does first when it sums up a conversation, if it may remember something then.
    pub summing_up: &'static str,
    /// What it does when it tidies up. The user reads this too.
    pub tidying: &'static str,
}

/// How many lines it finds at most, in its files and in what was said.
const MOST: usize = 20;

/// How many older messages it reads at once, and how many letters of each.
const AROUND: (u32, usize) = (12, 1_500);

impl Scope for Memory {
    fn id(&self) -> &str {
        "memory"
    }

    fn name(&self) -> &str {
        "Memory"
    }

    fn about(&self) -> &str {
        "What you told it, and what it learned"
    }

    fn guide(&self) -> &str {
        "What you know beyond this conversation. Write down what will matter later, right when you \
         learn it. Look here before you ask the user something they may have told you."
    }

    fn level(&self) -> Level {
        Level::Free
    }

    fn tools(&self) -> Vec<Tool> {
        let wording = self.0.wording();
        vec![
            Tool::new(
                "recall",
                "Look things up",
                "Find what has these words in all of your files, and in everything that you and \
                 the user ever said. Try other words if nothing comes up.",
                json!({ "query": { "type": "string", "description": "One or a few words." } }),
                &["query"],
            )
            .only_looks(),
            Tool::new(
                "read",
                "Read its notes",
                wording.read,
                json!({ "file": { "type": "string", "description": wording.example } }),
                &["file"],
            )
            .only_looks(),
            Tool::new(
                "reread",
                "Read older messages",
                "Read what you and the user said around a time that `recall` found. Do that before \
                 you rely on a part of a message. To read on, take the time of the last one.",
                json!({ "time": { "type": "string", "description": "Such as 2026-12-31 08:00." } }),
                &["time"],
            )
            .only_looks(),
            Tool::new(
                "edit",
                "Write things down",
                "Change a part of one of your files: `old` becomes `new`. Without `old`, `new` is \
                 added at the end. Without `new`, `old` is removed. If the user wants you to forget \
                 something, remove it from every file that `recall` finds it in, and don't write \
                 down that you did.",
                json!({
                    "file": { "type": "string", "description": wording.files },
                    "old": {
                        "type": "string",
                        "description": "The exact text that's there now, and only once.",
                    },
                    "new": {
                        "type": "string",
                        "description": "One short line for each thing, beginning with `- `.",
                    },
                }),
                &["file"],
            ),
        ]
    }

    fn describe(&self, call: Call, agent: &Personal) -> Action {
        let path = |name: &str| agent.files.path(name).to_string_lossy().into_owned();
        let [old, new] = ["old", "new"].map(|part| call.text(part).unwrap_or_default());
        match (call.tool, call.text("file")) {
            ("recall", _) => Action::new(Kind::Search, call.text("query").unwrap_or_default()),
            ("reread", _) => Action::new(Kind::Search, call.text("time").unwrap_or_default()),
            ("read", Some(name)) => Action::file(Kind::Read, path(name)),
            // It's still on its way.
            ("read", None) => Action::new(Kind::Read, ""),
            (_, None) => Action::edit(Vec::new()),
            (_, Some(name)) => {
                let change = Change::new(ChangeKind::Update, path(name), old, new);
                Action::edit(vec![change])
            }
        }
    }

    fn check(&self, call: Call, agent: &Personal) -> Result<Option<String>, String> {
        match call.tool {
            "edit" => edited(call, self.0, &agent.files, false).map(|_| None),
            _ => Ok(None),
        }
    }

    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome> {
        Box::pin(async move {
            let way = self.0;
            match call.tool {
                "recall" => recall(call.need("query")?, way, turn),
                "read" => read(call.need("file")?, way, &turn.agent.files),
                "reread" => reread(call.need("time")?, turn),
                _ => edit(call, way, turn),
            }
        })
    }
}

/// The name of a file, if it's one of its own. Apart from those that every way has, its way decides.
fn own<'a>(name: &'a str, way: &dyn Way, files: &Files) -> Result<&'a str, String> {
    if [SOUL, IDENTITY, USER].contains(&name) {
        return Ok(name);
    }
    way.own(name, files).map(|()| name)
}

/// How many letters fit in a file.
fn room(name: &str, way: &dyn Way) -> usize {
    match name {
        SOUL | USER => 2_500,
        IDENTITY => 500,
        _ => way.room(name),
    }
}

fn read(name: &str, way: &dyn Way, files: &Files) -> Outcome {
    let text = files.read(own(name, way, files)?);
    Ok(match text.trim() {
        "" => way.empty(name).unwrap_or("There's nothing in it."),
        text => text,
    }
    .into())
}

fn edit(call: Call, way: &dyn Way, turn: &Turn) -> Outcome {
    let agent = &turn.agent;
    let one_at_a_time = lock(&agent.writing);
    let (name, text) = edited(call, way, &agent.files, turn.is_tidying())?;
    agent
        .files
        .write(name, &text)
        .map_err(|error| format!("That can't be written down: {error}."))?;
    drop(one_at_a_time);
    agent.has_changed();
    Ok(match call.text("new") {
        Some(_) => "Written down.",
        None => "Removed.",
    }
    .into())
}

/// Which file a call changes, and what it says after that.
fn edited<'a>(
    call: Call<'a>,
    way: &dyn Way,
    files: &Files,
    is_tidying: bool,
) -> Result<(&'a str, String), String> {
    let name = own(call.need("file")?, way, files)?;
    way.check(name, call.text("old"), is_tidying)?;
    let old = files.read(name);
    let here_it_is = match old.trim() {
        "" => "There's nothing in it yet.".to_owned(),
        _ => format!("This is what's there:\n\n{old}"),
    };
    let new = match (call.text("old"), call.text("new")) {
        (None, None) => return Err("Say what to change, with `old`, `new`, or both.".into()),
        (None, Some(new)) if name == IDENTITY => renewed(&old, new),
        (None, Some(new)) => {
            let begin = match old.trim() {
                "" => Files::beginning(name).unwrap_or_else(|| way.beginning(name)),
                _ => old.clone(),
            };
            with(&begin, new, way.time(name).as_deref())
        }
        (Some(part), new) => {
            let Some(place) = place(&old, part) else {
                return Err(format!("`old` isn't there exactly once. {here_it_is}"));
            };
            match new {
                Some(new) => changed(&old, place, new),
                None => without(&old, place),
            }
        }
    };
    let (before, after, room) = (old.chars().count(), new.chars().count(), room(name, way));
    if after > room && after > before {
        return Err(format!(
            "There's room for {room} letters, and this would make it {after}. Merge or drop some \
             lines first. {here_it_is}"
        ));
    }
    Ok((name, new))
}

/// With something new at the end: one line for each thing, and when that was.
fn with(text: &str, new: &str, time: Option<&str>) -> String {
    let lines = new.lines().filter(|line| !line.trim().is_empty());
    let lines = lines.map(|line| {
        // This is a title, or it belongs to the line before.
        if line.starts_with(['#', ' ', '\t']) {
            return line.trim_end().to_owned();
        }
        let thing = bare(line);
        let first = thing.split_whitespace().next().unwrap_or_default();
        match time.filter(|_| !is_time(first)) {
            Some(time) => format!("- {time} {thing}"),
            None => format!("- {thing}"),
        }
    });
    let lines: Vec<_> = lines.collect();
    format!("{}\n{}\n", text.trim_end(), lines.join("\n"))
        .trim_start()
        .into()
}

/// Where a part is, if it's there exactly once. The agent knows what it wrote, but not the time that
/// was put before it, so it doesn't have to say that.
fn place(text: &str, part: &str) -> Option<Range<usize>> {
    let exact: Vec<_> = text.match_indices(part).map(|(at, _)| at).collect();
    if let [at] = exact[..] {
        return Some(at..at + part.len());
    }
    let thing = bare(part);
    let mut end = 0;
    let lines = text.split_inclusive('\n').filter_map(|line| {
        let begin = end;
        end += line.len();
        let before = line.trim_end().strip_suffix(thing)?;
        let begin = begin + before.len();
        is_time(bare(before)).then(|| begin..begin + thing.len())
    });
    let lines: Vec<_> = lines.collect();
    match &lines[..] {
        [line] if exact.is_empty() => Some(line.clone()),
        _ => None,
    }
}

/// With something new at that place. Right after the bullet or the time of a line, it needs none of
/// its own: the time stays where it is, unless the new one brings another.
fn changed(text: &str, place: Range<usize>, new: &str) -> String {
    let first = text[..place.start].rfind('\n').map_or(0, |at| at + 1);
    let lead = &text[first..place.start];
    let time = bare(lead);
    if lead.trim().is_empty() || !(time.is_empty() || is_time(time)) {
        return swapped(text, place, new);
    }
    let new = bare(new);
    let has_its_own = new.split_whitespace().next().is_some_and(is_time);
    let start = match has_its_own && is_time(time) {
        true => first + lead.find(time).unwrap_or(lead.len()),
        false => place.start,
    };
    swapped(text, start..place.end, new)
}

/// With something else at that place.
fn swapped(text: &str, place: Range<usize>, new: &str) -> String {
    format!("{}{new}{}", &text[..place.start], &text[place.end..])
}

/// Without what's at that place. If nothing else was in its lines, they go too.
fn without(text: &str, place: Range<usize>) -> String {
    let first = text[..place.start].rfind('\n').map_or(0, |at| at + 1);
    let last = text[place.end..].find('\n');
    let last = last.map_or(text.len(), |at| place.end + at + 1);
    let rest = format!("{}{}", &text[first..place.start], &text[place.end..last]);
    let left = bare(&rest);
    let rest = match left.is_empty() || is_time(left) {
        true => "",
        false => &rest,
    };
    swapped(text, first..last, rest)
}

/// What a line says.
fn bare(line: &str) -> &str {
    let line = line.trim();
    match line.strip_prefix(['-', '*']) {
        Some(rest) if rest.is_empty() || rest.starts_with(' ') => rest.trim_start(),
        _ => line,
    }
}

/// Whether it's a time, such as 08:00.
fn is_time(word: &str) -> bool {
    Time::strptime("%H:%M", word).is_ok()
}

/// It has only one name, so a new line takes the place of the one about the same thing.
fn renewed(old: &str, text: &str) -> String {
    let new: Vec<_> = text
        .lines()
        .filter_map(thing)
        .map(|(name, _)| name)
        .collect();
    let is_renewed = |line: &str| thing(line).is_some_and(|(name, _)| new.contains(&name));
    let lines: Vec<_> = old
        .lines()
        .filter(|line| !is_renewed(line))
        .chain(text.lines())
        .collect();
    lines.join("\n") + "\n"
}

fn recall(query: &str, way: &dyn Way, turn: &Turn) -> Outcome {
    let words = Words::of(query);
    let files = &turn.agent.files;
    // What it knows about the user and what it learned, who it is, and then the rest.
    let head = way.head().iter().map(|(_, name)| *name);
    let names = [USER].into_iter().chain(head).chain([SOUL, IDENTITY]);
    let names = names.map(String::from).chain(way.notes(files));
    let mut written = Vec::new();
    for name in names {
        let text = files.read(&name);
        for line in text.lines().filter(|line| !line.starts_with('#')) {
            let count = words.count_in(line);
            if count > 0 {
                written.push((count, format!("{name}: {}", words.cut(line.trim()))));
            }
        }
    }
    // The best first. Those that fit equally well stay in this order, with the newest notes first.
    written.sort_by_key(|(count, _)| Reverse(*count));
    let more_written = written.len().saturating_sub(MOST);
    written.truncate(MOST);
    // One more than it gets, to know whether that's all.
    let said = turn.agent.store.search(&words, 1, Some(ID), MOST + 1);
    let said = said.map_err(|error| format!("{error:#}."))?;
    let more_said = said.len() > MOST;
    let said = said.iter().take(MOST).map(|one| {
        let part = words.cut(&one.text);
        let part: Vec<_> = part.split_whitespace().collect();
        format!("{}, {}: {}", who(one), clock::at(one.at), part.join(" "))
    });
    // However often something was said, the agent has to see where it wrote that down. Otherwise it
    // can't forget it.
    let written = written.into_iter().map(|(_, line)| line);
    let mut found: Vec<_> = written.chain(said).collect();
    if found.is_empty() {
        return Ok("Nothing has these words. It may still be there in other words.".into());
    }
    // Otherwise it takes this for all there is.
    found.extend(left_out(more_written, more_said));
    Ok(found.join("\n"))
}

/// What to say about the lines that have the words too, but didn't fit.
fn left_out(written: usize, said: bool) -> Option<String> {
    let lines = match written {
        0 => None,
        1 => Some("1 more line in your files has".to_owned()),
        more => Some(format!("{more} more lines in your files have")),
    };
    let what = match (lines, said) {
        (None, false) => return None,
        (Some(lines), false) => format!("{lines} these words"),
        (None, true) => "More was said with these words".into(),
        (Some(lines), true) => format!("{lines} these words, and more was said with them"),
    };
    Some(format!("({what}. More exact words find that.)"))
}

fn reread(time: &str, turn: &Turn) -> Outcome {
    let (most, letters) = AROUND;
    let time = clock::time(time)?;
    let said = turn.agent.store.said_around(ID, time, most);
    let said = said.map_err(|error| format!("{error:#}."))?;
    if said.is_empty() {
        return Ok("Nothing was said since then.".into());
    }
    let said = said.iter().map(|one| {
        let text = match one.text.char_indices().nth(letters) {
            Some((end, _)) => format!("{}…", &one.text[..end]),
            None => one.text.clone(),
        };
        format!("[{}] {}: {text}", clock::at(one.at), who(one))
    });
    Ok(said.collect::<Vec<_>>().join("\n\n"))
}

fn who(one: &Found) -> &'static str {
    match &*one.role {
        "user" => "The user",
        _ => "You",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn each_new_thing_gets_a_line_and_the_time() {
        let new = "- Likes tea\nSent the letter\n\n* 08:30 Woke up";
        assert_eq!(
            with("# 2026-12-19", new, Some("14:05")),
            "# 2026-12-19\n- 14:05 Likes tea\n- 14:05 Sent the letter\n- 08:30 Woke up\n"
        );
        let new = "## Work\n- **Boss:** Kim\n  - Likes tea";
        assert_eq!(
            with("# Memory\n\n- Tea\n\n", new, None),
            "# Memory\n\n- Tea\n## Work\n- **Boss:** Kim\n  - Likes tea\n"
        );
        assert_eq!(with("", "Tea", None), "- Tea\n");
    }

    #[test]
    fn a_part_is_found_without_its_time() {
        let notes = "# 2026-12-19\n- 14:05 Tea\n- 15:00 Likes Tea\n- Coffee\n";
        let find = |part: &str| place(notes, part).map(|place| &notes[place]);
        assert_eq!(find("- 14:05 Tea"), Some("- 14:05 Tea"));
        assert_eq!(find("- Tea"), Some("Tea"));
        assert_eq!(find("- Likes Tea"), Some("Likes Tea"));
        assert_eq!(find("- Coffee"), Some("- Coffee"));
        // It's in two lines, or only a part of one.
        assert_eq!(
            (find("Tea"), find("- Likes"), find("- Milk")),
            (None, None, None)
        );
        let twice = "- 14:05 Tea\n- 15:00 Tea\n";
        assert_eq!(place(twice, "- Tea"), None);
    }

    #[test]
    fn a_changed_line_keeps_one_bullet_and_one_time() {
        let notes = "# 2026-12-19\n- 14:05 Tea\n- 15:00 Likes Tea\n- Coffee\n";
        let change = |part: &str, new: &str| {
            let changed = changed(notes, place(notes, part).unwrap(), new);
            let lines: Vec<_> = changed.lines().skip(1).map(str::to_owned).collect();
            lines.join("|")
        };
        // The time of a line stays where it is, however the agent writes the new one.
        let rest = "- 15:00 Likes Tea|- Coffee";
        for new in ["Milk", "- Milk", "* Milk\n"] {
            assert_eq!(
                change("- Tea", new),
                format!("- 14:05 Milk|{rest}"),
                "{new}"
            );
            assert_eq!(
                change("Likes Tea", new),
                "- 14:05 Tea|- 15:00 Milk|- Coffee"
            );
        }
        // With a time of its own, there's still only one.
        for new in ["16:00 Milk", "- 16:00 Milk"] {
            assert_eq!(
                change("- Tea", new),
                format!("- 16:00 Milk|{rest}"),
                "{new}"
            );
            assert_eq!(
                change("Likes Tea", new),
                "- 14:05 Tea|- 16:00 Milk|- Coffee"
            );
            assert_eq!(
                change("14:05 Tea", new),
                format!("- 16:00 Milk|{rest}"),
                "{new}"
            );
            assert_eq!(
                change("Coffee", new),
                "- 14:05 Tea|- 15:00 Likes Tea|- 16:00 Milk"
            );
        }
        // A whole line, or a part in the middle of one, is as the agent says.
        assert_eq!(
            change("- 14:05 Tea", "- 14:10 Milk"),
            format!("- 14:10 Milk|{rest}")
        );
        assert_eq!(
            change("- Coffee", "- Milk"),
            "- 14:05 Tea|- 15:00 Likes Tea|- Milk"
        );
        assert_eq!(
            change("Likes", "Had"),
            "- 14:05 Tea|- 15:00 Had Tea|- Coffee"
        );
    }

    #[test]
    fn it_hears_that_there_is_more_than_it_got() {
        assert_eq!(left_out(0, false), None);
        let one = "(1 more line in your files has these words. More exact words find that.)";
        assert_eq!(left_out(1, false).as_deref(), Some(one));
        let some = "(15 more lines in your files have these words, and more was said with them. \
                    More exact words find that.)";
        assert_eq!(left_out(15, true).as_deref(), Some(some));
        let said = "(More was said with these words. More exact words find that.)";
        assert_eq!(left_out(0, true).as_deref(), Some(said));
    }

    #[test]
    fn a_line_with_nothing_left_is_gone() {
        let notes = "# 2026-12-19\n- 14:05 Interview\n- 15:00 Tea, and a walk\n";
        let rest = "# 2026-12-19\n- 15:00 Tea, and a walk\n";
        let without = |text: &str, part: &str| without(text, place(text, part).unwrap());
        assert_eq!(without(notes, "Interview"), rest);
        assert_eq!(without(notes, "- Interview"), rest);
        assert_eq!(without(notes, "- 14:05 Interview"), rest);
        assert_eq!(
            without(notes, "Tea, and "),
            "# 2026-12-19\n- 14:05 Interview\n- 15:00 a walk\n"
        );
        let both = "- 14:05 Interview\n- 15:00 Tea, and a walk";
        assert_eq!(without(notes, both), "# 2026-12-19\n");
        assert_eq!(
            without("- Name: Fen\n- Emoji:", "Fen"),
            "- Name: \n- Emoji:"
        );
        assert_eq!(without("- Tea", "Tea"), "");
    }

    #[test]
    fn a_new_name_takes_the_place_of_the_old_one() {
        let first = renewed(
            "# Identity\n\n- Name:\n- Emoji:\n",
            "- Name: Fen\n- **Emoji:** 🦊",
        );
        assert_eq!(first, "# Identity\n\n- Name: Fen\n- **Emoji:** 🦊\n");
        let second = renewed(&first, "- Name: Wren");
        assert_eq!(second, "# Identity\n\n- **Emoji:** 🦊\n- Name: Wren\n");
        assert_eq!(
            thing("- **Emoji:** 🦊"),
            Some(("emoji".into(), "🦊".into()))
        );
    }
}
