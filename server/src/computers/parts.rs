//! What can be pressed or filled in on a screen, numbered next to its picture, so an agent can
//! say a number instead of a place. `linux::PARTS` reads the parts in there.

use std::{collections::HashMap, fmt::Write, time::Duration};

use anyhow::{Context, Result};
use serde::{Deserialize, de::DeserializeOwned};
use serde_json::json;
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader, Lines},
    process::{Child, ChildStdin, ChildStdout},
    time::timeout,
};

use super::{
    Computer, Computers,
    commands::{AGENT, AS_AGENT},
    hold::PYTHON,
    linux::PARTS,
};

/// How long an answer may take. Without one, an agent only gets the picture.
const PATIENCE: Duration = Duration::from_secs(4);

/// How many letters a list has at most.
const LETTERS: usize = 10_000;

/// So many parts are known at most. After that, only those on the newest list are.
const KNOWN: usize = 5_000;

/// Something on a screen that can be pressed or filled in.
#[derive(Clone, Deserialize)]
pub struct Part {
    /// What an agent calls it.
    #[serde(skip)]
    pub number: u32,
    /// What its program calls it. Nothing else is ever called that, as long as the computer is on.
    id: String,
    /// Where its upper left corner was, and where to press it.
    corner: (f64, f64),
    at: (f64, f64),
    role: String,
    pub name: String,
    /// What's around it, if there are others with that name. Maybe nothing tells them apart.
    near: Option<String>,
    /// What's filled in or chosen. For a password, that's only whether there is one.
    value: Option<String>,
    /// Such as `focused` or `disabled`.
    flags: Vec<String>,
}

/// What `linux::PARTS` answers.
#[derive(Deserialize)]
struct Seen {
    /// What the page in front is called, or the window if it has none. Menus aren't called anything.
    /// `None` if no window says what's in it.
    title: Option<String>,
    url: Option<String>,
    parts: Vec<Part>,
}

/// The parts that agents were told about. Each one keeps its number for as long as it's there, and
/// no other ever gets that. So a number from an older list is never wrong.
#[derive(Default)]
pub struct Parts {
    last: u32,
    numbers: HashMap<String, u32>,
    known: HashMap<u32, Part>,
}

/// Knows where the parts of a screen are, for as long as this is kept.
pub struct Reader {
    line: ChildStdin,
    answers: Lines<BufReader<ChildStdout>>,
    _program: Child,
}

impl Computers {
    /// Begin to read what a screen says. That takes a moment, but nobody has to wait for it yet.
    pub(super) async fn reader(&self, computer: &Computer) -> Result<Reader> {
        let order = [&AGENT[..], &PYTHON, &["parts"]].concat();
        let mut program = self.lima()?.open(&computer.id, &order)?;
        let mut line = program.stdin.take().context("it has an input")?;
        let answers = program.stdout.take().context("it has an output")?;
        let script = format!("{AS_AGENT}\0{}\n{PARTS}", PARTS.len());
        let write = timeout(PATIENCE, line.write_all(script.as_bytes())).await;
        write.context("it took too long")??;
        Ok(Reader {
            line,
            answers: BufReader::new(answers).lines(),
            _program: program,
        })
    }
}

impl Reader {
    /// What there is now, in words for a model. `None` if the screen says nothing.
    pub async fn list(&mut self, computer: &Computer) -> Result<Option<String>> {
        let seen = self.ask("").await?;
        Ok(super::lock(&computer.parts).list(seen))
    }

    /// Where to press a part, once it stands still. `None` if it's gone, or if it's called something
    /// else by now, such as "Pause" instead of "Play".
    pub async fn find(&mut self, part: &Part) -> Result<Option<(f64, f64)>> {
        let question = format!("{} {}", part.id, part.name);
        let corner: Option<(f64, f64)> = self.ask(&question).await?;
        let (left, top) = part.corner;
        Ok(corner.map(|(x, y)| (part.at.0 + x - left, part.at.1 + y - top)))
    }

    async fn ask<T: DeserializeOwned>(&mut self, question: &str) -> Result<T> {
        let answer = async {
            let question = format!("{question}\n");
            self.line.write_all(question.as_bytes()).await?;
            let answer = self.answers.next_line().await?;
            answer.context("this screen says nothing about itself")
        };
        let answer = timeout(PATIENCE, answer).await;
        let answer = answer.context("it took too long")??;
        Ok(serde_json::from_str(&answer)?)
    }
}

impl Computer {
    /// What has this number on a list.
    pub fn part(&self, number: u32) -> Option<Part> {
        super::lock(&self.parts).known.get(&number).cloned()
    }
}

impl Parts {
    /// Once the computer was off, its programs call everything something else.
    pub fn forget(&mut self) {
        self.numbers.clear();
        self.known.clear();
    }

