//! Commands and helpers that go on in the background of a session outside of Starfen. Nobody tells
//! what still runs there, but the session's own file has when each began, and when it was over.

use std::{
    collections::HashSet,
    fs::{self, File},
    io::{Read, Seek, SeekFrom},
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

use anyhow::Result;
use jiff::Timestamp;
use memchr::memmem;
use serde::Deserialize;
use serde_json::Value;

use super::history::{self, ENOUGH};
use crate::working::agent::{Helped, Left, Task, TaskKind, TaskStatus};

/// A call is at most this many bytes before its answer, or else its command has no name here.
const BEFORE: u64 = 256 << 10;

/// Only so many that failed are kept.
const MOST_BROKEN: usize = 5;

/// What was read of a session up to now, so that the next look only has to read what is new.
#[derive(Default)]
pub struct Behind {
    read_to: u64,
    left: Vec<Left>,
    /// The helpers that run, each after the call that sent it off.
    calls: Vec<(String, String)>,
    /// The helpers that are over, however that came.
    over: HashSet<String>,
    /// When the folder of the helpers changed last, if all of it was looked through since.
    listed: Option<SystemTime>,
}

/// What Claude Code writes down about a helper, next to the file with all that it says and does.
#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct About {
    description: String,
    tool_use_id: String,
    finished: bool,
}

impl About {
    fn read(folder: &Path, id: &str) -> Option<Self> {
        let about = fs::read(folder.join(format!("agent-{id}.meta.json"))).ok()?;
        serde_json::from_slice(&about).ok()
    }

    fn task(&self, id: &str, lines: &Path) -> Task {
        let name = match self.description.trim() {
            "" => "A helper",
            name => name,
        };
        let mut task = Left::helper(Task::new(id.into(), name.into())).task;
        task.started_at = seconds(lines, fs::Metadata::created);
        if self.finished {
            task.status = TaskStatus::Completed;
        }
        task
    }
}

/// Where the helpers of a session are, and the file with all that one of them says and does.
fn helpers(session: &Path) -> PathBuf {
    session.with_extension("").join("subagents")
}

fn lines(folder: &Path, id: &str) -> PathBuf {
    folder.join(format!("agent-{id}.jsonl"))
}

/// One of the times of a file, in Unix time.
fn seconds(
    file: &Path,
    which: impl Fn(&fs::Metadata) -> std::io::Result<SystemTime>,
) -> Option<i64> {
    let time = which(&file.metadata().ok()?).ok()?;
    i64::try_from(time.duration_since(UNIX_EPOCH).ok()?.as_secs()).ok()
}

/// A helper of a session with what was said and done in it, or `None` if it has none called that.
pub fn helped(files: &Path, session: &str, helper: &str) -> Result<Option<Helped>> {
    // Its name becomes a part of the name of a file.
    let is_name = |name: &str| name.chars().all(|one| one.is_ascii_alphanumeric());
    let session = history::find(files, session).filter(|_| is_name(helper));
    let Some(folder) = session.as_deref().map(helpers) else {
        return Ok(None);
    };
    let (about, lines) = (About::read(&folder, helper), lines(&folder, helper));
    let Some(task) = about.map(|about| about.task(helper, &lines)) else {
        return Ok(None);
    };
    let items = history::helper(&lines)?;
    Ok(Some(Helped { task, items }))
}

impl Behind {
    /// What still runs, and what failed since the first look. `began` is when the process that has the
    /// session began, in Unix time: what ran in one before that ended with it.
    pub fn look(&mut self, file: &Path, began: i64) -> Vec<Left> {
        self.meet(&helpers(file), began);
        // If it can't be read now, it's read the next time.
        let _ = self.read_on(file);
        let is_helper = |one: &Left| one.task.kind == Some(TaskKind::Agent);
        let is_new = |one: &Left| one.task.started_at.is_none_or(|at| at >= began);
        self.left.retain(|one| is_helper(one) || is_new(one));
        self.left.clone()
    }

