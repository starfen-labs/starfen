//! What people do with OpenCode outside of Starfen, seen from here and gone on with.

use std::{
    fs,
    path::{Path, PathBuf},
    process::{self, Child, Command},
    time::{SystemTime, UNIX_EPOCH},
};

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};
use starfen::working::agents::programs::Running;

use super::{
    server::{Server, id, opencode_in, read, request},
    sessions::{open, pages},
};

/// How long ago someone started one, in milliseconds.
const AGO: i64 = 5_000;

/// What each OpenCode on a computer writes down, in a form that the stand-in reads.
struct Computer {
    server: Server,
    data: PathBuf,
    /// Where the user works.
    folder: PathBuf,
}

impl Computer {
    /// One where the user has it open in a terminal. This test is a process, so it stands for that.
    fn new() -> Self {
        Self::with(process::id(), AGO, &[])
    }

    /// One where it began so long ago, with these words after its name.
    fn with(process: u32, ago: i64, words: &[&str]) -> Self {
        let server = Server::start();
        let data = opencode_in(server.dir.path());
        let folder = data.with_file_name("garden");
        fs::create_dir(&folder).unwrap();
        let computer = Self {
            server,
            data,
            folder,
        };
        let terminal = &scenario()["apps.terminal_file"];
        let programs = [(process, "opencode", true), (2, terminal, false)];
        computer.server.programs.is(&programs);
        computer.runs(process, ago, words);
        computer.writes(&[]);
        computer
    }

    /// One more runs in that folder.
    fn runs(&self, id: u32, ago: i64, words: &[&str]) {
        let words = ["opencode"].iter().chain(words);
        let program = Running {
            id,
            since: ((now() - ago) / 1000).cast_unsigned(),
            folder: self.folder.clone(),
            arguments: words.map(|word| (*word).to_owned()).collect(),
            variable: None,
        };
        self.server.programs.has("opencode", program);
    }

    /// All sessions there are from now on.
    fn writes(&self, sessions: &[Value]) {
        fs::write(self.data.join("opencode.db"), json!(sessions).to_string()).unwrap();
    }

    /// A session in that folder. The user said something there so long ago.
    fn session(&self, id: &str, ago: i64, about: Value, messages: &[Value]) -> Value {
        let mut usual = json!({
            "id": id, "location": { "directory": self.folder }, "title": scenario()["work.title"],
            "agent": "build", "time": { "created": now() - ago, "updated": now() - ago },
        });
        let about = about.as_object().unwrap().clone();
        usual.as_object_mut().unwrap().extend(about);
        json!({ "about": usual, "messages": messages })
    }

    /// Everything that was asked of any OpenCode.
    fn heard(&self) -> String {
        fs::read_to_string(self.data.join("heard")).unwrap_or_default()
    }
}

/// In Unix time, in milliseconds.
fn now() -> i64 {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap();
    now.as_millis().try_into().unwrap()
}

fn user(id: &str) -> Value {
    let time = json!({ "created": now() });
    json!({ "id": id, "type": "user", "time": time, "text": scenario()["chat.question"] })
}

fn agent(id: &str, part: Value) -> Value {
    json!({ "id": id, "type": "assistant", "time": { "created": now() }, "content": [part] })
}

fn text() -> Value {
    json!({ "type": "text", "text": scenario()["chat.answer"] })
}

fn call(tool: &str, status: &str) -> Value {
    let state = json!({ "status": status, "input": { "command": "ls" }, "content": [] });
    json!({ "id": "c1", "type": "tool", "name": tool, "state": state })
}

/// A session where something goes on right now, and what it wants to know, if anything.
fn at_work(mut session: Value, asks: &str) -> Value {
    session["is_active"] = json!(true);
    session["asks"] = json!(asks);
    session
}

#[tokio::test]
async fn what_someone_does_in_opencode_is_seen_as_it_goes() {
    let computer = Computer::new();
    let server = &computer.server;
    let s = scenario();
    assert_eq!(open(server).await, [] as [Value; 0], "nothing was said");
    let said = computer.session("ses_1", 0, json!({}), &[user("u1")]);
    computer.writes(&[at_work(said, "")]);
    let started = open(server).await.remove(0);
    let metadata = json!({
        "agent": "opencode", "session": "ses_1", "title": s["work.title"], "workspace": computer.folder,
    });
    assert_eq!(started["id"], "sess_ses_1");
    assert_eq!(started["metadata"], metadata);
    assert_eq!(started["agent"]["status"], "working");
    assert_eq!(started["agent"]["app"], s["apps.terminal"]);
    assert_eq!(started["agent"]["process"], process::id());

    let mut version = started["version"].as_u64().unwrap();
    let path = "/v1/sessions/sess_ses_1/items?limit=1";
    let shell = |status: &str| agent("a1", call("shell", status));
    let steps = [
        (shell("running"), "", "working", "in_progress"),
        (shell("running"), "permission", "waiting", "in_progress"),
        (shell("completed"), "", "working", "completed"),
        (
            agent("a1", call("question", "running")),
            "form",
            "waiting",
            "in_progress",
        ),
        // Nobody goes on with that anymore.
        (shell("running"), "over", "idle", "incomplete"),
        (agent("a1", text()), "over", "idle", "completed"),
    ];
    for (step, (newest, asks, status, shown)) in (1..).zip(steps) {
        let messages = [user("u1"), newest.clone()];
        let session = computer.session("ses_1", 100 - step, json!({}), &messages);
        computer.writes(&[match asks {
            "over" => session,
            _ => at_work(session, asks),
        }]);
        let found = open(server).await.remove(0);
        assert_eq!(found["agent"]["status"], status, "{asks}: {newest}");
        let now = found["version"].as_u64().unwrap();
        assert!(now > version, "{asks}: {newest}");
        version = now;
        let (_, last) = server.get(path).await;
        assert_eq!(last["data"][0]["status"], shown, "{asks}: {newest}: {last}");
    }
}

