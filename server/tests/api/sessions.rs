//! `/v1/sessions`: what the user does with agents in a terminal, seen from here.

use std::{
    fs::{self, File},
    io::Write,
    path::PathBuf,
    process::{self, Command},
    thread::sleep,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};

use super::server::{Server, id};

/// The files that Claude Code keeps, written as it does in a terminal.
pub struct Terminal {
    files: PathBuf,
    /// Where the user works.
    folder: PathBuf,
}

impl Terminal {
    pub fn new(server: &Server) -> Self {
        let place = server.dir.path().canonicalize().unwrap();
        let terminal = Self {
            files: place.join("claude"),
            folder: place.join("garden"),
        };
        for folder in [terminal.project(), terminal.files.join("sessions")] {
            fs::create_dir_all(folder).unwrap();
        }
        terminal
    }

    /// The folder with the sessions of the one where the user works.
    pub fn project(&self) -> PathBuf {
        let name = self.folder.to_str().unwrap();
        let name = name.replace(|letter: char| !letter.is_ascii_alphanumeric(), "-");
        self.files.join("projects").join(name)
    }

    /// The file that one which runs keeps about itself.
    fn entry(&self, name: &str) -> PathBuf {
        let folder = self.files.join("sessions");
        folder.join(name).with_extension("json")
    }

    /// What one that runs says about itself. This test is a process that runs, so it stands for it.
    pub fn says(&self, name: &str, about: Value) {
        let mut entry = json!({
            "pid": process::id(), "cwd": self.folder, "startedAt": now(), "statusUpdatedAt": now(),
            "kind": "interactive", "entrypoint": "cli",
        });
        let about = about.as_object().unwrap().clone();
        entry.as_object_mut().unwrap().extend(about);
        fs::write(self.entry(name), entry.to_string()).unwrap();
    }

    pub fn writes(&self, session: &str, lines: &[Value]) {
        let file = self.project().join(format!("{session}.jsonl"));
        let mut file = File::options()
            .create(true)
            .append(true)
            .open(file)
            .unwrap();
        for line in lines {
            writeln!(file, "{line}").unwrap();
        }
    }
}

/// In Unix time, in milliseconds.
fn now() -> u64 {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap();
    now.as_millis().try_into().unwrap()
}

pub fn user(id: &str, content: impl Into<Value>) -> Value {
    json!({ "type": "user", "uuid": id, "message": { "role": "user", "content": content.into() } })
}

fn agent(id: &str, block: &Value) -> Value {
    json!({ "type": "assistant", "message": { "id": id, "content": [block] } })
}

fn text(words: &str) -> Value {
    json!({ "type": "text", "text": words })
}

fn call(id: &str, tool: &str) -> Value {
    json!({ "type": "tool_use", "id": id, "name": tool, "input": { "command": "ls" } })
}

fn result(id: &str, words: &str) -> Value {
    json!([{ "type": "tool_result", "tool_use_id": id, "content": words }])
}

/// All that people have open outside of Starfen.
pub async fn open(server: &Server) -> Vec<Value> {
    let (status, list) = server.get("/v1/sessions").await;
    assert_eq!(status, StatusCode::OK, "{list}");
    list["data"].as_array().unwrap().clone()
}

/// The IDs of all that was said in a session, newest first, from pages of this size.
pub async fn pages(server: &Server, session: &str, limit: usize) -> Vec<String> {
    let path = format!("/v1/sessions/sess_{session}/items?limit={limit}");
    let mut found: Vec<String> = Vec::new();
    loop {
        let after = found.last().map(|last| format!("&after={last}"));
        let (status, page) = server
            .get(&format!("{path}{}", after.unwrap_or_default()))
            .await;
        assert_eq!(status, StatusCode::OK, "{page}");
        let items = page["data"].as_array().unwrap().iter();
        found.extend(items.map(|item| id(item).to_owned()));
        if page["has_more"] == false {
            return found;
        }
    }
}

