//! The connection to an `opencode serve`: requests over HTTP, and an answer that never ends, with
//! everything that happens.

use std::{env, error::Error, fmt, net::TcpListener, path::Path, time::Duration};

use anyhow::{Result, bail};
use reqwest::{Client, Method, RequestBuilder};
use serde_json::{Value, json};
use tokio::{
    process::Command,
    sync::mpsc::{UnboundedReceiver, unbounded_channel},
    time::timeout,
};

use super::{rules, text};
use crate::{random::random_hex, working::agents::process::Process};

/// How long something may take that someone waits for.
pub const WAIT: Duration = Duration::from_secs(20);

/// How often to try to start it. Two that start at the same time can be in each other's way.
const TRIES: usize = 3;

/// By itself, it wouldn't notice that Starfen is gone. So something next to it waits for the end of
/// its input, and then ends it, with everything that it started.
const SCRIPT: &str =
    r#"exec 3<&0; { cat; kill 0; } <&3 >/dev/null 2>&1 & exec "$@" 3<&- </dev/null"#;

pub struct Server {
    pub process: Process,
    pub http: Http,
}

impl Server {
    /// Returns once it listens.
    pub async fn start(program: &Path, folder: &Path) -> Result<Self> {
        let mut complaint = String::new();
        for _ in 0..TRIES {
            let password = random_hex::<16>();
            // If it chose one itself, it would begin with the one that the user may need.
            let port = TcpListener::bind("127.0.0.1:0")?.local_addr()?.port();
            let mut command = Command::new("sh");
            command
                .args(["-c", SCRIPT, "opencode"])
                .arg(program)
                .args(["serve", "--hostname=127.0.0.1", &format!("--port={port}")])
                .env("OPENCODE_SERVER_USERNAME", Http::USER)
                .env("OPENCODE_SERVER_PASSWORD", &password)
                // This goes on top of the user's own settings, and leaves them as they are.
                .env("OPENCODE_CONFIG_CONTENT", rules::settings().to_string())
                // It writes down its plans, and then asks whether they are good.
                .env("OPENCODE_EXPERIMENTAL_PLAN_MODE", "1")
                .env("OPENCODE_DISABLE_AUTOUPDATE", "1")
                .current_dir(folder);
            let mut process = Process::start(command)?;
            let listens = async {
                while let Some(line) = process.line().await {
                    if line.contains("listening on") {
                        return true;
                    }
                }
                false
            };
            if timeout(WAIT, listens).await == Ok(true) {
                let http = Http::new(port, password)?;
                return Ok(Self { process, http });
            }
            complaint = process.end().await;
        }
        bail!("OpenCode didn't start. {complaint}")
    }

    /// Start one only to look something up. Nothing runs in it.
    pub async fn visit(program: &Path) -> Result<Self> {
        Self::start(program, &env::home_dir().unwrap_or_default()).await
    }

    /// There's nothing more to ask. It leaves by itself, so nobody has to wait for that.
    pub fn leave(self) {
        tokio::spawn(self.process.end());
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
    const USER: &str = "starfen";

    fn new(port: u16, password: String) -> Result<Self> {
        Ok(Self {
            // It's on this computer, so nothing in between could reach it.
            client: Client::builder().no_proxy().build()?,
            address: format!("http://127.0.0.1:{port}"),
            password,
        })
    }

    pub async fn get(&self, path: &str) -> Result<Value, Refusal> {
        self.ask(Method::GET, path, Value::Null).await
    }

    pub async fn post(&self, path: &str, body: Value) -> Result<Value, Refusal> {
        self.ask(Method::POST, path, body).await
    }

    pub async fn rename(&self, session: &str, title: &str) -> Result<Value, Refusal> {
        let path = format!("/session/{session}");
        self.ask(Method::PATCH, &path, json!({ "title": title }))
            .await
    }

    pub async fn delete(&self, session: &str) -> Result<Value, Refusal> {
        let path = format!("/session/{session}");
        self.ask(Method::DELETE, &path, Value::Null).await
    }

    /// A copy of a session, as it is now. With `until`, it ends before that message.
    pub async fn copy(&self, session: &str, until: Option<&str>) -> Result<String, Refusal> {
        let until = match until {
            Some(message) => json!({ "messageID": message }),
            None => json!({}),
        };
        let path = format!("/session/{session}/fork");
        let copy = self.post(&path, until).await?;
        Ok(text(&copy["id"]))
    }

    async fn ask(&self, method: Method, path: &str, body: Value) -> Result<Value, Refusal> {
        let mut request = self.request(method, path);
        if !body.is_null() {
            request = request.json(&body);
        }
        let answer = request.send().await?;
        let status = answer.status();
        let body: Value = serde_json::from_slice(&answer.bytes().await?).unwrap_or_default();
        if status.is_success() {
            return Ok(body);
        }
        let reasons = [&body["data"]["message"], &body["message"], &body["error"]];
        let reason = reasons.iter().find_map(|reason| reason.as_str());
        Err(Refusal(match reason {
            Some(reason) => reason.to_owned(),
            None => format!("OpenCode answered with {status}."),
        }))
    }

    /// Everything that happens from now on.
    pub async fn events(&self) -> Result<UnboundedReceiver<Value>> {
        let request = self.request(Method::GET, "/event").send();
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

/// Why it didn't do something.
#[derive(Debug)]
pub struct Refusal(pub String);

impl Refusal {
    /// Whether it no longer has the session.
    pub fn is_lost(&self) -> bool {
        self.0.starts_with("Session not found")
    }
}

impl fmt::Display for Refusal {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        formatter.write_str(&self.0)
    }
}

impl Error for Refusal {}

impl From<reqwest::Error> for Refusal {
    fn from(error: reqwest::Error) -> Self {
        Self(error.to_string())
    }
}