    /// The helpers that began, and those of them that say that they are done. Each has two files.
    fn meet(&mut self, folder: &Path, began: i64) {
        for (_, id) in self.calls.clone() {
            if About::read(folder, &id).is_none_or(|about| about.finished) {
                self.end(&id, false);
            }
        }
        let changed = folder.metadata().and_then(|folder| folder.modified()).ok();
        if changed.is_none() || changed == self.listed {
            return;
        }
        let entries = fs::read_dir(folder).into_iter().flatten().flatten();
        let names = entries.filter_map(|entry| entry.file_name().into_string().ok());
        let (mut is_all, mut new) = (true, Vec::new());
        for name in names {
            let id = name.strip_prefix("agent-");
            let Some(id) = id.and_then(|id| id.strip_suffix(".meta.json")) else {
                continue;
            };
            if self.over.contains(id) || self.calls.iter().any(|(_, known)| known == id) {
                continue;
            }
            // One that is being written is read the next time.
            let Some(about) = About::read(folder, id) else {
                is_all = false;
                continue;
            };
            let lines = lines(folder, id);
            // What ran in a process before this one ended with it.
            let is_ours = seconds(&lines, fs::Metadata::modified).is_some_and(|at| at >= began);
            if about.finished || !is_ours {
                self.over.insert(id.into());
                continue;
            }
            new.push((about.task(id, &lines), about.tool_use_id));
        }
        // The folder has them in no order.
        new.sort_by(|(one, _), (other, _)| {
            (one.started_at, &one.id).cmp(&(other.started_at, &other.id))
        });
        for (task, call) in new {
            self.calls.push((call, task.id.clone()));
            self.left.push(Left::helper(task));
        }
        self.listed = changed.filter(|_| is_all);
    }

    /// Take away one that failed. `false` if there's none like that.
    pub fn forget(&mut self, task: &str) -> bool {
        let before = self.left.len();
        self.left
            .retain(|one| one.task.id != task || one.task.status != TaskStatus::Failed);
        self.left.len() < before
    }

    fn read_on(&mut self, file: &Path) -> std::io::Result<()> {
        let mut file = File::open(file)?;
        let size = file.metadata()?.len();
        if size < self.read_to {
            *self = Self::default();
        }
        if size == self.read_to {
            return Ok(());
        }
        let is_first = self.read_to == 0;
        let new = self.read_to.max(size.saturating_sub(ENOUGH));
        let from = new.saturating_sub(BEFORE);
        file.seek(SeekFrom::Start(from))?;
        let mut text = Vec::new();
        file.take(size - from).read_to_end(&mut text)?;
        // The last line may only be there in part.
        let Some(end) = memchr::memrchr(b'\n', &text) else {
            return Ok(());
        };
        let new = usize::try_from(new - from).unwrap_or_default();
        let mut at = 0;
        for line in text[..=end].split_inclusive(|byte| *byte == b'\n') {
            if at >= new {
                self.hear(line, &text[..at], is_first);
            }
            at += line.len();
        }
        self.read_to = from + end as u64 + 1;
        Ok(())
    }

    /// A line of the session. `before` is what came right before it.
    fn hear(&mut self, line: &[u8], before: &[u8], is_first: bool) {
        // Hardly any line has one of these, and some are very long.
        let has = |word: &str| memmem::find(line, word.as_bytes()).is_some();
        let is_answer = self
            .calls
            .iter()
            .any(|(call, _)| !call.is_empty() && has(call));
        let is_sign =
            has("\"backgroundTaskId\"") || has("<task-notification>") || has("\"task_id\"");
        if !is_sign && !is_answer {
            return;
        }
        let Ok(line) = serde_json::from_slice::<Value>(line) else {
            return;
        };
        let result = &line["toolUseResult"];
        if let Some(id) = result["backgroundTaskId"].as_str() {
            self.left.retain(|one| one.task.id != id);
            self.left.extend(began(&line, id, before));
        } else if let Some(id) = result["task_id"].as_str() {
            // The agent stopped it.
            if result["task_type"].is_string() {
                self.end(id, false);
                self.left.retain(|one| one.task.id != id);
            }
        } else if let Some((id, has_failed)) = ended(&line) {
            self.end(id, has_failed && !is_first);
        } else if let Some(id) = self.answered(&line).filter(|_| result["isAsync"] != true) {
            // What its call brought back ends a helper, unless that only says that it's on its way.
            self.end(&id, false);
        }
    }