#[tokio::test]
async fn what_runs_in_a_terminal_is_seen_as_it_goes() {
    let server = Server::start();
    assert_eq!(open(&server).await, [] as [Value; 0]);
    let terminal = Terminal::new(&server);
    let s = scenario();
    terminal.says("1", json!({ "sessionId": "s1", "status": "idle" }));
    assert_eq!(open(&server).await, [] as [Value; 0], "nothing was said");

    terminal.says("1", json!({ "sessionId": "s1", "status": "busy" }));
    terminal.writes("s1", &[user("u1", &s["chat.question"])]);
    let started = open(&server).await.remove(0);
    let metadata = json!({
        "agent": "claude-code", "session": "s1", "title": s["chat.question"], "workspace": terminal.folder,
    });
    assert_eq!(started["id"], "sess_s1");
    assert_eq!(started["object"], "session");
    assert_eq!(started["metadata"], metadata);
    assert_eq!(started["agent"]["status"], "working");
    assert_eq!(started["agent"]["app"], Value::Null);
    assert_eq!(started["agent"]["process"], process::id());
    assert_eq!(server.get("/v1/sessions/sess_s1").await.1, started);

    // It looks at something. That is still going on, and there is more to read now.
    let calls = [
        agent("m1", &text(&s["chat.look"])),
        agent("m1", &call("t1", "Bash")),
    ];
    terminal.writes("s1", &calls);
    let looks = open(&server).await.remove(0);
    assert!(looks["version"].as_u64() > started["version"].as_u64());
    let path = "/v1/sessions/sess_s1/items";
    let (_, items) = server.get(&format!("{path}?order=asc")).await;
    let shown = |items: &Value| -> Vec<(String, String)> {
        let items = items["data"].as_array().unwrap().iter();
        let word = |item: &Value, name: &str| item[name].as_str().unwrap().to_owned();
        items
            .map(|item| (word(item, "id"), word(item, "status")))
            .collect()
    };
    let is = |list: &[(&str, &str)]| -> Vec<(String, String)> {
        let list = list
            .iter()
            .map(|(id, status)| ((*id).into(), (*status).into()));
        list.collect()
    };
    let expected = [
        ("u1", "completed"),
        ("m1_0", "completed"),
        ("t1", "in_progress"),
    ];
    assert_eq!(shown(&items), is(&expected));

    // It answers, and rests.
    let ends = [
        user("u2", result("t1", &s["files.plan"])),
        agent("m2", &text(&s["chat.answer"])),
    ];
    terminal.writes("s1", &ends);
    terminal.says("1", json!({ "sessionId": "s1", "status": "idle" }));
    assert_eq!(open(&server).await[0]["agent"]["status"], "idle");
    let (_, page) = server.get(&format!("{path}?limit=2")).await;
    assert_eq!(
        shown(&page),
        is(&[("m2_0", "completed"), ("t1", "completed")])
    );
    assert_eq!(page["data"][1]["output"], s["files.plan"]);
    assert_eq!(page["has_more"], true);

    // Most of a page is what the calls gave back. It can come without that, and is the same otherwise.
    let (_, light) = server.get(&format!("{path}?limit=2&omit=output")).await;
    let mut expected = page.clone();
    expected["data"][1]["output"] = Value::Null;
    assert_eq!(light, expected);
    let (status, _) = server.get(&format!("{path}?omit=status")).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    // Nothing can be said in it from here, and once it's closed, it's one of the past.
    let (status, _) = server.post("/v1/sessions/sess_s1", json!({})).await;
    assert_eq!(status, StatusCode::METHOD_NOT_ALLOWED);
    fs::remove_file(terminal.entry("1")).unwrap();
    assert_eq!(open(&server).await, [] as [Value; 0]);
    assert_eq!(server.get(path).await.0, StatusCode::NOT_FOUND);
    let past = format!(
        "/v1/models/claude-code?workspace={}",
        terminal.folder.display()
    );
    assert_eq!(server.get(&past).await.1["sessions"][0]["id"], "s1");
}

