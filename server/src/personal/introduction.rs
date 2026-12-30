//! How the agent gets to know the user at once: it reads what other agents here know about them,
//! one time, and sums that up. Nothing of it is kept until the user says that it's right.

use std::{
    path::PathBuf,
    time::{Duration, Instant},
};

use anyhow::Result;
use futures_util::future::join_all;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::{fs, sync::mpsc::UnboundedSender};

use super::{
    Personal,
    clock::{self, Introduced},
    context::now,
    providers::{Answer, Event, Request, Trouble},
    scopes::memory,
    secrets,
    turn::Why,
};
use crate::{
    objects::{Invalid, new_id},
    working::{
        Found,
        agent::{Known, Notes, Past},
        from_home,
    },
};

/// How many letters it reads in all, and of a single file.
const ALL: usize = 60_000;
const OF_ONE: usize = 16_000;

/// How many folders of an agent it hears of, and how many sessions in each.
const FOLDERS: usize = 12;
const SESSIONS: usize = 5;

/// How many lines the user can keep at once, and how long each of them can be.
const MOST: usize = 40;
const LONGEST: usize = 300;

/// How much it thinks about that. The user waits for it.
const EFFORT: &str = "low";

/// How long it holds back its greeting, once a client says that it introduces the user.
const PATIENCE: Duration = Duration::from_secs(30 * 60);

/// What a line is about.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum About {
    /// What people call the user.
    Name,
    You,
    /// What they're busy with.
    Work,
    /// How they like things.
    Ways,
}

impl About {
    /// Each of them, what the model calls it, and how many lines of it are enough.
    const ALL: [(Self, &str, usize); 4] = [
        (Self::Name, "name", 1),
        (Self::You, "you", 5),
        (Self::Work, "work", 5),
        (Self::Ways, "ways", 5),
    ];
}

/// One thing about the user.
#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(deny_unknown_fields)]
pub struct Line {
    pub about: About,
    pub text: String,
}

/// What happens while it gets to know the user.
#[derive(Debug, PartialEq)]
pub enum News {
    /// It read what this agent knows.
    Read(&'static str),
    /// This model thinks about all that now.
    Thinks(String),
    /// It found out something.
    Found(Line),
}

impl Personal {
    /// Whether they know each other, and when the user was introduced, if that's how it began.
    pub fn introduced(&self) -> Result<Value> {
        let introduced = self.plans()?.introduced;
        let met = introduced.is_some() || !self.is_new(&self.home()?.id);
        Ok(json!({
            "object": "introduction",
            "met": met,
            "introduced_at": introduced.map(|one| one.at),
        }))
    }

    /// The same, with what there is to read about the user on this computer.
    pub async fn introduction(&self) -> Result<Value> {
        let found = match self.working() {
            Some(working) => working.look_around().await,
            None => Vec::new(),
        };
        let mut shown = self.introduced()?;
        shown["agents"] = found.iter().map(show).collect();
        Ok(shown)
    }

    /// A client introduces the user now. Until that's over, the agent doesn't say hello.
    pub fn hold_back(&self) {
        self.lock().holds_back_until = Some(Instant::now() + PATIENCE);
    }

    pub fn holds_back(&self) -> bool {
        let until = self.lock().holds_back_until;
        until.is_some_and(|until| until > Instant::now())
    }

    /// Read what the user allows, by the IDs of the sources, and sum it up. Each thing is told as
    /// soon as it's known. Nobody is asked if there's nothing to read.
    pub async fn get_to_know(
        &self,
        sources: &[String],
        report: &UnboundedSender<News>,
    ) -> Result<(), Trouble> {
        let broken = |error: anyhow::Error| Trouble::Over(format!("{error:#}."));
        let read = self.gather(sources, report).await;
        if read.is_empty() {
            return Ok(());
        }
        // It has nothing to do with the talk that they'll have.
        let (id, head) = (new_id("conv"), self.assignment());
        let patience = self.settings().map_err(broken)?.patience();
        let mut choice = self.choose(&Why::Met, &(None, None))?;
        loop {
            let entry = choice.line.entry();
            let _ = report.send(News::Thinks(entry.name.clone()));
            let effort = self.fit(entry, Some(EFFORT.into()));
            let read: String = read.chars().take(self.room(entry)).collect();
            let content = json!([{ "type": "input_text", "text": read }]);
            let request = Request {
                conversation: &id,
                model: &entry.model,
                effort: effort.as_deref(),
                head: &head,
                items: vec![json!({ "type": "message", "role": "user", "content": content })],
                tools: Vec::new(),
            };
            let mut found = Lines::default();
            let ask =
                self.providers
                    .ask(&entry.provider, &request, choice.line.is_last(), patience);
            match found.fill(ask.await, report).await {
                // Someone else would say the same things again.
                Err(trouble) if trouble.is_only_here() && found.is_empty() => {
                    choice.line.pass_on(trouble)?;
                }
                done => return done,
            }
        }
    }

