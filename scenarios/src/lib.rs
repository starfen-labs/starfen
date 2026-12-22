//! The people and things that Starfen's tests talk about, so that all of them speak of the same.
//! The files hold only text, which this reads without a TOML crate, so the stand-ins can too.

use std::{collections::BTreeMap, iter::Peekable, ops::Index, str::Chars, sync::LazyLock};

/// Each owner, agent and task there is, by name.
const OWNERS: [(&str, &str); 1] = [("mia", include_str!("../owners/mia.toml"))];
const AGENTS: [(&str, &str); 1] = [("fen", include_str!("../agents/fen.toml"))];
const TASKS: [(&str, &str); 1] = [("trip", include_str!("../tasks/trip.toml"))];

/// What every scenario has, whoever is in it.
const SHARED: &str = include_str!("../shared.toml");

static SCENARIO: LazyLock<Scenario> = LazyLock::new(|| Scenario::of("mia", "fen", "trip"));

/// The scenario that the tests use.
pub fn scenario() -> &'static Scenario {
    &SCENARIO
}

/// An owner, their agent and a task, with what all scenarios share, by keys such as `files.plan`.
#[derive(Debug)]
pub struct Scenario {
    words: BTreeMap<String, Word>,
}

#[derive(Debug, PartialEq)]
enum Word {
    One(String),
    Many(Vec<String>),
}

impl Scenario {
    /// The owner, agent and task of these names. The owner's keys start with `owner.`, the
    /// agent's with `agent.`, and the others with the section they are in.
    pub fn of(owner: &str, agent: &str, task: &str) -> Self {
        let files = [
            ("owner.", "owners", owner, pick(&OWNERS, owner)),
            ("agent.", "agents", agent, pick(&AGENTS, agent)),
            ("", "tasks", task, pick(&TASKS, task)),
            ("", ".", "shared", Some(SHARED)),
        ];
        let mut words = BTreeMap::new();
        for (prefix, kind, name, text) in files {
            let Some(text) = text else {
                panic!("there's no {kind}/{name}.toml");
            };
            let read =
                read(text).unwrap_or_else(|(line, why)| panic!("{kind}/{name}.toml:{line}: {why}"));
            for (key, word) in read {
                let key = format!("{prefix}{key}");
                assert!(
                    words.insert(key.clone(), word).is_none(),
                    "`{key}` is there twice"
                );
            }
        }
        Self { words }
    }

    /// A list, such as `models.all`.
    pub fn list(&self, key: &str) -> &[String] {
        match self.words.get(key) {
            Some(Word::Many(all)) => all,
            _ => panic!("the scenario has no list `{key}`"),
        }
    }

    /// `template` with each `{key}` in it replaced, as in `{folders.photos}/{files.photo}`.
    pub fn fill(&self, template: &str) -> String {
        let mut filled = String::new();
        let mut rest = template;
        while let Some((before, after)) = rest.split_once('{') {
            let Some((key, after)) = after.split_once('}') else {
                panic!("`{template}` has a {{ without its }}");
            };
            filled.push_str(before);
            filled.push_str(&self[key]);
            rest = after;
        }
        filled + rest
    }
}

impl Index<&str> for Scenario {
    type Output = str;

    fn index(&self, key: &str) -> &str {
        match self.words.get(key) {
            Some(Word::One(text)) => text,
            Some(Word::Many(_)) => panic!("`{key}` is a list"),
            None => panic!("the scenario has no `{key}`"),
        }
    }
}