#[tokio::test]
async fn a_session_that_goes_on_is_read_on() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    let s = scenario();
    let file = terminal.project().join("s1.jsonl");
    let ids = async || {
        let (_, items) = server.get("/v1/sessions/sess_s1/items?order=asc").await;
        let items = items["data"].as_array().unwrap().iter();
        let ids: Vec<_> = items.map(|item| item["id"].clone()).collect();
        ids
    };
    terminal.says("1", json!({ "sessionId": "s1", "status": "busy" }));
    terminal.writes("s1", &[user("u1", &s["chat.question"])]);
    assert_eq!(ids().await, ["u1"]);

    // What was read before isn't read again, so nobody sees that it's something else by now.
    let was = fs::read_to_string(&file).unwrap();
    fs::write(&file, was.replace("u1", "x1")).unwrap();
    let half = agent("m1", &text(&s["chat.look"])).to_string();
    let (start, rest) = half.split_at(half.len() / 2);
    let add = |part: &str| {
        let mut file = File::options().append(true).open(&file).unwrap();
        file.write_all(part.as_bytes()).unwrap();
    };
    add(start);
    assert_eq!(ids().await, ["u1"], "half a line says nothing yet");
    add(rest);
    add("\n");
    assert_eq!(ids().await, ["u1", "m1_0"]);

    // A file that was written anew is read anew.
    fs::write(&file, "").unwrap();
    terminal.writes("s1", &[user("u2", &s["chat.question"])]);
    assert_eq!(ids().await, ["u2"]);
}

#[tokio::test]
async fn what_a_long_session_left_behind_has_nothing_before_it() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    let s = scenario();
    terminal.says("1", json!({ "sessionId": "s1", "status": "busy" }));
    let turn = |n: u8| {
        let (asked, answered) = (format!("u{n}"), format!("m{n}"));
        let said = text(&s["chat.look"]);
        [user(&asked, &s["chat.question"]), agent(&answered, &said)]
    };
    // It went on for longer than is read of a session, mostly with what is nothing to see.
    let kept = s["files.plan"].repeat(1 << 17);
    let kept = json!({ "type": "file-history-snapshot", "snapshot": kept });
    terminal.writes("s1", &turn(1));
    terminal.writes("s1", &vec![kept; 17]);
    terminal.writes("s1", &turn(2));
    assert_eq!(pages(&server, "s1", 1).await, ["m2_0", "u2"]);

    // A client that looked on all the while kept what was said first. To go back from there is no
    // error: it is told that nothing comes before it.
    let path = "/v1/sessions/sess_s1/items";
    let (status, page) = server.get(&format!("{path}?after=m1_0")).await;
    assert_eq!(status, StatusCode::OK, "{page}");
    assert_eq!(page["data"], json!([]));
    assert_eq!(page["has_more"], false);
    // From the oldest on, something would be left out, so that is refused.
    let (status, _) = server.get(&format!("{path}?order=asc&after=m1_0")).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
}

#[tokio::test]
async fn a_long_session_keeps_its_name() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    let s = scenario();
    let title = async || open(&server).await[0]["metadata"]["title"].clone();
    terminal.says("1", json!({ "sessionId": "s1", "status": "busy" }));
    let named = json!({ "type": "ai-title", "aiTitle": s["work.title"], "sessionId": "s1" });
    let long = s["files.plan"].repeat(20_000);
    let look = agent("m1", &call("t1", "Bash"));
    let start = [user("u1", &s["chat.question"]), named, look];
    terminal.writes("s1", &start);
    terminal.writes("s1", &[user("u2", result("t1", &long))]);
    assert_eq!(title().await, s["work.title"]);

    terminal.writes("s1", &[agent("m2", &text(&s["chat.answer"]))]);
    assert_eq!(title().await, s["work.title"]);
}

