//! What the tools of OpenCode do, and what it asks for.

use std::{fs, path::Path};

use serde_json::{Map, Value, json};

use super::{list, rules::is_plan, text};
use crate::working::agent::{Action, Ask, Change, ChangeKind, Kind, Wants};

const QUESTION: &str = "question";
/// It's done with its plan, and asks whether that's good.
pub const PLAN: &str = "plan_exit";

/// A call to a tool, as far as OpenCode has told about it.
#[derive(Clone, Default)]
pub struct Call {
    pub id: String,
    pub tool: String,
    pub input: Value,
    /// More about it, such as how it changes files. Some of that only comes when it asks.
    pub details: Map<String, Value>,
}

impl Call {
    /// `servers` are those that the user connected. Their tools begin with their names.
    pub fn action(&self, servers: &[String]) -> Action {
        let of = |name: &str| text(&self.input[name]);
        match self.tool.as_str() {
            "bash" => Action::new(Kind::Execute, of("command")).because(&of("description")),
            "read" => Action::file(Kind::Read, of("filePath")),
            "edit" | "write" | "apply_patch" => self.edit(),
            "glob" | "grep" => Action::new(Kind::Search, of("pattern")),
            "webfetch" => Action::new(Kind::Fetch, of("url")),
            "websearch" => Action::new(Kind::WebSearch, of("query")),
            "task" => Action::new(Kind::Delegate, of("description")),
            "skill" => Action::new(Kind::Skill, of("name")),
            "todowrite" => {
                let left = list(&self.input["todos"]).filter(|todo| todo["status"] != "cancelled");
                let left = left.map(|todo| {
                    let is_done = todo["status"] == "completed";
                    let mark = if is_done { "x" } else { " " };
                    format!("- [{mark}] {}", text(&todo["content"]))
                });
                Action::new(Kind::Todo, left.collect::<Vec<_>>().join("\n"))
            }
            QUESTION => {
                let questions = list(&self.input["questions"]).map(|one| text(&one["question"]));
                Action::new(Kind::Ask, questions.collect::<Vec<_>>().join(" "))
            }
            PLAN => Action::new(
                Kind::Plan,
                self.details.get("plan").map(text).unwrap_or_default(),
            ),
            tool => {
                let mut servers = servers.iter().map(String::as_str);
                let known = servers.find_map(|server| {
                    let tool = tool.strip_prefix(server)?.strip_prefix('_')?;
                    Some((server, tool))
                });
                match known.or_else(|| tool.split_once('_')) {
                    Some((server, tool)) => {
                        Action::new(Kind::Connection, format!("{tool} from {server}"))
                    }
                    None => Action::new(Kind::Other, tool),
                }
            }
        }
    }

    fn edit(&self) -> Action {
        let path = text(&self.input["filePath"]);
        let changes = if let Some(files) = self.details.get("files") {
            let files = list(files).map(|file| {
                let kind = match file["type"].as_str() {
                    Some("add") => ChangeKind::Create,
                    Some("delete") => ChangeKind::Delete,
                    _ => ChangeKind::Update,
                };
                let place = file["movePath"].as_str().or(file["filePath"].as_str());
                change(
                    kind,
                    place.unwrap_or_default().into(),
                    &text(&file["patch"]),
                )
            });
            files.collect()
        } else if let Some(diff) = self.details.get("diff").and_then(Value::as_str) {
            let is_new = diff.contains("\n@@ -0,0 ");
            let kind = if is_new {
                ChangeKind::Create
            } else {
                ChangeKind::Update
            };
            vec![change(kind, path, diff)]
        } else if self.tool == "apply_patch" {
            // Only the paths, until there's more to show.
            let patch = text(&self.input["patchText"]);
            let files = patch.lines().filter_map(|line| {
                let (what, path) = line.strip_prefix("*** ")?.split_once(" File: ")?;
                let kind = match what {
                    "Add" => ChangeKind::Create,
                    "Delete" => ChangeKind::Delete,
                    _ => ChangeKind::Update,
                };
                Some(Change::new(kind, path.into(), "", ""))
            });
            files.collect()
        } else {
            let is_there = self.tool == "edit"
                || self.details.get("exists").and_then(Value::as_bool) == Some(true);
            let kind = if is_there {
                ChangeKind::Update
            } else {
                ChangeKind::Create
            };
            let new = [&self.input["newString"], &self.input["content"]];
            let new = new.iter().find_map(|new| new.as_str()).unwrap_or_default();
            vec![Change::new(
                kind,
                path,
                &text(&self.input["oldString"]),
                new,
            )]
        };
        let mut action = Action::edit(changes);
        // Nobody has to open this file, because the plan is shown anyway.
        if !action.paths.is_empty() && action.paths.iter().all(|path| is_plan(path)) {
            action.paths.clear();
            action.about = "its plan".into();
        }
        action
    }

