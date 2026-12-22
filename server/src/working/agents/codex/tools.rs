//! What Codex does in a turn, and what it asks for.

use serde_json::{Map, Value, json};

use super::{message, text};
use crate::working::agent::{Action, Answer, Ask, Change, ChangeKind, Kind, Step, Wants};

const COMMAND: &str = "item/commandExecution/requestApproval";
const EDIT: &str = "item/fileChange/requestApproval";
const ACCESS: &str = "item/permissions/requestApproval";
pub const QUESTION: &str = "item/tool/requestUserInput";
/// A server that the user connected wants to know something.
const FORM: &str = "mcpServer/elicitation/request";

pub struct Call {
    pub name: String,
    pub input: Value,
    pub action: Action,
}

impl Call {
    fn new(name: impl Into<String>, input: Value, action: Action) -> Option<Self> {
        Some(Self {
            name: name.into(),
            input,
            action,
        })
    }
}

/// What an item of a turn does, if it's more than a text.
pub fn call(item: &Value) -> Option<Call> {
    let of = |name: &str| text(&item[name]);
    match item["type"].as_str()? {
        "commandExecution" => {
            let command = script(&of("command"));
            let input = json!({ "command": command, "cwd": item["cwd"] });
            let action = look(&item["commandActions"]);
            let action = action.unwrap_or_else(|| Action::new(Kind::Execute, command));
            Call::new("exec_command", input, action)
        }
        "fileChange" => {
            let input = json!({ "changes": item["changes"] });
            Call::new("apply_patch", input, edit(&item["changes"]))
        }
        "webSearch" => {
            let search = &item["action"];
            let action = match search["url"].as_str() {
                Some(url) => Action::new(Kind::Fetch, url),
                None => Action::new(Kind::WebSearch, of("query")),
            };
            Call::new("web_search", json!({ "action": search }), action)
        }
        "mcpToolCall" => {
            let (server, tool) = (of("server"), of("tool"));
            let action = Action::new(Kind::Connection, format!("{tool} from {server}"));
            Call::new(
                format!("{server}.{tool}"),
                item["arguments"].clone(),
                action,
            )
        }
        "dynamicToolCall" => {
            let action = Action::new(Kind::Other, of("tool"));
            Call::new(of("tool"), item["arguments"].clone(), action)
        }
        "imageView" => {
            let action = Action::file(Kind::Read, of("path"));
            Call::new("view_image", json!({ "path": item["path"] }), action)
        }
        "imageGeneration" => {
            let picture = item["savedPath"].as_str();
            let action = picture.map(|path| {
                Action::edit(vec![Change::new(ChangeKind::Create, path.into(), "", "")])
            });
            let action = action.unwrap_or_else(|| Action::new(Kind::Other, "a picture generator"));
            let input = json!({ "prompt": item["revisedPrompt"] });
            Call::new("image_generation", input, action)
        }
        "collabAgentToolCall" => {
            let prompt = item["prompt"].as_str()?;
            let action = Action::new(Kind::Delegate, prompt);
            Call::new(of("tool"), json!({ "prompt": prompt }), action)
        }
        "subAgentActivity" if item["kind"] == "started" => {
            let action = Action::new(Kind::Delegate, of("agentPath"));
            Call::new("spawn_agent", json!({ "agent": item["agentPath"] }), action)
        }
        "plan" => Call::new(
            "plan",
            json!({ "plan": item["text"] }),
            Action::new(Kind::Plan, of("text")),
        ),
        // Questions that it doesn't wait for come as a text, for those who can only show that.
        "agentMessage" => {
            item["questions"].get(0)?;
            let (input, action) = questions(item);
            Call::new("request_user_input_async", input, action)
        }
        _ => None,
    }
}

/// What it wants to know once the turn is over: whether a plan is good, or what the user chooses.
pub fn ask_later(item: &Value) -> Option<Ask> {
    let wants = match item["type"].as_str()? {
        "plan" => Wants::Permission {
            always: Some("all edits".into()),
        },
        "agentMessage" => Wants::Choice,
        _ => return None,
    };
    let call = call(item)?;
    let id = text(&item["id"]);
    Some(Ask {
        id: format!("ask-{id}"),
        call: id,
        tool: call.name,
        input: call.input.to_string(),
        action: call.action,
        wants,
    })
}

