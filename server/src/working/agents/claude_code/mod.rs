//! Claude Code, through the `claude` the user installed and signed in to; Starfen never sees that
//! login. One runs per conversation, speaking JSON Lines as Anthropic's Agent SDK does.

mod behind;
mod elsewhere;
mod history;
mod info;
mod reader;
mod talk;
mod tools;

use std::{
    collections::HashSet,
    env,
    path::PathBuf,
    sync::{Arc, Mutex, PoisonError},
};

use anyhow::{Context, Result};
use futures_util::future::BoxFuture;
use serde_json::Value;
use tokio::task::spawn_blocking;

use super::{
    process::{self, Process},
    programs::Programs,
};
use crate::{
    objects::Item,
    store::{Listing, Page},
    working::agent::{
        About, Agent, Elsewhere, Helped, Known, Message, Mode, Model, Notes, Past, Permissions,
        Quota, Running, Setup,
    },
};
use elsewhere::Looks;
use history::Readings;
use talk::talk;

static ABOUT: About = About {
    id: "claude-code",
    owned_by: "anthropic",
    name: "Claude Code",
    instructions: "CLAUDE.md",
    resume: "claude --resume",
    sign_in: "claude auth login",
    site: "https://claude.com/product/claude-code",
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
    changes_at_once: true,
};

/// What it calls each of the permissions.
const MODES: [(Permissions, &str); 5] = [
    (Permissions::Plan, "plan"),
    (Permissions::ApprovalRequired, "default"),
    (Permissions::AutoAcceptEdits, "acceptEdits"),
    (Permissions::Auto, "auto"),
    (Permissions::FullAccess, "bypassPermissions"),
];

/// Says where it keeps its files, if that's not the usual place.
const FILES: &str = "CLAUDE_CONFIG_DIR";

/// Where the one keeps them that the user runs in a terminal.
fn usual_files() -> PathBuf {
    let files = env::var_os(FILES).map(PathBuf::from);
    files.unwrap_or_else(|| env::home_dir().unwrap_or_default().join(".claude"))
}

pub struct ClaudeCode {
    program: PathBuf,
    files: PathBuf,
    looks: Arc<Mutex<Looks>>,
    readings: Readings,
    /// To find out where one runs that Starfen didn't start.
    programs: Arc<Programs>,
    /// The processes that Starfen started.
    ours: Arc<Mutex<HashSet<u32>>>,
}

impl ClaudeCode {
    /// The one the user runs in a terminal.
    pub fn installed(programs: Arc<Programs>) -> Self {
        Self::new("claude", usual_files(), programs)
    }

    /// `program` is a path, or a name to look up in `PATH` and the usual folders. `files` is the
    /// folder where it keeps its files.
    pub fn new(
        program: impl Into<PathBuf>,
        files: impl Into<PathBuf>,
        programs: Arc<Programs>,
    ) -> Self {
        Self {
            program: program.into(),
            files: files.into(),
            looks: Arc::default(),
            readings: Readings::default(),
            programs,
            ours: Arc::default(),
        }
    }

    /// The program itself, with nothing to do yet.
    fn itself(&self) -> tokio::process::Command {
        let mut command = tokio::process::Command::new(&self.program);
        // Started from inside Claude Code? Then don't pass on what belongs to that session.
        if env::var_os("CLAUDECODE").is_some() {
            for (name, _) in env::vars_os() {
                let name = name.to_string_lossy();
                if name.starts_with("CLAUDE") && name != FILES {
                    command.env_remove(&*name);
                }
            }
        }
        if self.files != usual_files() {
            command.env(FILES, &self.files);
        }
        command
    }

    /// How it always runs in a conversation, whatever that's for.
    fn program(&self) -> tokio::process::Command {
        let mut command = self.itself();
        command
            .args(["-p", "--verbose", "--include-partial-messages"])
            .args(["--input-format", "stream-json"])
            .args(["--output-format", "stream-json"])
            .args(["--permission-prompt-tool", "stdio"]);
        command
    }

