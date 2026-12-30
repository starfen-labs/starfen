//! What people do with Codex outside of Starfen, seen from here and gone on with.

use std::{
    ffi::OsString,
    fs::{self, File},
    io::Write,
    path::{Path, PathBuf},
    process,
    sync::atomic::{AtomicU32, Ordering},
    time::{Duration, SystemTime},
};

use axum::http::StatusCode;
use jiff::{Timestamp, tz::TimeZone};
use scenarios::scenario;
use serde_json::{Value, json};
use starfen::working::agents::programs::Running;

use super::{
    server::{Server, codex_in, id, read, request},
    sessions::{Terminal, open, pages, user},
};

/// How long ago someone opened a thread, in milliseconds. It isn't looked at right away.
const AGO: i64 = 5_000;

const DAY: i64 = 24 * 60 * 60 * 1000;

/// A thread that someone has open. This test is a process that runs, so it stands for their Codex.
struct Thread {
    id: String,
    file: PathBuf,
    /// Its lock, and its file. Both are open as long as the thread is.
    open: [File; 2],
}

impl Thread {
    fn new(home: &Path, about: Value) -> Self {
        Self::from(home, AGO, about)
    }

    /// `age` is how long ago it began, and `about` what it says about itself besides the usual.
    fn from(home: &Path, age: i64, about: Value) -> Self {
        static COUNT: AtomicU32 = AtomicU32::new(0);
        let number = COUNT.fetch_add(1, Ordering::Relaxed);
        let began = Timestamp::now().as_millisecond() - age;
        let (high, low) = (began >> 16, began & 0xffff);
        let id = format!("{high:08x}-{low:04x}-7000-8000-{number:09}000");
        let mut usual = json!({
            "id": id, "cwd": home, "originator": "codex-tui", "source": "cli", "thread_source": "user",
        });
        let about = about.as_object().unwrap().clone();
        usual.as_object_mut().unwrap().extend(about);

        let locks = home.join("thread-writer-locks");
        let file = rollout(home, began, &id);
        for folder in [file.parent().unwrap(), &locks] {
            fs::create_dir_all(folder).unwrap();
        }
        let lock = File::create(locks.join(format!("{id}.lock"))).unwrap();
        lock.lock().unwrap();
        let opened = SystemTime::now() - Duration::from_millis(AGO.cast_unsigned());
        lock.set_modified(opened).unwrap();
        let open = [lock, File::create(&file).unwrap()];
        let thread = Self { id, file, open };
        thread.writes("session_meta", usual);
        thread
    }

    fn writes(&self, kind: &str, what: Value) {
        self.wrote(Timestamp::now(), kind, what);
    }

    fn wrote(&self, at: Timestamp, kind: &str, what: Value) {
        let line = json!({ "timestamp": at.to_string(), "type": kind, "payload": what });
        add(&self.file, &line);
    }

    fn happens(&self, what: Value) {
        self.writes("event_msg", what);
    }

    /// The user says something, and a turn begins with that.
    fn hears(&self, turn: &str, words: &str) {
        self.happens(json!({ "type": "task_started", "turn_id": turn }));
        let content = json!([{ "type": "text", "text": words }]);
        let said = json!({ "type": "UserMessage", "id": format!("{turn}-u"), "content": content });
        self.happens(json!({ "type": "item_completed", "turn_id": turn, "item": said }));
    }

    /// It answers, and the turn is over.
    fn answers(&self, turn: &str, words: &str) {
        let content = json!([{ "type": "Text", "text": words }]);
        let said = json!({ "type": "AgentMessage", "id": format!("{turn}-a"), "content": content });
        self.happens(json!({ "type": "item_completed", "turn_id": turn, "item": said }));
        self.happens(json!({ "type": "task_complete", "turn_id": turn }));
    }

    fn path(&self) -> String {
        format!("/v1/sessions/sess_{}", self.id)
    }
}

/// Closing a file isn't enough: what other tests start at this moment has it for a while too.
impl Drop for Thread {
    fn drop(&mut self) {
        let _ = self.open[0].unlock();
    }
}

