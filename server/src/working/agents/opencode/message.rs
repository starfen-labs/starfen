//! What the user says, the way OpenCode wants to hear it, and back again for the history.

use base64::{Engine, prelude::BASE64_STANDARD as BASE64};
use serde_json::{Value, json};

use super::{list, text};
use crate::working::{
    agent::{Attachment, Content, Message},
    agents::split,
};

/// What it hears if nobody can choose an answer.
pub const IN_WORDS: &str = "The user can't see choices here. Ask in plain words instead.";

/// What the user said. It begins with a line for each file, which says where that is.
pub fn prompt(message: Message) -> Value {
    json!({ "text": words(&message), "files": files(message) })
}

/// The same for a command, and how the user typed that.
pub fn command(name: &str, message: Message) -> (Value, String) {
    let typed = words(&message);
    let tags = tags(&message);
    // The words can have places of their own in what it stands for.
    let rest = format!("{}\n\n{tags}", split(&message.text).1);
    let command = json!({ "name": name, "text": rest.trim(), "files": files(message) });
    (command, typed)
}

fn words(message: &Message) -> String {
    let words = format!("{}\n{}", tags(message), message.text);
    match message.attachments.is_empty() {
        true => message.text.clone(),
        false => words.trim_end().to_owned(),
    }
}

fn tags(message: &Message) -> String {
    let tags = message.attachments.iter();
    tags.map(|one| one.tag() + "\n").collect()
}

/// Those that it can read right away.
fn files(message: Message) -> Vec<Value> {
    message.attachments.into_iter().filter_map(file).collect()
}

fn file(attachment: Attachment) -> Option<Value> {
    let (kind, data) = match attachment.content {
        Content::Picture { kind, data } => (kind, data),
        Content::Pdf { data } => ("application/pdf".into(), data),
        Content::Text { text } => ("text/plain".into(), BASE64.encode(text)),
        Content::Nothing => return None,
    };
    let uri = format!("data:{kind};base64,{data}");
    Some(json!({ "uri": uri, "name": attachment.name }))
}

/// A message from the history, the way OpenAI writes them. `None` if there's nothing to show. `typed`
/// is what the user wrote, if that was a command. OpenCode only remembers what it stands for.
pub fn read(message: &Value, typed: Option<&str>) -> Option<Value> {
    let said = text(&message["text"]);
    let mut rest = typed.unwrap_or(&said);
    let mut files = list(&message["files"]).peekable();
    let mut content = Vec::new();
    // Those that Starfen gave it, and then what it read of them.
    while Attachment::is_tag(rest) {
        let (tag, next) = rest.split_once('\n').unwrap_or((rest, ""));
        rest = next.trim_start_matches('\n');
        let name = Attachment::read_tag(tag, false).map(|mut file| file["filename"].take());
        let file = files.next_if(|file| Some(&file["name"]) == name.as_ref());
        let is_picture = file.is_some_and(|file| text(&file["mime"]).starts_with("image/"));
        content.extend(Attachment::read_tag(tag, is_picture));
    }
    content.extend(files.filter_map(read_file));
    if !rest.is_empty() {
        content.push(json!({ "type": "input_text", "text": rest }));
    }
    (!content.is_empty()).then(|| {
        json!({
            "id": message["id"],
            "type": "message",
            "status": "completed",
            "role": "user",
            "content": content,
        })
    })
}

/// A file that came with it in a terminal.
fn read_file(file: &Value) -> Option<Value> {
    let (kind, data) = (text(&file["mime"]), text(&file["data"]));
    let address = format!("data:{kind};base64,{data}");
    if kind.starts_with("image/") {
        return Some(json!({ "type": "input_image", "detail": "auto", "image_url": address }));
    }
    // Anything else is a file in the project, and the text says which one.
    let is_inside = file["source"]["type"] != "inline" || !file["mention"].is_null();
    (!is_inside)
        .then(|| json!({ "type": "input_file", "filename": file["name"], "file_data": address }))
}

#[cfg(test)]
mod tests {
    use std::path::Path;

    use scenarios::scenario;

    use super::*;

    #[test]
    fn files_are_found_again_in_the_history() {
        let s = scenario();
        let file = |id: &str, content: Content| Attachment {
            id: id.into(),
            name: s["files.plan"].into(),
            path: Path::new("/a").join(&s["files.plan"]),
            content,
        };
        let (kind, data) = ("image/png".to_owned(), "AAAA".to_owned());
        let attachments = vec![
            file("1", Content::Picture { kind, data }),
            file("2", Content::Nothing),
            file("3", Content::Text { text: "a".into() }),
        ];
        let said = |text: &str| Message {
            text: text.into(),
            attachments: attachments.clone(),
        };
        let asked = prompt(said(&s["chat.question"]));
        assert_eq!(asked["files"].as_array().unwrap().len(), 2);
        assert_eq!(asked["files"][0]["uri"], "data:image/png;base64,AAAA");
        // It tells them apart like this.
        let kinds = ["image/png", "text/plain"].iter();
        let files: Vec<_> = kinds
            .map(|kind| {
                json!({ "name": s["files.plan"], "mime": kind, "data": "", "source": { "type": "inline" } })
            })
            .collect();
        let message = |text: &str| json!({ "id": "msg_1", "text": text, "files": files });
        let shown = |message: &Value, typed: Option<&str>| {
            let shown = read(message, typed).unwrap();
            let parts = list(&shown["content"]);
            let parts =
                parts.map(|part| format!("{}{}", text(&part["type"]), text(&part["file_id"])));
            let last = text(&shown["content"].as_array().unwrap().last().unwrap()["text"]);
            (parts.collect::<Vec<_>>().join(" "), last)
        };
        let all = "input_image1 input_file2 input_file3";
        let (parts, words) = shown(&message(&text(&asked["text"])), None);
        assert_eq!(
            (parts, words),
            (format!("{all} input_text"), s["chat.question"].into())
        );
        // Without any words, there's nothing after them.
        let only = text(&prompt(said(""))["text"]);
        assert_eq!(shown(&message(&only), None).0, all);

        // A command is shown as it was typed, and has its words in front.
        let (command, typed) = command("look", said("/look here"));
        assert!(text(&command["text"]).starts_with("here\n\n<attachment "));
        let (parts, words) = shown(&message("Look at everything here."), Some(&typed));
        assert_eq!(
            (parts, &*words),
            (format!("{all} input_text"), "/look here")
        );

        // What came with it in a terminal is there too.
        let (parts, _) = shown(&message("Look at this."), None);
        assert_eq!(parts, "input_image input_file input_text");
        assert!(read(&json!({ "id": "msg_1", "text": "" }), None).is_none());
    }
}
