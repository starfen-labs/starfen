//! What Claude Code does outside of Starfen, such as in the user's terminal. Each one that runs says
//! so in a file, as `claude agents --json` tells. Clients look too often to start that each time.

use std::{
    cmp::Reverse,
    collections::{HashMap, HashSet},
    fs,
    path::{Path, PathBuf},
    time::{SystemTime, UNIX_EPOCH},
};

use serde::Deserialize;

use super::{
    behind::Behind,
    history::{self, Glance},
};
use crate::{
    config::{Mark, mark},
    working::{
        agent::{At, Elsewhere, Past},
        agents::programs::{Place, Programs, is_running, readable},
    },
};

/// Where people find what it does in the background.
const BACKGROUND: &str = "Agent View";

/// What was seen up to now, so that the next look only has to read what is new.
#[derive(Default)]
pub struct Looks {
    /// What the end of each session told, and how long the session was then.
    glances: HashMap<PathBuf, (u64, Glance)>,
    /// What each session has in the background.
    behind: HashMap<PathBuf, Behind>,
    /// The sessions of each project where someone has one open. A project can have thousands.
    projects: HashMap<PathBuf, (Option<Mark>, Vec<Began>)>,
}

/// When a session began, in Unix time, in milliseconds, and its file.
type Began = (u64, PathBuf);

/// What one that runs says about itself. There is more in its file that doesn't matter here.
#[derive(Default, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct Entry {
    pid: u32,
    session_id: String,
    cwd: PathBuf,
    // In Unix time, in milliseconds.
    started_at: u64,
    updated_at: u64,
    status_updated_at: u64,
    kind: String,
    /// What it was started as: `cli` in a terminal, `sdk` with more after that by a program, or
    /// the name that the program gives itself.
    entrypoint: String,
    status: String,
    /// What it's stuck at, if its status is `waiting`.
    waiting_for: String,
}

impl Entry {
    /// Whether people see what it does there. An app that shows it runs it as a script does.
    fn is_shown(&self, place: Option<&Place>) -> bool {
        let is_in_app = |place: &Place| {
            let is_hidden = place.has_terminal || place.is_nested || place.is_ours;
            place.app.is_some() && !is_hidden
        };
        let is_helper = self.kind.starts_with("daemon");
        !is_helper && (!self.entrypoint.starts_with("sdk") || place.is_some_and(is_in_app))
    }

    /// The app that it runs in, as people call it, if anyone knows.
    fn app(&self, place: Option<Place>) -> Option<String> {
        let started_from = place.and_then(|place| place.app);
        match &*self.entrypoint {
            _ if self.kind == "background" => Some(BACKGROUND.into()),
            "" | "cli" => started_from,
            name if name.starts_with("sdk") => started_from,
            // Other editors have the same extension.
            "claude-vscode" => started_from.or(Some("VS Code".into())),
            "claude-desktop" => Some("Claude".into()),
            name => readable(name),
        }
    }

    /// `glance` is what it's at as far as its session tells. A dialog that the user opened there, such
    /// as its settings, doesn't ask them for anything.
    fn at(&self, glance: At) -> At {
        match (&*self.status, glance) {
            (_, At::Question) => At::Question,
            ("waiting", _) if self.waiting_for != "dialog open" => At::Question,
            ("busy", _) => At::Work,
            // With `shell`, only a command goes on in the background.
            ("idle" | "shell", _) => At::Rest,
            (_, at) => at,
        }
    }

    /// When it said last what it does.
    fn heard_at(&self) -> u64 {
        match self.status_updated_at {
            0 => self.updated_at,
            at => at,
        }
    }
}

/// The sessions of a project.
fn begun(project: &Path) -> Vec<Began> {
    let entries = fs::read_dir(project).into_iter().flatten().flatten();
    let files = entries.map(|entry| entry.path()).filter_map(|file| {
        let is_session = file.extension().is_some_and(|kind| kind == "jsonl");
        is_session.then(|| Some((time(&file, fs::Metadata::created)?, file)))?
    });
    files.collect()
}

/// One of the times of a file, in Unix time, in milliseconds.
fn time(
    file: &Path,
    which: impl Fn(&fs::Metadata) -> std::io::Result<std::time::SystemTime>,
) -> Option<u64> {
    let time = which(&file.metadata().ok()?).ok()?;
    u64::try_from(time.duration_since(UNIX_EPOCH).ok()?.as_millis()).ok()
}