/// The file for what happens in a thread that began then, in Unix time, in milliseconds.
fn rollout(home: &Path, began: i64, id: &str) -> PathBuf {
    let began = Timestamp::from_millisecond(began).unwrap();
    let began = began.to_zoned_datetime(TimeZone::system());
    let name = began.strftime("sessions/%Y/%m/%d/rollout-%Y-%m-%dT%H-%M-%S");
    home.join(format!("{name}-{id}.jsonl"))
}

/// Writes one more line into a file.
fn add(file: &Path, line: &Value) {
    let file = File::options().create(true).append(true).open(file);
    writeln!(file.unwrap(), "{line}").unwrap();
}

/// A server on a computer with a Codex, and its home.
fn start() -> (Server, PathBuf) {
    let server = Server::start();
    let home = codex_in(server.dir.path());
    let terminal = &scenario()["apps.terminal_file"];
    let programs = [(process::id(), "codex", true), (2, terminal, false)];
    server.programs.is(&programs);
    (server, home)
}

/// The IDs of all that was said in a thread, oldest first.
async fn items(server: &Server, thread: &Thread) -> Vec<String> {
    let path = format!("{}/items?order=asc", thread.path());
    let (status, items) = server.get(&path).await;
    assert_eq!(status, StatusCode::OK, "{items}");
    let items = items["data"].as_array().unwrap().iter();
    items.map(|item| id(item).to_owned()).collect()
}

#[tokio::test]
async fn what_someone_does_in_codex_is_seen_as_it_goes() {
    let (server, home) = start();
    let s = scenario();
    let thread = Thread::new(&home, json!({}));
    assert_eq!(open(&server).await, [] as [Value; 0], "nothing was said");

    thread.hears("t1", &s["chat.question"]);
    let started = open(&server).await.remove(0);
    let metadata = json!({
        "agent": "codex", "session": thread.id, "title": s["chat.question"], "workspace": home,
    });
    assert_eq!(started["id"], format!("sess_{}", thread.id));
    assert_eq!(started["metadata"], metadata);
    assert_eq!(started["agent"]["status"], "working");
    assert_eq!(started["agent"]["app"], s["apps.terminal"]);
    assert_eq!(started["agent"]["process"], process::id());
    assert_eq!(items(&server, &thread).await, ["t1-u"]);

    // It asks something, and gets an answer.
    let options = s.list("choice.options").iter();
    let options = options.map(|one| json!({ "label": one, "description": "" }));
    let options: Vec<_> = options.collect();
    let question = &s["choice.question"];
    let asks = json!([{ "id": "a", "header": "", "question": question, "options": options }]);
    let call = json!({
        "type": "function_call", "name": "request_user_input", "call_id": "q1",
        "arguments": json!({ "questions": asks }).to_string(),
    });
    thread.writes("response_item", call);
    let asked = open(&server).await.remove(0);
    assert_eq!(asked["agent"]["status"], "waiting");
    assert!(asked["version"].as_u64() > started["version"].as_u64());
    let (_, last) = server
        .get(&format!("{}/items?limit=1", thread.path()))
        .await;
    assert_eq!(last["data"][0]["id"], "q1", "{last}");
    assert_eq!(last["data"][0]["status"], "in_progress");
    assert!(last["data"][0].to_string().contains(question), "{last}");
    let answer = json!({ "type": "function_call_output", "call_id": "q1", "output": "{}" });
    thread.writes("response_item", answer);
    assert_eq!(open(&server).await[0]["agent"]["status"], "working");

    // It's done. The user gives it a name, and then another one.
    thread.answers("t1", &s["chat.answer"]);
    for name in [&s["work.title"], &s["folders.project"]] {
        let named = json!({ "id": thread.id, "thread_name": name });
        add(&home.join("session_index.jsonl"), &named);
        let done = open(&server).await.remove(0);
        assert_eq!(done["agent"]["status"], "idle");
        assert_eq!(done["metadata"]["title"], *name);
    }
    assert_eq!(items(&server, &thread).await, ["t1-u", "t1-a"]);

    // Once it's closed, it's one of the past.
    let path = thread.path();
    drop(thread);
    assert_eq!(open(&server).await, [] as [Value; 0]);
    assert_eq!(server.get(&path).await.0, StatusCode::NOT_FOUND);
}

