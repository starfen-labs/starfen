//! What Claude Code remembers: the folders it worked in, and what was said in each session. It
//! writes that down by itself, so Starfen doesn't keep a copy.

use std::{
    cmp::Reverse,
    fmt,
    fs::{self, File},
    io::{self, BufRead, BufReader, Read, Seek, SeekFrom},
    iter,
    os::unix::fs::MetadataExt,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::UNIX_EPOCH,
};

use anyhow::{Context, Result};
use base64::{Engine, prelude::BASE64_STANDARD as BASE64};
use memchr::{memmem, memrchr};
use serde::{
    Deserialize, Deserializer, Serialize,
    de::{MapAccess, Visitor},
};
use serde_json::{Map, Value, json, value::RawValue};

use super::{ABOUT, reader::Reader, text, tools};
use crate::{
    objects::{Item, Status},
    store::{Listing, Page},
    working::{
        agent::{At, Attachment, Past, Step},
        writer::Writer,
    },
};

/// How much of a session to read. Some are more than a gigabyte, and this is still hundreds of
/// messages.
pub const ENOUGH: u64 = 16 << 20;

/// How much of it to read first, from the end, and how many times more if that wasn't enough for
/// what a client wants to see.
const FIRST: u64 = 256 << 10;
const MORE: u64 = 4;

/// How much of all sessions to keep in mind, by the size of what was read.
const KEPT: u64 = 3 * ENOUGH;

/// How much to read to find a title.
const GLANCE: u64 = 256 << 10;

/// How many sessions of a folder to list.
const RECENT: usize = 50;

/// The folders it worked in, newest first.
pub fn workspaces(files: &Path) -> Vec<PathBuf> {
    // This one is next to its other files, unless the user moved those.
    let lists = [
        files.join(".claude.json"),
        files.with_file_name(".claude.json"),
    ];
    let list = lists.iter().find_map(|list| fs::read(list).ok());
    let list: Value = serde_json::from_slice(&list.unwrap_or_default()).unwrap_or_default();
    let folders = list["projects"].as_object().into_iter().flatten();
    let folders = folders.map(|(folder, _)| PathBuf::from(folder));
    let mut folders: Vec<_> = folders.collect();
    folders.sort_by_cached_key(|folder| {
        let sessions = fs::metadata(project(files, folder));
        Reverse(sessions.and_then(|sessions| sessions.modified()).ok())
    });
    folders
}

/// Where the sessions of a folder are. The name is its path, with every special character replaced.
pub fn project(files: &Path, folder: &Path) -> PathBuf {
    let name = folder.to_string_lossy();
    let name = name.replace(|letter: char| !letter.is_ascii_alphanumeric(), "-");
    files.join("projects").join(name)
}

/// What it wrote down about each project, those first where it worked last. `MEMORY.md` says what's
/// in the others next to it.
pub fn notes(files: &Path) -> Vec<PathBuf> {
    let folders = workspaces(files).into_iter();
    let notes = folders.map(|folder| project(files, &folder).join("memory/MEMORY.md"));
    notes.collect()
}

/// The newest sessions in a folder.
pub fn sessions(files: &Path, folder: &Path) -> Vec<Past> {
    let folder = folder.canonicalize().unwrap_or_else(|_| folder.into());
    let sessions = fs::read_dir(project(files, &folder));
    let mut sessions: Vec<_> = sessions
        .into_iter()
        .flatten()
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| {
            path.extension()
                .is_some_and(|extension| extension == "jsonl")
        })
        .filter_map(|path| Some((path.metadata().ok()?.modified().ok()?, path)))
        .collect();
    sessions.sort_unstable_by(|one, other| other.cmp(one));
    let sessions = sessions.into_iter().filter_map(|(modified, path)| {
        let age = modified.duration_since(UNIX_EPOCH).ok()?;
        let id = path.file_stem()?.to_str()?.to_owned();
        Past::new(id, &glance(&path).ok()?.title?, age.as_secs().cast_signed())
    });
    sessions.take(RECENT).collect()
}

/// What can be told of a session without reading all of it.
#[derive(Clone)]
pub struct Glance {
    /// The name it was given last, or else what the user said first.
    pub title: Option<String>,
    pub is_named: bool,
    /// What it was at when it wrote something down last.
    pub at: At,
}

pub fn glance(path: &Path) -> Result<Glance> {
    let mut end = Vec::new();
    tail(path, GLANCE)?.read_to_end(&mut end)?;
    let last = |name: &str| {
        // Hardly any line has one, and most are long.
        let named = |line: &&[u8]| memmem::find(line, name.as_bytes()).is_some();
        let mut lines = backwards(&end).filter(named).filter_map(parse);
        lines.find_map(|line| line[name].as_str().map(str::to_owned))
    };
    let name = last("customTitle").or_else(|| last("aiTitle"));
    let is_named = name.is_some();
    let title = match name {
        Some(name) => Some(name),
        None => {
            let mut start = Vec::new();
            File::open(path)?.take(GLANCE).read_to_end(&mut start)?;
            let lines = start.split(|byte| *byte == b'\n').filter_map(parse);
            let mut typed = lines.filter_map(|line| typed(&line));
            typed.find(|text| !text.starts_with('/'))
        }
    };
    let mut lines = backwards(&end).filter_map(parse);
    Ok(Glance {
        title,
        is_named,
        at: lines.find_map(|line| at(&line)).unwrap_or(At::Rest),
    })
}

