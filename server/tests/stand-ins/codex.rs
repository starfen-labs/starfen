//! Stands in for Codex in the tests: its `app-server`, as far as Starfen needs that. It has the
//! threads in `CODEX_HOME`, and writes down in `heard` there what it's asked.

use std::{
    env,
    fs::{self, File, OpenOptions},
    io::{self, BufRead, Write},
    path::{Path, PathBuf},
    process,
};

use serde_json::{Value, json};

use crate::scenarios::scenario;

#[allow(dead_code)]
#[path = "../../../scenarios/src/lib.rs"]
mod scenarios;

/// The thread of the helper that it sends off.
const HELPER: &str = "helper";

struct Codex {
    home: PathBuf,
}

fn main() {
    // Without this, it would be the home of a real one.
    let home = env::var_os("CODEX_HOME").expect("a home of its own");
    let codex = Codex { home: home.into() };
    let words: Vec<String> = env::args().skip(1).collect();
    if words == ["login", "status"] {
        return;
    }
    codex.note(&format!("started: {}", words.join(" ")));
    for line in io::stdin().lock().lines() {
        let request: Value = serde_json::from_str(&line.unwrap()).unwrap();
        let (method, params) = (request["method"].as_str().unwrap(), &request["params"]);
        codex.note(&format!("{method}: {params}"));
        if request["id"].is_null() {
            continue;
        }
        let answer = match codex.answer(method, params) {
            Ok(result) => json!({ "id": request["id"], "result": result }),
            Err(message) => {
                json!({ "id": request["id"], "error": { "code": -32600, "message": message } })
            }
        };
        write(&answer);
        if method == "turn/start" {
            let (home, thread) = (codex.home.clone(), params["threadId"].clone());
            std::thread::spawn(move || work(&home, &thread));
            if codex.home.join("serves").exists() {
                let (ends, thread) = (codex.home.join("ends"), params["threadId"].clone());
                std::thread::spawn(move || serve(&ends, &thread));
            }
        }
    }
}