#[tokio::test]
async fn what_it_does_there_is_told_with_or_without_its_word() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    let s = scenario();
    let asked = user("u1", &s["chat.question"]);
    let called = |tool: &str| agent("m1", &call("t1", tool));
    let answered = agent("m1", &text(&s["chat.answer"]));
    let mut stopped = user("u3", json!([text("[Request interrupted by user]")]));
    stopped["isMeta"] = json!(false);
    let mut mid = agent("m1", &text(&s["chat.look"]));
    mid["message"]["stop_reason"] = json!("tool_use");
    for (word, last, wanted) in [
        ("busy", answered.clone(), "working"),
        ("idle", asked.clone(), "idle"),
        ("shell", asked.clone(), "idle"),
        ("waiting", called("Bash"), "waiting"),
        // The user opened something there, such as its settings. That isn't a question.
        ("waiting: dialog open", answered.clone(), "idle"),
        // It waits for the user, whatever else it says.
        ("busy", called("AskUserQuestion"), "waiting"),
        ("", called("ExitPlanMode"), "waiting"),
        // An older one doesn't say, but what it wrote down last does.
        ("", asked.clone(), "working"),
        ("", called("Bash"), "working"),
        ("", mid, "working"),
        ("", user("u2", result("t1", "ok")), "working"),
        ("", answered.clone(), "idle"),
        ("", stopped, "idle"),
        (
            "",
            user("u4", "<command-name>/usage</command-name>"),
            "idle",
        ),
    ] {
        let _ = fs::remove_file(terminal.project().join("s1.jsonl"));
        terminal.writes("s1", &[asked.clone(), last.clone()]);
        let (status, why) = word.split_once(": ").unwrap_or((word, ""));
        let said = json!({ "sessionId": "s1", "status": status, "waitingFor": why });
        terminal.says("1", said);
        let status = open(&server).await[0]["agent"]["status"].clone();
        assert_eq!(status, wanted, "{word}: {last}");
    }
}

#[tokio::test]
async fn only_what_a_person_has_open_counts() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    let s = scenario();
    let gone = Command::new("true").spawn().unwrap();
    let pid = gone.id();
    assert!({ gone }.wait().unwrap().success());
    for (file, about) in [
        ("crashed", json!({ "pid": pid })),
        ("script", json!({ "entrypoint": "sdk-cli" })),
        ("helper", json!({ "kind": "daemon-worker" })),
        (
            "editor",
            json!({ "entrypoint": "claude-vscode", "startedAt": 1 }),
        ),
        ("behind", json!({ "kind": "background" })),
    ] {
        let mut about = about;
        about["sessionId"] = json!(file);
        terminal.says(file, about);
        terminal.writes(file, &[user("u1", &s["chat.question"])]);
    }
    fs::write(terminal.entry("half"), "{\"pid\":").unwrap();
    let mut found = open(&server).await;
    found.sort_by_key(|one| one["created_at"].as_i64());
    assert_eq!(found.len(), 2, "{found:?}");
    assert_eq!(found[0]["metadata"]["session"], "editor");
    assert_eq!(found[0]["agent"]["app"], "VS Code");
    assert_eq!(found[0]["created_at"], 0);
    assert_eq!(found[1]["metadata"]["session"], "behind");
    assert_eq!(found[1]["agent"]["app"], "Agent View");
    fs::remove_file(terminal.entry("behind")).unwrap();

    // After an update, the old process can still be there and say something else.
    let old = json!({ "sessionId": "editor", "status": "busy", "startedAt": 1 });
    let new = json!({ "sessionId": "editor", "status": "idle", "startedAt": 5000 });
    terminal.says("editor", old);
    terminal.says("new", new);
    let found = open(&server).await;
    assert_eq!(found.len(), 1, "{found:?}");
    assert_eq!(found[0]["agent"]["status"], "idle");
    assert_eq!(found[0]["created_at"], 5);
}

/// It says which app it runs in, or what started it tells that.
#[tokio::test]
async fn the_app_that_it_runs_in_has_a_name() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    let s = scenario();
    let me = process::id();
    let in_app = [(me, "claude", false), (2, &s["apps.file"], false)];
    let typed = [
        (me, "claude", true),
        (4, "/bin/zsh", true),
        (3, "/usr/bin/login", true),
        (2, &s["apps.terminal_file"], false),
    ];
    let (name, unknown) = (Some(&s["apps.name"]), &[][..]);
    terminal.writes("s1", &[user("u1", &s["chat.question"])]);
    for (at, (entrypoint, programs, app)) in [
        ("cli", &typed[..], Some(&s["apps.terminal"])),
        ("cli", &in_app[..], name),
        ("cli", unknown, None),
        ("sdk-ts", &in_app[..], name),
        (&s["apps.id"], unknown, name),
        (&s["apps.id"], &typed[..], name),
        ("claude-vscode", &in_app[..], name),
        ("claude-vscode", unknown, Some("VS Code")),
        ("claude-desktop", &in_app[..], Some("Claude")),
    ]
    .into_iter()
    .enumerate()
    {
        server.programs.is(programs);
        let about = json!({ "sessionId": "s1", "entrypoint": entrypoint, "startedAt": at });
        terminal.says("1", about);
        let found = open(&server).await;
        assert_eq!(found[0]["agent"]["app"], json!(app), "{entrypoint}");
    }
}