/// The lines of a text, the last one first.
fn backwards(text: &[u8]) -> impl Iterator<Item = &[u8]> {
    let mut rest = Some(text);
    iter::from_fn(move || {
        let text = rest?;
        let end = memrchr(b'\n', text);
        rest = end.map(|end| &text[..end]);
        Some(&text[end.map_or(0, |end| end + 1)..])
    })
}

/// The name that a long session was given last, if that is further back than a glance goes.
pub fn name(path: &Path) -> Option<String> {
    let mut file = tail(path, ENOUGH).ok()?;
    let mut names = [None, None];
    let mut line = Vec::new();
    while file.read_until(b'\n', &mut line).ok()? > 0 {
        // There is little else in a line with a name.
        let is_name = line.len() < 4 << 10 && memmem::find(&line, b"Title\"").is_some();
        if is_name {
            let about = parse(&line).unwrap_or_default();
            for (name, key) in names.iter_mut().zip(["customTitle", "aiTitle"]) {
                *name = about[key].as_str().map(str::to_owned).or(name.take());
            }
        }
        line.clear();
    }
    names.into_iter().flatten().next()
}

/// What it's at after this line. `None` if that says nothing about it.
fn at(line: &Value) -> Option<At> {
    if line["isSidechain"] == true || line["isMeta"] == true {
        return None;
    }
    let parts = line["message"]["content"].as_array().into_iter().flatten();
    match line["type"].as_str()? {
        "system" if line["subtype"] == "turn_duration" => Some(At::Rest),
        "assistant" => {
            let mut calls = parts.clone().filter(|part| part["type"] == "tool_use");
            if calls.any(|call| tools::asks(&text(&call["name"]))) {
                return Some(At::Question);
            }
            let speaks = parts.clone().all(|part| part["type"] == "text");
            let has_ended = speaks && line["message"]["stop_reason"] != "tool_use";
            Some(if has_ended { At::Rest } else { At::Work })
        }
        // Something was said to it, or came back from a tool.
        "user" => {
            let is_result = parts.clone().any(|part| part["type"] == "tool_result");
            let words = content(line).unwrap_or_default();
            let is_over = words.starts_with("[Request interrupted by user");
            let is_new = is_result || typed(line).is_some_and(|text| !text.starts_with('/'));
            Some(if is_new && !is_over {
                At::Work
            } else {
                At::Rest
            })
        }
        _ => None,
    }
}

/// The last part of a file, from the beginning of a line.
fn tail(path: &Path, most: u64) -> Result<BufReader<File>> {
    let mut file = File::open(path)?;
    let size = file.metadata()?.len();
    if size <= most {
        return Ok(BufReader::new(file));
    }
    file.seek(SeekFrom::Start(size - most))?;
    let mut file = BufReader::new(file);
    file.read_until(b'\n', &mut Vec::new())?;
    Ok(file)
}

/// The ID of what came right before a message, or `None` if it was the first.
pub fn before(files: &Path, session: &str, message: &str) -> Result<Option<String>> {
    let file = find(files, session).context("it no longer has this session")?;
    let lines = tail(&file, ENOUGH)?.lines().map_while(Result::ok);
    let lines = lines.filter(|line| line.contains(message));
    let mut lines = lines.filter_map(|line| parse(line.as_bytes()));
    let line = lines.find(|line| line["uuid"] == message);
    let line = line.context("that message is no longer in its session")?;
    Ok(line["parentUuid"].as_str().map(str::to_owned))
}

/// What was said in a session, oldest first, or only what came before the message `until`. `files`
/// is the folder where Claude Code keeps everything.
pub fn read(files: &Path, session: &str, until: Option<&str>) -> Result<Vec<Item>> {
    let Some(file) = find(files, session) else {
        return Ok(Vec::new());
    };
    let mut reading = Reading::new(session, file, ENOUGH)?;
    reading.go_on(until)?;
    reading.writer.end(Status::Completed);
    let items = reading.writer.response.output.into_iter();
    Ok(items.map(Item::stored).collect())
}

/// What was said and done in a helper's own file, oldest first. It's written like a session, and
/// every line of it is marked as a helper's.
pub fn helper(file: &Path) -> Result<Vec<Item>> {
    let mut reading = Reading::new("", file.into(), ENOUGH)?;
    reading.is_helper = true;
    reading.go_on(None)?;
    let items = reading.writer.response.output.into_iter();
    Ok(items.map(Item::stored).collect())
}