/// The text of the file of this name.
fn pick(all: &[(&str, &'static str)], name: &str) -> Option<&'static str> {
    all.iter()
        .find(|(one, _)| *one == name)
        .map(|(_, text)| *text)
}

/// Why a file can't be read, and on which line.
type Wrong = (usize, &'static str);

/// The words in a file, by `section.key`: `key = "text"` or `key = ["text", …]`, under `[section]`s.
fn read(text: &str) -> Result<Vec<(String, Word)>, Wrong> {
    let mut found = Vec::new();
    let mut section = String::new();
    let mut lines = text.lines().enumerate().map(|(at, line)| (at + 1, line));
    while let Some((at, line)) = lines.next() {
        let line = line.trim();
        if line.is_empty() || line.starts_with('#') {
            continue;
        }
        if let Some(name) = line
            .strip_prefix('[')
            .and_then(|line| line.strip_suffix(']'))
        {
            section = format!("{}.", named(name.trim(), at)?);
            continue;
        }
        let Some((key, value)) = line.split_once('=') else {
            return Err((at, "a line is `key = value`"));
        };
        let mut value = value.trim().to_owned();
        let word = loop {
            match word(&mut value.chars().peekable()) {
                Ok(word) => break word,
                Err(None) => match lines.next() {
                    Some((_, more)) => value = format!("{value}\n{more}"),
                    None => return Err((at, "a list without its end")),
                },
                Err(Some(why)) => return Err((at, why)),
            }
        };
        found.push((format!("{section}{}", named(key.trim(), at)?), word));
    }
    Ok(found)
}

/// A key or a section's name, as long as it has only letters, digits, `_`, `-` and `.`.
fn named(name: &str, at: usize) -> Result<&str, Wrong> {
    let fine = |c: char| c.is_ascii_alphanumeric() || "_-.".contains(c);
    match !name.is_empty() && name.chars().all(fine) {
        true => Ok(name),
        false => Err((at, "a name has only letters, digits, _, - and .")),
    }
}

/// Text in double quotes, or a list of them, and then at most a comment. `None` if a list goes on.
fn word(chars: &mut Peekable<Chars>) -> Result<Word, Option<&'static str>> {
    let word = if chars.next_if_eq(&'[').is_some() {
        let mut all = Vec::new();
        loop {
            skip(chars);
            if chars.next_if_eq(&']').is_some() {
                break;
            }
            match chars.peek() {
                None => return Err(None),
                Some('"') => all.push(quoted(chars)?),
                Some(_) => return Err(Some("a list holds only text in double quotes")),
            }
            skip(chars);
            if chars.next_if_eq(&',').is_none() && chars.peek().is_some_and(|c| *c != ']') {
                return Err(Some("a comma goes between two texts"));
            }
        }
        Word::Many(all)
    } else {
        Word::One(quoted(chars)?)
    };
    skip(chars);
    match chars.next() {
        None => Ok(word),
        Some(_) => Err(Some("only a comment may follow a value")),
    }
}

/// Text in double quotes, on one line, with `\"`, `\\`, `\n` and `\t` in it if need be.
fn quoted(chars: &mut Peekable<Chars>) -> Result<String, Option<&'static str>> {
    if chars.next() != Some('"') {
        return Err(Some("text is in double quotes"));
    }
    let mut text = String::new();
    loop {
        match chars.next() {
            Some('"') => return Ok(text),
            Some('\\') => text.push(match chars.next() {
                Some('"') => '"',
                Some('\\') => '\\',
                Some('n') => '\n',
                Some('t') => '\t',
                _ => return Err(Some("only \\\", \\\\, \\n and \\t can follow a \\")),
            }),
            Some('\n') | None => return Err(Some("text ends on the line it starts")),
            Some(c) => text.push(c),
        }
    }
}

/// Spaces, line breaks and comments.
fn skip(chars: &mut Peekable<Chars>) {
    while let Some(c) = chars.next_if(|c| c.is_whitespace() || *c == '#') {
        if c == '#' {
            while chars.next_if(|c| *c != '\n').is_some() {}
        }
    }
}

#[cfg(test)]
mod tests {
    use std::{collections::BTreeSet, fs};

    use super::*;

    #[test]
    fn a_file_is_read() {
        let text = "# A comment.\nname = \"Mia\" # Another.\n\n[files]\nplan = \"a \\\"b\\\"\"\nall = [\n  \"one\", # The first.\n  \"two\",\n]\nnone = []\n";
        let one = |text: &str| Word::One(text.into());
        let many = |all: &[&str]| Word::Many(all.iter().map(|one| one.to_string()).collect());
        assert_eq!(
            read(text).unwrap(),
            [
                ("name".into(), one("Mia")),
                ("files.plan".into(), one("a \"b\"")),
                ("files.all".into(), many(&["one", "two"])),
                ("files.none".into(), many(&[])),
            ]
        );
    }

    #[test]
    fn a_file_that_says_more_is_not_read() {
        for (text, line) in [
            ("a = 'b'\n", 1),
            ("\na = \"b\nc = \"d\"\n", 2),
            ("a = [\"b\" \"c\"]\n", 1),
            ("a = [\"b\",\n", 1),
            ("a = 1\n", 1),
            ("a b = \"c\"\n", 1),
            ("[a b]\n", 1),
            ("a = \"b\" c\n", 1),
            ("a = \"\\u00e9\"\n", 1),
        ] {
            assert_eq!(read(text).unwrap_err().0, line, "{text}");
        }
    }

    #[test]
    fn a_template_is_filled() {
        let scenario = scenario();
        let both = format!(
            "{} and {}",
            &scenario["owner.name"], &scenario["agent.name"]
        );
        assert_eq!(scenario.fill("{owner.name} and {agent.name}"), both);
        assert_eq!(scenario.fill("nothing to fill"), "nothing to fill");
    }

    #[test]
    fn every_owner_agent_and_task_has_the_same_keys() {
        let keys = |text: &str| -> BTreeSet<String> {
            read(text)
                .unwrap()
                .into_iter()
                .map(|(key, _)| key)
                .collect()
        };
        for all in [&OWNERS[..], &AGENTS[..], &TASKS[..]] {
            let (first, text) = all[0];
            for &(name, other) in all {
                assert_eq!(
                    keys(other),
                    keys(text),
                    "{name} has other keys than {first}"
                );
            }
        }
        for (owner, _) in OWNERS {
            for (agent, _) in AGENTS {
                for (task, _) in TASKS {
                    Scenario::of(owner, agent, task);
                }
            }
        }
    }

    #[test]
    fn every_file_is_listed() {
        let here = env!("CARGO_MANIFEST_DIR");
        for (kind, all) in [
            ("owners", &OWNERS[..]),
            ("agents", &AGENTS[..]),
            ("tasks", &TASKS[..]),
        ] {
            let mut there: Vec<String> = fs::read_dir(format!("{here}/{kind}"))
                .unwrap()
                .map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
                .collect();
            let mut listed: Vec<String> =
                all.iter().map(|(name, _)| format!("{name}.toml")).collect();
            there.sort();
            listed.sort();
            assert_eq!(
                there, listed,
                "list each file in {kind}/ at the top of lib.rs"
            );
        }
    }
}