/// Whatever it did when it was open before is over, even if nobody wrote that down.
#[tokio::test]
async fn a_turn_that_ended_with_its_codex_is_over() {
    let (server, home) = start();
    let s = scenario();
    let status = async || open(&server).await[0]["agent"]["status"].clone();
    let thread = Thread::from(&home, DAY, json!({}));
    let before = Timestamp::now().as_millisecond() - 2 * AGO;
    let before = Timestamp::from_millisecond(before).unwrap();
    let began = json!({ "type": "task_started", "turn_id": "t1" });
    thread.wrote(before, "event_msg", began);
    thread.happens(json!({ "type": "user_message", "message": s["chat.question"] }));
    assert_eq!(status().await, "idle");

    thread.hears("t2", &s["chat.again"]);
    assert_eq!(status().await, "working");
    thread.happens(json!({ "type": "turn_aborted", "turn_id": "t2", "reason": "interrupted" }));
    assert_eq!(status().await, "idle");
}

/// Scripts and helpers leave threads too, and Starfen has some open itself.
#[tokio::test]
async fn only_threads_that_people_have_open_count() {
    let (server, home) = start();
    let s = scenario();
    for (about, count) in [
        (json!({ "source": "vscode" }), 1),
        (json!({ "source": null, "thread_source": null }), 1),
        (json!({ "source": { "custom": s["apps.id"] } }), 1),
        (json!({ "source": "exec" }), 0),
        (json!({ "source": "mcp" }), 0),
        (json!({ "source": { "subagent": "review" } }), 0),
        (json!({ "thread_source": "subagent" }), 0),
        (json!({ "attached_thread": true }), 0),
    ] {
        let thread = Thread::new(&home, about.clone());
        thread.hears("t1", &s["chat.question"]);
        assert_eq!(open(&server).await.len(), count, "{about}");
    }

    // Its file is still there, but nobody has it.
    let free = Thread::new(&home, json!({}));
    free.hears("t1", &s["chat.question"]);
    free.open[0].unlock().unwrap();
    assert_eq!(open(&server).await, [] as [Value; 0]);
    // It isn't known what has this one, so it could be Starfen.
    let server = server.restart().await;
    let unknown = Thread::new(&home, json!({}));
    unknown.hears("t1", &s["chat.question"]);
    assert_eq!(open(&server).await, [] as [Value; 0]);
}

/// A thread says which app began it. By now, it can be open in another one.
#[tokio::test]
async fn a_thread_is_in_the_app_that_has_it_open() {
    let s = scenario();
    let (app, terminal) = (&s["apps.name"], &s["apps.terminal"]);
    let me = process::id();
    let in_app = [(me, "codex", false), (2, &s["apps.file"], false)];
    let typed = [(me, "codex", true), (2, &s["apps.terminal_file"], false)];
    // The one that apps share isn't in any of them.
    let shared = [(me, "codex", false)];
    for (originator, programs, age, shown) in [
        ("codex-tui", &typed[..], AGO, Some(terminal)),
        ("codex_cli_rs", &shared[..], AGO, None),
        (&s["apps.id"], &shared[..], AGO, Some(app)),
        (&s["apps.id"], &shared[..], DAY, Some(app)),
        (&s["apps.id"], &typed[..], DAY, Some(terminal)),
        ("codex_vscode", &in_app[..], AGO, Some(app)),
        ("codex_vscode", &shared[..], AGO, Some("VS Code")),
        ("Codex Desktop", &shared[..], AGO, Some("Codex")),
        ("Codex Desktop", &in_app[..], DAY, Some(app)),
    ] {
        let (server, home) = start();
        server.programs.is(programs);
        let thread = Thread::from(&home, age, json!({ "originator": originator }));
        thread.hears("t1", &s["chat.question"]);
        let found = open(&server).await;
        assert_eq!(found[0]["agent"]["app"], json!(shown), "{originator}");
    }
}

