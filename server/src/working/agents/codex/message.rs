//! What the user says, the way Codex wants to hear it, and back again for the history.

use std::{fs, path::Path};

use base64::{Engine, prelude::BASE64_STANDARD as BASE64};
use serde_json::{Map, Value, json};

use super::text;
use crate::working::{
    agent::{Ask, Attachment, Content, Message},
    agents::split,
};

/// What it hears once the user said yes to its plan. The user didn't write this.
pub const GO: &str = "Implement the plan.";

/// What it hears if nobody can choose an answer. The user didn't write this either.
pub const IN_WORDS: &str = "The user can't see choices here. Ask in plain words instead.";

/// What it hears before what the user said, if they didn't decide whether it may do something. It
/// only knows a no for that.
pub const UNDECIDED: &str = "The user hasn't decided about what you just asked for, so it didn't \
                             happen. That's neither a yes nor a no. If it still makes sense after \
                             what they say here, ask for it again. Nothing that they write is a yes \
                             to it.";

/// What `/init` stands for.
const INIT: &str = "Look around in this project, and write a file named AGENTS.md for agents that \
                    will work on it. Say in a few short sections how it's organized, how to build, \
                    run, and test it, and which conventions it follows. Only write down what you \
                    found here. If there already is such a file, improve that one.";

/// `skills` has everything it told about its skills.
pub fn write(message: Message, skills: &Value) -> Vec<Value> {
    let part = |text: String| json!({ "type": "text", "text": text, "text_elements": [] });
    let mut input = Vec::new();
    // It only takes text and pictures. Other files, it opens where they are.
    for attachment in message.attachments {
        match &attachment.content {
            Content::Picture { kind, data } => {
                input.push(part(attachment.tag()));
                input.push(json!({ "type": "image", "url": format!("data:{kind};base64,{data}") }));
            }
            Content::Text { text } => input.push(part(attachment.with_text(text))),
            Content::Pdf { .. } | Content::Nothing => input.push(part(attachment.tag())),
        }
    }
    let (name, rest) = split(&message.text);
    let mut skills = skills.as_array().into_iter().flatten();
    if name == "/init" {
        input.push(part(INIT.into()));
    } else if let Some(skill) =
        skills.find(|skill| name.strip_prefix('/') == skill["name"].as_str())
    {
        let name = text(&skill["name"]);
        input.push(part(format!("${name} {rest}").trim().into()));
        input.push(json!({ "type": "skill", "name": name, "path": skill["path"] }));
    } else if !message.text.is_empty() {
        input.push(part(message.text));
    }
    input
}

/// The same, if the user said it while Codex waited for them to decide about something.
pub fn write_undecided(message: Option<Message>, skills: &Value) -> Vec<Value> {
    let mut input = vec![json!({ "type": "text", "text": UNDECIDED, "text_elements": [] })];
    input.extend(message.map_or(Vec::new(), |message| write(message, skills)));
    input
}

/// A message from the history, the way OpenAI writes them. `None` if the user didn't write it.
pub fn read(item: &Value) -> Option<Value> {
    let parts = || item["content"].as_array().into_iter().flatten();
    let skill = parts().find(|part| part["type"] == "skill");
    let mut content = Vec::new();
    let mut parts = parts().peekable();
    while let Some(part) = parts.next() {
        content.push(match part["type"].as_str() {
            Some("text") => match part["text"].as_str().unwrap_or_default() {
                "" | UNDECIDED => continue,
                GO | IN_WORDS => return None,
                INIT => json!({ "type": "input_text", "text": "/init" }),
                // A file that Starfen gave it. Of a picture, it also saw the picture.
                text if Attachment::is_tag(text) => {
                    let is_picture = parts.peek().is_some_and(|next| next["type"] == "image");
                    if is_picture {
                        parts.next();
                    }
                    match Attachment::read_tag(text, is_picture) {
                        Some(file) => file,
                        None => continue,
                    }
                }
                text => attachment(text).unwrap_or_else(|| {
                    let name = skill.map(|skill| format!("${}", self::text(&skill["name"])));
                    let is_skill = name.is_some_and(|name| split(text).0 == name);
                    let text = if is_skill {
                        text.replacen('$', "/", 1)
                    } else {
                        text.to_owned()
                    };
                    json!({ "type": "input_text", "text": text })
                }),
            },
            Some("image") => picture(text(&part["url"])),
            Some("localImage") => {
                let path = text(&part["path"]);
                let kind = Path::new(&path).extension().unwrap_or_default();
                let kind = kind.to_string_lossy().to_lowercase().replace("jpg", "jpeg");
                match fs::read(&path) {
                    Ok(data) => {
                        picture(format!("data:image/{kind};base64,{}", BASE64.encode(data)))
                    }
                    Err(_gone) => json!({ "type": "input_file", "filename": path }),
                }
            }
            _ => continue,
        });
    }
    (!content.is_empty()).then(|| said(item, content))
}