/// The sessions that are shown, by their own IDs, in the order of those.
async fn shown(computer: &Computer) -> Vec<Value> {
    let found = open(&computer.server).await.into_iter();
    let mut found: Vec<_> = found
        .map(|one| one["metadata"]["session"].clone())
        .collect();
    found.sort_by_key(Value::to_string);
    found
}

/// All of them write into the same files, also those that Starfen runs and those of scripts.
#[tokio::test]
async fn only_the_session_that_someone_has_open_counts() {
    let computer = Computer::new();
    let said = [user("u1"), agent("a1", text())];
    let works = [user("u1"), agent("a1", call("shell", "running"))];
    let session = |id: &str, ago: i64, about: Value| computer.session(id, ago, about, &said);
    let there = json!({ "directory": computer.data });
    computer.writes(&[
        session("ses_ours", 0, json!({ "metadata": { "starfen": {} } })),
        session("ses_script", 0, json!({ "agent": null })),
        session("ses_far", 0, json!({ "location": there })),
        computer.session("ses_empty", 0, json!({}), &[]),
        session("ses_open", 1000, json!({})),
        session("ses_before", 2000, json!({})),
        // The user looks at another one by now, and this one still goes on.
        at_work(computer.session("ses_busy", 3000, json!({}), &works), ""),
        session("ses_old", 60_000, json!({})),
    ]);
    assert_eq!(shown(&computer).await, ["ses_busy", "ses_open"]);

    // Nobody has one open in the first two of these, and Starfen started the third.
    for (words, count) in [
        (&["run", "look"][..], 0),
        (&["serve", "--service"], 0),
        (&["ours"], 0),
        (&[], 1),
    ] {
        let mut other = Other::new();
        let computer = Computer::with(other.0.id(), AGO, words);
        if words == ["ours"] {
            let programs = [
                (other.0.id(), "opencode", true),
                (process::id(), "starfen", false),
            ];
            computer.server.programs.is(&programs);
        }
        computer.writes(&[computer.session("ses_1", 0, json!({}), &said)]);
        assert_eq!(shown(&computer).await.len(), count, "{words:?}");
        other.0.kill().unwrap();
        other.0.wait().unwrap();
        assert_eq!(shown(&computer).await.len(), 0, "it's gone");
    }
}

/// A process that stands for another OpenCode.
struct Other(Child);

impl Other {
    fn new() -> Self {
        Self(Command::new("sleep").arg("60").spawn().unwrap())
    }
}

impl Drop for Other {
    fn drop(&mut self) {
        let _ = self.0.kill();
        let _ = self.0.wait();
    }
}

/// There can be two in one folder, and one can go on with a session from before it began.
#[tokio::test]
async fn each_one_has_a_session_of_its_own() {
    let said = [user("u1"), agent("a1", text())];
    let (first, second) = (Other::new(), Other::new());
    let (first, second) = (first.0.id(), second.0.id());
    for (words, expected) in [
        (&["--session=ses_old"][..], Some(first)),
        (&["-s", "ses_old"], Some(first)),
        (&[], None),
    ] {
        let computer = Computer::with(first, 60_000, words);
        computer.runs(second, AGO, &[]);
        let programs = [(first, "opencode", true), (second, "opencode", true)];
        computer.server.programs.is(&programs);
        let session = |id: &str, ago: i64| computer.session(id, ago, json!({}), &said);
        let whose = async |id: &str| {
            let found = open(&computer.server).await.into_iter();
            let mut found = found.filter(|one| one["metadata"]["session"] == id);
            let process = found.next()?["agent"]["process"].as_u64()?;
            u32::try_from(process).ok()
        };
        let mut sessions = vec![session("ses_old", 90_000), session("ses_newer", 0)];
        computer.writes(&sessions);
        assert_eq!(whose("ses_newer").await, Some(second), "{words:?}");
        assert_eq!(whose("ses_old").await, expected, "{words:?}");

        // The first one goes on with another one, and then with that before the second one does.
        sessions.push(session("ses_new", 10_000));
        computer.writes(&sessions);
        assert_eq!(shown(&computer).await, ["ses_new", "ses_newer"]);
        sessions.pop();
        sessions.push(session("ses_new", 0));
        computer.writes(&sessions);
        assert_eq!(whose("ses_new").await, Some(first), "{words:?}");
        assert_eq!(whose("ses_newer").await, Some(second), "{words:?}");
    }
}