/// It begins with what was said before the user made a copy, or went back in it.
#[tokio::test]
async fn a_copy_is_called_like_what_it_was_copied_from() {
    let (server, home) = start();
    let s = scenario();
    let first = Thread::new(&home, json!({}));
    first.hears("t1", &s["chat.question"]);
    let size = fs::metadata(&first.file).unwrap().len();
    first.hears("t2", &s["chat.again"]);
    let base = json!({ "thread_id": first.id, "end_byte_offset": size });
    let copy = Thread::new(&home, json!({ "history_base": base }));
    copy.hears("t3", &s["chat.hello"]);
    let base = json!({ "thread_id": copy.id, "end_byte_offset": 0 });
    let other = Thread::new(&home, json!({ "history_base": base }));
    other.hears("t4", &s["chat.look"]);
    let found = open(&server).await;
    let title = |thread: &Thread| {
        let mut found = found.iter();
        let found = found.find(|one| one["metadata"]["session"] == thread.id);
        found.unwrap()["metadata"]["title"].clone()
    };
    assert_eq!(title(&copy), s["chat.question"]);
    assert_eq!(title(&other), s["chat.look"]);
}

/// Clients show the end of a thread, and go back from there.
#[tokio::test]
async fn a_page_reads_only_as_much_of_a_thread_as_it_takes() {
    let (server, home) = start();
    let s = scenario();
    let thread = Thread::new(&home, json!({}));
    let mut all = Vec::new();
    for turn in 0..130 {
        let turn = format!("t{turn}");
        thread.hears(&turn, &s["chat.question"]);
        thread.answers(&turn, &s["chat.answer"]);
        all.extend([format!("{turn}-u"), format!("{turn}-a")]);
    }
    all.reverse();
    let (_, end) = server
        .get(&format!("{}/items?limit=3", thread.path()))
        .await;
    assert_eq!(end["has_more"], true);
    let heard = read(&home.join("heard"));
    let asked = heard
        .lines()
        .filter(|line| line.starts_with("thread/turns/list"));
    let asked: Vec<_> = asked.collect();
    assert!(
        matches!(asked[..], [one] if one.contains("\"limit\":3")),
        "{heard}"
    );
    for limit in [30, 100] {
        assert_eq!(pages(&server, &thread.id, limit).await, all);
    }
}

/// There is one list for all agents.
#[tokio::test]
async fn where_something_happened_last_comes_first() {
    let (server, home) = start();
    let s = scenario();
    let thread = Thread::new(&home, json!({}));
    thread.hears("t1", &s["chat.question"]);
    let terminal = Terminal::new(&server);
    terminal.says("1", json!({ "sessionId": "s1" }));
    terminal.writes("s1", &[user("u1", &s["chat.question"])]);
    let changed = |file: &Path, ago: u64| {
        let file = File::options().append(true).open(file).unwrap();
        let then = SystemTime::now() - Duration::from_secs(ago);
        file.set_modified(then).unwrap();
    };
    for (ago, order) in [
        (20, ["claude-code", "codex"]),
        (0, ["codex", "claude-code"]),
    ] {
        changed(&thread.file, ago);
        changed(&terminal.project().join("s1.jsonl"), 10);
        let found = open(&server).await.into_iter();
        let found: Vec<_> = found.map(|one| one["metadata"]["agent"].clone()).collect();
        assert_eq!(found, order);
    }
}