    /// What the model has to do. What it knows already should stay out.
    fn assignment(&self) -> String {
        let languages = self.language().unwrap_or_else(|| "en".into());
        let mut text = include_str!("introduction.md").trim().to_owned();
        text = text.replace("{languages}", &languages);
        for (_, name, most) in About::ALL {
            text = text.replace(&format!("{{{name}}}"), &most.to_string());
        }
        let known = memory::known(&self.files, self.way());
        if !known.is_empty() {
            text.push_str("\n\nYou know this already, so leave it out:\n\n");
            text.push_str(&known);
        }
        text
    }

    /// All that the user allows, what they said themselves first.
    async fn gather(&self, wanted: &[String], report: &UnboundedSender<News>) -> String {
        let Some(working) = self.working() else {
            return String::new();
        };
        let found = working.look_around().await;
        let read = found.iter().map(|one| async {
            let (id, name) = (one.about.id, one.about.name);
            let wants = |kind| wanted.contains(&source(id, kind));
            let mut parts = Vec::new();
            for notes in one.notes.iter().filter(|notes| wants(kind(notes.kind))) {
                parts.extend(read(notes, name).await);
            }
            if wants(WORK) {
                let folders = &one.folders[..one.folders.len().min(FOLDERS)];
                let lately = working.lately(id, folders, SESSIONS).await;
                parts.extend(work(&lately, name));
            }
            if !parts.is_empty() {
                let _ = report.send(News::Read(id));
            }
            parts
        });
        let mut parts = join_all(read).await.concat();
        parts.sort_by_key(|(rank, _)| *rank);
        let parts: Vec<_> = parts.into_iter().map(|(_, text)| text).collect();
        parts.join("\n\n").chars().take(ALL).collect()
    }

    /// The user read these, and they're right. Without any, they'd rather tell it themselves. From
    /// here on, the two know each other, or are about to.
    pub fn introduce(&self, lines: &[Line]) -> Result<()> {
        let invalid = |message: String| Err(Invalid::new("lines", message).into());
        if lines.len() > MOST {
            return invalid(format!("There can be up to {MOST} of them."));
        }
        let too_long = |line: &&Line| line.text.chars().count() > LONGEST;
        if let Some(line) = lines.iter().find(too_long) {
            return invalid(format!(
                "Each has up to {LONGEST} letters, and this one is longer: {}",
                line.text
            ));
        }
        let of = |wanted: &[About]| {
            let lines = lines.iter().filter(|line| wanted.contains(&line.about));
            let lines = lines.map(|line| tidy(&line.text));
            lines
                .filter(|text| !text.is_empty())
                .collect::<Vec<String>>()
        };
        let name = of(&[About::Name]).into_iter().next();
        let (user, work) = (of(&[About::You, About::Ways]), of(&[About::Work]));
        let kept = usize::from(name.is_some()) + user.len() + work.len();
        {
            let _one_at_a_time = super::turn::lock(&self.writing);
            memory::learn(&self.files, self.way(), name.as_deref(), &user, &work)?;
        }
        self.lock().holds_back_until = None;
        self.change_plans(|plans| {
            let before = plans.introduced.map_or(0, |one| one.kept);
            plans.introduced = Some(Introduced {
                at: now(),
                kept: before + kept,
            });
        })
    }
}

/// Something to read, and how far back it comes in line.
type Part = (u8, String);

/// What an agent keeps in files, without anything that's secret.
async fn read(notes: &Notes, agent: &str) -> Vec<Part> {
    let (rank, title) = match notes.kind {
        Known::Instructions => (0, "What the user told"),
        Known::Memory => (1, "What was learned about the user by"),
        Known::Projects => (3, "What was learned in one project by"),
    };
    let mut parts = Vec::new();
    for file in &notes.files {
        let text = fs::read_to_string(file).await.unwrap_or_default();
        let text: String = secrets::without(&text).chars().take(OF_ONE).collect();
        if !text.trim().is_empty() {
            let place = from_home(file);
            parts.push((
                rank,
                format!("# {title} {agent}: `{place}`\n\n{}", text.trim()),
            ));
        }
    }
    parts
}

/// Where the user worked with an agent, and on what. Only the titles of sessions say that.
fn work(lately: &[(PathBuf, Vec<Past>)], agent: &str) -> Option<Part> {
    let folders = lately.iter().map(|(folder, sessions)| {
        let titles = sessions.iter().map(|one| {
            let title = secrets::without(&one.title);
            format!("\n  - {}: {title}", clock::at(one.updated_at))
        });
        format!("- `{}`{}", from_home(folder), titles.collect::<String>())
    });
    let folders: Vec<_> = folders.collect();
    let title = "Where the user worked last, and on what, with";
    (!folders.is_empty()).then(|| (2, format!("# {title} {agent}\n\n{}", folders.join("\n"))))
}

/// What a client can show of an agent, and what the user can let it read there.
fn show(found: &Found) -> Value {
    let about = found.about;
    let notes = found.notes.iter().map(|Notes { kind: what, files }| {
        json!({
            "id": source(about.id, kind(*what)),
            "kind": what,
            "files": files,
            // What's only about single projects says little about the user, and can be private.
            "suggested": *what != Known::Projects,
        })
    });
    let work = (!found.folders.is_empty()).then(|| {
        json!({
            "id": source(about.id, WORK),
            "kind": WORK,
            "folders": found.folders.iter().take(FOLDERS).collect::<Vec<_>>(),
            "suggested": true,
        })
    });
    json!({
        "id": about.id,
        "name": about.name,
        "installed": found.is_installed,
        "signed_in": found.is_signed_in,
        "sign_in": about.sign_in,
        "site": about.site,
        "folders": found.folders.len(),
        "sources": notes.chain(work).collect::<Vec<_>>(),
    })
}

/// Where the user worked, and on what. Agents don't write that down for themselves.
const WORK: &str = "work";

fn kind(known: Known) -> &'static str {
    match known {
        Known::Instructions => "instructions",
        Known::Memory => "memory",
        Known::Projects => "projects",
    }
}