/// What the user chose, as a message, because Codex doesn't wait for some of the answers.
pub fn choose(ask: &Ask, answers: &Value) -> String {
    let answers = questions(ask).into_iter().filter_map(|question| {
        let answer = answers[&question].as_str()?;
        Some(format!("{question}{ARROW}{answer}"))
    });
    answers.collect::<Vec<_>>().join("\n\n")
}

/// The answers in a message from the history, if it has them.
pub fn chosen(ask: &Ask, item: &Value) -> Option<Value> {
    let mut rest = item["content"][0]["text"].as_str()?;
    let mut answers = Map::new();
    for question in questions(ask).into_iter().rev() {
        let (before, answer) = rest.rsplit_once(&format!("{question}{ARROW}"))?;
        answers.insert(question, json!(answer.trim()));
        rest = before;
    }
    rest.is_empty().then_some(Value::Object(answers))
}

const ARROW: &str = "\n→ ";

fn questions(ask: &Ask) -> Vec<String> {
    let input: Value = serde_json::from_str(&ask.input).unwrap_or_default();
    let questions = input["questions"].as_array().into_iter().flatten();
    questions
        .map(|question| text(&question["question"]))
        .collect()
}

/// What the user typed to begin a review. Codex only remembers what that should be about.
pub fn review(item: &Value, review: &Value) -> Value {
    let what = review["review"].as_str().unwrap_or_default();
    let what = if what == "current changes" { "" } else { what };
    let text = format!("/review {what}");
    said(
        item,
        vec![json!({ "type": "input_text", "text": text.trim() })],
    )
}

fn said(item: &Value, content: Vec<Value>) -> Value {
    json!({
        "id": item["id"],
        "type": "message",
        "status": "completed",
        "role": "user",
        "content": content,
    })
}

fn picture(address: String) -> Value {
    json!({ "type": "input_image", "detail": "auto", "image_url": address })
}

/// How files came before Starfen kept them.
const OPENING: &str = "<attachment name=\"";
const CLOSING: &str = "</attachment>";

/// Something that came with a message that way, if this text is that.
fn attachment(text: &str) -> Option<Value> {
    let (name, rest) = text.strip_prefix(OPENING)?.split_once('"')?;
    let (kind, data) = match rest.strip_prefix(" path=\"") {
        Some(path) => (
            "application/pdf",
            fs::read(path.strip_suffix("\" />")?).ok(),
        ),
        None => {
            let text = rest.strip_prefix(">\n")?.strip_suffix(CLOSING)?;
            let text = text.strip_suffix('\n').unwrap_or(text);
            ("text/plain", Some(text.as_bytes().to_owned()))
        }
    };
    let mut file = json!({ "type": "input_file", "filename": name });
    if let Some(data) = data {
        file["file_data"] = json!(format!("data:{kind};base64,{}", BASE64.encode(data)));
    }
    Some(file)
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;
    use crate::working::agent::{Action, Content, Kind, Wants};

    #[test]
    fn choices_are_found_again_in_the_history() {
        let s = scenario();
        let question = &s["choice.question"];
        let input = json!({ "questions": [{ "question": "Why?" }, { "question": question }] });
        let ask = Ask {
            id: String::new(),
            call: String::new(),
            tool: String::new(),
            input: input.to_string(),
            action: Action::new(Kind::Ask, ""),
            wants: Wants::Choice,
        };
        let answers = json!({ question: s["choice.answer"], "Why?": s["chat.answer"] });
        let message = |text: &str| json!({ "content": [{ "type": "text", "text": text }] });
        let said = message(&choose(&ask, &answers));
        assert_eq!(chosen(&ask, &said), Some(answers));
        assert_eq!(chosen(&ask, &message(&s["chat.dismiss"])), None);
    }

    #[test]
    fn files_are_found_again_in_the_history() {
        let s = scenario();
        let picture = Attachment {
            id: "file-1".into(),
            name: s["files.photo"].into(),
            path: s.fill("/files/2026-12-21/{files.photo}").into(),
            content: Content::Picture {
                kind: "image/png".into(),
                data: "AAAA".into(),
            },
        };
        let text = Attachment {
            id: "file-2".into(),
            name: s["files.note"].into(),
            path: s.fill("/files/2026-12-21/{files.note}").into(),
            content: Content::Text {
                text: "Milk".into(),
            },
        };
        let text = Message {
            text: "Look.".into(),
            attachments: vec![picture, text],
        };
        let content = write(text, &Value::Null);
        assert_eq!(content.len(), 4, "{content:?}");
        let said = read(&json!({ "id": "m", "content": content })).unwrap();
        assert_eq!(
            said["content"],
            json!([
                { "type": "input_image", "detail": "auto", "file_id": "file-1" },
                { "type": "input_file", "file_id": "file-2", "filename": s["files.note"] },
                { "type": "input_text", "text": "Look." },
            ])
        );
    }
}
