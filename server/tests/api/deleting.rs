//! What goes with a conversation that the user deletes, and what stays.

use std::{
    fs::{self, File},
    os::unix::fs::symlink,
    path::{Path, PathBuf},
    time::{Duration, SystemTime},
};

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};

use super::{
    server::{CLAUDE, Server, TRASH, folder, id, read},
    sessions::{Terminal, open, user},
};

fn address(conversation: &Value) -> String {
    format!("/v1/conversations/{}", id(conversation))
}

async fn delete(server: &Server, conversation: &Value) {
    let (status, answer) = server.delete(&address(conversation)).await;
    assert_eq!(status, StatusCode::OK, "{answer}");
}

/// Where the user works in a terminal.
fn garden(server: &Server) -> PathBuf {
    server.dir.path().canonicalize().unwrap().join("garden")
}

/// A session that the user had there. The agent knows it too.
fn had(server: &Server, terminal: &Terminal, session: &str) {
    fs::create_dir_all(garden(server)).unwrap();
    fs::write(garden(server).join(format!("session-{session}")), "").unwrap();
    terminal.writes(session, &[user("u1", &scenario()["chat.question"])]);
}

/// The sessions that the agent had there, as clients see them.
async fn past(server: &Server) -> Vec<String> {
    let path = format!(
        "/v1/models/claude-code?workspace={}",
        garden(server).display()
    );
    let (status, agent) = server.get(&path).await;
    assert_eq!(status, StatusCode::OK, "{agent}");
    let sessions = agent["sessions"].as_array().unwrap().iter();
    let mut sessions: Vec<_> = sessions.map(|one| id(one).to_owned()).collect();
    sessions.sort();
    sessions
}

/// Go on here with one of them, or with a copy.
async fn go_on(server: &Server, session: &str, workspace: &Path, is_copy: bool) -> Value {
    let mut metadata =
        json!({ "agent": "claude-code", "session": session, "workspace": workspace });
    if is_copy {
        metadata["fork"] = json!("true");
    }
    let new = json!({ "metadata": metadata });
    let (status, conversation) = server.post("/v1/conversations", new).await;
    assert_eq!(status, StatusCode::OK, "{conversation}");
    conversation
}

#[tokio::test]
async fn a_deleted_session_is_only_back_once_someone_goes_on_with_it() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    had(&server, &terminal, "s1");
    had(&server, &terminal, "s2");
    let conversation = go_on(&server, "s1", &garden(&server), false).await;
    assert_eq!(past(&server).await, ["s1", "s2"]);
    delete(&server, &conversation).await;
    assert_eq!(past(&server).await, ["s2"]);
    let server = server.restart().await;
    assert_eq!(past(&server).await, ["s2"]);

    // The agent only writes down how it ended.
    let record = terminal.project().join("s1.jsonl");
    let changes_in = |seconds| {
        let then = SystemTime::now() + Duration::from_secs(seconds);
        File::open(&record).unwrap().set_modified(then).unwrap();
    };
    changes_in(5);
    assert_eq!(past(&server).await, ["s2"]);
    // What runs in a terminal is there to see.
    terminal.says("1", json!({ "sessionId": "s1", "status": "busy" }));
    assert_eq!(open(&server).await[0]["id"], "sess_s1");
    changes_in(600);
    assert_eq!(past(&server).await, ["s1", "s2"]);
}

#[tokio::test]
async fn a_session_stays_for_whoever_else_has_it() {
    let server = Server::start();
    let terminal = Terminal::new(&server);
    had(&server, &terminal, "s1");
    let place = garden(&server);
    let one = go_on(&server, "s1", &place, false).await;
    let other = go_on(&server, "s1", &place, false).await;
    delete(&server, &one).await;
    assert_eq!(past(&server).await, ["s1"]);
    let (_, items) = server.get(&format!("{}/items", address(&other))).await;
    assert_eq!(items["data"][0]["id"], "u1");
    delete(&server, &other).await;
    assert!(past(&server).await.is_empty());

    // Nothing was said in the copy, so nothing of the user's was deleted.
    had(&server, &terminal, "s2");
    let copy = go_on(&server, "s2", &place, true).await;
    delete(&server, &copy).await;
    assert_eq!(past(&server).await, ["s2"]);
}