fn source(agent: &str, kind: &str) -> String {
    format!("{agent}/{kind}")
}

/// What a model writes, taken apart into lines while it comes.
#[derive(Default)]
struct Lines {
    /// The one that isn't complete yet.
    rest: String,
    found: Vec<Line>,
}

impl Lines {
    /// Take all that's in an answer, and tell each line once it's complete.
    async fn fill(
        &mut self,
        answer: Result<Answer, Trouble>,
        report: &UnboundedSender<News>,
    ) -> Result<(), Trouble> {
        let mut answer = answer?;
        loop {
            let (new, is_over) = match answer.next().await? {
                Event::Text { delta, .. } => (self.hear(&delta), false),
                Event::End(_) => (self.hear("\n"), true),
                _ => continue,
            };
            for line in new {
                let _ = report.send(News::Found(line));
            }
            if is_over {
                return Ok(());
            }
        }
    }

    /// More of it is there. Returns what's complete by now, and wasn't before.
    fn hear(&mut self, text: &str) -> Vec<Line> {
        self.rest.push_str(text);
        let mut new = Vec::new();
        while let Some(end) = self.rest.find('\n') {
            let text: String = self.rest.drain(..=end).collect();
            let Some(line) = line(&text) else { continue };
            let before = self.found.iter().filter(|one| one.about == line.about);
            let most = About::ALL.iter().find(|(about, ..)| *about == line.about);
            if before.count() < most.map_or(0, |(.., most)| *most) {
                self.found.push(line.clone());
                new.push(line);
            }
        }
        new
    }

    fn is_empty(&self) -> bool {
        self.found.is_empty()
    }
}

/// What a line such as `you: Lives by the sea` says, also with the wide colon of Chinese.
/// `None` if it's none of those.
fn line(text: &str) -> Option<Line> {
    let text = text.trim().trim_start_matches(['-', '*', '`', ' ']);
    let (about, text) = text.split_once([':', '\u{ff1a}'])?;
    let about = about.trim_matches(['*', '`', ' ']).to_lowercase();
    let (about, ..) = About::ALL.into_iter().find(|(_, name, _)| *name == about)?;
    let text: String = tidy(text).chars().take(LONGEST).collect();
    (!text.is_empty()).then_some(Line { about, text })
}

/// All in one line, and without what a model puts around it.
fn tidy(text: &str) -> String {
    let words: Vec<_> = text.split_whitespace().collect();
    let text = words.join(" ");
    let text = text.trim_start_matches("** ").trim_matches(['`', '"']);
    secrets::without(text)
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    #[test]
    fn a_line_is_there_once_it_is_complete() {
        let s = scenario();
        let is = |about, key: &str| Line {
            about,
            text: s[key].into(),
        };
        let mut lines = Lines::default();
        assert_eq!(lines.hear("name"), []);
        assert_eq!(lines.hear(&s.fill(": {owner.name}")), []);
        assert_eq!(lines.hear("\nyou"), [is(About::Name, "owner.name")]);
        let more = s.fill(": {owner.does}\n**Work:** {owner.busy}\n");
        let expected = [is(About::You, "owner.does"), is(About::Work, "owner.busy")];
        assert_eq!(lines.hear(&more), expected);
        // Someone has one name, and only so much of the rest is worth telling.
        assert_eq!(lines.hear(&s.fill("name: {owner.nickname}\n")), []);
        assert_eq!(lines.hear(&"ways: Tea\n".repeat(9)).len(), 5);
    }

    #[test]
    fn what_is_none_of_those_is_nothing() {
        for text in ["", "Here you are:", "you:", "you: ``", "The user: a person"] {
            assert_eq!(line(text), None, "{text}");
        }
    }
}