/// The server that it began in the background ends with an error, once this file is there.
fn serve(ends: &Path, thread: &Value) {
    while !ends.exists() {
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
    let output = "ready\nout of luck\n";
    let item = json!({ "type": "commandExecution", "id": "call_1", "exitCode": 1, "aggregatedOutput": output });
    let params = json!({ "threadId": thread, "item": item });
    write(&json!({ "method": "item/completed", "params": params }));
}

fn write(message: &Value) {
    let mut out = io::stdout().lock();
    if writeln!(out, "{message}")
        .and_then(|()| out.flush())
        .is_err()
    {
        process::exit(141);
    }
}

/// A turn, in which it only says something. With `waits` in its home, it takes its time for that,
/// until `over` is there too. With `helps` there, it sends a helper off, which goes on after it.
fn work(home: &Path, thread: &Value) {
    let tell = |method: &str, params: Value| tell(thread, method, params);
    let said = json!({ "type": "agentMessage", "id": "said", "text": scenario()["chat.answer"] });
    tell("turn/started", json!({ "turn": { "id": "new" } }));
    let helps = fs::read_to_string(home.join("helps")).ok();
    if let Some(way) = &helps {
        send_off(way, thread);
    }
    while home.join("waits").exists() && !home.join("over").exists() {
        std::thread::sleep(std::time::Duration::from_millis(20));
    }
    tell("item/completed", json!({ "item": said }));
    let turn = json!({ "id": "new", "status": "completed" });
    tell("turn/completed", json!({ "turn": turn }));
    if let Some(way) = &helps {
        hear_back(home, way, thread);
    }
}

/// Something happens in a thread.
fn tell(thread: &Value, method: &str, mut params: Value) {
    params["threadId"] = thread.clone();
    write(&json!({ "method": method, "params": params }));
}

/// What a helper is called by the newer way, which doesn't tell what it was asked.
fn path() -> String {
    format!("/root/{}", &scenario()["work.helper"])
}

/// It sends a helper off, which begins in a thread of its own: it runs a command, and says
/// something. The `old` way tells what it asked the helper, and the newer one what that is called.
fn send_off(way: &str, thread: &Value) {
    let s = scenario();
    let mut call = json!({ "type": "subAgentActivity", "id": "sends", "kind": "started" });
    if way == "old" {
        call = json!({ "type": "collabAgentToolCall", "id": "sends", "tool": "spawnAgent" });
        call["prompt"] = json!(s["work.subtask"]);
        call["receiverThreadIds"] = json!([HELPER]);
    } else {
        call["agentThreadId"] = json!(HELPER);
        call["agentPath"] = json!(path());
    }
    tell(thread, "item/completed", json!({ "item": call }));
    let helper = json!(HELPER);
    let turn = json!({ "id": "helps", "status": "inProgress" });
    tell(&helper, "turn/started", json!({ "turn": turn }));
    let looks = json!({ "type": "commandExecution", "id": "looks", "command": "ls" });
    tell(&helper, "item/started", json!({ "item": looks }));
    let says = json!({ "type": "agentMessage", "id": "says", "text": s["work.helper_says"] });
    tell(&helper, "item/completed", json!({ "item": says }));
}

/// The helper goes on until a file in its home says how it ends: `found`, `failed` or `stopped`.
fn hear_back(home: &Path, way: &str, thread: &Value) {
    let s = scenario();
    let ends = ["found", "failed", "stopped"];
    let how = loop {
        if let Some(how) = ends.iter().find(|how| home.join(how).exists()) {
            break *how;
        }
        std::thread::sleep(std::time::Duration::from_millis(20));
    };
    let helper = json!(HELPER);
    let looks =
        json!({ "type": "commandExecution", "id": "looks", "command": "ls", "exitCode": 0 });
    tell(&helper, "item/completed", json!({ "item": looks }));
    let mut turn = json!({ "id": "helps", "status": "interrupted" });
    if how == "found" {
        let says = json!({ "type": "agentMessage", "id": "found", "text": s["work.helper_found"] });
        tell(&helper, "item/completed", json!({ "item": says }));
        turn["status"] = json!("completed");
    } else if how == "failed" {
        turn["status"] = json!("failed");
        turn["error"] = json!({ "message": s["work.helper_failed"] });
    }
    tell(&helper, "turn/completed", json!({ "turn": turn }));
    // Who sent it off hears of that too. That comes after, and says less.
    let mut call = json!({ "type": "subAgentActivity", "id": "back", "kind": "completed" });
    if way == "old" {
        call = json!({ "type": "collabAgentToolCall", "id": "back", "tool": "wait" });
        call["agentsStates"] = json!({ HELPER: { "status": "completed", "message": null } });
    } else {
        call["agentThreadId"] = json!(HELPER);
        call["agentPath"] = json!(path());
    }
    tell(thread, "item/completed", json!({ "item": call }));
}

impl Codex {
    fn note(&self, text: &str) {
        let file = OpenOptions::new()
            .create(true)
            .append(true)
            .open(self.home.join("heard"));
        writeln!(file.unwrap(), "{text}").unwrap();
    }

    fn answer(&self, method: &str, params: &Value) -> Result<Value, String> {
        let thread = params["threadId"].as_str().unwrap_or_default();
        Ok(match method {
            "initialize" => json!({ "userAgent": "starfen/9.9.9 (Mac OS 27.0; arm64)" }),
            "thread/start" => json!({ "thread": { "id": "made" }, "model": "" }),
            "thread/resume" if self.is_open_elsewhere(thread) => {
                return Err(format!("thread {thread} already has an active writer"));
            }
            "thread/resume" => {
                find(&self.home.join("sessions"), thread).ok_or("no rollout found")?;
                opened(thread)
            }
            "thread/fork" => {
                // Its last digits only count them, so this is another one from the same time.
                let copy = format!("{}999", &thread[..thread.len() - 3]);
                let file = find(&self.home.join("sessions"), thread).ok_or("not found")?;
                let to = file.to_str().unwrap().replace(thread, &copy);
                fs::copy(&file, to).unwrap();
                opened(&copy)
            }
            "thread/turns/list" => {
                let cursor = params["cursor"].as_str().unwrap_or("0");
                let begin: usize = cursor.parse().unwrap();
                let limit = usize::try_from(params["limit"].as_u64().unwrap()).unwrap();
                let turns = self.turns(thread);
                let next = (begin + limit < turns.len()).then(|| (begin + limit).to_string());
                let page: Vec<_> = turns.into_iter().skip(begin).take(limit).collect();
                json!({ "data": page, "nextCursor": next })
            }
            "thread/backgroundTerminals/list" if self.home.join("serves").exists() => {
                let one = json!({ "itemId": "call_1", "processId": "7", "command": "serve" });
                let runs = !self.home.join("ends").exists();
                json!({ "data": if runs { vec![one] } else { vec![] } })
            }
            "thread/list" | "model/list" | "mcpServerStatus/list" => json!({ "data": [] }),
            "skills/list" => json!({ "data": [{ "skills": [] }] }),
            "turn/start" | "turn/steer" => json!({ "turn": { "id": "new" }, "turnId": "new" }),
            // Only its helper can be stopped, in the turn that it's in.
            "turn/interrupt" if thread == HELPER && params["turnId"] == "helps" => {
                fs::write(self.home.join("stopped"), "").unwrap();
                json!({})
            }
            _ => return Err(format!("unknown variant `{method}`")),
        })
    }

    /// The program that has a thread open has its lock.
    fn is_open_elsewhere(&self, thread: &str) -> bool {
        let lock = self.home.join(format!("thread-writer-locks/{thread}.lock"));
        File::open(lock).is_ok_and(|lock| lock.try_lock().is_err())
    }

    /// What was said in a thread, newest turn first.
    fn turns(&self, thread: &str) -> Vec<Value> {
        let mut turns = Vec::new();
        let file = find(&self.home.join("sessions"), thread);
        let lines = file.map(|file| fs::read_to_string(file).unwrap());
        for line in lines.unwrap_or_default().lines() {
            let line: Value = serde_json::from_str(line).unwrap_or_default();
            let what = &line["payload"];
            match what["type"].as_str() {
                Some("task_started") => {
                    turns.push(json!({ "id": what["turn_id"], "items": [] }));
                }
                Some("item_completed") => {
                    let turn: &mut Value = turns.last_mut().unwrap();
                    turn["items"]
                        .as_array_mut()
                        .unwrap()
                        .push(item(&what["item"]));
                }
                _ => {}
            }
        }
        turns.reverse();
        turns
    }
}

fn opened(thread: &str) -> Value {
    json!({ "thread": { "id": thread }, "model": scenario()["models.strong"] })
}

/// What it tells about something that it wrote down.
fn item(written: &Value) -> Value {
    match written["type"].as_str() {
        Some("UserMessage") => {
            json!({ "type": "userMessage", "id": written["id"], "content": written["content"] })
        }
        Some("CommandExecution") => json!({
            "type": "commandExecution", "id": written["id"], "command": written["command"],
            "status": "completed",
        }),
        _ => {
            let text = &written["content"][0]["text"];
            json!({ "type": "agentMessage", "id": written["id"], "text": text })
        }
    }
}

/// The file with this in its name.
fn find(folder: &Path, name: &str) -> Option<PathBuf> {
    let mut files = fs::read_dir(folder).ok()?.flatten().map(|one| one.path());
    files.find_map(|file| match file.is_dir() {
        true => find(&file, name),
        false => file.to_str()?.contains(name).then_some(file),
    })
}