/// Apps run it as scripts do. Only what an app itself runs is shown to anyone there.
#[tokio::test]
async fn what_a_script_does_stays_hidden() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    let s = scenario();
    let mut other = Command::new("sleep").arg("60").spawn().unwrap();
    let (me, app) = (process::id(), (2, &s["apps.file"], false));
    let agent = (me, "claude", false);
    terminal.writes("s1", &[user("u1", &s["chat.question"])]);
    let ours = [(other.id(), "claude", false), (me, "starfen", false), app];
    for (at, (programs, count)) in [
        (&[agent, app][..], 1),
        (&[agent][..], 0),
        (&[agent, (3, &s["apps.runtime"], false)][..], 0),
        (&[agent, (3, "python3", true), app][..], 0),
        // Another agent had an idea.
        (&[agent, (4, "sh", false), (3, "claude", false), app][..], 0),
        (&ours[..], 0),
    ]
    .into_iter()
    .enumerate()
    {
        server.programs.is(programs);
        let pid = programs[0].0;
        let about =
            json!({ "pid": pid, "sessionId": "s1", "entrypoint": "sdk-cli", "startedAt": at });
        terminal.says("1", about);
        assert_eq!(open(&server).await.len(), count, "{programs:?}");
    }
    other.kill().unwrap();
    other.wait().unwrap();
}

/// `/clear` begins another session. Some versions of Claude Code go on naming the one before.
#[tokio::test]
async fn a_fresh_start_in_the_terminal_is_followed() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    let s = scenario();
    let pause = || sleep(Duration::from_millis(20));
    let said = |id: &str| vec![user(id, &s["chat.question"])];
    let heard = |file: &str, session: &str| {
        terminal.says(file, json!({ "sessionId": session, "status": "busy" }));
    };
    heard("1", "before");
    heard("2", "other");
    terminal.writes("before", &said("u1"));
    terminal.writes("other", &said("u2"));
    pause();
    // Someone else begins one there and leaves again. That is nobody's here.
    terminal.writes("passing", &said("u3"));
    pause();
    let ids = || async {
        let mut ids: Vec<_> = open(&server)
            .await
            .iter()
            .map(|one| one["id"].clone())
            .collect();
        ids.sort_by_key(ToString::to_string);
        ids
    };
    assert_eq!(ids().await, ["sess_before", "sess_other"]);

    terminal.writes("fresh", &said("u4"));
    pause();
    heard("1", "before");
    assert_eq!(ids().await, ["sess_fresh", "sess_other"]);
    // The other one goes on where it was.
    terminal.writes("other", &said("u5"));
    heard("2", "other");
    assert_eq!(ids().await, ["sess_fresh", "sess_other"]);
}

/// What Starfen runs itself is told in its conversation. If the user goes on with that in a terminal,
/// it is in both.
#[tokio::test]
async fn what_starfen_runs_itself_isnt_elsewhere() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    fs::create_dir_all(&terminal.folder).unwrap();
    let metadata = json!({ "agent": "claude-code", "workspace": terminal.folder });
    let body = json!({ "metadata": metadata });
    let (_, conversation) = server.post("/v1/conversations", body).await;
    let more = json!({ "conversation": conversation["id"] });
    server.ask("say hi", more).await;
    let path = format!("/v1/conversations/{}", conversation["id"].as_str().unwrap());
    let (_, conversation) = server.get(&path).await;
    // The stand-in calls its session like its process.
    let session = conversation["metadata"]["session"].as_str().unwrap();
    let s = scenario();
    terminal.writes(session, &[user("u1", &s["chat.question"])]);
    let pid: u32 = session.parse().unwrap();
    terminal.says("1", json!({ "sessionId": session, "pid": pid }));
    assert_eq!(open(&server).await, [] as [Value; 0]);
    terminal.says("2", json!({ "sessionId": session }));
    let found = open(&server).await;
    assert_eq!(found[0]["metadata"]["session"], session);
}

