//! The connection to the server of OpenCode 2, over HTTP. The user has one for everything, also for
//! what runs in a terminal. A second one would do work that isn't done yet once more.

use std::{
    env,
    ffi::OsString,
    fmt, fs, mem,
    path::{Path, PathBuf},
    time::Duration,
};

use anyhow::{Context, Error, Result, anyhow, bail};
use reqwest::{Client, Method, RequestBuilder, StatusCode};
use serde_json::{Value, json};
use tokio::{
    process::Command,
    sync::mpsc::{UnboundedReceiver, unbounded_channel},
    time::{sleep, timeout},
};

use super::{NAME, list, text};
use crate::{
    random::random_hex,
    working::agents::{
        output,
        process::{PATIENCE, Process, says_yes},
        visits::Visitor,
    },
};

/// How long something may take that someone waits for.
pub const WAIT: Duration = Duration::from_secs(20);

/// How often to look whether something is there that comes in a moment.
const AGAIN: Duration = Duration::from_millis(30);

/// What it has to be. The first one works in another way.
const VERSION: &str = "2.";

/// What is set about a session that is one of Starfen's. A copy has the same.
pub const MARK: &str = "starfen";

/// The file where the server says how to reach it.
pub const PLACE: &str = "service.json";

/// How the user's shell starts the server. The name of the program comes from outside, since not every
/// shell has the same words for what comes after a command.
const SCRIPT: &str = r#"exec "$STARFEN_OPENCODE" service start"#;

/// What it takes to find the server, or to start it.
#[derive(Clone)]
pub struct Host {
    pub program: PathBuf,
    /// The folder where OpenCode keeps what runs.
    pub state: PathBuf,
    /// The user's shell. What joins the server later gets by with what it had when it began, so it
    /// begins with everything that the user has in a terminal.
    pub shell: Option<OsString>,
}

pub struct Server {
    /// Only one that nobody else joins is a program of Starfen's.
    process: Option<Process>,
    pub http: Http,
    pub version: String,
}

impl Host {
    /// Join the server that everything joins, and start it if it isn't there.
    pub async fn join(&self) -> Result<Server> {
        if let Some(server) = self.find().await? {
            return Ok(server);
        }
        self.start().await;
        match self.find().await? {
            Some(server) => Ok(server),
            None => Err(self.explain("").await),
        }
    }

    /// The one that everything joins, if it's there.
    pub async fn find(&self) -> Result<Option<Server>> {
        let look = async {
            loop {
                let place = fs::read(self.state.join(PLACE)).ok();
                let place = place.and_then(|place| serde_json::from_slice(&place).ok());
                let Some(place): Option<Value> = place else {
                    return Ok(None);
                };
                let http = Http::new(&text(&place["url"]), text(&place["password"]))?;
                match http.about().await {
                    // Something else may be there by now.
                    Some(Ok(about)) if about["pid"] == place["pid"] => {
                        return Server::new(None, http, &about).map(Some);
                    }
                    Some(Err(StatusCode::SERVICE_UNAVAILABLE)) => sleep(AGAIN).await,
                    _ => return Ok(None),
                }
            }
        };
        timeout(WAIT, look).await.unwrap_or(Ok(None))
    }

    /// OpenCode does this in the same way before it shows something in a terminal.
    async fn start(&self) {
        if let Some(shell) = &self.shell {
            let mut command = Command::new(shell);
            command
                .args(["-l", "-i", "-c", SCRIPT])
                .env("STARFEN_OPENCODE", &self.program);
            if says_yes(command).await == Some(true) {
                return;
            }
        }
        let mut command = Command::new(&self.program);
        command.args(["service", "start"]);
        says_yes(command).await;
    }

    /// Why there's no server.
    async fn explain(&self, complaint: &str) -> Error {
        let mut command = Command::new(&self.program);
        command.arg("--version");
        let mut process = match Process::start(command) {
            Ok(process) => process,
            Err(error) => return error,
        };
        let version = timeout(PATIENCE, process.line()).await;
        let version = version.ok().flatten().unwrap_or_default();
        tokio::spawn(process.end());
        let is_version = version.starts_with(|letter: char| letter.is_ascii_digit());
        if is_version && !version.starts_with(VERSION) {
            return other(&version);
        }
        anyhow!("{}", format!("OpenCode didn't start. {complaint}").trim())
    }
}

/// It's an older one, or one from a time after this.
fn other(version: &str) -> Error {
    anyhow!(
        "Starfen works with OpenCode 2, and this is OpenCode {version}. Install version 2 from \
         https://opencode.ai, and then try again."
    )
}

impl Server {
    fn new(process: Option<Process>, http: Http, about: &Value) -> Result<Self> {
        let version = text(&about["version"]);
        if !version.starts_with(VERSION) {
            return Err(other(&version));
        }
        Ok(Self {
            process,
            http,
            version,
        })
    }

