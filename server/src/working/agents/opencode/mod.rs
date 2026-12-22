//! OpenCode, through the `opencode` the user installed and set up; Starfen never sees its model
//! keys. One `opencode serve` runs per conversation. There, a conversation is a session.

mod history;
mod info;
mod message;
mod reader;
mod rules;
mod server;
mod talk;
mod tools;
mod undo;

use std::{env, path::PathBuf};

use anyhow::Result;
use futures_util::future::BoxFuture;
use serde_json::Value;

use super::process;
use crate::{
    objects::Item,
    working::agent::{About, Agent, Message, Mode, Model, Past, Permissions, Running, Setup},
};
use talk::talk;

static ABOUT: About = About {
    id: "opencode",
    owned_by: "anomaly",
    name: "OpenCode",
    instructions: "AGENTS.md",
    resume: "opencode --session",
    permissions: &[
        Mode::new(
            Permissions::ApprovalRequired,
            "It asks before it changes a file, runs a command, or opens a page.",
        ),
        Mode::new(
            Permissions::Plan,
            "It only looks around, and shows you a plan before it changes anything.",
        ),
        Mode::new(
            Permissions::AutoAcceptEdits,
            "It changes files by itself, and asks before it runs a command.",
        ),
        Mode::new(
            Permissions::Auto,
            "As in a terminal: it changes files and runs commands by itself, and asks before it \
             leaves its folders.",
        ),
        Mode::new(
            Permissions::FullAccess,
            "It never asks. Use this only where nothing can break.",
        ),
    ],
};

pub struct OpenCode {
    program: PathBuf,
}

impl OpenCode {
    /// The one the user runs in a terminal.
    pub fn installed() -> Self {
        Self::new("opencode")
    }

    /// `program` is a path, or a name to look up in `PATH` and the usual folders.
    pub fn new(program: impl Into<PathBuf>) -> Self {
        Self {
            program: program.into(),
        }
    }
}

impl Agent for OpenCode {
    fn about(&self) -> &'static About {
        &ABOUT
    }

    fn is_installed(&self) -> bool {
        process::is_installed(&self.program)
    }

    /// It takes that in between two steps. Commands have to wait until it's done.
    fn hears(&self, message: &Message) -> bool {
        !message.text.starts_with('/')
    }

    fn start(&self, setup: Setup) -> Result<Running> {
        let (running, report, commands) = Running::new();
        tokio::spawn(talk(self.program.clone(), setup, commands, report));
        Ok(running)
    }

    fn models(&self) -> BoxFuture<'_, Result<Vec<Model>>> {
        Box::pin(info::ask_models(&self.program))
    }

    fn secrets(&self) -> Vec<PathBuf> {
        let files = env::var_os("XDG_DATA_HOME").map(PathBuf::from);
        let default = || env::home_dir().unwrap_or_default().join(".local/share");
        let files = files.unwrap_or_else(default).join("opencode");
        ["auth.json", "mcp-auth.json"]
            .map(|name| files.join(name))
            .into()
    }

    fn workspaces(&self) -> BoxFuture<'_, Vec<PathBuf>> {
        Box::pin(async { history::workspaces(&self.program).await.unwrap_or_default() })
    }

    fn sessions(&self, workspace: PathBuf) -> BoxFuture<'_, Vec<Past>> {
        Box::pin(async move {
            let sessions = history::sessions(&self.program, &workspace).await;
            sessions.unwrap_or_default()
        })
    }

    fn history(&self, session: String, until: Option<String>) -> BoxFuture<'_, Result<Vec<Item>>> {
        Box::pin(async move { history::read(&self.program, &session, until.as_deref()).await })
    }
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().to_owned()
}

fn list(values: &Value) -> impl Iterator<Item = &Value> {
    values.as_array().into_iter().flatten()
}