impl Looks {
    /// The sessions that people have open with it. The processes in `ours` are Starfen's own.
    pub fn look(
        &mut self,
        files: &Path,
        ours: &HashSet<u32>,
        programs: &Programs,
    ) -> Vec<Elsewhere> {
        let entries = fs::read_dir(files.join("sessions")).into_iter().flatten();
        let entries = entries.flatten().filter_map(|entry| {
            let entry: Entry = serde_json::from_slice(&fs::read(entry.path()).ok()?).ok()?;
            // One that crashed leaves its file behind.
            (!ours.contains(&entry.pid) && is_running(entry.pid)).then_some(entry)
        });
        let mut entries: Vec<_> = entries.collect();
        // After an update, the process from before it can go on next to the new one, and does nothing.
        entries.sort_by_key(|entry| Reverse(entry.started_at));
        let running: Vec<_> = entries
            .iter()
            .map(|entry| (entry.pid, entry.started_at))
            .collect();
        let (mut seen, mut projects) = (HashSet::new(), HashSet::new());
        let mut found = Vec::new();
        for (entry, place) in entries.iter().zip(programs.places(&running)) {
            if !entry.is_shown(place.as_ref()) {
                continue;
            }
            let project = history::project(files, &entry.cwd);
            let file = self.session(entry, files, &project);
            projects.insert(project);
            if let Some(file) = file.filter(|file| seen.insert(file.clone()))
                && let Some(mut open) = self.open(entry, &file)
            {
                open.app = entry.app(place);
                found.push(open);
            }
        }
        self.glances.retain(|file, _| seen.contains(file));
        self.behind.retain(|file, _| seen.contains(file));
        self.projects
            .retain(|project, _| projects.contains(project));
        found
    }

    /// Take away a command of a session that failed. `false` if there's none.
    pub fn forget_failed(&mut self, session: &str, task: &str) -> bool {
        let mut all = self.behind.iter_mut();
        let behind = all.find(|(file, _)| file.file_stem().is_some_and(|name| name == session));
        behind.is_some_and(|(_, behind)| behind.forget(task))
    }

    /// The file of the session that one is in. After `/clear` that is a new one, and some versions go
    /// on naming the one before: then that has ended before this began, and more was heard since.
    fn session(&mut self, entry: &Entry, files: &Path, project: &Path) -> Option<PathBuf> {
        let named = project.join(format!("{}.jsonl", entry.session_id));
        let named = match named.is_file() {
            true => Some(named),
            false => history::find(files, &entry.session_id),
        };
        let ended = named
            .as_ref()
            .and_then(|file| time(file, fs::Metadata::modified));
        let ended = ended.unwrap_or(entry.started_at);
        let begun = self.begun(project, SystemTime::now()).iter();
        let later = begun.filter(|(began, _)| *began > ended && *began <= entry.heard_at());
        later.max().map(|(_, file)| file.clone()).or(named)
    }

    /// The sessions of a project, which are only looked up again once another file came or went there.
    fn begun(&mut self, project: &Path, now: SystemTime) -> &[Began] {
        let mark = mark(project, now);
        let known = self.projects.entry(project.into()).or_default();
        if mark.is_none() || known.0 != mark {
            *known = (mark, begun(project));
        }
        &known.1
    }

    /// `None` as long as nothing was said there.
    fn open(&mut self, entry: &Entry, file: &Path) -> Option<Elsewhere> {
        let size = file.metadata().ok()?.len();
        let glance = match self.glances.get(file) {
            Some((then, known)) if *then == size => known.clone(),
            known => {
                let mut glance = history::glance(file).ok()?;
                // In a long one, its name isn't near the end any more.
                if !glance.is_named {
                    let name = match known {
                        Some((_, known)) => known.title.clone(),
                        None => history::name(file),
                    };
                    glance.title = name.or(glance.title);
                }
                self.glances.insert(file.into(), (size, glance.clone()));
                glance
            }
        };
        let id = file.file_stem()?.to_str()?.to_owned();
        let updated_at = time(file, fs::Metadata::modified)? / 1000;
        let since = (entry.started_at / 1000).cast_signed();
        let behind = self.behind.entry(file.into()).or_default();
        Some(Elsewhere {
            session: Past::new(id, &glance.title?, updated_at.cast_signed())?,
            workspace: entry.cwd.clone(),
            app: None,
            process: entry.pid,
            at: entry.at(glance.at),
            since,
            size,
            background: behind.look(file, since),
        })
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::*;

    #[test]
    fn a_project_is_looked_up_again_once_a_session_came_or_went() {
        let folder = tempfile::tempdir().unwrap();
        let session = |name: &str| folder.path().join(name).with_extension("jsonl");
        fs::write(session("one"), "").unwrap();
        fs::create_dir(folder.path().join("memory")).unwrap();
        let mut looks = Looks::default();
        // Something could still come in the very same moment, so at first it's looked up each time.
        let soon = SystemTime::now();
        assert_eq!(looks.begun(folder.path(), soon).len(), 1);
        assert!(looks.projects[folder.path()].0.is_none());

        let later = soon + Duration::from_secs(60);
        let first = looks.begun(folder.path(), later).as_ptr();
        fs::write(session("one"), "{}\n").unwrap();
        let again = looks.begun(folder.path(), later);
        assert_eq!((again.as_ptr(), again.len()), (first, 1));

        fs::write(session("two"), "").unwrap();
        assert_eq!(looks.begun(folder.path(), later).len(), 2);
        fs::remove_file(session("one")).unwrap();
        let left = looks.begun(folder.path(), later);
        assert_eq!(
            left.iter().map(|(_, file)| file).collect::<Vec<_>>(),
            [&session("two")]
        );
    }
}
