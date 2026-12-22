//! What Claude Code remembers: the folders it worked in, and what was said in each session. It
//! writes that down by itself, so Starfen doesn't keep a copy.

use std::{
    cmp::Reverse,
    fs::{self, File},
    io::{BufRead, BufReader, Read, Seek, SeekFrom},
    path::{Path, PathBuf},
    time::UNIX_EPOCH,
};

use anyhow::{Context, Result};
use base64::{Engine, prelude::BASE64_STANDARD as BASE64};
use serde_json::{Value, json};

use super::{ABOUT, reader::Reader, text};
use crate::{
    objects::{Item, Response, Status},
    working::{
        agent::{Attachment, Past, Step},
        live::Live,
        writer::Writer,
    },
};

/// How much of a session to read. Some are more than a gigabyte, and this is still hundreds of
/// messages.
const ENOUGH: u64 = 16 << 20;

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
fn project(files: &Path, folder: &Path) -> PathBuf {
    let name = folder.to_string_lossy();
    let name = name.replace(|letter: char| !letter.is_ascii_alphanumeric(), "-");
    files.join("projects").join(name)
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
        Past::new(id, &title(&path)?, age.as_secs().cast_signed())
    });
    sessions.take(RECENT).collect()
}

/// What a session is called: the name it was given last, or else what the user said first.
fn title(path: &Path) -> Option<String> {
    let lines = |reader: &mut dyn Read| {
        let lines = BufReader::new(reader).lines().map_while(Result::ok);
        let lines = lines.filter_map(|line| serde_json::from_str::<Value>(&line).ok());
        lines.collect::<Vec<_>>()
    };
    let end = lines(&mut tail(path, GLANCE).ok()?);
    let last = |name: &str| end.iter().rev().find_map(|line| line[name].as_str());
    if let Some(title) = last("customTitle").or_else(|| last("aiTitle")) {
        return Some(title.to_owned());
    }
    let start = lines(&mut File::open(path).ok()?.take(GLANCE));
    let mut typed = start.iter().filter_map(typed);
    typed.find(|text| !text.starts_with('/'))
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
    let mut lines = lines.filter_map(|line| serde_json::from_str::<Value>(&line).ok());
    let line = lines.find(|line| line["uuid"] == message);
    let line = line.context("that message is no longer in its session")?;
    Ok(line["parentUuid"].as_str().map(str::to_owned))
}

/// What was said in a session, oldest first, or only what came before the message `until`, read
/// from its JSON Lines file in `files`, the folder where Claude Code keeps everything.
pub fn read(files: &Path, session: &str, until: Option<&str>) -> Result<Vec<Item>> {
    let Some(file) = find(files, session) else {
        return Ok(Vec::new());
    };
    let mut reader = Reader::default();
    let mut writer = Writer::new(Response::new("", ABOUT.id, ""), Live::new("", ""));
    for line in tail(&file, ENOUGH)?.lines() {
        // The last line may be half-written.
        let Ok(line) = serde_json::from_str::<Value>(&line?) else {
            continue;
        };
        if until.is_some() && line["uuid"].as_str() == until {
            break;
        }
        if line["isSidechain"] == true {
            continue; // A subagent's.
        }
        if let Some(text) = typed(&line) {
            let mut content = attachments(&line);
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
            let items = &mut writer.response.output;
            if text.starts_with("/compact") && last > 0 && items[last - 1]["type"] == "compaction" {
                items.swap(last - 1, last);
            }
        }
        if let Some(delta) = printed(&line) {
            let id = text(&line["uuid"]);
            writer.write(Step::Text {
                id: id.clone(),
                delta,
            });
            writer.write(Step::TextDone { id });
        }
        for step in reader.read(&line) {
            writer.write(step);
        }
    }
    writer.end(Status::Completed);
    let items = writer.response.output.into_iter();
    Ok(items.map(Item::stored).collect())
}

/// Each project has a folder of its own. The name of the file is enough to find it.
fn find(files: &Path, session: &str) -> Option<PathBuf> {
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
    // One of its own commands, such as `/compact`.
    if let Some(name) = tagged(&text, "command-name") {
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