/// What a helper tells its agent at the end can be a call of a tool that is only for that. Then
/// this is the line with those words as it would have said them: they are its last, and no step.
fn handed_back(line: &Value) -> Option<Value> {
    let is_it = |part: &Value| part["type"] == "tool_use" && part["name"] == "SubagentHandback";
    let parts = line["message"]["content"].as_array()?;
    parts.iter().find(|part| is_it(part))?;
    let mut line = line.clone();
    for part in line["message"]["content"].as_array_mut()? {
        if is_it(part) {
            *part = json!({ "type": "text", "text": part["input"]["message"] });
        }
    }
    Some(line)
}

/// What a fork was asked for, as a line of its own. It comes with what its agent's call brought
/// back, after a note that every fork gets.
fn asked(line: &Value) -> Value {
    let parts = line["message"]["content"].as_array().into_iter().flatten();
    let text: Vec<_> = parts.filter_map(|part| part["text"].as_str()).collect();
    let text = text.join("\n");
    let own = text.rsplit_once("</fork-boilerplate>");
    let own = own.map_or(&*text, |(_, own)| own).trim();
    let own = own.strip_prefix("Your directive:").unwrap_or(own).trim();
    let message = json!({ "role": "user", "content": own });
    json!({ "type": "user", "uuid": line["uuid"], "isSidechain": true, "message": message })
}

/// What was read of sessions, the one that a client looked at last at the end. Whoever looks at one
/// asks again and again: for what is new in it, or for what came before. So neither is read twice.
#[derive(Clone, Default)]
pub struct Readings(Arc<Mutex<Vec<Reading>>>);

impl Readings {
    /// A page of what was said in a session, or `None` if what it begins after isn't there. If it
    /// `goes_on`, a call without a result is still at it.
    pub fn page(
        &self,
        files: &Path,
        session: &str,
        page: &Page,
        goes_on: bool,
    ) -> Result<Option<Listing<Item>>> {
        self.page_from(FIRST, files, session, page, goes_on)
    }

    fn page_from(
        &self,
        first: u64,
        files: &Path,
        session: &str,
        page: &Page,
        goes_on: bool,
    ) -> Result<Option<Listing<Item>>> {
        let known = self.take(session).filter(Reading::fits);
        let mut reading = match known {
            Some(known) => known,
            None => match find(files, session) {
                Some(file) => Reading::new(session, file, first)?,
                None => return Ok(page.of(&[], Item::id)),
            },
        };
        reading.go_on(None)?;
        let found = loop {
            let items = &reading.writer.response.output;
            let found = page.of(items, |item| item["id"].as_str().unwrap_or_default());
            // Without one more than it takes, nobody knows whether something comes before.
            let is_enough = page.newest_first && found.as_ref().is_some_and(|one| one.has_more);
            if is_enough || reading.is_all() {
                break found;
            }
            reading = Reading::new(session, reading.file, reading.reach * MORE)?;
            reading.go_on(None)?;
        };
        // Only the end of a long session is read. What a client kept of it may be further back by
        // now: then nothing that it gets to see comes before that.
        let is_past = found.is_none() && page.newest_first && reading.from > 0;
        let nothing = || Listing {
            data: Vec::new(),
            has_more: false,
        };
        let found = found.or_else(|| is_past.then(nothing));
        self.keep(reading);
        Ok(found.map(|Listing { data, has_more }| {
            let shown = |item| if goes_on { item } else { settled(item) };
            let data = data.into_iter().map(shown).map(Item::stored).collect();
            Listing { data, has_more }
        }))
    }

    /// Whoever goes on with one puts it back.
    fn take(&self, session: &str) -> Option<Reading> {
        let mut all = self.lock();
        let place = all.iter().position(|one| one.session == session)?;
        Some(all.remove(place))
    }

    fn keep(&self, reading: Reading) {
        let mut all = self.lock();
        let mut gone: Vec<_> = all
            .extract_if(.., |one| one.session == reading.session)
            .collect();
        all.push(reading);
        let mut size: u64 = all.iter().map(Reading::size).sum();
        while size > KEPT && all.len() > 1 {
            let oldest = all.remove(0);
            size -= oldest.size();
            gone.push(oldest);
        }
        // Letting go of a long one takes a moment, and nobody has to wait for that.
        drop(all);
    }

