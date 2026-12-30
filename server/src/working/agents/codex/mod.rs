//! Codex, through the `codex` the user installed and signed in to; Starfen never sees that login.
//! One `codex app-server` runs per conversation. There, a conversation is a thread.

mod elsewhere;
mod history;
mod homes;
mod info;
mod message;
mod reader;
mod server;
mod talk;
mod tools;
mod undo;

use std::{
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
};

use anyhow::Result;
use futures_util::future::BoxFuture;
use serde_json::Value;
use tokio::task::spawn_blocking;

use super::{process, programs::Programs};
use crate::{
    objects::Item,
    store::{Listing, Page},
    working::agent::{
        About, Agent, Elsewhere, Helped, Known, Message, Mode, Model, Notes, Past, Permissions,
        Quota, Running, Setup,
    },
};
use elsewhere::Looks;
use homes::Homes;
use server::{Host, Server, usual_home};
use talk::talk;

static ABOUT: About = About {
    id: "codex",
    owned_by: "openai",
    name: "Codex",
    instructions: "AGENTS.md",
    resume: "codex resume",
    sign_in: "codex login",
    site: "https://developers.openai.com/codex",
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
    // It hears of all that only with a turn's start.
    changes_at_once: false,
};

pub struct Codex {
    host: Host,
    homes: Arc<Homes>,
    looks: Arc<Mutex<Looks>>,
    /// To find out where one runs that Starfen didn't start.
    programs: Arc<Programs>,
}

impl Codex {
    /// The one the user runs in a terminal. `folder` is where Starfen keeps things.
    pub fn installed(folder: &Path, programs: Arc<Programs>) -> Self {
        Self::new("codex", usual_home(), folder, programs)
    }

    /// `program` is a path, or a name to look up in `PATH` and the usual folders. `home` is the
    /// folder where it keeps everything.
    pub fn new(
        program: impl Into<PathBuf>,
        home: impl Into<PathBuf>,
        folder: &Path,
        programs: Arc<Programs>,
    ) -> Self {
        let (program, home) = (program.into(), home.into());
        let host = Host { program, home };
        Self {
            homes: Arc::new(Homes::new(host.clone(), folder.join("agents/codex/homes"))),
            host,
            looks: Arc::default(),
            programs,
        }
    }
}

impl Agent for Codex {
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

    fn is_signed_in(&self) -> BoxFuture<'_, Option<bool>> {
        let mut command = self.host.itself();
        command.args(["login", "status"]);
        Box::pin(process::says_yes(command))
    }

    /// What the user told it for everything is in `AGENTS.md`, unless there's one that comes before
    /// that. What it learns, it sums up by itself.
    fn notes(&self) -> Vec<Notes> {
        let home = &self.host.home;
        let told = ["AGENTS.override.md", "AGENTS.md"].map(|name| home.join(name));
        let told = told.into_iter().find(|file| file.is_file());
        [
            Notes::new(Known::Instructions, told),
            Notes::new(Known::Memory, memories(home)),
        ]
        .into_iter()
        .flatten()
        .collect()
    }

    fn start(&self, setup: Setup) -> Result<Running> {
        let host = match &setup.session {
            Some(session) => self.homes.of(session).host.clone(),
            None => self.host.clone(),
        };
        let server = Server::start(&host, &setup.workspace)?;
        let (running, report, commands) = Running::new();
        tokio::spawn(talk(host, server, setup, commands, report));
        Ok(running)
    }

    fn models(&self) -> BoxFuture<'_, Result<Vec<Model>>> {
        Box::pin(info::ask_models(&self.host))
    }

    fn quota(&self) -> BoxFuture<'_, Result<Quota>> {
        Box::pin(info::ask_quota(&self.host))
    }

    fn secrets(&self) -> Vec<PathBuf> {
        let homes = self.homes.all().into_iter();
        homes.map(|one| one.host.home.join("auth.json")).collect()
    }

    fn workspaces(&self) -> BoxFuture<'_, Vec<PathBuf>> {
        let home = self.homes.usual();
        Box::pin(async move { history::workspaces(&home).await.unwrap_or_default() })
    }

    fn sessions(&self, workspace: PathBuf) -> BoxFuture<'_, Vec<Past>> {
        let home = self.homes.usual();
        Box::pin(async move {
            let sessions = history::sessions(&home, &workspace).await;
            sessions.unwrap_or_default()
        })
    }

    fn history(&self, session: String, until: Option<String>) -> BoxFuture<'_, Result<Vec<Item>>> {
        let home = self.homes.of(&session);
        Box::pin(async move { history::read(&home, &session, until.as_deref()).await })
    }

    fn page(&self, session: String, page: Page) -> BoxFuture<'_, Result<Option<Listing<Item>>>> {
        let home = self.homes.of(&session);
        Box::pin(async move { history::page(&home, &session, &page, None).await })
    }

    /// Only the file of a thread has what it asks the user before they answered.
    fn so_far(&self, session: String, page: Page) -> BoxFuture<'_, Result<Option<Listing<Item>>>> {
        let (home, looks) = (self.homes.of(&session), self.looks.clone());
        Box::pin(async move {
            let thread = session.clone();
            let call = spawn_blocking(move || lock(&looks).question(&thread)).await;
            let asks = call
                .ok()
                .flatten()
                .and_then(|call| history::question(&call));
            history::page(&home, &session, &page, asks).await
        })
    }

    fn elsewhere(&self) -> BoxFuture<'_, Vec<Elsewhere>> {
        let (homes, looks) = (self.homes.clone(), self.looks.clone());
        let programs = self.programs.clone();
        let look = spawn_blocking(move || lock(&looks).look(&homes, &programs));
        Box::pin(async { look.await.unwrap_or_default() })
    }

    /// A helper has a thread of its own, in the same home as the thread that sent it off.
    fn helped(&self, session: String, helper: String) -> BoxFuture<'_, Result<Option<Helped>>> {
        let (home, looks) = (self.homes.of(&session), self.looks.clone());
        Box::pin(async move {
            let (folder, thread) = (home.host.home.clone(), helper.clone());
            let find = move || lock(&looks).helper(&folder, &session, &thread);
            let Some(task) = spawn_blocking(find).await.ok().flatten() else {
                return Ok(None);
            };
            let items = history::read(&home, &helper, None).await?;
            Ok(Some(Helped { task, items }))
        })
    }
}

/// What it learned, which a newer one keeps in another folder. Its summary is enough if there's one,
/// and what's raw is only what that was made of.
fn memories(home: &Path) -> Vec<PathBuf> {
    let folders = ["memories_v2", "memories"].map(|name| Notes::in_folder(&home.join(name)));
    let files = folders.into_iter().find(|files| !files.is_empty());
    let mut files = files.unwrap_or_default();
    files.retain(|file| !file.ends_with("raw_memories.md"));
    let summary = files
        .iter()
        .find(|file| file.ends_with("memory_summary.md"));
    summary.cloned().map_or(files, |summary| vec![summary])
}

fn lock(looks: &Mutex<Looks>) -> MutexGuard<'_, Looks> {
    looks.lock().unwrap_or_else(PoisonError::into_inner)
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().to_owned()
}