/// What came out of a call, and whether it went wrong.
pub fn result(item: &Value) -> (String, bool) {
    let has_failed = ["failed", "declined"]
        .iter()
        .any(|bad| item["status"] == *bad);
    let parts = |parts: &Value| {
        let parts = parts.as_array().into_iter().flatten();
        let parts = parts.map(|part| match part["text"].as_str() {
            Some(text) => text.to_owned(),
            None => format!("[{}]", text(&part["type"])),
        });
        parts.collect::<Vec<_>>().join("\n")
    };
    let mut output = match item["type"].as_str() {
        Some("commandExecution") => text(&item["aggregatedOutput"]),
        Some("webSearch") => {
            let found = item["results"].as_array().into_iter().flatten();
            let found = found.map(|one| format!("{}\n{}", text(&one["title"]), text(&one["url"])));
            found.collect::<Vec<_>>().join("\n\n")
        }
        Some("mcpToolCall") if has_failed => text(&item["error"]["message"]),
        Some("mcpToolCall") => parts(&item["result"]["content"]),
        Some("dynamicToolCall") => parts(&item["contentItems"]),
        _ => String::new(),
    };
    if output.trim().is_empty() && has_failed {
        output = match item["exitCode"].as_i64() {
            _ if item["status"] == "declined" => "This wasn't allowed.".into(),
            Some(code) => format!("It ended with exit code {code}."),
            None => "This didn't work.".into(),
        };
    }
    (output, has_failed)
}

/// What one of its requests is about. `item` is the call that it belongs to, if it's known. `None`
/// if the user couldn't answer it here.
pub fn ask(method: &str, id: &Value, params: &Value, item: Option<&Value>) -> Option<Ask> {
    let of = |name: &str| text(&params[name]);
    let call = of("itemId");
    let permission = |always: Option<String>| Wants::Permission { always };
    let (tool, input, action, wants) = match method {
        COMMAND => {
            let network = &params["networkApprovalContext"];
            let (input, action, always) = match network["host"].as_str() {
                Some(host) => {
                    let address = format!("{}://{host}", text(&network["protocol"]));
                    let input = json!({ "address": address });
                    (input, Action::new(Kind::Fetch, address), host.to_owned())
                }
                // This is always the whole command, also if it seems to be harmless.
                None => {
                    let command = script(&of("command"));
                    let input = json!({ "command": command, "cwd": params["cwd"] });
                    let action = Action::new(Kind::Execute, command);
                    (input, action, "this command".into())
                }
            };
            let action = action.because(&of("reason"));
            ("exec_command", input, action, permission(Some(always)))
        }
        EDIT => {
            let changes = &item?["changes"];
            let action = edit(changes).because(&of("reason"));
            let always = format!("edits of {}", action.about);
            let input = json!({ "changes": changes });
            ("apply_patch", input, action, permission(Some(always)))
        }
        ACCESS => {
            let wanted = &params["permissions"];
            let always = Some("this access".into());
            let action = Action::new(Kind::Access, access(wanted)).because(&of("reason"));
            (
                "request_permissions",
                wanted.clone(),
                action,
                permission(always),
            )
        }
        QUESTION => {
            let (input, action) = questions(params);
            ("request_user_input", input, action, Wants::Choice)
        }
        FORM => {
            form(params)?;
            let (server, message) = (of("serverName"), of("message"));
            let action = Action::new(Kind::Connection, server).because(&message);
            let always = can_persist(params).then(|| "this tool".into());
            ("elicitation", json!({}), action, permission(always))
        }
        _ => return None,
    };
    Some(Ask {
        // One call can ask for more than one thing.
        id: format!("ask-{call}-{id}"),
        call,
        tool: tool.into(),
        input: input.to_string(),
        action,
        wants,
    })
}

/// What to tell it then, in its own words.
pub fn answer(method: &str, params: &Value, answer: &Answer) -> Value {
    let is_yes = matches!(answer, Answer::Yes | Answer::Always);
    let is_always = *answer == Answer::Always;
    match method {
        ACCESS => {
            let granted = params["permissions"].as_object().into_iter().flatten();
            let granted = granted.filter(|(_, access)| is_yes && !access.is_null());
            json!({
                "permissions": granted.map(|(name, access)| (name.clone(), access.clone()))
                    .collect::<Map<_, _>>(),
                "scope": if is_always { "session" } else { "turn" },
            })
        }
        QUESTION => {
            let questions = params["questions"].as_array().into_iter().flatten();
            let answers = questions.filter_map(|question| {
                let answer = match answer {
                    Answer::Chose(answers) => answers[question["question"].as_str()?].as_str()?,
                    Answer::Unseen => message::IN_WORDS,
                    _ => return None,
                };
                Some((text(&question["id"]), json!({ "answers": [answer] })))
            });
            json!({ "answers": answers.collect::<Map<_, _>>() })
        }
        FORM if is_yes => json!({
            "action": "accept",
            "content": form(params),
            "_meta": is_always.then(|| json!({ "persist": "session" })),
        }),
        FORM => json!({ "action": "decline", "content": null, "_meta": null }),
        // It could also keep a rule about this, but that would end up in the user's own settings.
        _ => json!({
            "decision": match (is_yes, is_always) {
                (_, true) => "acceptForSession",
                (true, _) => "accept",
                _ => "decline",
            },
        }),
    }
}

