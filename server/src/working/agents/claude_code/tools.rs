//! What the tools of Claude Code do.

use serde_json::Value;

use super::text;
use crate::working::agent::{Action, Change, ChangeKind, Kind};

/// It only uses this to get ready for another tool, so nobody has to see it.
pub const HIDDEN: &str = "ToolSearch";

pub const ASK: &str = "AskUserQuestion";
pub const PLAN: &str = "ExitPlanMode";

/// Whether this is for the user to answer.
pub fn asks(tool: &str) -> bool {
    [ASK, PLAN].contains(&tool)
}

/// `input` may still be empty.
pub fn action(tool: &str, input: &Value) -> Action {
    let of = |name: &str| text(&input[name]);
    let change = |kind, change: &Value| {
        let (old, new) = (text(&change["old_string"]), text(&change["new_string"]));
        Change::new(kind, of("file_path"), &old, &new)
    };
    let list = |name: &str| input[name].as_array().into_iter().flatten();
    match tool {
        "Bash" => Action::new(Kind::Execute, of("command")).because(&of("description")),
        "Read" => Action::file(Kind::Read, of("file_path")),
        "Write" => {
            let (path, content) = (of("file_path"), of("content"));
            edit(vec![Change::new(ChangeKind::Create, path, "", &content)])
        }
        "Edit" => edit(vec![change(ChangeKind::Update, input)]),
        "MultiEdit" => {
            let changes = list("edits").map(|edit| change(ChangeKind::Update, edit));
            edit(changes.collect())
        }
        "NotebookEdit" => Action::file(Kind::Edit, of("notebook_path")),
        "Glob" | "Grep" => Action::new(Kind::Search, of("pattern")),
        "WebFetch" => Action::new(Kind::Fetch, of("url")),
        "WebSearch" => Action::new(Kind::WebSearch, of("query")),
        "Agent" | "Task" => Action::new(Kind::Delegate, of("description")),
        "Skill" => Action::new(Kind::Skill, of("skill")),
        "TodoWrite" => {
            let todos = list("todos").map(|todo| {
                let mark = if todo["status"] == "completed" {
                    "x"
                } else {
                    " "
                };
                format!("- [{mark}] {}", text(&todo["content"]))
            });
            Action::new(Kind::Todo, todos.collect::<Vec<_>>().join("\n"))
        }
        "EnterPlanMode" => Action::new(Kind::Other, "plan mode"),
        PLAN => Action::new(Kind::Plan, of("plan")),
        ASK => {
            let questions = list("questions").map(|question| text(&question["question"]));
            Action::new(Kind::Ask, questions.collect::<Vec<_>>().join(" "))
        }
        _ => match tool
            .strip_prefix("mcp__")
            .and_then(|tool| tool.split_once("__"))
        {
            Some((server, tool)) => Action::new(Kind::Connection, format!("{tool} from {server}")),
            None => Action::new(Kind::Other, tool),
        },
    }
}

/// It keeps its plans in files too. Nobody has to open those, because it shows a plan anyway.
fn edit(changes: Vec<Change>) -> Action {
    let mut action = Action::edit(changes);
    let is_plan = |path: &String| path.contains("/.claude/plans/");
    if action.paths.iter().any(is_plan) {
        action.paths.clear();
        action.about = "its plan".into();
    }
    action
}