    fn lock(&self) -> MutexGuard<'_, Vec<Reading>> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// An item of a session where nothing goes on. What has no result by then won't get one.
fn settled(mut item: Value) -> Value {
    if item["status"] == "in_progress" {
        item["status"] = json!("incomplete");
    }
    item
}

/// A session as far as it was read.
struct Reading {
    session: String,
    file: PathBuf,
    /// What tells the file from another one at the same place.
    inode: u64,
    /// How far before the end of the file it was to begin.
    reach: u64,
    /// Where it was begun, and where the next line begins.
    from: u64,
    to: u64,
    /// Whether something began since then. What comes before that is only half of something.
    has_begun: bool,
    /// The message of the agent's that came first.
    first: Option<String>,
    /// Whether this is a helper's own file, and whether what it was asked for is still to come: a
    /// fork begins with its agent's call.
    is_helper: bool,
    is_before_asked: bool,
    reader: Reader,
    writer: Writer,
}

impl Reading {
    fn new(session: &str, file: PathBuf, reach: u64) -> Result<Self> {
        let from = tail(&file, reach)?.stream_position()?;
        Ok(Self {
            session: session.into(),
            inode: file.metadata()?.ino(),
            file,
            reach,
            from,
            to: from,
            has_begun: from == 0,
            first: None,
            is_helper: false,
            is_before_asked: false,
            reader: Reader::default(),
            writer: Writer::past(ABOUT.id),
        })
    }

    fn size(&self) -> u64 {
        self.to - self.from
    }

    /// Whether there is nothing before it, or nothing that clients get to see. One that was read
    /// on for long goes further back than it was to begin.
    fn is_all(&self) -> bool {
        self.from == 0 || self.reach.max(self.size()) >= ENOUGH
    }

    /// Whether the file only got longer since, and this didn't get too long to keep.
    fn fits(&self) -> bool {
        let ends_a_line = || {
            if self.is_up_to_date()? {
                return Ok(true);
            }
            let mut file = File::open(&self.file)?;
            if file.metadata()?.ino() != self.inode {
                return Ok(false);
            }
            file.seek(SeekFrom::Start(self.to.saturating_sub(1)))?;
            let mut last = [0];
            file.read_exact(&mut last).map(|()| last == *b"\n")
        };
        let is_long = self.size() > 2 * ENOUGH;
        !is_long && (self.to == 0 || ends_a_line().unwrap_or(false))
    }

    /// Whether nothing is new in the file. To find that out takes far less than to open it.
    fn is_up_to_date(&self) -> io::Result<bool> {
        let about = self.file.metadata()?;
        Ok(about.ino() == self.inode && about.len() == self.to)
    }

    /// Reads what there is by now, or only what comes before the message `until`.
    fn go_on(&mut self, until: Option<&str>) -> Result<()> {
        if self.is_up_to_date()? {
            return Ok(());
        }
        let mut file = BufReader::new(File::open(&self.file)?);
        file.seek(SeekFrom::Start(self.to))?;
        let mut line = Vec::new();
        while file.read_until(b'\n', &mut line)? > 0 {
            match serde_json::from_slice(&line) {
                Ok(Line(line)) if until.is_some() && line["uuid"].as_str() == until => break,
                Ok(Line(line)) => self.take(&line),
                // The last line may be half-written.
                Err(_) if !line.ends_with(b"\n") => break,
                Err(_) => {}
            }
            self.to += line.len() as u64;
            line.clear();
        }
        Ok(())
    }

    /// Whether something begins with this line that has nothing to do with what comes before it.
    fn begins(&mut self, line: &Value) -> bool {
        match line["type"].as_str() {
            // What came of a command can be written down before the command itself.
            Some("user") => typed(line).is_some_and(|text| !text.starts_with('/')),
            // One message takes several lines.
            Some("assistant") => {
                let message = text(&line["message"]["id"]);
                *self.first.get_or_insert_with(|| message.clone()) != message
            }
            _ => false,
        }
    }

    fn take(&mut self, line: &Value) {
        if self.is_helper && line["type"] == "fork-context-ref" {
            self.is_before_asked = true;
        } else if self.is_before_asked && line["type"] == "user" {
            self.is_before_asked = false;
            self.take_own(&asked(line));
        } else if (line["isSidechain"] == true) == self.is_helper && !self.is_before_asked {
            // In a session, the lines of its subagents are left out, and they have files of their own.
            match handed_back(line).filter(|_| self.is_helper) {
                Some(said) => self.take_own(&said),
                None => self.take_own(line),
            }
        }
    }

