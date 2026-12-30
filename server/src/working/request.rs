//! What a client wants from a Working Agent.

use anyhow::Result;
use base64::{Engine, prelude::BASE64_STANDARD as BASE64};
use serde::{Deserialize, de::DeserializeOwned};
use serde_json::{Map, Value, json};

use super::{
    agent::{Answer, Ask, Content, Function, Message, Wants},
    uploads::{FOR_MESSAGES, Uploads},
};
use crate::objects::{Invalid, Item, Metadata, here};

pub struct Request {
    pub model: String,
    pub input: Vec<Item>,
    pub conversation: Option<String>,
    pub previous: Option<String>,
    pub background: bool,
    pub metadata: Metadata,
    /// How much to think, from now on.
    pub effort: Option<String>,
    /// What the client offers to do itself. [`Request::ASK_USER`] may be one of them.
    pub functions: Vec<Function>,
    /// Whether it's only a question on the side, which the conversation shouldn't remember.
    pub is_aside: bool,
}

/// What the input comes down to.
pub enum Input {
    Message(Message),
    Answers(Vec<Reply>),
}

/// What came back for something the agent asked.
pub struct Reply {
    /// The ID of what it asked.
    pub to: String,
    what: What,
}

enum What {
    Approval(Answer),
    Output(String),
}

/// The parts of a message. Pictures and files can be given before, or come as data.
#[derive(Deserialize)]
#[serde(tag = "type")]
enum Part {
    #[serde(rename = "input_text")]
    Text { text: String },
    #[serde(rename = "input_image")]
    Picture {
        image_url: Option<String>,
        file_id: Option<String>,
    },
    #[serde(rename = "input_file")]
    File {
        filename: Option<String>,
        file_data: Option<String>,
        file_id: Option<String>,
    },
}

/// A file in a message.
enum Given {
    Before(String),
    Now { name: String, data: Vec<u8> },
}

#[derive(Deserialize)]
struct Approval {
    approval_request_id: String,
    approve: bool,
    reason: Option<String>,
    /// Our own addition: it doesn't have to ask for that again.
    #[serde(default)]
    always: bool,
    /// One more: what the user changed in the arguments of the call, as in RFC 7396.
    arguments: Option<String>,
}

#[derive(Deserialize)]
struct Output {
    call_id: String,
    output: String,
}

impl Request {
    /// The function that every agent has a use for: let the user choose between answers. Its
    /// arguments are the agent's questions, and its output is what the user chose.
    pub const ASK_USER: &str = "ask_user";

    /// Whether the client does this itself.
    pub fn offers(&self, function: &str) -> bool {
        self.functions.iter().any(|one| one.name == function)
    }

    /// Whether the user wants nothing but to begin afresh. All agents have that command.
    pub fn begins_afresh(&self) -> bool {
        let said: Vec<_> = self.input.iter().map(Item::text).collect();
        matches!(&said[..], [Some(("user", text))] if text.trim() == "/clear")
    }

    /// Files that come as data are kept with the others that the user gave.
    pub fn read(&self, uploads: &Uploads) -> Result<Input> {
        let invalid =
            |message: &str| -> Result<Input> { Err(Invalid::new("input", message).into()) };
        let mut replies = Vec::new();
        let mut messages = Vec::new();
        for item in &self.input {
            match item.kind() {
                "message" if item.role() == Some("user") => {
                    messages.push(message(item, uploads)?);
                }
                "message" => {
                    return invalid("Only the user can talk here. Agents keep their own history.");
                }
                "mcp_approval_response" => {
                    let approval: Approval =
                        read(item, "An answer needs 'approval_request_id' and 'approve'.")?;
                    let change = approval.arguments.filter(|_| approval.approve);
                    let change = change.map(|text| serde_json::from_str::<Map<_, _>>(&text));
                    let Ok(change) = change.transpose() else {
                        return invalid("'arguments' is a JSON object, as text.");
                    };
                    let always = approval.always;
                    replies.push(Reply {
                        to: approval.approval_request_id,
                        what: What::Approval(match (approval.approve, change) {
                            (false, _) => Answer::No(approval.reason),
                            (true, Some(input)) => Answer::Changed {
                                input: Value::Object(input),
                                always,
                            },
                            (true, None) if always => Answer::Always,
                            (true, None) => Answer::Yes,
                        }),
                    });
                }
                "function_call_output" => {
                    let output: Output = read(
                        item,
                        "An output needs 'call_id' and 'output', both as text.",
                    )?;
                    replies.push(Reply {
                        to: output.call_id,
                        what: What::Output(output.output),
                    });
                }
                kind => {
                    let message = format!("Agents read messages and answers, not '{kind}'.");
                    return invalid(&message);
                }
            }
        }
        let has_messages = !messages.is_empty();
        let message = join(messages);
        let is_empty = message.text.trim().is_empty() && message.attachments.is_empty();
        match (replies.is_empty(), is_empty) {
            (true, true) => invalid("'input' has nothing in it."),
            (true, false) => Ok(Input::Message(message)),
            (false, _) if has_messages => {
                invalid("Send answers without messages. To say why not, use 'reason'.")
            }
            (false, _) if self.conversation.is_none() && self.previous.is_none() => {
                invalid("Answers also need 'conversation' or 'previous_response_id'.")
            }
            (false, _) => Ok(Input::Answers(replies)),
        }
    }