/// What Claude Code keeps of a helper of a session: a file about it, and one with what it says and does.
fn helps(terminal: &Terminal, id: &str, about: Value, lines: &[Value]) {
    let folder = terminal.project().join("s1").join("subagents");
    fs::create_dir_all(&folder).unwrap();
    let about_file = folder.join(format!("agent-{id}.meta.json"));
    fs::write(about_file, about.to_string()).unwrap();
    let lines_file = folder.join(format!("agent-{id}.jsonl"));
    let mut file = File::options().create(true).append(true).open(lines_file);
    for line in lines {
        let mut line = line.clone();
        line["isSidechain"] = json!(line["type"] == "user" || line["type"] == "assistant");
        writeln!(file.as_mut().unwrap(), "{line}").unwrap();
    }
}

#[tokio::test]
async fn the_helpers_of_a_terminal_are_seen_with_what_they_do() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    let s = scenario();
    let began = now() - 60_000;
    let about = json!({ "sessionId": "s1", "status": "busy", "startedAt": began });
    terminal.says("1", about);
    terminal.writes("s1", &[user("u1", &s["chat.question"])]);
    // One that its agent waits for, and a fork: that one begins with its agent's own call. What
    // the first tells its agent at the end is a call, and still its last word.
    let back = json!({ "message": s["work.helper_says"] });
    let back = json!({ "type": "tool_use", "id": "c9", "name": "SubagentHandback", "input": back });
    let does = [
        user("h1", &s["work.subtask"]),
        agent("m1", &call("c1", "Bash")),
        user("r1", result("c1", "ok")),
        agent("m2", &back),
        user("r2", result("c9", "ok")),
    ];
    let about = json!({ "description": s["work.helper"], "toolUseId": "call_h1" });
    helps(&terminal, "h1", about, &does);
    let note = "<fork-boilerplate>\nOne thing only.\n</fork-boilerplate>\n\nYour directive: ";
    let brief = text(&format!("{note}{}", &s["work.subtask"]));
    let came =
        json!({ "type": "tool_result", "tool_use_id": "call_h2", "content": "It's on its way." });
    let does = [
        json!({ "type": "fork-context-ref" }),
        agent("m0", &call("call_h2", "Agent")),
        user("h2", json!([came, brief])),
        agent("m3", &call("c2", "Bash")),
    ];
    let about = json!({ "description": s["chat.look"], "toolUseId": "call_h2", "isFork": true });
    helps(&terminal, "h2", about.clone(), &does);

    let running = async || {
        let background = open(&server).await[0]["agent"]["background"].take();
        let all = background.as_array().unwrap().iter();
        let word = |one: &Value, name: &str| one[name].as_str().unwrap().to_owned();
        all.map(|one| (word(one, "id"), word(one, "kind")))
            .collect::<Vec<_>>()
    };
    let is = |id: &str| (id.to_owned(), "agent".to_owned());
    assert_eq!(running().await, [is("h1"), is("h2")]);
    let (_, one) = server.get("/v1/sessions/sess_s1/background/h1").await;
    assert_eq!(one["description"], s["work.helper"], "{one}");
    assert_eq!(one["status"], "in_progress");
    assert_eq!(one["asked"], s["work.subtask"]);
    assert_eq!(one["output"], s["work.helper_says"]);
    assert_eq!(one["steps"].as_array().unwrap().len(), 1, "{one}");
    assert_eq!(one["steps"][0]["status"], "completed");
    let (_, fork) = server.get("/v1/sessions/sess_s1/background/h2").await;
    assert_eq!(fork["asked"], s["work.subtask"], "{fork}");
    assert_eq!(fork["steps"].as_array().unwrap().len(), 1, "{fork}");
    assert_eq!(fork["steps"][0]["status"], "in_progress");

    // What its call brings back ends the first, and the fork says itself that it's done.
    terminal.writes("s1", &[user("u2", result("call_h1", "Done."))]);
    assert_eq!(running().await, [is("h2")]);
    let mut about = about;
    about["finished"] = json!(true);
    helps(&terminal, "h2", about, &[]);
    assert_eq!(running().await, []);
    for id in ["h1", "h2"] {
        let path = format!("/v1/sessions/sess_s1/background/{id}");
        let (_, one) = server.get(&path).await;
        assert_eq!(one["status"], "completed", "{one}");
        assert_eq!(one["asked"], s["work.subtask"]);
    }
    let (status, _) = server.get("/v1/sessions/sess_s1/background/h3").await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}

