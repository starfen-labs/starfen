//! Stands in for OpenCode 2 in the tests: its server, as far as Starfen needs that. In `opencode-data`
//! next to it are its sessions, what it's asked (`heard`), and what happens in a turn (`turn`).

use std::{
    collections::{HashMap, VecDeque},
    env,
    fs::{self, OpenOptions},
    io::{self, Read, Write},
    net::TcpStream,
    os::unix::process::CommandExt,
    path::{Path, PathBuf},
    process::{self, Command, Stdio},
    sync::{Arc, Mutex},
    thread,
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use axum::{
    Router,
    body::{Body, Bytes},
    extract::State,
    http::{Method, StatusCode, Uri},
    response::{IntoResponse, Response},
};
use futures_util::{StreamExt, stream};
use serde_json::{Value, json};
use tokio::{
    net::TcpListener,
    sync::{broadcast, mpsc},
};

use crate::scenarios::scenario;

#[allow(dead_code)]
#[path = "../../../scenarios/src/lib.rs"]
mod scenarios;

struct OpenCode {
    data: PathBuf,
    version: String,
    /// Only one at a time changes what is there.
    turn: Mutex<()>,
    events: broadcast::Sender<Value>,
    /// The sessions that are at work, and what to tell each of those.
    busy: Mutex<HashMap<String, mpsc::UnboundedSender<Told>>>,
}

/// What a session hears while it's at work.
enum Told {
    Said(Value),
    /// The answer to what it asked.
    Answer(Value),
    Stop,
}

#[tokio::main]
async fn main() {
    let mut words = env::args();
    let program = PathBuf::from(words.next().unwrap());
    let words: Vec<_> = words.collect();
    let words: Vec<_> = words.iter().map(String::as_str).collect();
    let (data, state) = ["opencode-data", "opencode-state"]
        .map(|name| program.with_file_name(name))
        .into();
    let version = fs::read_to_string(data.join("version")).unwrap_or("2.9.9".into());
    let service = state.join("service.json");
    match words[..] {
        ["--version"] => return println!("{version}"),
        // The first one knows neither of the others.
        _ if version.starts_with("1.") => process::exit(1),
        ["service", "start"] => return start(&program, &service),
        _ => {}
    }
    let opencode = OpenCode {
        data,
        version,
        turn: Mutex::default(),
        events: broadcast::channel(100).0,
        busy: Mutex::default(),
    };
    opencode.note(&format!("started: {}", words.join(" ")));
    let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let url = format!("http://{}", listener.local_addr().unwrap());
    if words.contains(&"--service") {
        let place = json!({ "url": url, "pid": process::id(), "password": "made-up" });
        fs::create_dir_all(&state).unwrap();
        fs::write(service, place.to_string()).unwrap();
        // Nobody ends it, so it does that by itself once the test is over.
        let data = opencode.data.clone();
        thread::spawn(move || {
            while data.exists() {
                thread::sleep(Duration::from_millis(200));
            }
            process::exit(0);
        });
    } else {
        println!("{}", json!({ "url": url }));
        thread::spawn(|| {
            let _ = io::stdin().read_to_end(&mut Vec::new());
            process::exit(0);
        });
    }
    let router = Router::new()
        .fallback(answer)
        .with_state(Arc::new(opencode));
    axum::serve(listener, router).await.unwrap();
}

/// Start the server that all join, if it isn't there. That goes on after this.
#[expect(clippy::zombie_processes)]
fn start(program: &Path, service: &Path) {
    let is_there = || {
        let place: Value = serde_json::from_slice(&fs::read(service).ok()?).ok()?;
        TcpStream::connect(place["url"].as_str()?.strip_prefix("http://")?).ok()
    };
    if is_there().is_some() {
        return;
    }
    let mut server = Command::new(program);
    server.args(["serve", "--service"]).process_group(0);
    server.stdin(Stdio::null()).stdout(Stdio::null());
    server.stderr(Stdio::null()).spawn().unwrap();
    while is_there().is_none() {
        thread::sleep(Duration::from_millis(5));
    }
}

async fn answer(
    State(opencode): State<Arc<OpenCode>>,
    method: Method,
    uri: Uri,
    body: Bytes,
) -> Response {
    let body: Value = serde_json::from_slice(&body).unwrap_or_default();
    let about = if body.is_null() {
        String::new()
    } else {
        format!(" {body}")
    };
    opencode.note(&format!("{method} {uri}{about}"));
    if uri.path() == "/api/event" {
        let events = stream::unfold(opencode.events.subscribe(), async |mut events| {
            Some((events.recv().await.ok()?, events))
        });
        let first = stream::iter([json!({ "type": "server.connected" })]);
        let events = first
            .chain(events)
            .map(|event| Ok::<_, String>(format!("data: {event}\n\n")));
        return Body::from_stream(events).into_response();
    }
    match opencode.answer(&method, &uri, body) {
        Some(answer) => axum::Json(answer).into_response(),
        None => {
            let error = json!({ "_tag": "SessionNotFoundError", "message": "It's gone." });
            (StatusCode::NOT_FOUND, axum::Json(error)).into_response()
        }
    }
}

impl OpenCode {
    fn note(&self, text: &str) {
        let file = self.data.join("heard");
        let file = OpenOptions::new().create(true).append(true).open(file);
        writeln!(file.unwrap(), "{text}").unwrap();
    }

    fn read(&self) -> Vec<Value> {
        let all = fs::read(self.data.join("opencode.db")).unwrap_or(b"[]".into());
        serde_json::from_slice(&all).unwrap()
    }

    /// Change a session. Returns what comes out of that, or `None` if it isn't there.
    fn change<T>(&self, id: &str, change: impl FnOnce(&mut Value) -> T) -> Option<T> {
        let _turn = self.turn.lock().unwrap();
        let mut all = self.read();
        let found = change(all.iter_mut().find(|one| one["about"]["id"] == id)?);
        self.write(&all);
        Some(found)
    }

    fn write(&self, all: &[Value]) {
        fs::write(self.data.join("opencode.db"), json!(all).to_string()).unwrap();
    }

    fn add(&self, session: Value) -> Value {
        let _turn = self.turn.lock().unwrap();
        let mut all = self.read();
        let about = session["about"].clone();
        all.push(session);
        self.write(&all);
        json!({ "data": about })
    }

    fn answer(self: &Arc<Self>, method: &Method, uri: &Uri, body: Value) -> Option<Value> {
        let query = |name: &str| -> Option<&str> {
            let mut parts = uri
                .query()?
                .split('&')
                .filter_map(|part| part.split_once('='));
            parts.find(|(one, _)| *one == name).map(|(_, value)| value)
        };
        let count = |name: &str| query(name).and_then(|count| count.parse::<usize>().ok());
        let path: Vec<_> = uri.path().split('/').skip(2).collect();
        let find = |id: &str| self.read().into_iter().find(|one| one["about"]["id"] == id);
        let tell = |id: &str, told: Told| {
            let busy = self.busy.lock().unwrap();
            busy.get(id).is_some_and(|work| work.send(told).is_ok())
        };
        Some(match (method.as_str(), &path[..]) {
            (_, ["info"]) => json!({ "version": self.version, "pid": process::id() }),
            // It looked around already.
            (_, ["plugin"]) => json!({ "data": [{}] }),
            ("GET", ["session"]) => {
                let mut all: Vec<_> = self.read().iter().map(|one| one["about"].clone()).collect();
                // Only those that nobody sent off, or only the helpers of one.
                let sent_by = |one: &Value| one["parentID"].as_str().unwrap_or("null").to_owned();
                all.retain(|one| query("parentID").is_none_or(|parent| sent_by(one) == parent));
                all.sort_by_key(|one| -one["time"]["updated"].as_i64().unwrap());
                all.truncate(count("limit").unwrap());
                json!({ "data": all })
            }
            ("GET", ["session", "active"]) => {
                let all = self.read();
                let active = all.iter().filter(|one| one["is_active"] == true);
                let active = active.map(|one| one["about"]["id"].as_str().unwrap().to_owned());
                let active = active.map(|id| (id, json!({ "type": "running" })));
                json!({ "data": active.collect::<serde_json::Map<_, _>>() })
            }
            ("GET", ["session", id]) => json!({ "data": find(id)?["about"] }),
            ("GET", ["session", id, "message"]) => {
                let session = find(id)?;
                let messages = session["messages"].as_array().unwrap().iter().rev();
                let from = count("cursor").unwrap_or_default();
                let limit = count("limit").unwrap();
                let page: Vec<_> = messages.skip(from).take(limit).collect();
                json!({ "data": page, "cursor": { "next": (from + page.len()).to_string() } })
            }
            ("GET", ["session", id, asks]) => {
                let open = find(id)?["asks"] == **asks;
                json!({ "data": if open { vec![json!({})] } else { vec![] } })
            }
            ("POST", ["session"]) => {
                let mut about = body;
                about["id"] = json!(format!("ses_made{}", self.read().len()));
                about["time"] = json!({ "created": now(), "updated": now() });
                self.add(json!({ "about": about, "messages": [] }))
            }
            ("PATCH", ["session", id]) => {
                self.change(id, |one| {
                    let about = one["about"].as_object_mut().unwrap();
                    about.extend(body.as_object().unwrap().clone());
                })?;
                Value::Null
            }
            ("POST", ["session", id, "fork"]) => {
                let mut copy = find(id)?;
                copy["about"]["id"] = json!(format!("{id}Copy"));
                copy["about"]["time"]["updated"] = now();
                self.add(copy)
            }
            ("POST", ["session", id, "prompt"]) => {
                find(id)?;
                if !tell(id, Told::Said(body.clone())) {
                    let (send, told) = mpsc::unbounded_channel();
                    self.busy.lock().unwrap().insert((*id).into(), send);
                    tokio::spawn(self.clone().work((*id).into(), Some(body), told));
                }
                json!({ "data": {} })
            }
            ("POST", ["session", id, "interrupt"]) => {
                json!({ "data": { "interrupted": tell(id, Told::Stop) } })
            }
            ("POST", ["session", id, "permission" | "form", _, "reply"]) => {
                tell(id, Told::Answer(body));
                Value::Null
            }
            // It says something about that once it's over.
            ("POST", ["experimental", "job", job, "cancel"]) => {
                let session = self.read().pop()?["about"]["id"].as_str()?.to_owned();
                let info = json!({ "id": job, "sessionID": session, "status": "cancelled" });
                self.tell(
                    &session,
                    "experimental.job.updated",
                    json!({ "info": info }),
                );
                let (send, told) = mpsc::unbounded_channel();
                self.busy.lock().unwrap().insert(session.clone(), send);
                tokio::spawn(self.clone().work(session, None, told));
                Value::Null
            }
            ("GET", ["shell", id]) => {
                let file = self.data.join(format!("{id}.out"));
                json!({ "data": { "id": id, "exit": 1, "file": file } })
            }
            // What a test says that runs in the background.
            ("GET", ["experimental", "job"]) => {
                let jobs = fs::read(self.data.join("jobs")).ok();
                let jobs = jobs.map(|jobs| serde_json::from_slice::<Vec<Value>>(&jobs).unwrap());
                let mut jobs = jobs.unwrap_or_default();
                let is = |name: &str, job: &Value| query(name).is_none_or(|one| job[name] == one);
                jobs.retain(|job| is("status", job) && is("sessionID", job));
                json!({ "data": jobs })
            }
            ("GET", ["shell", _, "output"]) => {
                let output = "ready\n";
                let from = count("cursor").unwrap();
                json!({ "data": { "output": output[from..], "size": output.len() } })
            }
            // It has the models that a test gave it.
            ("GET", ["model"]) => {
                let models = fs::read_to_string(self.data.join("models")).ok();
                let models = models.map(|models| serde_json::from_str::<Value>(&models).unwrap());
                json!({ "data": models.unwrap_or_else(|| json!([])) })
            }
            ("GET", _) => json!({ "data": [] }),
            _ => Value::Null,
        })
    }

    /// Something happens in a session, or where a test says, such as in that of a helper.
    fn tell(&self, session: &str, kind: &str, mut about: Value) {
        if about["sessionID"].is_null() {
            about["sessionID"] = json!(session);
        }
        let _ = self.events.send(json!({ "type": kind, "data": about }));
    }

    /// Everything until it's done with what was said, or with what it does by itself.
    async fn work(
        self: Arc<Self>,
        session: String,
        said: Option<Value>,
        mut told: mpsc::UnboundedReceiver<Told>,
    ) {
        let tell = |kind: &str, about: Value| self.tell(&session, kind, about);
        let turn = fs::read(self.data.join("turn"))
            .ok()
            .filter(|_| said.is_some());
        let turn = turn.map(|turn| serde_json::from_slice::<Vec<Value>>(&turn).unwrap());
        let text =
            json!({ "assistantMessageID": "a1", "ordinal": 0, "text": scenario()["chat.answer"] });
        let usual = || vec![json!({ "type": "session.text.ended", "data": text })];
        let mut happens = VecDeque::from(turn.unwrap_or_else(usual));
        let mut said = VecDeque::from_iter(said);
        let is_active = |is: bool| self.change(&session, |one| one["is_active"] = json!(is));
        is_active(true);
        tell("session.execution.started", json!({}));
        let how = loop {
            for message in said.drain(..) {
                tell(
                    "session.inbox.delivered",
                    json!({ "inboxID": message["id"] }),
                );
                self.change(&session, |one| {
                    let mut message = message;
                    message["type"] = json!("user");
                    one["messages"].as_array_mut().unwrap().push(message);
                });
            }
            let Some(next) = happens.pop_front() else {
                break "succeeded";
            };
            let kind = next["type"].as_str().unwrap();
            tell(kind, next["data"].clone());
            if !["permission.asked", "form.created", "waits"].contains(&kind) {
                continue;
            }
            match told.recv().await {
                Some(Told::Said(message)) => said.push_back(message),
                Some(Told::Answer(answer)) if answer["decision"] != "reject" => {}
                _ => break "interrupted",
            }
        };
        let content = [json!({ "type": "text", "text": scenario()["chat.answer"] })];
        self.change(&session, |one| {
            let messages = one["messages"].as_array_mut().unwrap();
            messages.push(json!({ "id": "a1", "type": "assistant", "content": content }));
            one["about"]["time"]["updated"] = now();
        });
        is_active(false);
        self.busy.lock().unwrap().remove(&session);
        tell(&format!("session.execution.{how}"), json!({}));
    }
}

/// In Unix time, in milliseconds.
fn now() -> Value {
    let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap();
    json!(u64::try_from(now.as_millis()).unwrap())
}
