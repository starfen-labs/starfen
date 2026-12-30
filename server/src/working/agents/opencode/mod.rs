//! OpenCode 2, through the `opencode` the user installed and set up; Starfen takes no model keys from
//! it. A conversation is a session there, in the same server that it uses in a terminal.

mod elsewhere;
mod history;
mod info;
mod message;
mod reader;
mod rules;
mod server;
mod session;
mod talk;
mod tools;
mod undo;

use std::{env, path::PathBuf, sync::Arc};

use anyhow::Result;
use futures_util::future::BoxFuture;
use serde_json::Value;
use tokio::sync::Mutex;

use super::{process, programs::Programs, visits::Visits};
use crate::{
    objects::Item,
    store::{Listing, Page},
    working::agent::{
        About, Agent, Elsewhere, Helped, Known, Message, Mode, Model, Notes, Past, Permissions,
        Running, Setup,
    },
};
use elsewhere::Looks;
use history::Sessions;
use server::{Host, PLACE, Server};
use talk::talk;

/// What its program is called, and the folder where it keeps everything.
const NAME: &str = "opencode";

/// Say where that folder is, and the ones with its settings and with what runs, if they aren't in the
/// usual place.
const DATA: &str = "XDG_DATA_HOME";
const SETTINGS: &str = "XDG_CONFIG_HOME";
const STATE: &str = "XDG_STATE_HOME";

static ABOUT: About = About {
    id: "opencode",
    owned_by: "anomaly",
    name: "OpenCode",
    instructions: "AGENTS.md",
    resume: "opencode --session",
    sign_in: "opencode auth login",
    site: "https://opencode.ai",
    permissions: &[
        Mode::new(
            Permissions::ApprovalRequired,
            "It asks before it changes a file, runs a command, or opens a page.",
        ),
        Mode::new(
            Permissions::Plan,
            "It only looks around, and makes a plan with you. It changes nothing until you choose \
             another way.",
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
    changes_at_once: true,
};

pub struct OpenCode {
    host: Host,
    /// The folder where it keeps everything, and the one with its settings.
    data: PathBuf,
    settings: PathBuf,
    /// To look up what was said and where.
    visits: Visits<Server>,
    past: Sessions,
    looks: Mutex<Looks>,
    /// To find those that Starfen didn't start.
    programs: Arc<Programs>,
}

impl OpenCode {
    /// The one the user runs in a terminal.
    pub fn installed(programs: Arc<Programs>) -> Self {
        let folder = |variable: &str, usual: &str| {
            let named = env::var_os(variable).map(PathBuf::from);
            let usual = || env::home_dir().unwrap_or_default().join(usual);
            named.unwrap_or_else(usual).join(NAME)
        };
        let (data, settings) = (folder(DATA, ".local/share"), folder(SETTINGS, ".config"));
        let mut opencode = Self::new(
            NAME,
            data,
            settings,
            folder(STATE, ".local/state"),
            programs,
        );
        // Who started Starfen in a terminal gave it everything that they have there.
        if env::var_os("TERM").is_none() {
            opencode.host.shell = env::var_os("SHELL");
        }
        opencode
    }

    /// `program` is a path, or a name to look up in `PATH` and the usual folders. It keeps
    /// everything in `data`, what the user decided in `settings`, and what runs in `state`.
    pub fn new(
        program: impl Into<PathBuf>,
        data: impl Into<PathBuf>,
        settings: impl Into<PathBuf>,
        state: impl Into<PathBuf>,
        programs: Arc<Programs>,
    ) -> Self {
        let host = Host {
            program: program.into(),
            state: state.into(),
            shell: None,
        };
        Self {
            visits: Visits::new(host.clone()),
            past: Sessions::default(),
            host,
            data: data.into(),
            settings: settings.into(),
            looks: Mutex::default(),
            programs,
        }
    }
}

impl Agent for OpenCode {
    fn about(&self) -> &'static About {
        &ABOUT
    }

    fn is_installed(&self) -> bool {
        process::is_installed(&self.host.program)
    }

    /// It takes that in between two steps. Commands have to wait until it's done.
    fn hears(&self, message: &Message) -> bool {
        !message.text.starts_with('/')
    }

    /// It has no login of its own. Someone has to be there who runs a model for it.
    fn is_signed_in(&self) -> BoxFuture<'_, Option<bool>> {
        Box::pin(async {
            let models = info::ask_models(&self.visits).await.ok()?;
            Some(!models.is_empty())
        })
    }

    fn notes(&self) -> Vec<Notes> {
        let told = [self.settings.join(ABOUT.instructions)];
        Notes::new(Known::Instructions, told).into_iter().collect()
    }

    fn start(&self, setup: Setup) -> Result<Running> {
        let (running, report, commands) = Running::new();
        tokio::spawn(talk(self.host.clone(), setup, commands, report));
        Ok(running)
    }

    fn models(&self) -> BoxFuture<'_, Result<Vec<Model>>> {
        Box::pin(info::ask_models(&self.visits))
    }

    fn secrets(&self) -> Vec<PathBuf> {
        // The first two are from OpenCode 1. By now, the logins are with the sessions, and whoever
        // has the password of its server can use them too.
        let logins = [
            "auth.json",
            "mcp-auth.json",
            "opencode.db",
            "opencode.db-wal",
        ];
        let logins = logins.map(|name| self.data.join(name));
        let password = [&self.host.state, &self.settings].map(|folder| folder.join(PLACE));
        logins.into_iter().chain(password).collect()
    }

    fn workspaces(&self) -> BoxFuture<'_, Vec<PathBuf>> {
        Box::pin(async {
            let folders = self.past.workspaces(&self.visits, &self.data).await;
            folders.unwrap_or_default()
        })
    }

    fn sessions(&self, workspace: PathBuf) -> BoxFuture<'_, Vec<Past>> {
        Box::pin(async move {
            let sessions = self.past.of(&self.visits, &self.data, &workspace).await;
            sessions.unwrap_or_default()
        })
    }

    fn history(&self, session: String, until: Option<String>) -> BoxFuture<'_, Result<Vec<Item>>> {
        Box::pin(async move { history::read(&self.visits, &session, until.as_deref()).await })
    }

    fn page(&self, session: String, page: Page) -> BoxFuture<'_, Result<Option<Listing<Item>>>> {
        Box::pin(async move { history::page(&self.visits, &session, &page, false).await })
    }

    fn so_far(&self, session: String, page: Page) -> BoxFuture<'_, Result<Option<Listing<Item>>>> {
        Box::pin(async move { history::page(&self.visits, &session, &page, true).await })
    }

    fn elsewhere(&self) -> BoxFuture<'_, Vec<Elsewhere>> {
        Box::pin(async {
            let mut looks = self.looks.lock().await;
            looks.look(&self.data, &self.visits, &self.programs).await
        })
    }

    fn helped(&self, session: String, helper: String) -> BoxFuture<'_, Result<Option<Helped>>> {
        Box::pin(async move { elsewhere::helped(&self.visits, &session, &helper).await })
    }
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().to_owned()
}

fn list(values: &Value) -> impl Iterator<Item = &Value> {
    values.as_array().into_iter().flatten()
}