    /// One that nobody else joins, only to look something up. Nothing runs in it, so it's in nobody's
    /// way, and it leaves nothing behind.
    async fn alone(host: &Host) -> Result<Self> {
        let password = random_hex::<16>();
        let mut command = Command::new(&host.program);
        command
            .args(["serve", "--stdio", "--hostname=127.0.0.1"])
            .env("OPENCODE_PASSWORD", &password)
            .env("OPENCODE_DISABLE_AUTOUPDATE", "1")
            .current_dir(env::home_dir().unwrap_or_default());
        let mut process = Process::start(command)?;
        let listens = timeout(WAIT, process.hear()).await.ok().flatten();
        let Some(place) = listens.filter(|place| place["url"].is_string()) else {
            let complaint = process.end().await;
            return Err(host.explain(&complaint).await);
        };
        let http = Http::new(&text(&place["url"]), password)?;
        let about = async {
            loop {
                match http.about().await {
                    Some(Ok(about)) => return Ok(about),
                    Some(Err(StatusCode::SERVICE_UNAVAILABLE)) => sleep(AGAIN).await,
                    _ => bail!("OpenCode didn't answer."),
                }
            }
        };
        let about = timeout(WAIT, about)
            .await
            .context("OpenCode didn't answer.");
        match about.flatten() {
            Ok(about) => Self::new(Some(process), http, &about),
            Err(error) => {
                process.end().await;
                Err(error)
            }
        }
    }
}

impl Visitor for Server {
    type Host = Host;

    async fn come(host: &Host) -> Result<Self> {
        match host.find().await? {
            Some(server) => Ok(server),
            None => Self::alone(host).await,
        }
    }

    fn is_there(&mut self) -> bool {
        self.process.as_mut().is_none_or(Process::is_running)
    }

    fn leave(self) {
        if let Some(process) = self.process {
            tokio::spawn(process.end());
        }
    }
}

/// Where to send requests.
#[derive(Clone)]
pub struct Http {
    client: Client,
    address: String,
    password: String,
}

impl Http {
    /// OpenCode knows only this one.
    const USER: &str = NAME;

    fn new(address: &str, password: String) -> Result<Self> {
        Ok(Self {
            // It's on this computer, so nothing in between could reach it.
            client: Client::builder().no_proxy().build()?,
            address: address.trim_end_matches('/').to_owned(),
            password,
        })
    }

    /// What the server says about itself, or why it doesn't. `None` if nobody is there.
    async fn about(&self) -> Option<Result<Value, StatusCode>> {
        let answer = self.request(Method::GET, "/api/info").send();
        let answer = timeout(PATIENCE, answer).await.ok()?.ok()?;
        if !answer.status().is_success() {
            return Some(Err(answer.status()));
        }
        let about = serde_json::from_slice(&answer.bytes().await.ok()?);
        Some(Ok(about.unwrap_or_default()))
    }

    pub async fn get(&self, path: &str) -> Result<Value, Refusal> {
        let request = self.request(Method::GET, path);
        Ok(Self::data(Self::ask(request).await?))
    }

    /// What there is in a folder.
    pub async fn look(&self, path: &str, folder: &Path) -> Result<Value, Refusal> {
        let request = self.request(Method::GET, path);
        let request = request.query(&[("location[directory]", folder)]);
        Ok(Self::data(Self::ask(request).await?))
    }

    /// The end of what a command wrote.
    pub async fn output(&self, shell: &str, folder: &Path) -> Option<String> {
        let page = |from: u64, most: usize| {
            format!("/api/shell/{shell}/output?cursor={from}&limit={most}")
        };
        let size = self.look(&page(0, 1), folder).await.ok()?["size"].as_u64()?;
        let from = size.saturating_sub(output::MOST as u64);
        let end = self.look(&page(from, output::MOST), folder).await.ok()?;
        Some(output::plain(end["output"].as_str()?, from > 0))
    }

    /// Until it has looked around in a folder, it doesn't know what there is, and says so too.
    pub async fn settle(&self, folder: &Path) {
        let settles = async {
            while let Ok(plugins) = self.look("/api/plugin", folder).await {
                if list(&plugins).next().is_some() {
                    return;
                }
                sleep(AGAIN).await;
            }
        };
        let _ = timeout(PATIENCE, settles).await;
    }

    pub async fn post(&self, path: &str, body: Value) -> Result<Value, Refusal> {
        let request = self.request(Method::POST, path).json(&body);
        Ok(Self::data(Self::ask(request).await?))
    }