    /// The question of a request on the side, and the questions before it, with their answers. As
    /// always when nothing is stored, the client sends all of them.
    pub fn read_aside(&self) -> Result<(String, Vec<(String, String)>), Invalid> {
        let said: Option<Vec<_>> = self.input.iter().map(Item::text).collect();
        let read = |mut said: Vec<(&str, String)>| {
            let (_, question) = said.pop().filter(|(role, _)| *role == "user")?;
            let before = said.chunks(2).map(|pair| match pair {
                [("user", question), ("assistant", answer)] => {
                    Some((question.clone(), answer.clone()))
                }
                _ => None,
            });
            Some((question, before.collect::<Option<Vec<_>>>()?))
        };
        said.and_then(read).ok_or_else(|| {
            let message =
                "Without 'store', send a question as text, after earlier ones and their answers.";
            Invalid::new("input", message)
        })
    }
}

/// What an item with this answer has besides its type and what it answers, as a client would send it.
/// `None` if nobody was asked.
pub fn written(answer: &Answer, wants: &Wants) -> Option<Value> {
    let output = |of: Value| Some(json!({ "output": of.to_string() }));
    match (answer, wants) {
        (Answer::Chose(answers), _) => output(json!({ "answers": answers })),
        (Answer::No(words), Wants::Choice) => output(json!({ "answers": {}, "reason": words })),
        (Answer::Yes, _) => Some(json!({ "approve": true })),
        (Answer::Always, _) => Some(json!({ "approve": true, "always": true })),
        (Answer::Changed { input, always }, _) => {
            let arguments = input.to_string();
            let mut written = json!({ "approve": true, "arguments": arguments });
            if *always {
                written["always"] = json!(true);
            }
            Some(written)
        }
        (Answer::No(None), _) => Some(json!({ "approve": false })),
        (Answer::No(words), _) => Some(json!({ "approve": false, "reason": words })),
        (Answer::Undecided(None), _) => Some(json!({ "approve": false, "undecided": true })),
        (Answer::Undecided(words), _) => {
            Some(json!({ "approve": false, "undecided": true, "reason": words }))
        }
        (Answer::Output(_) | Answer::Unseen, _) => None,
    }
}