    /// `goes_on` says whether someone is at it there right now.
    fn read_page(
        &self,
        session: String,
        page: Page,
        goes_on: bool,
    ) -> BoxFuture<'_, Result<Option<Listing<Item>>>> {
        let (files, readings) = (self.files.clone(), self.readings.clone());
        let read = move || readings.page(&files, &session, &page, goes_on);
        let read = spawn_blocking(read);
        Box::pin(async { read.await.context("reading the session stopped")? })
    }

    /// Start one only to look something up.
    fn visit(&self) -> Result<Process> {
        let mut command = self.program();
        command
            // Only for an answer, the user's hooks and MCP servers don't have to run.
            .env("CLAUDE_CODE_SAFE_MODE", "1")
            .current_dir(env::home_dir().unwrap_or_default());
        Process::start(command)
    }

    fn command(&self, setup: &Setup) -> Result<tokio::process::Command> {
        let mut command = self.program();
        command
            .args(["--permission-mode", mode(setup.permissions)])
            // Without this, it would take full access only when it starts.
            .arg("--allow-dangerously-skip-permissions")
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

    fn is_signed_in(&self) -> BoxFuture<'_, Option<bool>> {
        let mut command = self.itself();
        command.args(["auth", "status"]);
        Box::pin(process::says_yes(command))
    }

    /// What the user told it for everything is in `CLAUDE.md` and in `rules`. What it learns, it
    /// writes down by itself, for each project.
    fn notes(&self) -> Vec<Notes> {
        let told = [self.files.join("CLAUDE.md")];
        let told = told
            .into_iter()
            .chain(Notes::in_folder(&self.files.join("rules")));
        let projects = history::notes(&self.files);
        [
            Notes::new(Known::Instructions, told),
            Notes::new(Known::Projects, projects),
        ]
        .into_iter()
        .flatten()
        .collect()
    }

    fn start(&self, setup: Setup) -> Result<Running> {
        let process = Process::start(self.command(&setup)?)?;
        let mut ours = self.ours.lock().unwrap_or_else(PoisonError::into_inner);
        ours.extend(process.id());
        let (running, report, commands) = Running::new();
        tokio::spawn(talk(process, commands, report, setup.permissions));
        Ok(running)
    }

    fn models(&self) -> BoxFuture<'_, Result<Vec<Model>>> {
        Box::pin(async { info::ask_models(self.visit()?).await })
    }

    fn quota(&self) -> BoxFuture<'_, Result<Quota>> {
        Box::pin(async { info::ask_quota(self.visit()?).await })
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
        let read = move || history::read(&files, &session, until.as_deref());
        let read = spawn_blocking(read);
        Box::pin(async { read.await.context("reading the history stopped")? })
    }

    fn page(&self, session: String, page: Page) -> BoxFuture<'_, Result<Option<Listing<Item>>>> {
        self.read_page(session, page, false)
    }

    fn so_far(&self, session: String, page: Page) -> BoxFuture<'_, Result<Option<Listing<Item>>>> {
        self.read_page(session, page, true)
    }

    fn elsewhere(&self) -> BoxFuture<'_, Vec<Elsewhere>> {
        let (files, looks) = (self.files.clone(), self.looks.clone());
        let programs = self.programs.clone();
        let ours = self
            .ours
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone();
        let look = spawn_blocking(move || {
            let mut looks = looks.lock().unwrap_or_else(PoisonError::into_inner);
            looks.look(&files, &ours, &programs)
        });
        Box::pin(async { look.await.unwrap_or_default() })
    }

    fn forget_failed(&self, session: &str, task: &str) -> bool {
        let mut looks = self.looks.lock().unwrap_or_else(PoisonError::into_inner);
        looks.forget_failed(session, task)
    }

    fn helped(&self, session: String, helper: String) -> BoxFuture<'_, Result<Option<Helped>>> {
        let files = self.files.clone();
        let read = spawn_blocking(move || behind::helped(&files, &session, &helper));
        Box::pin(async { read.await? })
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