    fn take_own(&mut self, line: &Value) {
        self.has_begun = self.has_begun || self.begins(line);
        if !self.has_begun {
            return;
        }
        let writer = &mut self.writer;
        if let Some(text) = typed(line) {
            // What still had no result by then never got one.
            if line["type"] == "user" {
                writer.drop_calls();
            }
            let mut content = attachments(line);
            if !text.is_empty() {
                content.push(json!({ "type": "input_text", "text": text }));
            }
            let last = writer.add_item(json!({
                "id": line["uuid"],
                "type": "message",
                "status": "completed",
                "role": "user",
                "content": content,
            }));
            // It writes this down only once it's done.
            let before = last
                .checked_sub(1)
                .map(|at| &writer.response.output[at]["type"]);
            if text.starts_with("/compact") && before.is_some_and(|kind| kind == "compaction") {
                writer.move_up(last);
            }
        }
        if let Some(delta) = printed(line) {
            let id = text(&line["uuid"]);
            writer.write(Step::Text {
                id: id.clone(),
                delta,
            });
            writer.write(Step::TextDone { id });
        }
        for step in self.reader.read(line) {
            writer.write(step);
        }
    }
}

/// A line of a session. What a tool brought back is in there twice, the second time for the terminal
/// and often with whole files. Of that, only what the user chose is read.
struct Line(Value);

#[derive(Default, Deserialize, Serialize)]
struct Chosen {
    #[serde(default)]
    answers: Value,
}

impl Chosen {
    fn in_what_came_back(shown: &str) -> Self {
        // An MCP server brings back a list, and Serde would take that for the fields, one by one.
        let is_object = shown.starts_with('{');
        let chosen = is_object.then(|| serde_json::from_str(shown).ok());
        chosen.flatten().unwrap_or_default()
    }
}

impl<'de> Deserialize<'de> for Line {
    fn deserialize<D: Deserializer<'de>>(line: D) -> Result<Self, D::Error> {
        struct Parts;

        impl<'de> Visitor<'de> for Parts {
            type Value = Line;

            fn expecting(&self, to: &mut fmt::Formatter) -> fmt::Result {
                to.write_str("a line of a session")
            }

            fn visit_map<A: MapAccess<'de>>(self, mut parts: A) -> Result<Line, A::Error> {
                let mut line = Map::new();
                while let Some(name) = parts.next_key::<String>()? {
                    let part = if name == "toolUseResult" {
                        let shown: &RawValue = parts.next_value()?;
                        json!(Chosen::in_what_came_back(shown.get()))
                    } else {
                        parts.next_value()?
                    };
                    line.insert(name, part);
                }
                Ok(Line(line.into()))
            }
        }

        line.deserialize_map(Parts)
    }
}

fn parse(line: &[u8]) -> Option<Value> {
    let Line(line) = serde_json::from_slice(line).ok()?;
    Some(line)
}

/// Each project has a folder of its own. The name of the file is enough to find it.
pub fn find(files: &Path, session: &str) -> Option<PathBuf> {
    let name = format!("{session}.jsonl");
    let projects = fs::read_dir(files.join("projects")).ok()?;
    let mut files = projects.flatten().map(|project| project.path().join(&name));
    files.find(|file| file.is_file())
}

/// What the user typed, if this line is that. Claude Code also speaks to the model in the user's
/// name, and marks that.
fn typed(line: &Value) -> Option<String> {
    if line["isMeta"] == true || line["isCompactSummary"] == true {
        return None;
    }
    let text = content(line)?;
    // One of its own commands, such as `/compact`. `/clear` only begins the session: nothing was said yet.
    if let Some(name) = tagged(&text, "command-name") {
        if name == "/clear" {
            return None;
        }
        let more = tagged(&text, "command-args").unwrap_or_default();
        return Some(format!("{name} {more}").trim().to_owned());
    }
    if let Some(command) = tagged(&text, "bash-input") {
        return Some(format!("! {command}"));
    }
    let marks = [
        "<task-notification>",
        "<local-command-",
        "<bash-",
        "[Request interrupted by user",
    ];
    let is_empty = text.is_empty() && attachments(line).is_empty();
    let is_typed = !is_empty && !marks.iter().any(|mark| text.starts_with(mark));
    (is_typed && line["type"] != "system").then_some(text)
}

/// What the user said while it was working. It keeps that in another way.
fn interjected(line: &Value) -> Option<&Value> {
    let more = &line["attachment"];
    let is_this = more["type"] == "queued_command" && more["commandMode"] == "prompt";
    is_this.then(|| &more["prompt"])
}

/// The pictures and documents that came with a message, the way OpenAI writes them.
fn attachments(line: &Value) -> Vec<Value> {
    let content = interjected(line).unwrap_or(&line["message"]["content"]);
    let mut parts = content.as_array().into_iter().flatten().peekable();
    let mut found = Vec::new();
    while let Some(part) = parts.next() {
        // A file that Starfen gave it says which one it is, before what it saw of it.
        if let Some(tag) = part["text"]
            .as_str()
            .filter(|text| Attachment::is_tag(text))
        {
            let next = parts.peek().map(|next| &next["type"]);
            let is_picture = next.is_some_and(|kind| kind == "image");
            if next.is_some_and(|kind| kind == "image" || kind == "document") {
                parts.next();
            }
            found.extend(Attachment::read_tag(tag, is_picture));
            continue;
        }
        found.extend(attachment(part));
    }
    found
}

/// One that came as it was, before Starfen kept files.
fn attachment(part: &Value) -> Option<Value> {
    let source = &part["source"];
    let (kind, data) = (text(&source["media_type"]), text(&source["data"]));
    let name = part["title"].as_str().unwrap_or("Document");
    match (part["type"].as_str()?, source["type"].as_str()?) {
        ("image", "base64") => Some(json!({
            "type": "input_image",
            "detail": "auto",
            "image_url": format!("data:{kind};base64,{data}"),
        })),
        ("document", "base64") => Some(json!({
            "type": "input_file",
            "filename": name,
            "file_data": format!("data:{kind};base64,{data}"),
        })),
        ("document", "text") => Some(json!({
            "type": "input_file",
            "filename": name,
            "file_data": format!("data:{kind};base64,{}", BASE64.encode(data)),
        })),
        _ => None,
    }
}