/// The user gives a file. What's in it is its name.
async fn give(server: &Server, name: &str) -> Value {
    let (status, file) = server
        .upload(name, name.as_bytes(), Some("user_data"))
        .await;
    assert_eq!(status, StatusCode::OK, "{file}");
    file
}

fn path(file: &Value) -> &Path {
    Path::new(file["path"].as_str().unwrap())
}

fn message(files: &[&Value]) -> Value {
    let files = files.iter();
    let files = files.map(|file| json!({ "type": "input_file", "file_id": id(file) }));
    let words = json!({ "type": "input_text", "text": "say hello" });
    json!([{ "role": "user", "content": files.chain([words]).collect::<Vec<_>>() }])
}

/// Say something to an agent, with these files. Returns the conversation.
async fn say(server: &Server, files: &[&Value]) -> Value {
    let response = server.ask(message(files), json!({})).await;
    assert_eq!(response["status"], "completed", "{response:#}");
    server.get(&address(&response["conversation"])).await.1
}

#[tokio::test]
async fn copies_of_files_go_to_the_trash_with_the_last_who_has_them() {
    let server = Server::start();
    let (sheet, trash) = (&scenario()["files.sheet"], server.dir.path().join(TRASH));
    // There's one with this name already.
    fs::create_dir(&trash).unwrap();
    fs::write(trash.join(sheet), "other").unwrap();
    let file = give(&server, sheet).await;
    let (one, other) = (say(&server, &[&file]).await, say(&server, &[&file]).await);
    let session = one["metadata"]["session"].as_str().unwrap();
    let copy = go_on(&server, session, &server.folder(&one), true).await;
    delete(&server, &one).await;
    delete(&server, &other).await;
    assert_eq!(read(path(&file)), *sheet, "it's in the copy too");

    delete(&server, &copy).await;
    assert!(!path(&file).exists());
    let (stem, ending) = sheet.rsplit_once('.').unwrap();
    assert_eq!(read(&trash.join(format!("{stem} 2.{ending}"))), *sheet);
    assert_eq!(read(&trash.join(sheet)), "other");
    let (status, _) = server.get(&format!("/v1/files/{}", id(&file))).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    assert!(!path(&file).parent().unwrap().exists());
}

#[tokio::test]
async fn a_file_stays_for_whoever_may_need_it() {
    let (dir, s) = (folder(), scenario());
    let names = ["sheet", "plan", "tickets", "photo", "note"];
    let [sheet, plan, tickets, photo, note] = names.map(|name| &s[&format!("files.{name}")]);
    // The Personal Agent has one of them in its plans, one in its notes, and one in a skill that was
    // put away, and that's kept elsewhere.
    let agent = dir.path().join("agents/personal");
    let (away, skill) = (agent.join("skills/.archive"), dir.path().join("skill"));
    fs::create_dir_all(&away).unwrap();
    fs::create_dir(&skill).unwrap();
    fs::write(skill.join("SKILL.md"), format!("Open {sheet}.")).unwrap();
    symlink(&skill, away.join("skill~1766703600")).unwrap();
    symlink(&skill, skill.join("back")).unwrap();
    fs::write(dir.path().join("USER.md"), format!("- {plan}\n")).unwrap();
    let task = json!({ "id": "a", "title": "", "task": format!("Read {tickets}."), "when": { "cron": "5 3 * * *" }, "next": null });
    let plans = json!({ "automations": [task] }).to_string();
    fs::write(agent.join("automations.json"), plans).unwrap();

    let server = Server::start_in(dir, CLAUDE);
    let mut files = Vec::new();
    for name in [sheet, plan, tickets, photo, note] {
        files.push(give(&server, name).await);
    }
    // One is also in a conversation that isn't with an agent. That's never the last one.
    let items = json!({ "items": message(&[&files[3]]) });
    let (status, plain) = server.post("/v1/conversations", items).await;
    assert_eq!(status, StatusCode::OK, "{plain}");
    let conversation = say(&server, &files.iter().collect::<Vec<_>>()).await;
    delete(&server, &conversation).await;
    delete(&server, &plain).await;
    let there: Vec<_> = files.iter().map(|file| path(file).exists()).collect();
    assert_eq!(there, [true, true, true, true, false]);
    assert_eq!(read(&server.dir.path().join(TRASH).join(note)), *note);
}
