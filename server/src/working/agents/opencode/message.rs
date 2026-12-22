//! What the user says, the way OpenCode wants to hear it, and back again for the history.

use base64::{Engine, prelude::BASE64_STANDARD as BASE64};
use serde_json::{Value, json};

use super::{list, text};
use crate::working::agent::{Attachment, Content, Message};

/// What it hears if nobody can choose an answer.
pub const IN_WORDS: &str = "The user can't see choices here. Ask in plain words instead.";

/// The parts of a message.
pub fn write(message: Message) -> Vec<Value> {
    let mut parts = files(message.attachments);
    if !message.text.is_empty() {
        parts.push(json!({ "type": "text", "text": message.text }));
    }
    parts
}

/// Each file says which one it is and where, before what it reads of it.
pub fn files(attachments: Vec<Attachment>) -> Vec<Value> {
    let mut parts = Vec::new();
    for attachment in attachments {
        parts.push(json!({ "type": "text", "text": attachment.tag() }));
        let (kind, data) = match attachment.content {
            Content::Picture { kind, data } => (kind, data),
            Content::Pdf { data } => ("application/pdf".into(), data),
            Content::Text { text } => ("text/plain".into(), BASE64.encode(text)),
            Content::Nothing => continue,
        };
        parts.push(json!({
            "type": "file",
            "mime": kind,
            "filename": attachment.name,
            "url": format!("data:{kind};base64,{data}"),
        }));
    }
    parts
}

/// A message from the history, the way OpenAI writes them. `None` if the user didn't write it.
/// `commands` are those that OpenCode has.
pub fn read(message: &Value, commands: &Value) -> Option<Value> {
    let mut parts = list(&message["parts"]).peekable();
    let mut content = Vec::new();
    while let Some(part) = parts.next() {
        // A file that Starfen gave it, and then what it read of that.
        let tag = part["text"]
            .as_str()
            .filter(|text| Attachment::is_tag(text));
        if let Some(tag) = tag.filter(|_| part["type"] == "text") {
            let next = parts.peek().filter(|next| next["type"] == "file");
            let is_picture = next.is_some_and(|next| text(&next["mime"]).starts_with("image/"));
            if next.is_some() {
                parts.next();
            }
            content.extend(Attachment::read_tag(tag, is_picture));
            continue;
        }
        content.extend(read_part(part, commands));
    }
    (!content.is_empty()).then(|| {
        json!({
            "id": message["info"]["id"],
            "type": "message",
            "status": "completed",
            "role": "user",
            "content": content,
        })
    })
}

/// Whether the user said so much that it's probably what a command stands for.
pub fn is_long(message: &Value) -> bool {
    let mut parts = list(&message["parts"]).filter(|part| part["synthetic"] != true);
    let is_long = |part: &Value| text(&part["text"]).lines().count() > 8;
    message["info"]["role"] == "user" && parts.any(is_long)
}

fn read_part(part: &Value, commands: &Value) -> Option<Value> {
    // OpenCode writes such parts itself, for the model.
    if part["synthetic"] == true || part["ignored"] == true {
        return None;
    }
    let said = |text: String| Some(json!({ "type": "input_text", "text": text }));
    match part["type"].as_str()? {
        "text" => {
            let text = part["text"].as_str().filter(|text| !text.is_empty())?;
            let mut commands = list(commands);
            said(match commands.find_map(|command| typed(text, command)) {
                Some(command) => command,
                None => text.to_owned(),
            })
        }
        "subtask" => said(format!("/{}", text(&part["command"]))),
        "file" => {
            let (kind, address) = (text(&part["mime"]), text(&part["url"]));
            // Anything else is a file in the project, and the text says which one.
            if !address.starts_with("data:") {
                return None;
            }
            Some(if kind.starts_with("image/") {
                json!({ "type": "input_image", "detail": "auto", "image_url": address })
            } else {
                json!({
                    "type": "input_file",
                    "filename": part["filename"],
                    "file_data": address,
                })
            })
        }
        _ => None,
    }
}

/// What the user typed to say this, if that was a command. OpenCode only remembers what it stands
/// for.
fn typed(said: &str, command: &Value) -> Option<String> {
    let name = text(&command["name"]);
    let template = command["template"].as_str()?.trim();
    let (before, after) = template.split_once(WORDS).unwrap_or((template, ""));
    // Some of it is different each time, so only compare as much as it takes to be sure.
    let before = before.split("$1").next().unwrap_or_default().trim_end();
    let rest = said.strip_prefix(before).filter(|_| before.len() > 20)?;
    let next = after.trim_start().lines().next().unwrap_or_default();
    let words = match rest.split_once(next) {
        Some((words, _)) if !next.is_empty() => words,
        _ if next.is_empty() => rest,
        _ => "",
    };
    Some(format!("/{name} {}", words.trim()).trim_end().to_owned())
}

/// What a command's text has in the place of the words after it.
const WORDS: &str = "$ARGUMENTS";

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_command_is_shown_as_it_was_typed() {
        let commands = json!([
            { "name": "look", "template": "Look at everything in this folder.\n" },
            { "name": "init", "template": "Write a file for this project.\n\nMind this:\n$ARGUMENTS\n\n## How\n\nSee `/a`." },
        ]);
        let read = |text: &str| {
            let parts = json!([{ "type": "text", "text": text }]);
            let message = json!({ "info": { "id": "1" }, "parts": parts });
            let message = read(&message, &commands).unwrap_or_default();
            self::text(&message["content"][0]["text"])
        };
        assert_eq!(read("Look at this."), "Look at this.");
        assert_eq!(read("Look at everything in this folder."), "/look");
        assert_eq!(
            read("Look at everything in this folder.\n\nBe quick"),
            "/look Be quick"
        );
        let init = |words: &str| {
            format!("Write a file for this project.\n\nMind this:\n{words}\n\n## How\n\nSee `/b`.")
        };
        assert_eq!(read(&init("only tests")), "/init only tests");
        assert_eq!(read(&init("")), "/init");
    }
}