/// What one of its own commands printed, or a command that the user ran in its terminal.
fn printed(line: &Value) -> Option<String> {
    let text = content(line)?;
    let printed = if text.starts_with("<bash-stdout>") {
        let parts = ["bash-stdout", "bash-stderr"].map(|tag| tagged(&text, tag));
        let parts = parts.map(Option::unwrap_or_default).concat();
        format!("```\n{}\n```", parts.trim())
    } else {
        tagged(&text, "local-command-stdout")?.trim().to_owned()
    };
    // The summary that comes with this says more.
    let says_nothing = printed.is_empty() || printed.starts_with("Compacted");
    (!says_nothing).then(|| without_colors(&printed))
}

/// The text of a line about the user or about a command.
fn content(line: &Value) -> Option<String> {
    let content = match line["type"].as_str()? {
        "user" => &line["message"]["content"],
        "system" if line["subtype"] == "local_command" => &line["content"],
        "attachment" => interjected(line)?,
        _ => return None,
    };
    if let Value::String(text) = content {
        return Some(text.clone());
    }
    let parts = content.as_array()?.iter();
    let texts = parts.filter_map(|part| part["text"].as_str());
    let texts: Vec<_> = texts.filter(|text| !Attachment::is_tag(text)).collect();
    Some(texts.join("\n"))
}

/// What's between `<tag>` and `</tag>`.
fn tagged<'a>(text: &'a str, tag: &str) -> Option<&'a str> {
    let (_, rest) = text.split_once(&format!("<{tag}>"))?;
    Some(rest.split_once(&format!("</{tag}>"))?.0)
}

/// Text that was meant for a terminal, without what makes it bold or colorful.
fn without_colors(text: &str) -> String {
    let mut parts = text.split("\u{1b}[");
    let mut plain = parts.next().unwrap_or_default().to_owned();
    for part in parts {
        let end = part.find(|letter: char| letter.is_ascii_alphabetic());
        plain += end.map_or("", |end| &part[end + 1..]);
    }
    plain
}

#[cfg(test)]
mod tests {
    use std::{collections::HashSet, io::Write};

    use scenarios::scenario;
    use tempfile::{TempDir, tempdir};

    use super::*;

    const SESSION: &str = "s1";

    /// A folder as Claude Code has one, with a session in it.
    struct Desk {
        files: TempDir,
        turns: usize,
    }

    impl Desk {
        fn new() -> Self {
            let files = tempdir().unwrap();
            fs::create_dir_all(files.path().join("projects/garden")).unwrap();
            Self { files, turns: 0 }
        }

        fn write(&self, lines: &[Value]) {
            let file = self.files.path().join("projects/garden/s1.jsonl");
            let mut file = File::options()
                .create(true)
                .append(true)
                .open(file)
                .unwrap();
            for line in lines {
                writeln!(file, "{line}").unwrap();
            }
        }

        /// Everything that the order of lines matters for: a message in several lines with results in
        /// between, something said meanwhile, a call that never got its result, and `/compact`.
        fn turn(&mut self) {
            let s = scenario();
            let n = self.turns;
            self.turns += 1;
            let user = |id: &str, content: Value| json!({ "type": "user", "uuid": format!("{id}-{n}"), "message": { "content": content } });
            let agent = |id: &str, block: Value| json!({ "type": "assistant", "message": { "id": format!("{id}-{n}"), "content": [block] } });
            let says = |words: &str| json!({ "type": "text", "text": words });
            let calls = |id: &str| json!({ "type": "tool_use", "id": format!("{id}-{n}"), "name": "Bash", "input": { "command": "ls" } });
            let brings = |id: &str| json!([{ "type": "tool_result", "tool_use_id": format!("{id}-{n}"), "content": s["files.plan"] }]);
            let thought = json!({ "type": "thinking", "thinking": s["chat.look"] });
            self.write(&[
                user("u", json!(s["chat.question"])),
                agent("m", thought),
                agent("m", says(&s["chat.look"])),
                agent("m", calls("t")),
                user("r", brings("t")),
                agent("m", calls("v")),
                json!({ "type": "assistant", "isSidechain": true, "message": { "id": "sub", "content": [says("ls")] } }),
                json!({ "type": "attachment", "uuid": format!("q-{n}"), "attachment": { "type": "queued_command", "commandMode": "prompt", "prompt": s["chat.question"] } }),
                user("w", brings("v")),
                agent("l", says(&s["chat.answer"])),
            ]);
            if n % 3 == 1 {
                self.write(&[agent("o", calls("open"))]);
            }
            if n % 4 == 3 {
                self.write(&[
                    json!({ "type": "system", "subtype": "compact_boundary", "uuid": format!("c-{n}"), "compactMetadata": { "preTokens": 9, "postTokens": 2 } }),
                    json!({ "type": "user", "uuid": format!("s-{n}"), "isCompactSummary": true, "message": { "content": s["chat.answer"] } }),
                    user("k", json!("<command-name>/compact</command-name>")),
                ]);
            }
        }

