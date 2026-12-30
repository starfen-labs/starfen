//! What a computer has for someone who's new here: the programs that Starfen can run, whether the
//! user is signed in there, what each knows about them, and where they worked with it last.

use std::{
    env,
    path::{Path, PathBuf},
    sync::Arc,
};

use futures_util::future::join_all;
use tokio::{
    join,
    task::spawn_blocking,
    time::{Instant, timeout, timeout_at},
};

use super::{
    WAIT, Working,
    agent::{About, Agent, Notes, Past},
};

/// A program that Starfen can run, as it is on this computer.
pub struct Found {
    pub about: &'static About,
    pub is_installed: bool,
    /// `None` if nobody can tell.
    pub is_signed_in: Option<bool>,
    pub notes: Vec<Notes>,
    /// The folders that it worked in before, newest first.
    pub folders: Vec<PathBuf>,
}

impl Working {
    /// All of them. One that isn't here, or that the user switched off, only says who it is.
    pub async fn look_around(&self) -> Vec<Found> {
        let programs: Vec<_> = self.programs().cloned().collect();
        join_all(programs.into_iter().map(|agent| self.look_at(agent))).await
    }

    async fn look_at(&self, agent: Arc<dyn Agent>) -> Found {
        let about = agent.about();
        let mut found = Found {
            about,
            is_installed: agent.is_installed(),
            is_signed_in: None,
            notes: Vec::new(),
            folders: Vec::new(),
        };
        if self.is_here(&agent) {
            let same = agent.clone();
            let notes = spawn_blocking(move || same.notes());
            let folders = timeout(WAIT, self.workspaces(about.id));
            let (is_signed_in, notes, folders) = join!(agent.is_signed_in(), notes, folders);
            found.is_signed_in = is_signed_in;
            found.notes = notes.unwrap_or_default();
            found.folders = folders.unwrap_or_default();
        }
        found
    }

    /// The last sessions in some of its folders, in the same order. A folder without any stays out,
    /// and so do those that it didn't get to in time.
    pub async fn lately(
        &self,
        agent: &str,
        folders: &[PathBuf],
        most: usize,
    ) -> Vec<(PathBuf, Vec<Past>)> {
        let end = Instant::now() + WAIT;
        let mut all = Vec::new();
        // One after the other, so that it only takes one program to look all of them up.
        for folder in folders {
            let name = folder.to_string_lossy();
            let sessions = timeout_at(end, self.sessions_in(agent, &name)).await;
            let Ok(Ok(mut sessions)) = sessions else {
                break;
            };
            sessions.truncate(most);
            if !sessions.is_empty() {
                all.push((folder.clone(), sessions));
            }
        }
        all
    }
}

/// How people write where something is: what's at home begins with `~`.
pub fn from_home(path: &Path) -> String {
    let home = env::home_dir().unwrap_or_default();
    match path.strip_prefix(&home) {
        Ok(rest) if rest.as_os_str().is_empty() => "~".into(),
        Ok(rest) if !home.as_os_str().is_empty() => format!("~/{}", rest.display()),
        _ => path.display().to_string(),
    }
}