/// Clients look every few seconds. As long as nothing happens, nothing is asked and nothing starts.
#[tokio::test]
async fn a_look_asks_only_if_something_changed() {
    let computer = Computer::new();
    let said = [user("u1"), agent("a1", text())];
    let sessions = ["ses_1", "ses_2"].map(|id| computer.session(id, 0, json!({}), &said));
    computer.writes(&sessions);
    assert_eq!(shown(&computer).await.len(), 1);
    let (heard, looks) = (computer.heard(), computer.server.programs.looks());
    let version = open(&computer.server).await[0]["version"].clone();
    assert_eq!(computer.heard(), heard);

    // This is like it was, so only the list says something new.
    computer.writes(&sessions);
    assert_eq!(open(&computer.server).await[0]["version"], version);
    let more = computer.heard()[heard.len()..].to_owned();
    let more: Vec<_> = more.lines().collect();
    assert!(
        matches!(more[..], [one, other] if (one.to_owned() + other).contains("/api/session?")),
        "{more:?}"
    );
    assert_eq!(computer.server.programs.looks(), looks);
    assert_eq!(heard.matches("started").count(), 1);

    // Nobody has one open, so nobody has to look.
    let other = Computer::with(process::id(), AGO, &["run"]);
    other.writes(&sessions);
    assert_eq!(shown(&other).await, [] as [Value; 0]);
    assert_eq!(other.heard(), "");
}

/// A helper has a session of its own, which says who sent it off, and what it's about.
fn helper(computer: &Computer, messages: &[Value]) -> Value {
    let about = json!({ "parentID": "ses_1", "title": scenario()["work.helper"] });
    computer.session("ses_help", 0, about, messages)
}