        /// Goes on for at least so many bytes, with what nobody gets to see.
        fn goes_on(&self, bytes: u64) {
            let s = scenario();
            let kept = s["chat.look"].repeat((1 << 20) / s["chat.look"].len());
            let lines = usize::try_from(bytes.div_ceil(kept.len() as u64)).unwrap();
            let line = json!({ "type": "file-history-snapshot", "snapshot": kept });
            self.write(&vec![line; lines]);
        }

        fn page(&self, readings: &Readings, first: u64, page: &Page) -> Listing<Item> {
            let found = readings.page_from(first, self.files.path(), SESSION, page, false);
            found
                .unwrap()
                .expect("it begins after something that's there")
        }
    }

    /// The items of all pages, from new to old, as a client that goes back gets them.
    fn go_back(desk: &Desk, readings: &Readings, first: u64, limit: u32) -> Vec<Value> {
        let mut all = Vec::new();
        let mut after = None;
        loop {
            let page = Page {
                limit,
                after,
                newest_first: true,
            };
            let Listing { data, has_more } = desk.page(readings, first, &page);
            all.extend(data.iter().map(|item| item.body().clone()));
            if !has_more {
                return all;
            }
            assert_eq!(data.len(), limit as usize);
            after = data.last().map(|item| item.id().to_owned());
        }
    }

    #[test]
    fn pages_from_the_end_are_those_of_the_whole_session() {
        let mut desk = Desk::new();
        for _ in 0..12 {
            desk.turn();
        }
        let whole = || {
            let items = read(desk.files.path(), SESSION, None).unwrap();
            let items: Vec<_> = items.iter().rev().map(|item| item.body().clone()).collect();
            items
        };
        let expected = whole();
        let ids: HashSet<_> = expected.iter().map(|item| text(&item["id"])).collect();
        assert_eq!(ids.len(), expected.len());
        assert!(expected.iter().any(|item| item["status"] == "incomplete"));
        assert!(expected.iter().any(|item| item["type"] == "compaction"));
        for first in [1, 300, 700, 2_000, 1 << 20] {
            for limit in [1, 2, 7, 20, 100] {
                let readings = Readings::default();
                let found = go_back(&desk, &readings, first, limit);
                assert_eq!(found, expected, "from {first} bytes, {limit} at a time");
                // What was read is still in mind, and it's the same.
                assert_eq!(go_back(&desk, &readings, first, limit), expected);
            }
        }
    }

    #[test]
    fn what_is_new_is_read_on() {
        let mut desk = Desk::new();
        let readings = Readings::default();
        let newest = Page {
            limit: 5,
            after: None,
            newest_first: true,
        };
        for _ in 0..8 {
            desk.turn();
            let whole = read(desk.files.path(), SESSION, None).unwrap();
            let expected = newest.of(&whole, Item::id).unwrap();
            let found = desk.page(&readings, 600, &newest);
            let body = |items: &[Item]| items.iter().map(|one| one.body().clone()).collect();
            let (found, expected): (Vec<_>, Vec<_>) = (body(&found.data), body(&expected.data));
            assert_eq!(found, expected);
        }
        assert_eq!(readings.lock().len(), 1);
        let before = readings.lock()[0].to;
        // Another file at the same place is read from its end again.
        fs::remove_file(desk.files.path().join("projects/garden/s1.jsonl")).unwrap();
        for _ in 0..9 {
            desk.turn();
        }
        assert_eq!(desk.page(&readings, 600, &newest).data.len(), 5);
        assert!(readings.lock()[0].from > 0);
        assert!(readings.lock()[0].to > before);
        // Oldest first, there is no way around reading all of it.
        let oldest = Page {
            limit: 1,
            after: None,
            newest_first: false,
        };
        assert_eq!(desk.page(&readings, 600, &oldest).data[0].id(), "u-8");
    }