/// A call that puts a command in the background, and what Claude Code writes down of it.
fn serves(terminal: &Terminal, id: &str, at: &str, about: &str) -> [Value; 2] {
    let call = format!("call_{id}");
    let input = json!({ "command": "serve", "description": about });
    let call_line = json!({ "type": "tool_use", "id": call, "name": "Bash", "input": input });
    let mut line = user(&format!("r_{id}"), result(&call, "It runs."));
    let output = terminal.files.join(format!("{id}.output"));
    line["timestamp"] = json!(at);
    line["toolUseResult"] = json!({ "backgroundTaskId": id, "backgroundOutputPath": output });
    [agent(&format!("m_{id}"), &call_line), line]
}

/// How Claude Code notes that a command is over.
fn over(id: &str, status: &str) -> String {
    format!(
        "<task-notification>\n<task-id>{id}</task-id>\n<status>{status}</status>\n</task-notification>"
    )
}

#[tokio::test]
async fn what_runs_in_the_background_of_a_terminal_is_seen() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    let s = scenario();
    let began = now() - 60_000;
    terminal.says(
        "1",
        json!({ "sessionId": "s1", "status": "idle", "startedAt": began }),
    );
    let at = jiff::Timestamp::from_second((now() / 1000).cast_signed()).unwrap();
    terminal.writes("s1", &[user("u1", &s["chat.question"])]);
    // One from before this process ended with the one that had it.
    let old = "2026-01-02T03:04:05.678Z";
    terminal.writes("s1", &serves(&terminal, "b0", old, &s["chat.look"]));
    for id in ["b1", "b2", "b3"] {
        let lines = serves(&terminal, id, &at.to_string(), &s["chat.look"]);
        terminal.writes("s1", &lines);
    }
    fs::write(terminal.files.join("b1.output"), "ready\n").unwrap();
    let running = async || {
        let background = open(&server).await[0]["agent"]["background"].take();
        let all = background.as_array().unwrap().iter();
        let word = |one: &Value, name: &str| one[name].as_str().unwrap().to_owned();
        all.map(|one| (word(one, "id"), word(one, "status")))
            .collect::<Vec<_>>()
    };
    let is = |id: &str, status: &str| (id.to_owned(), status.to_owned());
    let runs = "in_progress";
    let all = [is("b1", runs), is("b2", runs), is("b3", runs)];
    assert_eq!(running().await, all);

    let path = "/v1/sessions/sess_s1/background/b1";
    let (_, one) = server.get(path).await;
    assert_eq!(one["description"], s["chat.look"]);
    assert_eq!(one["command"], "serve");
    assert_eq!(one["started_at"], at.as_second());
    assert_eq!(one["output"], "ready\n");
    let (status, _) = server.delete(path).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    // Whoever only talks about it doesn't end it. One is done, the agent stops another, and one fails.
    let talk = json!({ "command": over("b1", "completed") });
    let talk = json!({ "type": "tool_use", "id": "t9", "name": "Bash", "input": talk });
    let mut stop = user("u9", result("t8", "It's stopped."));
    stop["toolUseResult"] = json!({ "task_id": "b2", "task_type": "local_bash" });
    let ends = [
        agent("m9", &talk),
        stop,
        json!({ "type": "queue-operation", "operation": "enqueue", "content": over("b3", "completed") }),
    ];
    terminal.writes("s1", &ends);
    assert_eq!(running().await, [is("b1", runs)]);
    let failed = json!({ "type": "attachment", "attachment": { "prompt": over("b1", "failed") } });
    terminal.writes("s1", &[failed]);
    assert_eq!(running().await, [is("b1", "failed")]);
    assert_eq!(server.delete(path).await.0, StatusCode::OK);
    assert_eq!(running().await, []);
    assert_eq!(server.get(path).await.0, StatusCode::NOT_FOUND);
}
