//! Codex, through the `codex` the user installed and signed in to; Starfen never sees that login.
//! One `codex app-server` runs per conversation. There, a conversation is a thread.

mod history;
mod info;
mod message;
mod reader;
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
use server::Server;
use talk::talk;

static ABOUT: About = About {
    id: "codex",
    owned_by: "openai",
    name: "Codex",
    instructions: "AGENTS.md",
    resume: "codex resume",
    permissions: &[
        Mode::new(
            Permissions::ApprovalRequired,
            "It asks before it changes a file, or runs a command that does more than look.",
        ),
        Mode::new(
            Permissions::Plan,
            "It only looks around, and shows you a plan before it changes anything.",
        ),
        Mode::new(
            Permissions::AutoAcceptEdits,
            "It changes files and runs commands by itself, but only in its folders, and without \
             the internet. It asks before it does more.",
        ),
        Mode::new(
            Permissions::Auto,
            "The same, but when it wants to do more, another model decides instead of you.",
        ),
        Mode::new(
            Permissions::FullAccess,
            "It never asks. Use this only where nothing can break.",
        ),
    ],
};

pub struct Codex {
    program: PathBuf,
}

impl Codex {
    /// The one the user runs in a terminal.
    pub fn installed() -> Self {
        Self::new("codex")
    }

    /// `program` is a path, or a name to look up in `PATH` and the usual folders.
    pub fn new(program: impl Into<PathBuf>) -> Self {
        Self {
            program: program.into(),
        }
    }
}

impl Agent for Codex {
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
        let server = Server::start(&self.program, &setup.workspace)?;
        let (running, report, commands) = Running::new();
        tokio::spawn(talk(self.program.clone(), server, setup, commands, report));
        Ok(running)
    }

    fn models(&self) -> BoxFuture<'_, Result<Vec<Model>>> {
        Box::pin(info::ask_models(&self.program))
    }

    fn secrets(&self) -> Vec<PathBuf> {
        let files = env::var_os("CODEX_HOME").map(PathBuf::from);
        let default = || env::home_dir().unwrap_or_default().join(".codex");
        vec![files.unwrap_or_else(default).join("auth.json")]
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