    #[test]
    fn what_a_client_kept_is_answered_after_a_session_went_on_for_long() {
        let mut desk = Desk::new();
        desk.goes_on(FIRST);
        for _ in 0..12 {
            desk.turn();
        }
        let before = |item: Option<&str>| Page {
            limit: 2,
            after: item.map(str::to_owned),
            newest_first: true,
        };
        // A client reads the end, and keeps that while the session goes on.
        let readings = Readings::default();
        let kept = desk.page(&readings, FIRST, &before(None));
        assert!(kept.has_more && readings.lock()[0].from > 0);
        let first = kept.data[1].id().to_owned();
        desk.goes_on(ENOUGH);
        desk.turn();

        // What was read on since goes further back than is read at once. All of it is there, to
        // its beginning.
        desk.page(&readings, FIRST, &before(None));
        let read = readings.lock()[0].writer.response.output.len();
        let found = go_back(&desk, &readings, FIRST, 2);
        assert_eq!(found.len(), read);
        assert!(found.iter().any(|item| item["id"] == first.as_str()));

        // A server that let go of it reads only the end. Nothing of that comes before what the
        // client kept.
        let fresh = Readings::default();
        let page = desk.page(&fresh, FIRST, &before(Some(&first)));
        assert!(page.data.is_empty() && !page.has_more);
        // From the oldest on, that would leave something out.
        let after = Page {
            newest_first: false,
            ..before(Some(&first))
        };
        let files = desk.files.path();
        assert!(fresh.page(files, SESSION, &after, false).unwrap().is_none());

        // In a session that was read whole, what isn't there is told from what is.
        let mut short = Desk::new();
        short.turn();
        let files = short.files.path();
        let found = Readings::default().page(files, SESSION, &before(Some(&first)), false);
        assert!(found.unwrap().is_none());
    }

    #[test]
    fn only_what_the_user_chose_stands_for_what_came_back() {
        let s = scenario();
        let said = json!({ "type": "text", "text": s["chat.answer"] });
        let chosen = json!({ "answers": { "Which?": s["chat.answer"] } });
        // What tools leave there for the terminal: an MCP server's are lists.
        let shown = [
            chosen.clone(),
            json!({ "stdout": s["chat.look"], "answers": null }),
            json!([said]),
            json!([said, said]),
            json!([]),
            json!(s["chat.look"]),
            Value::Null,
        ];
        let desk = Desk::new();
        for (n, shown) in shown.iter().enumerate() {
            let call = json!({ "type": "tool_use", "id": n.to_string(), "name": "Bash", "input": { "command": "ls" } });
            let result =
                json!([{ "type": "tool_result", "tool_use_id": n.to_string(), "content": [said] }]);
            desk.write(&[
                json!({ "type": "user", "uuid": format!("u{n}"), "message": { "content": s["chat.question"] } }),
                json!({ "type": "assistant", "message": { "id": format!("m{n}"), "content": [call] } }),
                json!({ "type": "user", "uuid": format!("r{n}"), "message": { "content": result }, "toolUseResult": shown }),
            ]);
        }
        let items = read(desk.files.path(), SESSION, None).unwrap();
        let outputs = items
            .iter()
            .filter_map(|item| item.body()["output"].as_str());
        let outputs: Vec<_> = outputs.collect();
        assert_eq!(outputs[0], chosen.to_string());
        assert_eq!(outputs[1..], [&s["chat.answer"]; 6]);
    }

    #[test]
    fn nothing_was_said_in_a_session_that_only_began() {
        let mut desk = Desk::new();
        let user = |id: &str, content: &str| json!({ "type": "user", "uuid": id, "message": { "content": content } });
        desk.write(&[
            user("k", "<command-name>/clear</command-name>"),
            user("o", "<local-command-stdout></local-command-stdout>"),
        ]);
        assert!(read(desk.files.path(), SESSION, None).unwrap().is_empty());
        desk.turn();
        let items = read(desk.files.path(), SESSION, None).unwrap();
        assert_eq!(items[0].id(), "u-0");
    }

    #[test]
    fn an_open_call_is_at_it_only_while_the_session_goes_on() {
        let mut desk = Desk::new();
        desk.turn();
        desk.turn();
        let readings = Readings::default();
        let newest = Page {
            limit: 1,
            after: None,
            newest_first: true,
        };
        for (goes_on, status) in [(true, "in_progress"), (false, "incomplete")] {
            let page = readings.page(desk.files.path(), SESSION, &newest, goes_on);
            let page = page.unwrap().unwrap();
            assert_eq!(page.data[0].id(), "open-1");
            assert_eq!(page.data[0].body()["status"], status);
        }
    }

    #[test]
    fn only_so_much_is_kept_in_mind() {
        let readings = Readings::default();
        let desk = Desk::new();
        let file = desk.files.path().join("projects/garden/s1.jsonl");
        fs::write(&file, "").unwrap();
        for n in 0..10 {
            let mut reading = Reading::new(&format!("s{n}"), file.clone(), FIRST).unwrap();
            reading.to = KEPT / 4;
            readings.keep(reading);
        }
        let kept: Vec<_> = readings
            .lock()
            .iter()
            .map(|one| one.session.clone())
            .collect();
        assert_eq!(kept, ["s6", "s7", "s8", "s9"]);
        // One alone may be longer than that.
        let mut long = Reading::new("s6", file, FIRST).unwrap();
        long.to = 2 * KEPT;
        readings.keep(long);
        assert_eq!(readings.lock().len(), 1);
    }
}