/// Clients look every few seconds. As long as nothing happens, that must not take anything.
#[tokio::test]
async fn a_look_reads_only_what_is_new() {
    let (server, home) = start();
    let s = scenario();
    let thread = Thread::new(&home, json!({}));
    thread.hears("t1", &s["chat.question"]);
    let look = async || {
        let found = open(&server).await.remove(0);
        let agent = &found["agent"]["status"];
        (agent.clone(), found["metadata"]["title"].clone())
    };
    let title = json!(s["chat.question"]);
    assert_eq!(look().await, (json!("working"), title.clone()));
    let looks = server.programs.looks();

    // What was read before isn't read again, so nobody sees that it's something else by now.
    let was = fs::read_to_string(&thread.file).unwrap();
    let other = was.replace("task_started", "task_stopped");
    fs::write(&thread.file, other.replace("UserMessage", "UserMassage")).unwrap();
    assert_eq!(look().await, (json!("working"), title.clone()));
    // It's too much to read all of this, so only the end counts.
    let much = json!({ "type": "other", "text": s["files.plan"].repeat(200_000) });
    thread.happens(much.clone());
    thread.answers("t1", &s["chat.answer"]);
    assert_eq!(look().await, (json!("idle"), title.clone()));
    thread.hears("t2", &s["chat.again"]);
    thread.happens(much);
    thread.happens(json!({ "type": "other" }));
    assert_eq!(look().await, (json!("working"), title));
    // Half a line says nothing yet.
    let mut file = File::options().append(true).open(&thread.file).unwrap();
    let end = json!({ "type": "event_msg", "payload": { "type": "task_complete" } }).to_string();
    let (start, rest) = end.split_at(20);
    file.write_all(start.as_bytes()).unwrap();
    assert_eq!(look().await.0, "working");
    writeln!(file, "{rest}").unwrap();
    assert_eq!(look().await.0, "idle");

    assert_eq!(server.programs.looks(), looks);
    let heard = fs::exists(home.join("heard")).unwrap();
    assert!(!heard, "no Codex was needed for any of that");
}

/// Begin a conversation that goes on with a thread, or with a copy of it. Returns its address.
async fn go_on(server: &Server, home: &Path, thread: &Thread, fork: bool) -> String {
    let mut metadata = json!({ "agent": "codex", "session": thread.id, "workspace": home });
    if fork {
        metadata["fork"] = json!("true");
    }
    let body = json!({ "metadata": metadata });
    let (_, made) = server.post("/v1/conversations", body).await;
    format!("/v1/conversations/{}", id(&made))
}

/// Say something in a conversation. Returns the response, and the thread that it's in now.
async fn say(server: &Server, conversation: &str) -> (Value, Value) {
    let name = conversation.rsplit('/').next();
    let more = json!({ "model": "codex", "conversation": name });
    let body = request(&scenario()["chat.again"], more);
    let (_, response) = server.post("/v1/responses", body).await;
    let (_, conversation) = server.get(conversation).await;
    (response, conversation["metadata"]["session"].clone())
}

/// Only one Codex can write in a thread, so Starfen goes on in a copy as long as it's open.
#[tokio::test]
async fn going_on_with_an_open_thread_begins_a_copy() {
    let (server, home) = start();
    let s = scenario();
    let thread = Thread::new(&home, json!({}));
    thread.hears("t1", &s["chat.question"]);
    thread.answers("t1", &s["chat.answer"]);
    let same = go_on(&server, &home, &thread, false).await;
    let (response, _) = say(&server, &same).await;
    assert_eq!(response["status"], "failed", "{response}");
    let why = "This conversation is open in another Codex. Close it there first.";
    assert_eq!(response["error"]["message"], why);

    let copy = go_on(&server, &home, &thread, true).await;
    let (response, session) = say(&server, &copy).await;
    assert_eq!(response["status"], "completed", "{response}");
    assert_ne!(session, thread.id);
    let heard = read(&home.join("heard"));
    let forks = heard.lines().filter(|line| line.starts_with("thread/fork"));
    let forks: Vec<_> = forks.collect();
    assert!(forks.len() == 1 && forks[0].contains(&thread.id), "{heard}");
    assert_eq!(open(&server).await.len(), 1, "it's still open there");
}