    /// Give every part its number, and write down what there is. Parts in the same box share a line.
    fn list(&mut self, seen: Seen) -> Option<String> {
        if seen.parts.is_empty() {
            return None;
        }
        if self.known.len() > KNOWN {
            self.forget();
        }
        let front = match (&seen.title, &seen.url) {
            (Some(title), Some(url)) => {
                format!("In front is the page {} at {}. ", json!(title), json!(url))
            }
            (Some(title), None) if title.trim().is_empty() => String::new(),
            (Some(title), None) => format!("In front is {}. ", json!(title)),
            (None, _) => "No window in front says what's in it, so go by the picture. ".into(),
        };
        let mut list = format!("{front}What can be pressed or filled in, with its number:");
        let (all, mut home) = (seen.parts.len(), None);
        for (place, mut part) in seen.parts.into_iter().enumerate() {
            if list.len() > LETTERS {
                let missing = all - place;
                let _ = write!(
                    list,
                    "\n… and {missing} more. Only the picture shows those."
                );
                break;
            }
            let near = part.near.clone().filter(|near| !near.is_empty());
            match &near {
                Some(near) if home.as_ref() == Some(near) => list.push_str("; "),
                Some(near) => {
                    let _ = write!(list, "\nIn {}: ", json!(near));
                }
                None => list.push('\n'),
            }
            home = near;
            part.number = self.number(&part);
            let _ = write!(list, "{part}");
            self.known.insert(part.number, part);
        }
        Some(list)
    }

    fn number(&mut self, part: &Part) -> u32 {
        *self.numbers.entry(part.id.clone()).or_insert_with(|| {
            self.last += 1;
            self.last
        })
    }
}

impl Part {
    /// Whether someone types here. Then a click doesn't move anything.
    pub fn is_field(&self) -> bool {
        ["entry", "text", "password text", "spin button"].contains(&&*self.role)
    }

    /// What it is, in a few words, such as `button "Sign in"`. Names come from pages, so they're in
    /// quotes.
    fn kind(&self) -> String {
        match &*self.name {
            "" => self.role.clone(),
            name => format!("{} {}", self.role, json!(name)),
        }
    }

    /// The same for someone who doesn't see the list any longer.
    pub fn about(&self) -> String {
        match self.near.as_deref() {
            None | Some("") => self.kind(),
            Some(near) => format!("{} in {}", self.kind(), json!(near)),
        }
    }
}

/// How it's written on a list.
impl std::fmt::Display for Part {
    fn fmt(&self, line: &mut std::fmt::Formatter) -> std::fmt::Result {
        write!(line, "{} {}", self.number, self.kind())?;
        let is_clear = match self.near.as_deref() {
            None => !self.name.is_empty(),
            Some(near) => !near.is_empty(),
        };
        if !is_clear {
            write!(line, " at ({}, {})", self.at.0, self.at.1)?;
        }
        if let Some(value) = &self.value {
            write!(line, ": {}", json!(value))?;
        }
        for flag in &self.flags {
            write!(line, ", {flag}")?;
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn part(id: &str, name: &str) -> Part {
        Part {
            number: 0,
            id: id.into(),
            corner: (10.0, 20.0),
            at: (15.0, 26.0),
            role: "button".into(),
            name: name.into(),
            near: None,
            value: None,
            flags: Vec::new(),
        }
    }

    fn seen(parts: Vec<Part>) -> Seen {
        Seen {
            title: Some("A \"shop\"".into()),
            url: Some("https://example.com/".into()),
            parts,
        }
    }

    #[test]
    fn a_part_keeps_its_number_and_no_other_gets_it() {
        let mut parts = Parts::default();
        let first = parts.list(seen(vec![part("a", "Buy"), part("b", "")]));
        let first = first.unwrap();
        let front = r#"In front is the page "A \"shop\"" at "https://example.com/". "#;
        assert!(first.starts_with(front), "{first}");
        assert!(
            first.ends_with("\n1 button \"Buy\"\n2 button at (15, 26)"),
            "{first}"
        );

        // Others with the same name, in two boxes. Nothing tells the last one from them.
        let pay = |id: &str, near: &str| Part {
            near: Some(near.into()),
            flags: vec!["disabled".into()],
            ..part(id, "Pay \"now\"")
        };
        let others = [
            pay("c", "$40"),
            pay("d", "$40"),
            pay("e", "$50"),
            pay("f", ""),
        ];
        let again = part("a", "Buy");
        let second = parts.list(seen(others.into_iter().chain([again]).collect()));
        let button = |n: u32| format!("{n} button \"Pay \\\"now\\\"\"");
        let lines = format!(
            "\nIn \"$40\": {}, disabled; {}, disabled\nIn \"$50\": {}, disabled\n{} at (15, 26), \
             disabled\n1 button \"Buy\"",
            button(3),
            button(4),
            button(5),
            button(6)
        );
        assert!(second.unwrap().ends_with(&lines), "{lines}");
        assert_eq!(
            parts.known[&5].about(),
            "button \"Pay \\\"now\\\"\" in \"$50\""
        );

        parts.forget();
        let third = parts.list(seen(vec![part("a", "Buy")])).unwrap();
        assert!(third.ends_with("\n7 button \"Buy\""), "{third}");
        assert!(parts.list(seen(Vec::new())).is_none());
    }

    #[test]
    fn a_long_list_is_cut() {
        let all = (0..2_000).map(|n| part(&n.to_string(), "Like"));
        let list = Parts::default().list(seen(all.collect())).unwrap();
        assert!((LETTERS..LETTERS + 200).contains(&list.len()));
        let there = list.lines().count() - 2;
        let end = format!(
            "\n… and {} more. Only the picture shows those.",
            2_000 - there
        );
        assert!(list.ends_with(&end), "{end}");
    }
}