    pub async fn change(&self, session: &str, body: Value) -> Result<Value, Refusal> {
        let path = format!("/api/session/{session}");
        Self::ask(self.request(Method::PATCH, &path).json(&body)).await
    }

    pub async fn put(&self, path: &str, body: Value) -> Result<Value, Refusal> {
        Self::ask(self.request(Method::PUT, path).json(&body)).await
    }

    pub async fn delete(&self, path: &str) -> Result<Value, Refusal> {
        Self::ask(self.request(Method::DELETE, path)).await
    }

    /// A copy of a session, as it is now. With `until`, it ends before that message.
    pub async fn copy(&self, session: &str, until: Option<&str>) -> Result<Value, Refusal> {
        let path = format!("/api/session/{session}/fork");
        let until = until.map_or_else(|| json!({}), |message| json!({ "before": message }));
        self.post(&path, until).await
    }

    /// The newest messages of a session, the newest first, and whether those are all.
    pub async fn newest(&self, session: &str, most: usize) -> Result<(Vec<Value>, bool), Refusal> {
        let path = format!("/api/session/{session}/message");
        let mut messages = Vec::new();
        let mut cursor = Value::Null;
        while messages.len() < most {
            let limit = (most - messages.len()).min(PAGE);
            // Where to go on already says in which order.
            let from = match cursor.as_str() {
                Some(cursor) => ("cursor", cursor),
                None => ("order", "desc"),
            };
            let request = self.request(Method::GET, &path);
            let request = request.query(&[("limit", &*limit.to_string()), from]);
            let mut page = Self::ask(request).await?;
            let some = page["data"].as_array_mut().map(mem::take);
            let some = some.unwrap_or_default();
            let is_last = some.len() < limit;
            messages.extend(some);
            if is_last {
                return Ok((messages, true));
            }
            cursor = page["cursor"]["next"].take();
        }
        Ok((messages, false))
    }

    /// Most answers have what they are about in here.
    fn data(mut answer: Value) -> Value {
        match answer.get_mut("data") {
            Some(data) => data.take(),
            None => answer,
        }
    }

    async fn ask(request: RequestBuilder) -> Result<Value, Refusal> {
        let answer = request.send().await?;
        let status = answer.status();
        let body: Value = serde_json::from_slice(&answer.bytes().await?).unwrap_or_default();
        if status.is_success() {
            return Ok(body);
        }
        Err(Refusal {
            names: [&body["_tag"], &body["kind"]].map(text),
            is_silence: false,
            message: match body["message"].as_str() {
                Some(reason) => reason.to_owned(),
                None => format!("OpenCode answered with {status}."),
            },
        })
    }

    /// Everything that happens from now on, in all sessions.
    pub async fn events(&self) -> Result<UnboundedReceiver<Value>> {
        let request = self.request(Method::GET, "/api/event").send();
        let mut answer = request.await?.error_for_status()?;
        let (send, events) = unbounded_channel();
        tokio::spawn(async move {
            let mut line = Vec::new();
            while let Ok(Some(chunk)) = answer.chunk().await {
                for part in chunk.split_inclusive(|byte| *byte == b'\n') {
                    line.extend_from_slice(part);
                    if !line.ends_with(b"\n") {
                        continue;
                    }
                    let event = line.strip_prefix(b"data: ");
                    let event = event.and_then(|event| serde_json::from_slice(event).ok());
                    if event.is_some_and(|event| send.send(event).is_err()) {
                        return;
                    }
                    line.clear();
                }
            }
        });
        Ok(events)
    }

    fn request(&self, method: Method, path: &str) -> RequestBuilder {
        let request = self
            .client
            .request(method, format!("{}{path}", self.address));
        request.basic_auth(Self::USER, Some(&self.password))
    }
}

/// It tells no more messages than this at once.
const PAGE: usize = 200;

/// Why it didn't do something.
#[derive(Debug)]
pub struct Refusal {
    /// OpenCode's own names for that.
    names: [String; 2],
    /// Whether nobody was there to answer.
    pub is_silence: bool,
    pub message: String,
}

impl Refusal {
    /// Whether it no longer has the session.
    pub fn is_lost(&self) -> bool {
        self.names[0] == "SessionNotFoundError"
    }

    /// Whether it has no such command.
    pub fn is_no_command(&self) -> bool {
        self.names[0] == "CommandNotFoundError"
    }

    /// Whether nothing was said yet that it could copy.
    pub fn is_empty(&self) -> bool {
        self.names[1] == "empty_session"
    }
}

impl fmt::Display for Refusal {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(&self.message)
    }
}

impl std::error::Error for Refusal {}

impl From<reqwest::Error> for Refusal {
    fn from(error: reqwest::Error) -> Self {
        Self {
            names: Default::default(),
            is_silence: true,
            message: error.to_string(),
        }
    }
}