/// Codex hears with every turn how far it may go. So nothing starts again for full access.
#[tokio::test]
async fn full_access_begins_with_its_next_turn() {
    let (server, home) = start();
    let metadata = json!({ "agent": "codex", "workspace": home });
    let body = json!({ "metadata": metadata.clone() });
    let (_, made) = server.post("/v1/conversations", body).await;
    let conversation = format!("/v1/conversations/{}", id(&made));
    say(&server, &conversation).await;

    let mut all = metadata;
    all["permissions"] = json!("full-access");
    let (status, changed) = server.post(&conversation, json!({ "metadata": all })).await;
    assert_eq!(status, StatusCode::OK, "{changed}");
    say(&server, &conversation).await;
    let heard = read(&home.join("heard"));
    let turns = heard.lines().filter(|line| line.starts_with("turn/start"));
    let free: Vec<_> = turns
        .map(|turn| turn.contains("dangerFullAccess"))
        .collect();
    assert_eq!(free, [false, true], "{heard}");
    assert!(!heard.contains("thread/resume"), "{heard}");
}

/// A turn keeps the model that it began with. So once the user chose another one, what they say
/// isn't added to the turn that runs, as it is otherwise: it begins the next one.
#[tokio::test]
async fn what_the_user_says_after_a_change_begins_a_turn_of_its_own() {
    let (server, home) = start();
    fs::write(home.join("waits"), "").unwrap();
    let metadata = json!({ "agent": "codex", "workspace": home });
    let body = json!({ "metadata": metadata.clone() });
    let (_, made) = server.post("/v1/conversations", body).await;
    let conversation = format!("/v1/conversations/{}", id(&made));
    let s = scenario();
    let more = || json!({ "model": "codex", "conversation": made["id"] });
    let heard = || fs::read_to_string(home.join("heard")).unwrap_or_default();
    let _first = server.ask_and_follow(&s["chat.question"], more()).await;
    let is_at_it = |agent: &Value| agent["status"] == "working" && heard().contains("turn/start");
    server.until(&made, is_at_it).await;
    let _second = server.ask_and_follow(&s["chat.again"], more()).await;
    server
        .until(&made, |_| heard().contains("turn/steer"))
        .await;

    let mut other = metadata;
    other["model"] = json!(s["models.strong"]);
    let (status, changed) = server
        .post(&conversation, json!({ "metadata": other }))
        .await;
    assert_eq!(status, StatusCode::OK, "{changed}");
    let mut third = server.ask_and_follow(&s["chat.more"], more()).await;
    third.until("response.created").await;
    fs::remove_file(home.join("waits")).unwrap();
    fs::write(home.join("over"), "").unwrap();
    third.until("response.completed").await;

    let heard = heard();
    let begun = |method: &str| -> Vec<&str> {
        let lines = heard.lines().filter(|line| line.starts_with(method));
        lines.collect()
    };
    let (turns, added) = (begun("turn/start"), begun("turn/steer"));
    assert_eq!((turns.len(), added.len()), (2, 1), "{heard}");
    assert!(added[0].contains(&s["chat.again"]), "{heard}");
    assert!(!turns[0].contains(&s["models.strong"]), "{heard}");
    let is_new = turns[1].contains(&s["models.strong"]) && turns[1].contains(&s["chat.more"]);
    assert!(is_new, "{heard}");
    let codex = server.get("/v1/models/codex").await.1;
    assert_eq!(codex["changes_at_once"], false, "{codex}");
}

