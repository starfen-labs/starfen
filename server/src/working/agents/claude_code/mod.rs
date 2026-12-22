//! Claude Code, through the `claude` the user installed and signed in to; Starfen never sees that
//! login. One runs per conversation, speaking JSON Lines as Anthropic's Agent SDK does.

mod history;
mod info;
mod reader;
mod talk;
mod tools;

use std::{env, path::PathBuf};

use anyhow::{Context, Result};
use futures_util::future::BoxFuture;
use serde_json::Value;
use tokio::task::spawn_blocking;

use super::process::{self, Process};
use crate::{
    objects::Item,
    working::agent::{About, Agent, Message, Mode, Model, Past, Permissions, Running, Setup},
};
use talk::talk;

static ABOUT: About = About {
    id: "claude-code",
    owned_by: "anthropic",
    name: "Claude Code",
    instructions: "CLAUDE.md",
    resume: "claude --resume",
    permissions: &[
        Mode::new(
            Permissions::ApprovalRequired,
            "It asks before it changes a file or runs a command.",
        ),
        Mode::new(
            Permissions::Plan,
            "It only looks around, and shows you a plan before it changes anything.",
        ),
        Mode::new(
            Permissions::AutoAcceptEdits,
            "It changes files by itself, and asks before it runs a command.",
        ),
        Mode::new(Permissions::Auto, "It decides by itself when to ask."),
        Mode::new(
            Permissions::FullAccess,
            "It never asks. Use this only where nothing can break.",
        ),
    ],
};

/// What it calls each of the permissions.
const MODES: [(Permissions, &str); 5] = [
    (Permissions::Plan, "plan"),
    (Permissions::ApprovalRequired, "default"),
    (Permissions::AutoAcceptEdits, "acceptEdits"),
    (Permissions::Auto, "auto"),
    (Permissions::FullAccess, "bypassPermissions"),
];

pub struct ClaudeCode {
    program: PathBuf,
    files: PathBuf,
}

impl ClaudeCode {
    /// The one the user runs in a terminal.
    pub fn installed() -> Self {
        let files = env::var_os("CLAUDE_CONFIG_DIR").map(PathBuf::from);
        let default = || env::home_dir().unwrap_or_default().join(".claude");
        Self::new("claude", files.unwrap_or_else(default))
    }

    /// `program` is a path, or a name to look up in `PATH` and the usual folders. `files` is the
    /// folder where it keeps its files.
    pub fn new(program: impl Into<PathBuf>, files: impl Into<PathBuf>) -> Self {
        Self {
            program: program.into(),
            files: files.into(),
        }
    }

    /// How it always runs, whatever it's for.
    fn program(&self) -> tokio::process::Command {
        let mut command = tokio::process::Command::new(&self.program);
        // Started from inside Claude Code? Then don't pass on what belongs to that session.
        if env::var_os("CLAUDECODE").is_some() {
            for (name, _) in env::vars_os() {
                let name = name.to_string_lossy();
                if name.starts_with("CLAUDE") && name != "CLAUDE_CONFIG_DIR" {
                    command.env_remove(&*name);
                }
            }
        }
        command
            .args(["-p", "--verbose", "--include-partial-messages"])
            .args(["--input-format", "stream-json"])
            .args(["--output-format", "stream-json"])
            .args(["--permission-prompt-tool", "stdio"]);
        command
    }

    fn command(&self, setup: &Setup) -> Result<tokio::process::Command> {
        let mut command = self.program();
        command
            .args(["--permission-mode", mode(setup.permissions)])
            // It keeps a copy of each file before it changes it, as it does in a terminal.
            .env("CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING", "true")
            .current_dir(&setup.workspace);
        if let Some(model) = &setup.model {
            command.arg(format!("--model={model}"));
        }
        if let Some(effort) = &setup.effort {
            command.arg(format!("--effort={effort}"));
        }
        for folder in &setup.folders {
            command.arg(format!("--add-dir={}", folder.display()));
        }
        let Some(session) = &setup.session else {
            return Ok(command);
        };
        if let Some(message) = &setup.rewind {
            match history::before(&self.files, session, message)? {
                Some(last) => command.arg(format!("--resume-session-at={last}")),
                // Nothing is left, so it starts over.
                None => return Ok(command),
            };
        }
        command.arg(format!("--resume={session}"));
        if setup.fork {
            command.arg("--fork-session");
            let title = setup.title.iter();
            command.args(title.map(|title| format!("--name={title}")));
        }
        Ok(command)
    }
}

impl Agent for ClaudeCode {
    fn about(&self) -> &'static About {
        &ABOUT
    }

    fn is_installed(&self) -> bool {
        process::is_installed(&self.program)
    }

    /// It reads that between two steps. Its commands have to wait until it's done.
    fn hears(&self, message: &Message) -> bool {
        !message.text.starts_with('/')
    }

    fn start(&self, setup: Setup) -> Result<Running> {
        let process = Process::start(self.command(&setup)?)?;
        let (running, report, commands) = Running::new();
        tokio::spawn(talk(process, commands, report));
        Ok(running)
    }

    fn models(&self) -> BoxFuture<'_, Result<Vec<Model>>> {
        Box::pin(async {
            let mut command = self.program();
            command
                // Only for an answer, the user's hooks and MCP servers don't have to run.
                .env("CLAUDE_CODE_SAFE_MODE", "1")
                .current_dir(env::home_dir().unwrap_or_default());
            info::ask_models(Process::start(command)?).await
        })
    }

    // Its files can be long, and reading them must not hold up anything else.

    /// On a Mac, the login is in the keychain. The other file also has the keys of MCP servers.
    fn secrets(&self) -> Vec<PathBuf> {
        vec![
            self.files.join(".credentials.json"),
            self.files.join(".claude.json"),
            self.files.with_file_name(".claude.json"),
        ]
    }

    fn workspaces(&self) -> BoxFuture<'_, Vec<PathBuf>> {
        let files = self.files.clone();
        let read = spawn_blocking(move || history::workspaces(&files));
        Box::pin(async { read.await.unwrap_or_default() })
    }

    fn sessions(&self, workspace: PathBuf) -> BoxFuture<'_, Vec<Past>> {
        let files = self.files.clone();
        let read = spawn_blocking(move || history::sessions(&files, &workspace));
        Box::pin(async { read.await.unwrap_or_default() })
    }

    fn history(&self, session: String, until: Option<String>) -> BoxFuture<'_, Result<Vec<Item>>> {
        let files = self.files.clone();
        let read = spawn_blocking(move || history::read(&files, &session, until.as_deref()));
        Box::pin(async { read.await.context("reading the history stopped")? })
    }
}

fn mode(permissions: Permissions) -> &'static str {
    let mode = MODES.iter().find(|(known, _)| *known == permissions);
    mode.expect("every one is listed").1
}

fn permissions(mode: &str) -> Option<Permissions> {
    let known = MODES.iter().find(|(_, name)| *name == mode);
    known.map(|(permissions, _)| *permissions)
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().to_owned()
}