    /// The helper whose call this line brings something back for.
    fn answered(&self, line: &Value) -> Option<String> {
        let parts = line["message"]["content"].as_array()?.iter();
        let mut calls = parts.filter_map(|part| part["tool_use_id"].as_str());
        let (_, id) = calls.find_map(|call| self.calls.iter().find(|(known, _)| known == call))?;
        Some(id.clone())
    }

    fn end(&mut self, id: &str, has_failed: bool) {
        // A helper that is over in one way isn't asked any more whether it's done.
        if let Some(place) = self.calls.iter().position(|(_, helper)| helper == id) {
            self.calls.remove(place);
            self.over.insert(id.into());
        }
        if !has_failed {
            // It's told more than once, and one that failed is still there the second time.
            self.left
                .retain(|one| one.task.id != id || one.task.status == TaskStatus::Failed);
            return;
        }
        for one in self.left.iter_mut().filter(|one| one.task.id == id) {
            one.task.status = TaskStatus::Failed;
        }
        let is_broken = |one: &Left| one.task.status == TaskStatus::Failed;
        while self.left.iter().filter(|one| is_broken(one)).count() > MOST_BROKEN {
            let oldest = self.left.iter().position(is_broken).unwrap_or_default();
            self.left.remove(oldest);
        }
    }
}

/// A command that went to the background with this line. Its name is in the call before it.
fn began(line: &Value, id: &str, before: &[u8]) -> Option<Left> {
    let path = PathBuf::from(line["toolUseResult"]["backgroundOutputPath"].as_str()?);
    // A file with another name isn't one of those.
    let is_it = path.is_absolute() && path.file_name()? == &*format!("{id}.output");
    let parts = line["message"]["content"].as_array().into_iter().flatten();
    let call = parts.filter_map(|part| part["tool_use_id"].as_str()).next();
    let [description, command] = call
        .and_then(|call| named(call, before))
        .unwrap_or_default();
    let name = [&description, &command]
        .into_iter()
        .find(|name| !name.is_empty());
    let mut task = Task::new(id.into(), name.map_or("A command", String::as_str).into());
    task.runs(&command);
    let at = line["timestamp"].as_str().and_then(|at| at.parse().ok());
    task.started_at = at.map(Timestamp::as_second);
    is_it.then_some(Left { task, path })
}

/// What a call says that it does, and its command.
fn named(call: &str, before: &[u8]) -> Option<[String; 2]> {
    let at = memmem::rfind(before, format!("\"id\":\"{call}\"").as_bytes())?;
    let start = memchr::memrchr(b'\n', &before[..at]).map_or(0, |end| end + 1);
    let end = memchr::memchr(b'\n', &before[at..]).map_or(before.len(), |end| at + end);
    let line: Value = serde_json::from_slice(&before[start..end]).ok()?;
    let mut parts = line["message"]["content"].as_array()?.iter();
    let input = &parts.find(|part| part["id"] == call)?["input"];
    Some(["description", "command"].map(|name| input[name].as_str().unwrap_or_default().into()))
}

/// The ID of what is over, and whether it failed. A line that only talks about one isn't that.
fn ended(line: &Value) -> Option<(&str, bool)> {
    let told = match line["type"].as_str()? {
        "queue-operation" => &line["content"],
        "attachment" => &line["attachment"]["prompt"],
        "user" => &line["message"]["content"],
        _ => return None,
    };
    let told = told
        .as_str()?
        .trim_start()
        .strip_prefix("<task-notification>")?;
    let part = |name: &str| {
        let (_, rest) = told.split_once(&format!("<{name}>"))?;
        Some(rest.split_once(&format!("</{name}>"))?.0)
    };
    // Without a status it only tells how far it is.
    Some((part("task-id")?, part("status")? == "failed"))
}