/// An app can give a Codex another home, such as for each account.
#[tokio::test]
async fn threads_in_another_home_are_found_there() {
    let (server, usual) = start();
    let s = scenario();
    let home = server.dir.path().canonicalize().unwrap().join("other-home");
    fs::create_dir(&home).unwrap();
    let program = Running {
        id: process::id(),
        since: 0,
        folder: home.clone(),
        arguments: Vec::new(),
        variable: Some(OsString::from(&home)),
    };
    server.programs.has("codex", program);
    let thread = Thread::new(&home, json!({}));
    thread.hears("t1", &s["chat.question"]);
    let there = Thread::new(&usual, json!({}));
    there.hears("t2", &s["chat.question"]);
    assert_eq!(open(&server).await.len(), 2);
    assert_eq!(items(&server, &thread).await, ["t1-u"]);
    assert_eq!(items(&server, &there).await, ["t2-u"]);

    // A copy is in the same home. It's found again after a restart, when no Codex tells where that is.
    let copy = go_on(&server, &home, &thread, true).await;
    let (response, session) = say(&server, &copy).await;
    assert_eq!(response["status"], "completed", "{response}");
    let server = server.restart().await;
    let (response, same) = say(&server, &copy).await;
    assert_eq!(response["status"], "completed", "{response}");
    assert_eq!(same, session);
    let heard = read(&home.join("heard"));
    assert!(heard.contains("thread/resume"), "{heard}");
}

/// A thread that another one sent off is its helper, and tells in its own thread what it did.
#[tokio::test]
async fn a_helper_of_an_open_thread_is_seen_with_what_it_does() {
    let (server, home) = start();
    let s = scenario();
    let thread = Thread::new(&home, json!({}));
    thread.hears("t1", &s["chat.question"]);
    let place = format!("/root/{}", &s["work.helper"]);
    let sent = json!({ "parent_thread_id": thread.id, "depth": 1, "agent_path": place });
    let helper = Thread::new(
        &home,
        json!({ "source": { "subagent": { "thread_spawn": sent } } }),
    );
    let behind = async || {
        let mut found = open(&server).await;
        assert_eq!(found.len(), 1, "a helper is no session of its own");
        found[0]["agent"]["background"].take()
    };
    assert_eq!(behind().await, json!([]), "it does nothing yet");

    helper.hears("h1", &s["work.subtask"]);
    let ran = json!({ "type": "CommandExecution", "id": "h1-c", "command": "ls" });
    helper.happens(json!({ "type": "item_completed", "turn_id": "h1", "item": ran }));
    let task = behind().await[0].take();
    let told = ["id", "description", "kind", "status"].map(|name| task[name].clone());
    assert_eq!(told, [&helper.id, &place, "agent", "in_progress"], "{task}");
    let path = format!("{}/background/{}", thread.path(), helper.id);
    let (_, task) = server.get(&path).await;
    assert_eq!(task["asked"], s["work.subtask"], "{task}");
    let step = &task["steps"][0];
    let did = ["type", "about", "status"].map(|name| step[name].clone());
    assert_eq!(did, ["execute", "ls", "completed"], "{task}");
    assert_eq!(task["output"], Value::Null);

    // Its turn is over, and it leaves the list. Who still looks at it reads what it found, also
    // once Codex closed its thread. Nobody reads it through a thread that didn't send it off.
    helper.answers("h1", &s["work.helper_found"]);
    assert_eq!(behind().await, json!([]));
    let found = async || {
        let (_, task) = server.get(&path).await;
        ["kind", "status", "output"].map(|name| task[name].clone())
    };
    let done = ["agent", "completed", &s["work.helper_found"]];
    assert_eq!(found().await, done);
    let other = format!("{}/background/{}", helper.path(), helper.id);
    assert_eq!(server.get(&other).await.0, StatusCode::NOT_FOUND);
    drop(helper);
    assert_eq!(found().await, done);
}

/// A conversation in which Codex sent a helper off, which is at work. `way` is how it tells that.
async fn helped(way: &str) -> (Server, PathBuf, Value, String) {
    let (server, home) = start();
    fs::write(home.join("helps"), way).unwrap();
    let request = json!({ "model": "codex", "input": scenario()["chat.question"] });
    let (_, made) = server.post("/v1/responses", request).await;
    let conversation = made["conversation"].clone();
    let is_behind = |agent: &Value| agent["background"][0]["kind"] == "agent";
    server.until(&conversation, is_behind).await;
    let path = format!("/v1/conversations/{}/background/helper", id(&conversation));
    (server, home, conversation, path)
}