#[tokio::test]
async fn a_helper_of_a_session_in_a_terminal_is_seen_while_it_works() {
    let computer = Computer::new();
    let (server, s) = (&computer.server, scenario());
    let said = computer.session("ses_1", 0, json!({}), &[user("u1"), agent("a1", text())]);
    // What it's asked for comes after a line of OpenCode's own.
    let mut asked = user("h0");
    let own = "You are a subagent spawned by another session.";
    asked["text"] = json!(format!("{own}\n{}", &s["work.subtask"]));
    let says = |words: &str| agent("h2", json!({ "type": "text", "text": words }));
    let works = [
        asked.clone(),
        agent("h1", call("shell", "running")),
        says(&s["work.helper_says"]),
    ];
    computer.writes(&[said.clone(), at_work(helper(&computer, &works), "")]);
    let found = open(server).await.remove(0);
    assert_eq!(found["agent"]["status"], "idle");
    let tasks = found["agent"]["background"].as_array().unwrap();
    assert_eq!(tasks.len(), 1, "{found}");
    assert_eq!(tasks[0]["id"], "ses_help");
    assert_eq!(tasks[0]["kind"], "agent");
    assert_eq!(tasks[0]["status"], "in_progress");
    assert_eq!(tasks[0]["description"], s["work.helper"]);
    let path = "/v1/sessions/sess_ses_1/background/ses_help";
    let (_, about) = server.get(path).await;
    assert_eq!(about["asked"], s["work.subtask"], "{about}");
    assert_eq!(about["output"], s["work.helper_says"]);
    let steps = about["steps"].as_array().unwrap();
    assert_eq!(steps.len(), 1, "{about}");
    assert_eq!(steps[0]["about"], "ls");
    assert_eq!(steps[0]["status"], "in_progress");

    // It's done, and leaves the list. Who still looks at it reads what it found.
    let done = [
        asked,
        agent("h1", call("shell", "completed")),
        says(&s["work.helper_found"]),
    ];
    computer.writes(&[said, helper(&computer, &done)]);
    assert_eq!(open(server).await[0]["agent"]["background"], json!([]));
    let (_, about) = server.get(path).await;
    assert_eq!(about["status"], "completed", "{about}");
    assert_eq!(about["kind"], "agent");
    assert_eq!(about["output"], s["work.helper_found"]);
    assert_eq!(about["steps"][0]["status"], "completed");
    // Nobody reads a session through this that isn't a helper of that one.
    let other = "/v1/sessions/sess_ses_1/background/ses_1";
    assert_eq!(server.get(other).await.0, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn a_command_in_the_background_of_a_terminal_is_seen() {
    let computer = Computer::new();
    let (server, s) = (&computer.server, scenario());
    let said = computer.session("ses_1", 0, json!({}), &[user("u1"), agent("a1", text())]);
    computer.writes(std::slice::from_ref(&said));
    let job = json!({
        "id": "job_1", "sessionID": "ses_1", "kind": "shell", "status": "running", "shellID": "sh_1",
        "title": s["chat.look"], "command": "serve", "time": { "started": now() },
    });
    let runs = |jobs: Value| fs::write(computer.data.join("jobs"), jobs.to_string()).unwrap();
    runs(json!([job]));
    fs::write(computer.data.join("sh_1.out"), "ready\n").unwrap();
    let found = open(server).await.remove(0);
    let task = &found["agent"]["background"][0];
    assert_eq!(task["kind"], "command", "{found}");
    assert_eq!(task["description"], s["chat.look"]);
    assert_eq!(task["command"], "serve");
    let (_, about) = server.get("/v1/sessions/sess_ses_1/background/job_1").await;
    assert_eq!(about["output"], "ready\n", "{about}");

    // Its end changes nothing in its session. It's still asked about, and then it's gone.
    runs(json!([]));
    computer.writes(&[said]);
    assert_eq!(open(server).await[0]["agent"]["background"], json!([]));
}

/// Clients show the end of a session, and go back from there.
#[tokio::test]
async fn the_sessions_of_all_folders_are_asked_for_once() {
    let computer = Computer::new();
    let other = computer.data.with_file_name("other");
    fs::create_dir(&other).unwrap();
    let there = json!({ "location": { "directory": other } });
    let mut all = vec![
        computer.session("ses_1", 2_000, json!({}), &[]),
        computer.session("ses_2", 3_000, there, &[]),
    ];
    computer.writes(&all);
    let sessions = async |folder: &Path| -> Vec<String> {
        let path = format!("/v1/models/opencode?workspace={}", folder.display());
        let (_, agent) = computer.server.get(&path).await;
        let sessions = agent["sessions"].as_array().unwrap().iter();
        sessions.map(|one| id(one).to_owned()).collect()
    };
    let asked = || computer.heard().matches("GET /api/session?").count();
    for _ in 0..2 {
        assert_eq!(sessions(&computer.folder).await, ["ses_1"]);
        assert_eq!(sessions(&other).await, ["ses_2"]);
    }
    computer.server.get("/v1/models/opencode").await;
    assert_eq!(asked(), 1);

    // Once something happened there, the next one asks again.
    all.push(computer.session("ses_3", 1_000, json!({}), &[]));
    computer.writes(&all);
    assert_eq!(sessions(&computer.folder).await, ["ses_3", "ses_1"]);
    assert_eq!(sessions(&other).await, ["ses_2"]);
    assert_eq!(asked(), 2);
}

#[tokio::test]
async fn a_page_reads_only_as_much_of_a_session_as_it_takes() {
    let computer = Computer::new();
    let (mut messages, mut all) = (Vec::new(), Vec::new());
    for turn in 0..100 {
        messages.push(user(&format!("u{turn}")));
        messages.push(agent(&format!("a{turn}"), text()));
        all.extend([format!("u{turn}"), format!("a{turn}-text-0")]);
    }
    all.reverse();
    computer.writes(&[computer.session("ses_1", 0, json!({}), &messages)]);
    let path = "/v1/sessions/sess_ses_1/items?limit=3";
    let (_, end) = computer.server.get(path).await;
    assert_eq!(end["has_more"], true);
    let heard = computer.heard();
    let asked = heard.lines().rfind(|line| line.contains("/message"));
    assert!(asked.unwrap().contains("limit=9&"), "{heard}");
    for limit in [30, 100] {
        assert_eq!(pages(&computer.server, "ses_1", limit).await, all);
    }

    // The user went back in it, to before what a short look finds.
    let back = json!({ "revert": { "messageID": "u5" } });
    computer.writes(&[computer.session("ses_1", 0, back, &messages)]);
    assert_eq!(pages(&computer.server, "ses_1", 3).await, all[190..]);
}

/// Two in the same session would be in each other's way, so Starfen goes on in a copy.
#[tokio::test]
async fn going_on_with_an_open_session_begins_a_copy() {
    let computer = Computer::new();
    let (server, s) = (&computer.server, scenario());
    let said = [user("u1"), agent("a1", text())];
    computer.writes(&[computer.session("ses_1", 0, json!({}), &said)]);
    assert_eq!(shown(&computer).await, ["ses_1"]);
    let metadata = json!({
        "agent": "opencode", "session": "ses_1", "workspace": computer.folder, "fork": "true",
    });
    let (_, made) = server
        .post("/v1/conversations", json!({ "metadata": metadata }))
        .await;
    let more = json!({ "model": "opencode", "conversation": made["id"] });
    let (_, response) = server
        .post("/v1/responses", request(&s["chat.again"], more))
        .await;
    assert_eq!(response["status"], "completed", "{response}");
    let (_, made) = server
        .get(&format!("/v1/conversations/{}", id(&made)))
        .await;
    assert_eq!(made["metadata"]["session"], "ses_1Copy");
    assert_eq!(made["metadata"]["fork"], Value::Null);
    // The copy is newer and in the same folder, but nobody has it open there.
    assert_eq!(shown(&computer).await, ["ses_1"]);
    let all: Value = serde_json::from_str(&read(&computer.data.join("opencode.db"))).unwrap();
    assert_eq!(
        all[0]["messages"].as_array().unwrap().len(),
        2,
        "nothing new was said there"
    );
}

/// Something that Mia wants done, in a folder of its own.
async fn wants(server: &Server, about: Value) -> (Value, Value) {
    let mut metadata = json!({ "agent": "opencode" });
    let more = about.as_object().unwrap().clone();
    metadata.as_object_mut().unwrap().extend(more);
    let (_, made) = server
        .post("/v1/conversations", json!({ "metadata": metadata }))
        .await;
    let response = says(server, &made, json!(scenario()["chat.question"])).await;
    (made, response)
}

async fn says(server: &Server, conversation: &Value, input: Value) -> Value {
    let more = json!({ "model": "opencode", "conversation": conversation["id"] });
    let (_, response) = server.post("/v1/responses", request(input, more)).await;
    response
}

/// What happens in the next turns, from now on.
fn happens(data: &Path, events: &[(&str, Value)]) {
    let events = events.iter();
    let events = events.map(|(kind, about)| json!({ "type": kind, "data": about }));
    fs::write(data.join("turn"), events.collect::<Value>().to_string()).unwrap();
}

/// A call that begins, for a command.
fn runs(command: &str) -> [(&'static str, Value); 2] {
    let call = |more: Value| {
        let mut about = json!({ "assistantMessageID": "a1", "id": "c1" });
        about
            .as_object_mut()
            .unwrap()
            .extend(more.as_object().unwrap().clone());
        about
    };
    let input = json!({ "command": command });
    [
        (
            "session.tool.input.started",
            call(json!({ "name": "shell" })),
        ),
        ("session.tool.called", call(json!({ "input": input }))),
    ]
}

#[tokio::test]
async fn it_only_runs_a_command_if_the_user_allows_that() {
    let server = Server::start();
    let data = opencode_in(server.dir.path());
    let asks = json!({
        "id": "per_1", "sessionID": "ses_made0", "action": "shell", "resources": ["ls"],
        "source": { "type": "tool", "messageID": "a1", "id": "c1" },
    });
    let result = json!({
        "assistantMessageID": "a1", "id": "c1", "metadata": {},
        "content": [{ "type": "text", "text": scenario()["files.plan"] }],
    });
    let [begins, called] = runs("ls");
    let done = ("session.tool.success", result);
    happens(&data, &[begins, called, ("permission.asked", asks), done]);
    let (made, first) = wants(&server, json!({})).await;
    let kinds = |response: &Value| -> Vec<String> {
        let output = response["output"].as_array().unwrap().iter();
        output
            .map(|one| format!("{} {}", one["type"], one["status"]).replace('"', ""))
            .collect()
    };
    assert_eq!(
        kinds(&first),
        ["mcp_call incomplete", "mcp_approval_request null"]
    );
    let answer = |ask: &Value, yes: bool| {
        let ask = &ask["output"][1]["id"];
        json!([{ "type": "mcp_approval_response", "approval_request_id": ask, "approve": yes }])
    };
    let allowed = says(&server, &made, answer(&first, true)).await;
    assert_eq!(kinds(&allowed), ["mcp_call completed"], "{allowed}");

    // It stops if the user doesn't want that, and that's no failure.
    let second = says(&server, &made, json!(scenario()["chat.again"])).await;
    let refused = says(&server, &made, answer(&second, false)).await;
    assert_eq!(refused["status"], "completed", "{refused}");
    let heard = read(&data.join("heard"));
    let answers = heard
        .lines()
        .filter_map(|line| Some(line.split_once("/permission/per_1/reply ")?.1));
    let answers: Vec<_> = answers.collect();
    assert_eq!(
        answers,
        [r#"{"decision":"once"}"#, r#"{"decision":"reject"}"#]
    );

    // In a terminal, it goes by its own rules again.
    let rules = || {
        let all: Value = serde_json::from_str(&read(&data.join("opencode.db"))).unwrap();
        all[0]["about"]["permissions"].as_array().unwrap().len()
    };
    assert!(rules() > 0);
    server.working.close_all().await;
    assert_eq!(rules(), 0);
}

/// It asks Starfen about whatever changes something. So full access counts for the next thing
/// that it asks, in the middle of its work.
#[tokio::test]
async fn full_access_counts_while_it_works() {
    let server = Server::start();
    let data = opencode_in(server.dir.path());
    let asks = json!({
        "id": "per_1", "sessionID": "ses_made0", "action": "shell", "resources": ["ls"],
        "source": { "type": "tool", "messageID": "a1", "id": "c1" },
    });
    let result = json!({
        "assistantMessageID": "a1", "id": "c1", "metadata": {},
        "content": [{ "type": "text", "text": scenario()["files.plan"] }],
    });
    let [begins, called] = runs("ls");
    let (waits, asks) = (("waits", json!({})), ("permission.asked", asks));
    let done = ("session.tool.success", result);
    happens(&data, &[waits, begins, called, asks, done]);
    let s = scenario();
    let opencode = json!({ "metadata": { "agent": "opencode" } });
    let (_, made) = server.post("/v1/conversations", opencode).await;
    let more = || json!({ "model": "opencode", "conversation": made["id"] });
    let mut first = server.ask_and_follow(&s["chat.question"], more()).await;
    first.until("response.in_progress").await;

    let path = format!("/v1/conversations/{}", id(&made));
    let all = json!({ "metadata": { "agent": "opencode", "permissions": "full-access" } });
    let (status, now) = server.post(&path, all).await;
    assert_eq!(status, StatusCode::OK, "{now}");
    // It goes on once it hears something, and asks then.
    let mut second = server.ask_and_follow(&s["chat.again"], more()).await;
    let ended = second.until("response.completed").await;
    let mut output = ended["response"]["output"].as_array().unwrap().iter();
    assert!(
        output.all(|one| one["type"] != "mcp_approval_request"),
        "{ended}"
    );
    let heard = read(&data.join("heard"));
    let allowed = "/permission/per_1/reply {\"decision\":\"once\"}";
    assert!(heard.contains(allowed), "{heard}");
}

/// OpenCode takes another model from its next call to one on. So it hears of that at once, in the
/// middle of a turn, and not only with the next message.
#[tokio::test]
async fn another_model_counts_while_it_works() {
    let server = Server::start();
    let data = opencode_in(server.dir.path());
    happens(&data, &[("waits", json!({}))]);
    let s = scenario();
    let (maker, strong) = (&s["models.maker"], &s["models.strong"]);
    let model = json!({
        "id": strong, "providerID": maker, "name": strong, "enabled": true,
        "limit": { "context": 100 }, "variants": [{ "id": "high" }],
    });
    fs::write(data.join("models"), json!([model]).to_string()).unwrap();
    let opencode = json!({ "metadata": { "agent": "opencode" } });
    let (_, made) = server.post("/v1/conversations", opencode).await;
    let more = || json!({ "model": "opencode", "conversation": made["id"] });
    let mut first = server.ask_and_follow(&s["chat.question"], more()).await;
    first.until("response.in_progress").await;
    let heard = || fs::read_to_string(data.join("heard")).unwrap_or_default();
    server.until(&made, |_| heard().contains("/prompt")).await;

    let path = format!("/v1/conversations/{}", id(&made));
    let model = format!("{maker}/{strong}");
    let other = json!({ "agent": "opencode", "model": model, "effort": "high" });
    let (status, now) = server.post(&path, json!({ "metadata": other })).await;
    assert_eq!(status, StatusCode::OK, "{now}");
    let wanted = json!({ "providerID": maker, "id": strong, "variant": "high" });
    let switched = format!("/model {}", json!({ "model": wanted }));
    server.until(&made, |_| heard().contains(&switched)).await;
    assert_eq!(heard().matches("/prompt").count(), 1, "{}", heard());

    // What it hears next goes on with that, and nothing is switched twice.
    let mut second = server.ask_and_follow(&s["chat.again"], more()).await;
    first.until("response.incomplete").await;
    second.until("response.completed").await;
    assert_eq!(heard().matches("/model ").count(), 1, "{}", heard());
    let opencode = server.get("/v1/models/opencode").await.1;
    assert_eq!(opencode["changes_at_once"], true, "{opencode}");
}

#[tokio::test]
async fn what_it_does_in_the_background_can_be_stopped() {
    let server = Server::start();
    let data = opencode_in(server.dir.path());
    let info = json!({
        "id": "sh_1", "sessionID": "ses_made0", "kind": "shell", "status": "running",
        "shellID": "sh_1", "title": "sleep 60", "time": { "started": now() },
    });
    let [begins, called] = runs("sleep 60");
    happens(
        &data,
        &[
            begins,
            called,
            ("experimental.job.updated", json!({ "info": info })),
        ],
    );
    let (made, _) = wants(&server, json!({ "permissions": "full-access" })).await;
    let before = server.until(&made, |agent| agent["status"] == "idle").await;
    let task = &before["background"][0];
    assert_eq!(task["description"], "sleep 60");
    let path = format!("/v1/conversations/{}/background", id(&made));
    let (_, about) = server.get(&format!("{path}/{}", id(task))).await;
    assert_eq!(about["output"], "ready\n", "{about}");
    let (_, gone) = server.delete(&format!("{path}/{}", id(task))).await;
    assert_eq!(gone["deleted"], true, "{gone}");
    // It says something about that by itself, in a response that nobody asked for.
    let is_over =
        |agent: &Value| agent["response"] != before["response"] && agent["status"] == "idle";
    let after = server.until(&made, is_over).await;
    assert_eq!(after["background"], json!([]));
}

#[tokio::test]
async fn a_command_that_ends_with_an_error_stays_until_it_is_taken_away() {
    let server = Server::start();
    let data = opencode_in(server.dir.path());
    let job = |status: &str| {
        let info = json!({
            "id": "sh_1", "sessionID": "ses_made0", "kind": "shell", "status": status,
            "shellID": "sh_1", "title": "ls", "time": { "started": now() },
        });
        ("experimental.job.updated", json!({ "info": info }))
    };
    let [begins, called] = runs("ls");
    happens(&data, &[begins, called, job("running"), job("completed")]);
    let (made, _) = wants(&server, json!({ "permissions": "full-access" })).await;
    let is_broken = |agent: &Value| agent["background"][0]["status"] == "failed";
    let agent = server.until(&made, is_broken).await;
    let task = id(&agent["background"][0]);
    let path = format!("/v1/conversations/{}/background/{task}", id(&made));
    let (_, about) = server.get(&path).await;
    assert_eq!(about["output"], "ready\n", "{about}");
    server.delete(&path).await;
    server
        .until(&made, |agent| agent["background"] == json!([]))
        .await;
}

/// A helper that it sent off, and what happens in the session of that. `job` is how far it is.
fn helps(job: &str, does: &[(&'static str, Value)]) -> Vec<(&'static str, Value)> {
    let s = scenario();
    let with = |mut about: Value, more: &Value| {
        let more = more.as_object().unwrap().clone();
        about.as_object_mut().unwrap().extend(more);
        about
    };
    let its = json!({ "sessionID": "ses_help", "assistantMessageID": "h1", "id": "c1" });
    let does = does.iter();
    let mut happens: Vec<_> = does
        .map(|(kind, more)| (*kind, with(its.clone(), more)))
        .collect();
    let info = json!({
        "id": "ses_help", "sessionID": "ses_made0", "kind": "subagent", "status": job,
        "childSessionID": "ses_help", "agent": "explore", "description": s["work.helper"],
        "time": { "started": now() },
    });
    happens.push(("experimental.job.updated", json!({ "info": info })));
    happens
}

/// The call that sends a helper off: it comes back at once, and the helper goes on by itself.
fn sends_off() -> Vec<(&'static str, Value)> {
    let s = scenario();
    let call = |more: Value| {
        let mut about = json!({ "assistantMessageID": "a1", "id": "c1" });
        let more = more.as_object().unwrap().clone();
        about.as_object_mut().unwrap().extend(more);
        about
    };
    let sent = json!({ "description": s["work.helper"], "prompt": s["work.subtask"] });
    let made = json!({ "parentID": "ses_made0", "sessionID": "ses_help", "agent": "explore" });
    let began = json!({ "metadata": { "sessionID": "ses_help" } });
    vec![
        (
            "session.tool.input.started",
            call(json!({ "name": "subagent" })),
        ),
        ("session.tool.called", call(json!({ "input": sent }))),
        ("session.created", made),
        ("session.tool.progress", call(began)),
    ]
}

#[tokio::test]
async fn a_helper_tells_what_it_does_and_what_it_found() {
    let (server, s) = (Server::start(), scenario());
    let data = opencode_in(server.dir.path());
    let looks = [
        ("session.tool.input.started", json!({ "name": "read" })),
        (
            "session.tool.called",
            json!({ "input": { "filePath": s["files.sheet"] } }),
        ),
        (
            "session.text.ended",
            json!({ "ordinal": 0, "text": s["work.helper_says"] }),
        ),
    ];
    happens(&data, &[sends_off(), helps("running", &looks)].concat());
    let (made, _) = wants(&server, json!({ "permissions": "full-access" })).await;
    let agent = server.until(&made, |agent| agent["status"] == "idle").await;
    let task = &agent["background"][0];
    assert_eq!(task["kind"], "agent", "{task}");
    assert_eq!(task["description"], s["work.helper"]);
    let path = format!("/v1/conversations/{}/background/{}", id(&made), id(task));
    let (_, about) = server.get(&path).await;
    assert_eq!(about["asked"], s["work.subtask"], "{about}");
    assert_eq!(about["output"], s["work.helper_says"]);
    let steps = about["steps"].as_array().unwrap();
    assert_eq!(steps.len(), 1, "{about}");
    assert_eq!(steps[0]["type"], "read");
    let file = steps[0]["about"].as_str().unwrap();
    assert!(file.ends_with(&s["files.sheet"]), "{about}");
    assert_eq!(steps[0]["status"], "in_progress");

    // It's done, and leaves the list. Who still looks at it reads what it found.
    let finds = [
        ("session.tool.success", json!({ "content": [] })),
        (
            "session.text.ended",
            json!({ "ordinal": 1, "text": s["work.helper_found"] }),
        ),
    ];
    happens(&data, &helps("completed", &finds));
    says(&server, &made, json!(s["chat.again"])).await;
    let is_gone = |agent: &Value| agent["background"] == json!([]);
    server.until(&made, is_gone).await;
    let (_, about) = server.get(&path).await;
    assert_eq!(about["status"], "completed", "{about}");
    assert_eq!(about["kind"], "agent");
    assert_eq!(about["asked"], s["work.subtask"]);
    assert_eq!(about["output"], s["work.helper_found"]);
    assert_eq!(about["steps"][0]["status"], "completed");
}

#[tokio::test]
async fn a_helper_that_fails_stays_until_it_is_taken_away() {
    let (server, s) = (Server::start(), scenario());
    let data = opencode_in(server.dir.path());
    let says_so = [(
        "session.text.ended",
        json!({ "ordinal": 0, "text": s["work.helper_says"] }),
    )];
    // Nobody saw the call that sent it off. Then what it's called is all that's known of that.
    happens(
        &data,
        &[helps("running", &[]), helps("error", &says_so)].concat(),
    );
    let (made, _) = wants(&server, json!({ "permissions": "full-access" })).await;
    let is_broken = |agent: &Value| agent["background"][0]["status"] == "failed";
    let agent = server.until(&made, is_broken).await;
    let task = &agent["background"][0];
    assert_eq!(task["kind"], "agent", "{task}");
    let path = format!("/v1/conversations/{}/background/{}", id(&made), id(task));
    let (_, about) = server.get(&path).await;
    assert_eq!(about["output"], s["work.helper_says"], "{about}");
    server.delete(&path).await;
    let is_gone = |agent: &Value| agent["background"] == json!([]);
    server.until(&made, is_gone).await;
}

#[tokio::test]
async fn a_helper_can_be_stopped_alone() {
    let server = Server::start();
    let data = opencode_in(server.dir.path());
    happens(&data, &[sends_off(), helps("running", &[])].concat());
    let (made, _) = wants(&server, json!({ "permissions": "full-access" })).await;
    let before = server.until(&made, |agent| agent["status"] == "idle").await;
    let task = &before["background"][0];
    assert_eq!(task["kind"], "agent", "{task}");
    let path = format!("/v1/conversations/{}/background/{}", id(&made), id(task));
    let (_, gone) = server.delete(&path).await;
    assert_eq!(gone["deleted"], true, "{gone}");
    let is_gone = |agent: &Value| agent["background"] == json!([]);
    server.until(&made, is_gone).await;
    // Only the job of the helper was called off. Nothing is left of it.
    let heard = read(&data.join("heard"));
    let stops: Vec<_> = heard
        .lines()
        .filter(|line| line.contains("/cancel"))
        .collect();
    assert_eq!(stops.len(), 1, "{heard}");
    assert!(stops[0].contains("/job/ses_help/cancel"), "{heard}");
    let (status, _) = server.get(&path).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}

/// What the user says while it works gets to it, and it stops as soon as they want that.
#[tokio::test]
async fn it_hears_the_user_while_it_works() {
    let server = Server::start();
    let data = opencode_in(server.dir.path());
    happens(&data, &[("waits", json!({}))]);
    let s = scenario();
    let (_, made) = server
        .post(
            "/v1/conversations",
            json!({ "metadata": { "agent": "opencode" } }),
        )
        .await;
    let more = || json!({ "model": "opencode", "conversation": made["id"] });
    let mut first = server.ask_and_follow(&s["chat.question"], more()).await;
    first.until("response.in_progress").await;
    // It's done as soon as it hears that, because then nothing is left to do.
    let mut second = server.ask_and_follow(&s["chat.again"], more()).await;
    first.until("response.incomplete").await;
    second.until("response.completed").await;
    let all: Value = serde_json::from_str(&read(&data.join("opencode.db"))).unwrap();
    let said = all[0]["messages"]
        .as_array()
        .unwrap()
        .iter()
        .map(|one| &one["text"]);
    assert!(said.eq([
        &json!(s["chat.question"]),
        &json!(s["chat.again"]),
        &Value::Null
    ]));

    let mut third = server.ask_and_follow(&s["chat.question"], more()).await;
    let begun = third.until("response.in_progress").await;
    let path = format!("/v1/responses/{}/cancel", id(&begun["response"]));
    let (_, stopped) = server.post(&path, json!({})).await;
    assert_eq!(stopped["status"], "cancelled", "{stopped}");
    let is_idle = |agent: &Value| agent["status"] == "idle";
    server.until(&made, is_idle).await;
}

/// An update ends the server that everything joins, and the user can do that too.
#[tokio::test]
async fn it_goes_on_with_another_server() {
    let server = Server::start();
    let data = opencode_in(server.dir.path());
    let (made, first) = wants(&server, json!({})).await;
    assert_eq!(first["status"], "completed", "{first}");
    let place = read(&data.with_file_name("opencode-state").join("service.json"));
    let place: Value = serde_json::from_str(&place).unwrap();
    let mut kill = Command::new("kill");
    assert!(
        kill.arg(place["pid"].to_string())
            .status()
            .unwrap()
            .success()
    );
    let second = says(&server, &made, json!(scenario()["chat.again"])).await;
    assert_eq!(second["status"], "completed", "{second}");
    let begun = read(&data.join("heard"))
        .matches("started: serve --service")
        .count();
    assert_eq!(begun, 2);
}

/// Starfen only knows how to talk to version 2, and what to do about others.
#[tokio::test]
async fn an_older_one_has_to_be_replaced() {
    let server = Server::start();
    let data = opencode_in(server.dir.path());
    fs::write(data.join("version"), "1.2.3").unwrap();
    let (_, response) = wants(&server, json!({})).await;
    assert_eq!(response["status"], "failed", "{response}");
    let why = response["error"]["message"].as_str().unwrap();
    assert!(why.contains("OpenCode 1.2.3. Install version 2"), "{why}");
}
