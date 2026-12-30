//! What the tools of OpenCode do, and what it asks for.

use std::path::{Component, Path, PathBuf};

use serde_json::{Map, Value, json};

use super::{list, rules::is_plan, text};
use crate::working::agent::{Action, Ask, Change, ChangeKind, Kind, Wants};

const QUESTION: &str = "question";
/// It writes a program that uses other tools. What the user's servers can do is only there in one.
const PROGRAM: &str = "execute";

/// A call to a tool, as far as OpenCode has told about it.
#[derive(Clone, Default)]
pub struct Call {
    pub id: String,
    pub tool: String,
    pub input: Value,
    /// More about it, such as how it changes files. Some of that only comes when it asks.
    pub details: Map<String, Value>,
    /// Where it works. Paths can begin there.
    pub folder: PathBuf,
}

/// What it's called now. Sessions from OpenCode 1 still have the old names.
fn modern(tool: &str) -> &str {
    match tool {
        "bash" => "shell",
        "task" => "subagent",
        "apply_patch" => "patch",
        tool => tool,
    }
}

impl Call {
    /// `servers` are those that the user connected. Their tools begin with their names.
    pub fn action(&self, servers: &[String]) -> Action {
        let of = |name: &str| text(&self.input[name]);
        match modern(&self.tool) {
            "shell" => Action::new(Kind::Execute, of("command")).because(&of("description")),
            "read" => Action::file(Kind::Read, self.place(&self.path())),
            "edit" | "write" | "patch" => self.edit(),
            "glob" | "grep" => Action::new(Kind::Search, of("pattern")),
            "webfetch" | "fetch" => Action::new(Kind::Fetch, of("url")),
            "websearch" => Action::new(Kind::WebSearch, of("query")),
            "subagent" => Action::new(Kind::Delegate, of("description")),
            "skill" => Action::new(Kind::Skill, first(&self.input, ["id", "name"])),
            "external_directory" => Action::new(Kind::Access, self.path()),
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
            PROGRAM => self.program(servers),
            tool => {
                let mut servers = servers.iter().map(String::as_str);
                let known = servers.find_map(|server| {
                    let tool = tool.strip_prefix(server)?.strip_prefix(['_', '.'])?;
                    Some((server, tool))
                });
                let parts = || tool.split_once('.').or_else(|| tool.split_once('_'));
                match known.or_else(parts) {
                    Some((server, tool)) => {
                        Action::new(Kind::Connection, format!("{tool} from {server}"))
                    }
                    None => Action::new(Kind::Other, tool),
                }
            }
        }
    }

    /// Whether it writes a program for that.
    pub fn is_program(&self) -> bool {
        modern(&self.tool) == PROGRAM
    }

    /// If its program only uses one tool, that's what it does.
    fn program(&self, servers: &[String]) -> Action {
        let mut used = self.details.get("toolCalls").into_iter().flat_map(list);
        match (used.next(), used.next()) {
            (Some(one), None) => Self {
                tool: text(&one["tool"]),
                input: one["input"].clone(),
                folder: self.folder.clone(),
                ..Self::default()
            }
            .action(servers),
            _ => Action::new(Kind::Execute, text(&self.input["code"])),
        }
    }

    fn path(&self) -> String {
        first(&self.input, ["path", "filePath"])
    }

    /// The whole path of a file.
    fn place(&self, path: &str) -> String {
        if path.is_empty() {
            return String::new();
        }
        let mut place = PathBuf::new();
        for part in self.folder.join(path).components() {
            if part == Component::ParentDir {
                place.pop();
            } else {
                place.push(part);
            }
        }
        place.to_string_lossy().into_owned()
    }