#[tokio::test]
async fn a_helper_tells_what_it_does_and_what_it_found() {
    let s = scenario();
    let (server, home, conversation, path) = helped("").await;
    let agent = server
        .until(&conversation, |agent| agent["status"] == "idle")
        .await;
    let task = &agent["background"][0];
    assert_eq!(task["id"], "helper", "{task}");
    assert_eq!(task["description"], format!("/root/{}", &s["work.helper"]));
    assert_eq!(task["status"], "in_progress");
    let (_, task) = server.get(&path).await;
    assert_eq!(task["output"], s["work.helper_says"], "{task}");
    // The newer way doesn't tell what it asked the helper.
    assert_eq!(task["asked"], Value::Null);
    let steps = task["steps"].as_array().unwrap();
    assert_eq!(steps.len(), 1, "{task}");
    assert_eq!(
        (&steps[0]["type"], &steps[0]["about"]),
        (&json!("execute"), &json!("ls"))
    );
    assert_eq!(steps[0]["status"], "in_progress");

    // It's done, and leaves the list. Who still looks at it reads what it found.
    fs::write(home.join("found"), "").unwrap();
    let is_gone = |agent: &Value| agent["background"] == json!([]);
    server.until(&conversation, is_gone).await;
    let (_, task) = server.get(&path).await;
    assert_eq!(task["status"], "completed", "{task}");
    assert_eq!(task["kind"], "agent");
    assert_eq!(task["output"], s["work.helper_found"]);
    assert_eq!(task["steps"][0]["status"], "completed");
}

#[tokio::test]
async fn a_helper_that_fails_stays_until_it_is_taken_away() {
    let s = scenario();
    let (server, home, conversation, path) = helped("old").await;
    // The older way tells what it asked the helper. That's also what the helper is called then.
    let (_, task) = server.get(&path).await;
    assert_eq!(task["asked"], s["work.subtask"], "{task}");
    assert_eq!(task["description"], s["work.subtask"]);

    fs::write(home.join("failed"), "").unwrap();
    let is_broken = |agent: &Value| agent["background"][0]["status"] == "failed";
    let agent = server.until(&conversation, is_broken).await;
    assert_eq!(agent["background"][0]["kind"], "agent");
    let (_, task) = server.get(&path).await;
    assert_eq!(task["output"], s["work.helper_failed"], "{task}");
    let (_, gone) = server.delete(&path).await;
    assert_eq!(gone["deleted"], true, "{gone}");
}

#[tokio::test]
async fn a_helper_can_be_stopped_alone() {
    let (server, home, conversation, path) = helped("").await;
    let (_, gone) = server.delete(&path).await;
    assert_eq!(gone["deleted"], true, "{gone}");
    let is_gone = |agent: &Value| agent["background"] == json!([]);
    server.until(&conversation, is_gone).await;
    // Only the helper was told to stop, in its own turn. Nothing is left of it.
    let heard = read(&home.join("heard"));
    let stops: Vec<_> = heard
        .lines()
        .filter(|line| line.starts_with("turn/interrupt"))
        .collect();
    assert_eq!(stops.len(), 1, "{heard}");
    assert!(stops[0].contains(r#""threadId":"helper""#), "{heard}");
    let (status, _) = server.get(&path).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}

#[tokio::test]
async fn a_server_that_ends_with_an_error_says_what_it_wrote() {
    let (server, home) = start();
    fs::write(home.join("serves"), "").unwrap();
    let request = json!({ "model": "codex", "input": "Hi.", "background": true });
    let (_, made) = server.post("/v1/responses", request).await;
    let conversation = &made["conversation"];
    let is_behind = |agent: &Value| agent["background"][0]["status"] == "in_progress";
    server.until(conversation, is_behind).await;
    fs::write(home.join("ends"), "").unwrap();
    let is_broken = |agent: &Value| agent["background"][0]["status"] == "failed";
    server.until(conversation, is_broken).await;
    let path = format!("/v1/conversations/{}/background/7", id(conversation));
    let (_, task) = server.get(&path).await;
    assert_eq!(task["output"], "ready\nout of luck\n", "{task}");
}