/// What came out of a question.
pub fn chosen(id: String, answer: &Answer) -> Step {
    let (output, failed) = match answer {
        Answer::Chose(answers) => (json!({ "answers": answers }).to_string(), false),
        _ => ("The user didn't choose.".into(), true),
    };
    Step::CallDone { id, output, failed }
}

/// What to say if nobody can be asked. `None` if there are no words for that.
pub fn cancel(method: &str) -> Option<Value> {
    (method == FORM).then(|| json!({ "action": "cancel", "content": null, "_meta": null }))
}

/// Its questions, as everyone here writes them. One can always write an own answer.
fn questions(asked: &Value) -> (Value, Action) {
    let option = |option: &Value| match option.as_str() {
        Some(label) => json!({ "label": label }),
        None => option.clone(),
    };
    let question = |question: &Value| {
        let options = question["options"].as_array().into_iter().flatten();
        json!({
            "question": question.get("question").or(question.get("title")),
            "header": question["header"],
            "multiSelect": false,
            "options": options.map(option).collect::<Vec<_>>(),
        })
    };
    let questions = asked["questions"].as_array().into_iter().flatten();
    let questions: Vec<_> = questions.map(question).collect();
    let about = questions.iter().map(|question| text(&question["question"]));
    let about = about.collect::<Vec<_>>().join(" ");
    let action = Action::new(Kind::Ask, about);
    (json!({ "questions": questions }), action)
}

/// What a server's form needs, as far as it's filled in already. `None` if something is missing.
fn form(params: &Value) -> Option<Map<String, Value>> {
    // Other modes open a page, or check who the user is.
    let form = params.get("requestedSchema")?;
    let fields = form["properties"].as_object().into_iter().flatten();
    let filled = fields.filter(|(_, field)| !field["default"].is_null());
    let filled: Map<_, _> = filled
        .map(|(name, field)| (name.clone(), field["default"].clone()))
        .collect();
    let mut required = form["required"].as_array().into_iter().flatten();
    let is_complete = required.all(|name| filled.contains_key(name.as_str().unwrap_or_default()));
    is_complete.then_some(filled)
}

/// Whether a server's tool can be allowed until the conversation ends.
fn can_persist(params: &Value) -> bool {
    let offered = &params["_meta"]["persist"];
    let mut offers = offered.as_array().into_iter().flatten();
    offered == "session" || offers.any(|offer| offer == "session")
}

/// What it wants to get at.
fn access(wanted: &Value) -> String {
    let files = &wanted["fileSystem"];
    let mut parts = Vec::new();
    for way in ["read", "write"] {
        let paths = files[way].as_array().into_iter().flatten();
        parts.extend(paths.map(|path| format!("{way} {}", text(path))));
    }
    for entry in files["entries"].as_array().into_iter().flatten() {
        let place = &entry["path"];
        let names = [&place["path"], &place["pattern"], &place["value"]["kind"]];
        let name = names.iter().find_map(|name| name.as_str());
        let part = format!("{} {}", text(&entry["access"]), name.unwrap_or("files"));
        if !parts.contains(&part) {
            parts.push(part);
        }
    }
    if wanted["network"]["enabled"] == true {
        parts.push("use the network".into());
    }
    parts.join(", ")
}

/// Codex looks at files with commands, and says which ones do only that.
fn look(actions: &Value) -> Option<Action> {
    let actions = actions.as_array().filter(|actions| !actions.is_empty())?;
    let all = |kind: &str| actions.iter().all(|action| action["type"] == kind);
    let list = |name: &str| {
        let values = actions.iter().filter_map(|action| action[name].as_str());
        values.map(str::to_owned).collect::<Vec<_>>()
    };
    if all("read") {
        let paths = list("path");
        return Some(Action {
            about: paths.join(", "),
            paths,
            ..Action::new(Kind::Read, "")
        });
    }
    let queries = list("query");
    (all("search") && !queries.is_empty()).then(|| Action::new(Kind::Search, queries.join(", ")))
}

fn edit(changes: &Value) -> Action {
    let changes = changes.as_array().into_iter().flatten().map(|change| {
        let (path, diff) = (text(&change["path"]), text(&change["diff"]));
        match change["kind"]["type"].as_str() {
            Some("add") => Change::new(ChangeKind::Create, path, "", &diff),
            Some("delete") => Change::new(ChangeKind::Delete, path, &diff, ""),
            _ => Change {
                kind: ChangeKind::Update,
                path: match change["kind"]["move_path"].as_str() {
                    Some(new) => new.to_owned(),
                    None => path,
                },
                diff: diff.trim_end_matches('\n').to_owned(),
            },
        }
    });
    Action::edit(changes.collect())
}

/// Without the shell around it, as in `/bin/zsh -lc 'ls'`.
pub fn script(command: &str) -> String {
    match shlex::split(command).as_deref() {
        Some([_, flag, script]) if flag == "-lc" || flag == "-c" => script.clone(),
        _ => command.to_owned(),
    }
}