    fn edit(&self) -> Action {
        let path = self.place(&self.path());
        let changes = if let Some(files) = self.details.get("files") {
            let files = list(files).map(|file| {
                let kind = match first(file, ["status", "type"]).as_str() {
                    "added" | "add" => ChangeKind::Create,
                    "deleted" | "delete" => ChangeKind::Delete,
                    _ => ChangeKind::Update,
                };
                let place = ["movePath", "file", "filePath"].map(|name| file[name].as_str());
                let place = place.into_iter().flatten().next().unwrap_or_default();
                change(kind, self.place(place), &text(&file["patch"]))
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
        } else if modern(&self.tool) == "patch" {
            // Only the paths, until there's more to show.
            let patch = text(&self.input["patchText"]);
            let files = patch.lines().filter_map(|line| {
                let (what, path) = line.strip_prefix("*** ")?.split_once(" File: ")?;
                let kind = match what {
                    "Add" => ChangeKind::Create,
                    "Delete" => ChangeKind::Delete,
                    _ => ChangeKind::Update,
                };
                Some(Change::new(kind, self.place(path), "", ""))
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
            let new = first(&self.input, ["newString", "content"]);
            vec![Change::new(
                kind,
                path,
                &text(&self.input["oldString"]),
                &new,
            )]
        };
        let mut action = Action::edit(changes);
        // Nobody has to open this file, because it only writes down there what it says anyway.
        if !action.paths.is_empty() && action.paths.iter().all(|path| is_plan(path)) {
            action.paths.clear();
            action.about = "its plan".into();
        }
        action
    }

    /// What came out of it, and whether it went wrong. `state` is how it ended.
    pub fn result(&self, state: &Value) -> (String, bool) {
        if let Some(error) = state["error"]["message"].as_str() {
            return (error.to_owned(), true);
        }
        let texts = list(&state["content"]).filter_map(|part| part["text"].as_str());
        let output = texts.collect::<Vec<_>>().join("\n");
        match modern(&self.tool) {
            QUESTION => {
                let questions = list(&self.input["questions"]).map(|one| text(&one["question"]));
                let answers = list(&state["metadata"]["answers"]).map(|answer| {
                    let chosen = list(answer).map(text);
                    json!(chosen.collect::<Vec<_>>().join(", "))
                });
                let answers: Map<_, _> = questions.zip(answers).collect();
                (json!({ "answers": answers }).to_string(), false)
            }
            "read" => (file(&inside(&output, "content")), false),
            "subagent" => (inside(&output, "task_result"), false),
            "shell" => {
                let output = output.replace("<shell_metadata>\n", "");
                let output = output.replace("\n</shell_metadata>", "");
                let is_empty = output == "(no output, exit code 0)";
                // It calls a command complete, even if that didn't work or was stopped.
                let code = state["metadata"].get("exit");
                let has_failed = code.is_some_and(|code| *code != 0);
                (if is_empty { String::new() } else { output }, has_failed)
            }
            _ => (output, false),
        }
    }
}

/// The first of these that says something.
fn first<const N: usize>(value: &Value, names: [&str; N]) -> String {
    let mut found = names.iter().filter_map(|name| value[*name].as_str());
    found.next().unwrap_or_default().to_owned()
}

/// What's between two tags. That's how OpenCode 1 wrapped some of what it passed on to the model.
fn inside(output: &str, tag: &str) -> String {
    let start = output.split_once(&format!("<{tag}>\n"));
    let inside = start.and_then(|(_, rest)| rest.rsplit_once(&format!("\n</{tag}>")));
    inside.map_or(output, |(inside, _)| inside).to_owned()
}

/// The text of a file, without the numbers of its lines and what it says above them.
fn file(output: &str) -> String {
    let Some((head, lines)) = output.split_once('\n') else {
        return output.to_owned();
    };
    if !head.starts_with("Read file ") {
        return output.to_owned();
    }
    let bare = lines.lines().map(|line| {
        let (number, text) = line.split_once(": ").or_else(|| {
            // An empty one can end right there.
            Some((line.strip_suffix(':')?, ""))
        })?;
        let is_number = !number.is_empty() && number.bytes().all(|one| one.is_ascii_digit());
        is_number.then_some(text)
    });
    let bare: Option<Vec<_>> = bare.collect();
    bare.map_or_else(|| lines.to_owned(), |bare| bare.join("\n"))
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
pub fn ask(request: &Value, call: Option<&Call>, servers: &[String], folder: &Path) -> Ask {
    let id = text(&request["id"]);
    // A program can do a lot, so tell what it asks for.
    let known = call.filter(|call| !call.is_program());
    let asked = known.cloned().unwrap_or_else(|| Call {
        id: call.map_or_else(|| id.clone(), |call| call.id.clone()),
        folder: folder.into(),
        ..asked(request)
    });
    let mut action = asked.action(servers);
    if request["action"] == "external_directory" {
        let places = list(&request["resources"]).map(|place| text(place).replace("/*", ""));
        let places = places.collect::<Vec<_>>().join(", ");
        action = action.because(&format!("This is outside of its folder: {places}"));
    }
    Ask {
        id,
        call: asked.id,
        input: asked.input.to_string(),
        action,
        wants: Wants::permission(always(request)),
        tool: asked.tool,
    }
}

/// What it would do, by what it asks for.
fn asked(request: &Value) -> Call {
    // A tool usually has the name of the permission that it needs.
    let tool = text(&request["action"]);
    let places: Vec<_> = list(&request["resources"]).map(text).collect();
    let input = match tool.as_str() {
        "shell" => json!({ "command": places.join("\n") }),
        "webfetch" => json!({ "url": places.join(" ") }),
        "websearch" => json!({ "query": places.join(" ") }),
        "read" | "edit" | "external_directory" => json!({ "path": places.join(", ") }),
        _ => request["metadata"]["input"].clone(),
    };
    Call {
        tool,
        input,
        details: request["metadata"].as_object().cloned().unwrap_or_default(),
        ..Call::default()
    }
}

/// What it won't ask for again if the user says so.
fn always(request: &Value) -> Option<String> {
    let patterns: Vec<_> = list(&request["save"]).map(text).collect();
    let first = patterns.first()?;
    let names = |end: &str, word: &str| {
        let names = patterns.iter().map(|name| name.trim_end_matches(end));
        names.collect::<Vec<_>>().join(word)
    };
    Some(match request["action"].as_str()? {
        "edit" => "all edits".into(),
        "shell" => format!("every command that begins with {}", names(" *", " or ")),
        "external_directory" => format!("everything in {}", names("/*", " and ")),
        "read" => "all files".into(),
        "webfetch" if first == "*" => "all pages".into(),
        "webfetch" => format!("every page of {first}"),
        "websearch" => "all searches".into(),
        _ => "this tool".into(),
    })
}

/// Questions that the user should answer.
pub fn choice(form: &Value, call: Option<&Call>) -> Ask {
    let id = text(&form["id"]);
    let questions = list(&form["fields"]).map(|field| {
        let options = list(&field["options"]).map(
            |option| json!({ "label": option["label"], "description": option["description"] }),
        );
        json!({
            "question": question(field),
            "header": field["title"],
            "multiSelect": field["type"] == "multiselect",
            "options": options.collect::<Vec<_>>(),
        })
    });
    let input = json!({ "questions": questions.collect::<Vec<_>>() });
    let call = call.cloned().unwrap_or_else(|| Call {
        id: id.clone(),
        tool: QUESTION.into(),
        ..Call::default()
    });
    Ask {
        id,
        action: Call {
            tool: QUESTION.into(),
            input: input.clone(),
            ..Call::default()
        }
        .action(&[]),
        call: call.id,
        input: input.to_string(),
        wants: Wants::Choice,
        tool: call.tool,
    }
}

fn question(field: &Value) -> String {
    first(field, ["description", "title", "key"])
}

/// What the user chose, the way OpenCode wants to hear it. `answers` has an answer for each question.
pub fn chosen(form: &Value, answers: &Value) -> Value {
    let chosen = list(&form["fields"]).map(|field| {
        let value = |label: &str| {
            let mut options = list(&field["options"]);
            let option = options.find(|option| option["label"] == *label);
            option.map(|option| option["value"].clone())
        };
        let answer = match &answers[question(field)] {
            Value::Array(several) => several.iter().map(text).collect(),
            one => vec![text(one)],
        };
        let is_several = field["type"] == "multiselect";
        let answer = answer.iter().flat_map(|one| {
            // Those who choose several write them one after another.
            let all: Option<Vec<_>> = one.split(", ").map(value).collect();
            match (value(one), all) {
                (Some(one), _) => vec![one],
                (None, Some(all)) if is_several => all,
                _ => vec![json!(one)],
            }
        });
        let mut answer: Vec<_> = answer.collect();
        let answer = match is_several {
            true => json!(answer),
            false => answer.swap_remove(0),
        };
        (text(&field["key"]), answer)
    });
    Value::Object(chosen.collect())
}

/// The same words as an answer to each of the first questions.
pub fn in_words(form: &Value, words: &str, most: usize) -> Value {
    let fields = list(&form["fields"]).take(most);
    let answers = fields.map(|field| {
        let answer = match field["type"] == "multiselect" {
            true => json!([words]),
            false => json!(words),
        };
        (text(&field["key"]), answer)
    });
    Value::Object(answers.collect())
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    #[test]
    fn what_a_program_does_is_what_its_only_tool_does() {
        let call = |used: Value| {
            let details = json!({ "toolCalls": used });
            let call = Call {
                tool: PROGRAM.into(),
                input: json!({ "code": "return 1" }),
                details: details.as_object().unwrap().clone(),
                ..Call::default()
            };
            let action = call.action(&["one_server".into()]);
            (action.kind, action.about)
        };
        let used = |tool: &str| json!({ "tool": tool, "input": { "url": "a", "command": "ls" } });
        let connection = |about: &str| (Kind::Connection, about.to_owned());
        assert_eq!(
            call(json!([used("one_server.look")])),
            connection("look from one_server")
        );
        assert_eq!(call(json!([used("shell")])), (Kind::Execute, "ls".into()));
        assert_eq!(call(json!([used("fetch")])), (Kind::Fetch, "a".into()));
        let both = json!([used("shell"), used("fetch")]);
        for used in [both, json!([])] {
            assert_eq!(call(used), (Kind::Execute, "return 1".into()));
        }
    }

    #[test]
    fn the_user_sees_what_a_program_asks_for() {
        let program = Call {
            id: "1".into(),
            tool: PROGRAM.into(),
            ..Call::default()
        };
        let ask = |request: Value| ask(&request, Some(&program), &[], Path::new("/a"));
        let request =
            json!({ "id": "2", "action": "shell", "resources": ["ls"], "save": ["ls *"] });
        let asked = ask(request);
        assert_eq!(
            (&*asked.call, &*asked.tool, &*asked.action.about),
            ("1", "shell", "ls")
        );
        let always = Some("every command that begins with ls".into());
        assert_eq!(asked.wants, Wants::permission(always));
        let request = json!({ "id": "2", "action": "one_look", "resources": ["*"], "metadata": { "input": { "a": 1 } } });
        let asked = ask(request);
        assert_eq!(asked.action.about, "look from one");
        assert_eq!(asked.input, r#"{"a":1}"#);
    }

    #[test]
    fn a_file_is_shown_without_what_is_only_for_the_model() {
        let read = |output: &str| {
            let call = Call {
                tool: "read".into(),
                ..Call::default()
            };
            let state = json!({ "content": [{ "type": "text", "text": output }] });
            call.result(&state).0
        };
        let plan = &scenario()["files.plan"];
        let numbered = |lines: &str| format!("Read file {plan}, lines 1-3\n{lines}");
        assert_eq!(read(&numbered("1: a: b\n2:\n3: c")), "a: b\n\nc");
        assert_eq!(read(&numbered("a\n2: b")), "a\n2: b");
        assert_eq!(read(&format!("{plan}\nb")), format!("{plan}\nb"));
        assert_eq!(read("<path>x</path>\n<content>\n1: a\n</content>"), "1: a");
    }

    #[test]
    fn each_answer_gets_to_its_question() {
        let option = |name: &str| json!({ "label": name, "value": name.to_lowercase() });
        let options = json!([option("Hats"), option("Tea, hot"), option("Tea")]);
        let form = json!({ "fields": [
            { "key": "q0", "type": "string", "title": "One", "description": "Which?", "options": options },
            { "key": "q1", "type": "multiselect", "title": "Some", "options": options },
        ] });
        let hears = |one: Value, some: Value| {
            let answers = chosen(&form, &json!({ "Which?": one, "Some": some }));
            (answers["q0"].clone(), answers["q1"].clone())
        };
        assert_eq!(
            hears(json!("Hats"), json!("Hats, Tea")),
            (json!("hats"), json!(["hats", "tea"]))
        );
        assert_eq!(
            hears(json!("Hats, Tea"), json!("Tea, hot")),
            (json!("Hats, Tea"), json!(["tea, hot"]))
        );
        assert_eq!(
            hears(json!("Else"), json!(["Tea", "Else"])),
            (json!("Else"), json!(["tea", "Else"]))
        );
        assert_eq!(in_words(&form, "No", 1), json!({ "q0": "No" }));
        assert_eq!(
            in_words(&form, "No", 2),
            json!({ "q0": "No", "q1": ["No"] })
        );
    }
}