    /// What came out of it, and whether it went wrong. `state` is how it ended.
    pub fn result(&self, state: &Value) -> (String, bool) {
        if let Some(error) = state["error"].as_str() {
            return (error.to_owned(), true);
        }
        match self.tool.as_str() {
            QUESTION => {
                let questions = list(&self.input["questions"]).map(|one| text(&one["question"]));
                let answers = list(&state["metadata"]["answers"]).map(|answer| {
                    let chosen = list(answer).map(text);
                    json!(chosen.collect::<Vec<_>>().join(", "))
                });
                let answers: Map<_, _> = questions.zip(answers).collect();
                (json!({ "answers": answers }).to_string(), false)
            }
            PLAN => ("The user said yes.".into(), false),
            "read" => (inside(&text(&state["output"]), "content"), false),
            "task" => (inside(&text(&state["output"]), "task_result"), false),
            _ => {
                let output = text(&state["output"]);
                let output = output.replace("<shell_metadata>\n", "");
                let output = output.replace("\n</shell_metadata>", "");
                // It calls a command complete, even if that didn't work or was stopped.
                let code = state["metadata"].get("exit");
                (output, code.is_some_and(|code| *code != 0))
            }
        }
    }
}

/// What's between two tags. That's how it wraps some of what it passes on to the model.
fn inside(output: &str, tag: &str) -> String {
    let start = output.split_once(&format!("<{tag}>\n"));
    let inside = start.and_then(|(_, rest)| rest.rsplit_once(&format!("\n</{tag}>")));
    inside.map_or(output, |(inside, _)| inside).to_owned()
}

/// `diff` is in the usual format, with a head.
fn change(kind: ChangeKind, path: String, diff: &str) -> Change {
    let lines = diff.lines().skip_while(|line| !line.starts_with("@@"));
    // With all of a file, there's nothing left out.
    let is_whole = kind != ChangeKind::Update;
    let lines = lines.filter(|line| !is_whole || !line.starts_with(['@', '\\']));
    let diff = lines.collect::<Vec<_>>().join("\n");
    Change { kind, path, diff }
}

/// What a request is about. `call` is the one that it belongs to, if that's known.
pub fn ask(request: &Value, call: Option<&Call>, servers: &[String]) -> Ask {
    let id = text(&request["id"]);
    let name = text(&request["permission"]);
    let call = call.cloned().unwrap_or_else(|| Call {
        id: id.clone(),
        // A tool usually has the name of the permission that it needs.
        tool: name.clone(),
        input: request["metadata"].clone(),
        details: Map::new(),
    });
    let is_choice = !request["questions"].is_null() && call.tool != PLAN;
    let mut action = call.action(servers);
    let places = || {
        let places = list(&request["patterns"]).map(|place| text(place).replace("/*", ""));
        places.collect::<Vec<_>>().join(", ")
    };
    match name.as_str() {
        "external_directory" => {
            action = action.because(&format!("This is outside of its folder: {}", places()));
        }
        "doom_loop" => action = action.because("It did exactly this a few times already."),
        _ => {}
    }
    Ask {
        id,
        call: call.id.clone(),
        input: if is_choice {
            json!({ "questions": questions(request) }).to_string()
        } else {
            call.input.to_string()
        },
        action,
        wants: match is_choice {
            true => Wants::Choice,
            false if call.tool == PLAN => Wants::Permission {
                always: Some("all edits".into()),
            },
            false => Wants::Permission {
                always: always(request),
            },
        },
        tool: call.tool,
    }
}

/// What it won't ask for again if the user says so.
fn always(request: &Value) -> Option<String> {
    let patterns: Vec<_> = list(&request["always"]).map(text).collect();
    if patterns.is_empty() {
        return None;
    }
    let names = |end: &str, word: &str| {
        let names = patterns.iter().map(|name| name.trim_end_matches(end));
        names.collect::<Vec<_>>().join(word)
    };
    Some(match request["permission"].as_str()? {
        "edit" => "all edits".into(),
        "bash" => format!("every command that begins with {}", names(" *", " or ")),
        "external_directory" => format!("everything in {}", names("/*", " and ")),
        "read" => "all files".into(),
        "webfetch" => "all pages".into(),
        "websearch" => "all searches".into(),
        _ => "this tool".into(),
    })
}

/// Its questions, as everyone here writes them.
fn questions(request: &Value) -> Vec<Value> {
    let questions = list(&request["questions"]).map(|question| {
        json!({
            "question": question["question"],
            "header": question["header"],
            "multiSelect": question["multiple"] == true,
            "options": question["options"],
        })
    });
    questions.collect()
}

/// The plan that it asks about. It only tells where that is. `root` is the folder of the project.
pub fn plan(request: &Value, root: &Path) -> String {
    let question = text(&request["questions"][0]["question"]);
    let place = question.strip_prefix("Plan at ");
    let place = place.and_then(|rest| rest.split_once(" is complete"));
    let plan = place.and_then(|(place, _)| fs::read_to_string(root.join(place)).ok());
    plan.unwrap_or(question)
}