/// What a message says, and what came with it.
fn message(item: &Item, uploads: &Uploads) -> Result<Message> {
    let invalid = |message: String| anyhow::Error::from(Invalid::new("input", message));
    let unreadable =
        || invalid("Agents read text, and files by their IDs or as data URLs in base64.".into());
    let decode = |data: &str| BASE64.decode(data).map_err(|_| unreadable());
    let mut texts = Vec::new();
    let mut given = Vec::new();
    for part in item.body()["content"].as_array().into_iter().flatten() {
        given.push(match Part::deserialize(part).map_err(|_| unreadable())? {
            Part::Text { text } => {
                texts.push(text);
                continue;
            }
            Part::Picture {
                file_id: Some(id),
                image_url: None,
            } => (Given::Before(id), true),
            Part::Picture {
                image_url: Some(address),
                file_id: None,
            } => {
                let (kind, data) = data_url(&address).ok_or_else(unreadable)?;
                let Some(ending) = picture_ending(kind) else {
                    return Err(invalid(format!(
                        "Agents can't see pictures of type '{kind}'."
                    )));
                };
                let name = format!("Picture {}.{ending}", here().strftime("%H.%M"));
                let data = decode(data)?;
                (Given::Now { name, data }, true)
            }
            Part::File {
                file_id: Some(id),
                file_data: None,
                ..
            } => (Given::Before(id), false),
            Part::File {
                file_data: Some(address),
                file_id: None,
                filename,
            } => {
                let (_, data) = data_url(&address).ok_or_else(unreadable)?;
                let name = filename.unwrap_or_else(|| "File".into());
                let data = decode(data)?;
                (Given::Now { name, data }, false)
            }
            _ => return Err(unreadable()),
        });
    }
    // Only now that all of it can be read, files are kept.
    let mut attachments = Vec::new();
    for (file, is_picture) in given {
        let file = match file {
            Given::Before(id) => uploads.find(&id)?.ok_or_else(|| {
                invalid(format!("There's no file '{id}'. It may have been deleted."))
            })?,
            Given::Now { name, data } => uploads.save(&name, &data, FOR_MESSAGES)?,
        };
        let attachment = file.attachment()?;
        if is_picture && !matches!(attachment.content, Content::Picture { .. }) {
            let name = &attachment.name;
            let message =
                format!("Agents can't see '{name}' as a picture. Send it as 'input_file'.");
            return Err(invalid(message));
        }
        attachments.push(attachment);
    }
    let text = texts.join("\n");
    Ok(Message { text, attachments })
}

/// What a file name ends with for pictures of this kind. `None` for those that agents can't see.
fn picture_ending(kind: &str) -> Option<&'static str> {
    match kind {
        "image/png" => Some("png"),
        "image/jpeg" => Some("jpg"),
        "image/gif" => Some("gif"),
        "image/webp" => Some("webp"),
        _ => None,
    }
}

/// The media type and the data in an address like `data:image/png;base64,iVBORw0…`.
fn data_url(url: &str) -> Option<(&str, &str)> {
    let (kind, data) = url.strip_prefix("data:")?.split_once(";base64,")?;
    Some((kind.split(';').next()?, data))
}

fn join(messages: Vec<Message>) -> Message {
    let texts: Vec<_> = messages
        .iter()
        .map(|message| message.text.as_str())
        .collect();
    Message {
        text: texts.join("\n\n"),
        attachments: messages
            .into_iter()
            .flat_map(|message| message.attachments)
            .collect(),
    }
}

fn read<T: DeserializeOwned>(item: &Item, message: &str) -> Result<T, Invalid> {
    serde_json::from_value(item.body().clone()).map_err(|_| Invalid::new("input", message))
}

impl Reply {
    /// What to tell the agent. `None` if this doesn't fit what it asked.
    pub fn answer(&self, ask: &Ask) -> Option<Answer> {
        match (&self.what, &ask.wants) {
            (What::Approval(Answer::Changed { .. }), Wants::Permission { can_change, .. })
                if !can_change =>
            {
                None
            }
            (What::Approval(answer), Wants::Permission { .. }) => Some(answer.clone()),
            (What::Output(output), Wants::Choice) => {
                Some(Answer::Chose(choices(&ask.input, output)))
            }
            (What::Output(output), Wants::Output) => Some(Answer::Output(output.clone())),
            _ => None,
        }
    }
}

/// What the user chose, by question. A client may also send a plain text, as the answer to
/// everything that was asked.
fn choices(input: &str, output: &str) -> Value {
    let chosen: Value = serde_json::from_str(output).unwrap_or_default();
    if chosen["answers"].is_object() {
        return chosen["answers"].clone();
    }
    let input: Value = serde_json::from_str(input).unwrap_or_default();
    let questions = input["questions"].as_array().into_iter().flatten();
    let questions = questions.filter_map(|question| question["question"].as_str());
    let answers = questions.map(|question| (question.to_owned(), json!(output)));
    Value::Object(answers.collect::<Map<_, _>>())
}
