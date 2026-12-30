//! The connection to a `codex app-server`. That's what OpenAI's own apps talk to: requests and
//! answers as in JSON-RPC, one per line, in both directions.

use std::{
    env,
    path::{Path, PathBuf},
    time::Duration,
};

use anyhow::{Context, Result, anyhow};
use serde_json::{Value, json};
use tokio::{process::Command, time::timeout};

use super::text;
use crate::working::agents::{process::Process, visits::Visitor};

/// How long an answer may take that someone waits for.
const WAIT: Duration = Duration::from_secs(20);

/// Says where a Codex keeps everything, if the user or an app decided that.
pub const HOME: &str = "CODEX_HOME";

/// Which Codex to start.
#[derive(Clone)]
pub struct Host {
    /// A path, or a name to look up in `PATH` and the usual folders.
    pub program: PathBuf,
    /// The folder where it keeps everything.
    pub home: PathBuf,
}

impl Host {
    /// The program itself, with nothing to do yet.
    pub fn itself(&self) -> Command {
        let mut command = Command::new(&self.program);
        if self.home != usual_home() {
            command.env(HOME, &self.home);
        }
        command
    }
}

/// The home of the one that the user runs in a terminal.
pub fn usual_home() -> PathBuf {
    let home = env::var_os(HOME).map(PathBuf::from);
    home.unwrap_or_else(|| env::home_dir().unwrap_or_default().join(".codex"))
}

pub struct Server {
    pub process: Process,
    /// How many requests it got.
    requests: u64,
}

impl Server {
    pub fn start(host: &Host, folder: &Path) -> Result<Self> {
        let mut command = host.itself();
        command.arg("app-server").current_dir(folder);
        Ok(Self {
            process: Process::start(command)?,
            requests: 0,
        })
    }

    /// Start one only to look something up. Nothing runs in it.
    pub async fn visit(host: &Host) -> Result<Self> {
        let mut server = Self::start(host, &env::home_dir().unwrap_or_default())?;
        server.greet().await?;
        Ok(server)
    }

    /// Say who's there. It wants to know that before anything else. Returns its version.
    pub async fn greet(&mut self) -> Result<String> {
        let version = env!("CARGO_PKG_VERSION");
        let greeting = json!({
            "clientInfo": { "name": "starfen", "title": "Starfen", "version": version },
            "capabilities": {
                "experimentalApi": true,
                "requestAttestation": false,
                "optOutNotificationMethods": [
                    "thread/settings/updated",
                    "turn/diff/updated",
                ],
            },
        });
        let answer = self.ask("initialize", greeting).await?;
        self.process.tell(json!({ "method": "initialized" }));
        // Such as `starfen/0.173.0 (Mac OS 26.5.2; arm64)`.
        let version = answer["userAgent"].as_str().unwrap_or_default();
        let version = version.split(['/', ' ']).nth(1).unwrap_or_default();
        Ok(version.to_owned())
    }

    /// Ask something, and wait for the answer. Anything else it says until then is lost.
    pub async fn ask(&mut self, method: &str, params: Value) -> Result<Value> {
        let id = self.request(method, params);
        let answer = async {
            while let Some(message) = self.process.hear().await {
                if message["method"].is_null() && message["id"] == id {
                    return result(message).map_err(|error| anyhow!(error));
                }
                if !message["method"].is_null() && !message["id"].is_null() {
                    self.refuse(&message["id"]);
                }
            }
            Err(anyhow!("Codex stopped unexpectedly."))
        };
        let answer = timeout(WAIT, answer).await;
        answer.context("Codex didn't answer.")?
    }

    /// Ask something, and go on. Returns the ID that the answer will have.
    pub fn request(&mut self, method: &str, params: Value) -> u64 {
        self.requests += 1;
        let request = json!({ "id": self.requests, "method": method, "params": params });
        self.process.tell(request);
        self.requests
    }

    /// There's nothing more to ask. It leaves by itself, so nobody has to wait for that.
    pub fn leave(self) {
        tokio::spawn(self.process.end());
    }

    /// Answer one of its own requests.
    pub fn answer(&self, id: &Value, result: Value) {
        self.process.tell(json!({ "id": id, "result": result }));
    }

    /// Without any answer, it would wait forever.
    pub fn refuse(&self, id: &Value) {
        let error = json!({ "code": -32601, "message": "Starfen doesn't support this." });
        self.process.tell(json!({ "id": id, "error": error }));
    }
}

impl Visitor for Server {
    type Host = Host;

    async fn come(host: &Host) -> Result<Self> {
        Self::visit(host).await
    }

    fn is_there(&mut self) -> bool {
        self.process.is_running()
    }

    fn leave(self) {
        Self::leave(self);
    }
}

/// What's in an answer, or why it couldn't do it.
pub fn result(mut answer: Value) -> Result<Value, String> {
    match answer.get("error") {
        None => Ok(answer["result"].take()),
        Some(error) => Err(text(&error["message"])),
    }
}
