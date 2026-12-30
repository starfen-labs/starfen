//! The folders of conversations that came without one. Nobody tidies those up by hand. So once
//! nobody used one for some days, it goes to the user's Trash, and comes back if its work goes on.

use std::{
    cmp::Reverse,
    collections::{BTreeMap, BTreeSet, HashSet},
    fs,
    os::unix::fs::MetadataExt,
    path::{Component, Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::SystemTime,
};

use anyhow::{Context, Result};
use serde::{Deserialize, Serialize};
use tokio::task::spawn_blocking;
use tracing::{info, warn};

use super::{
    Working,
    machine::Tidy,
    places::folders_of,
    session::Session,
    trash::{Trash, is_gone},
};
use crate::{
    config::{load, save},
    objects::{Conversation, Invalid, now},
};

/// What the names of those begin with that Starfen made.
const PREFIX: &str = "conv_";

/// Which ones the user keeps, and where those are that went to the Trash.
const NOTES: &str = "workspaces.json";

const DAY: i64 = 24 * 60 * 60;

pub struct Workspaces {
    folder: PathBuf,
    file: PathBuf,
    notes: Mutex<Notes>,
    trash: Trash,
}

/// By the IDs of their conversations, which are also what the folders are called.
#[derive(Clone, Default, Deserialize, Serialize)]
#[serde(default)]
struct Notes {
    kept: BTreeSet<String>,
    trashed: BTreeMap<String, Trashed>,
}

#[derive(Clone, Deserialize, Serialize)]
struct Trashed {
    path: PathBuf,
    at: i64,
    usage_bytes: u64,
    last_active_at: i64,
}

/// One of them, for clients. It has much of OpenAI's containers, which also go once nobody used them
/// for a while.
#[derive(Clone, Debug, Serialize)]
pub struct Workspace {
    /// The same as its conversation's.
    pub id: String,
    pub object: &'static str,
    /// When the conversation began, and what it's called. `None` if it's gone.
    pub created_at: Option<i64>,
    pub name: Option<String>,
    /// Where it is now, which can be the Trash.
    pub path: PathBuf,
    pub status: Status,
    /// It never goes by itself.
    pub kept: bool,
    pub usage_bytes: u64,
    /// When something was said to its agent, or a file in it changed.
    pub last_active_at: i64,
    /// From when on it goes to the Trash by itself.
    pub expires_at: Option<i64>,
    pub trashed_at: Option<i64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    Idle,
    /// Someone works there.
    InUse,
    Trashed,
}

/// What there is to know about a folder from looking at everything in it.
struct Look {
    is_empty: bool,
    bytes: u64,
    changed_at: i64,
}

impl Workspaces {
    pub fn load(home: &Path, trash: Trash) -> Result<Self> {
        let file = home.join(NOTES);
        Ok(Self {
            folder: home.join("workspaces"),
            notes: Mutex::new(load(&file)?),
            file,
            trash,
        })
    }

    /// Holds all of them.
    pub fn folder(&self) -> &Path {
        &self.folder
    }

    /// Where the one of a conversation is, or would be.
    pub fn of(&self, conversation: &str) -> PathBuf {
        self.folder.join(conversation)
    }

    /// The conversation whose folder a path is in.
    pub fn holding(&self, path: &Path) -> Option<String> {
        let real = self.folder.canonicalize().ok();
        let inside = path.strip_prefix(&self.folder).ok();
        let inside = inside.or_else(|| path.strip_prefix(real?).ok())?;
        match inside.components().next()? {
            Component::Normal(name) => Some(name.to_str()?.to_owned()),
            _ => None,
        }
    }

    /// Whether a path is one of them, and nothing inside it.
    fn is_one(&self, path: &Path) -> bool {
        path.parent() == Some(&self.folder) && self.holding(path).is_some()
    }

    /// Whether a folder will be there once work goes on in it, even if it isn't now.
    pub fn comes(&self, path: &Path) -> bool {
        self.is_one(path) || self.away_since(path).is_some()
    }

    /// Since when the one that holds a path is in the Trash.
    pub fn away_since(&self, path: &Path) -> Option<i64> {
        if self.notes().trashed.is_empty() {
            return None; // Mostly it's this easy.
        }
        let trashed = self.notes().trashed.get(&self.holding(path)?).cloned()?;
        (!is_gone(&trashed.path)).then_some(trashed.at)
    }

    /// Have it there for whoever goes on in it now, which counts as using it. One that's in the Trash
    /// comes back, unless the user emptied that.
    pub fn ready(&self, id: &str) -> Result<()> {
        let folder = self.of(id);
        if !folder.is_dir() && !self.bring_back(id)? {
            fs::create_dir_all(&folder)
                .with_context(|| format!("can't create {}", folder.display()))?;
        }
        use_now(&folder);
        Ok(())
    }

    /// Take it away if there's nothing in it. `false` if there is.
    pub fn drop_empty(&self, id: &str) -> bool {
        fs::remove_dir(self.of(id)).is_ok()
    }

    /// Get it back from the Trash. `false` if it isn't there.
    fn bring_back(&self, id: &str) -> Result<bool> {
        let mut notes = self.notes();
        let Some(trashed) = notes.trashed.get(id) else {
            return Ok(false);
        };
        let (from, folder) = (&trashed.path, self.of(id));
        let is_back = self.trash.give_back(from, &folder);
        let is_back = is_back.with_context(|| format!("can't get back {}", from.display()))?;
        notes.trashed.remove(id);
        save(&self.file, &*notes)?;
        if is_back {
            use_now(&folder);
        }
        Ok(is_back)
    }

    /// Move it to the Trash, where it's called like its conversation.
    fn throw_away(&self, id: &str, title: Option<&str>) -> Result<()> {
        let folder = self.of(id);
        let look = Look::at(&folder);
        let name = title.map_or("Starfen".into(), |title| format!("{title} (Starfen)"));
        let mut notes = self.notes();
        let path = self.trash.take(&folder, &name);
        let path = path.with_context(|| format!("can't move {}", folder.display()))?;
        let mut new = notes.clone();
        new.kept.remove(id);
        new.trashed.insert(
            id.into(),
            Trashed {
                path: path.clone(),
                at: now(),
                usage_bytes: look.bytes,
                last_active_at: look.changed_at,
            },
        );
        if let Err(error) = save(&self.file, &new) {
            // Nobody would find it there.
            let _ = self.trash.give_back(&path, &folder);
            return Err(error);
        }
        *notes = new;
        Ok(())
    }

    fn keep(&self, id: &str, kept: bool) -> Result<()> {
        let mut notes = self.notes();
        let mut new = notes.clone();
        match kept {
            true => new.kept.insert(id.into()),
            false => new.kept.remove(id),
        };
        save(&self.file, &new)?;
        *notes = new;
        Ok(())
    }

    /// The IDs of those that are there.
    fn there(&self) -> Vec<String> {
        let entries = fs::read_dir(&self.folder).into_iter().flatten().flatten();
        let folders = entries.filter(|one| one.file_type().is_ok_and(|kind| kind.is_dir()));
        let names = folders.filter_map(|one| one.file_name().into_string().ok());
        names.filter(|name| name.starts_with(PREFIX)).collect()
    }

    /// Forget what the user emptied from the Trash.
    fn forget(&self) -> Result<()> {
        let mut notes = self.notes();
        let before = notes.trashed.len();
        notes.trashed.retain(|_, one| !is_gone(&one.path));
        match notes.trashed.len() == before {
            true => Ok(()),
            false => save(&self.file, &*notes),
        }
    }

    fn notes(&self) -> MutexGuard<'_, Notes> {
        self.notes.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

impl Working {
    pub(super) fn trash(&self) -> &Trash {
        &self.workspaces.trash
    }

    /// Those with something in them, the one that was used last first.
    pub async fn own_workspaces(self: &Arc<Self>) -> Result<Vec<Workspace>> {
        let (working, used) = (self.clone(), self.in_use().await);
        spawn_blocking(move || {
            let trashed: Vec<_> = working.workspaces.notes().trashed.keys().cloned().collect();
            let mut all = working.workspaces.there();
            all.extend(trashed);
            all.sort();
            all.dedup();
            let all = all.iter().map(|id| working.workspace_of(id, &used));
            let mut all: Vec<_> = all.filter_map(Result::transpose).collect::<Result<_>>()?;
            all.sort_by_key(|one| Reverse(one.last_active_at));
            Ok(all)
        })
        .await?
    }

    pub async fn own_workspace(self: &Arc<Self>, id: &str) -> Result<Option<Workspace>> {
        let (working, used, id) = (self.clone(), self.in_use().await, id.to_owned());
        spawn_blocking(move || working.workspace_of(&id, &used)).await?
    }

    /// `None` if there's nothing in it.
    fn workspace_of(&self, id: &str, used: &HashSet<String>) -> Result<Option<Workspace>> {
        let folder = self.workspaces.of(id);
        if !self.workspaces.is_one(&folder) {
            return Ok(None); // Whatever a client wrote there, it's no ID.
        }
        let (trashed, kept) = {
            let notes = self.workspaces.notes();
            (notes.trashed.get(id).cloned(), notes.kept.contains(id))
        };
        let look = Look::at(&folder);
        let trashed = trashed.filter(|one| look.is_empty && !is_gone(&one.path));
        if look.is_empty && trashed.is_none() {
            return Ok(None);
        }
        let conversation = self.store.conversation(id)?;
        let status = match &trashed {
            Some(_) => Status::Trashed,
            None if used.contains(id) => Status::InUse,
            None => Status::Idle,
        };
        let Tidy { on, keep_days } = self.machine().workspaces;
        let last_active_at = trashed
            .as_ref()
            .map_or(look.changed_at, |one| one.last_active_at);
        let goes = on && !kept && status == Status::Idle;
        Ok(Some(Workspace {
            id: id.into(),
            object: "workspace",
            created_at: conversation.as_ref().map(|one| one.created_at),
            name: conversation.as_ref().and_then(title),
            status,
            kept,
            usage_bytes: trashed.as_ref().map_or(look.bytes, |one| one.usage_bytes),
            last_active_at,
            expires_at: goes.then(|| last_active_at + i64::from(keep_days) * DAY),
            trashed_at: trashed.as_ref().map(|one| one.at),
            path: trashed.map_or(folder, |one| one.path),
        }))
    }

    /// Whether it stays until the user themselves moves it to the Trash.
    pub fn keep_workspace(&self, id: &str, kept: bool) -> Result<()> {
        self.workspaces.keep(id, kept)
    }

    /// Move it to the Trash because the user wants that. Its conversation stays.
    pub async fn throw_away_workspace(self: &Arc<Self>, one: &Workspace) -> Result<()> {
        match one.status {
            Status::Trashed => return Ok(()),
            Status::InUse => return Err(in_use().into()),
            Status::Idle => {}
        }
        self.throw_away(&one.id, one.name.clone()).await
    }

    /// Get it back from the Trash, which counts as using it. `false` if it isn't there.
    pub fn bring_back_workspace(&self, id: &str) -> Result<bool> {
        self.workspaces.bring_back(id)
    }

    /// Its conversation is deleted. What's in it goes to the Trash, unless someone else works there.
    pub async fn leave_workspace(self: &Arc<Self>, conversation: &Conversation) {
        let id = &conversation.id;
        self.workspaces.drop_empty(id);
        if !self.workspaces.of(id).is_dir()
            || self.is_shared(id)
            || self.in_use().await.contains(id)
        {
            return;
        }
        if let Err(error) = self.throw_away(id, title(conversation)).await {
            warn!("a folder that nobody needs stays: {error:#}");
        }
    }

    async fn throw_away(self: &Arc<Self>, id: &str, title: Option<String>) -> Result<()> {
        // An agent may still be there, and only have nothing to do.
        for (session, folders) in self.workers() {
            if folders.iter().any(|one| one == id) {
                if !session.is_resting() {
                    return Err(in_use().into());
                }
                self.close(&session.conversation).await;
            }
        }
        let (working, id) = (self.clone(), id.to_owned());
        let thrown = move || working.workspaces.throw_away(&id, title.as_deref());
        spawn_blocking(thrown).await?
    }

    /// Take away those that nobody needs any longer: the empty ones, and those that nobody used for as
    /// many days as the user wants.
    pub async fn tidy_workspaces(self: &Arc<Self>) {
        // Also one with nothing to do would lose the folder that it runs in.
        let used = self.used(|session| !session.is_asleep()).await;
        let working = self.clone();
        let looks = spawn_blocking(move || {
            working.workspaces.forget()?;
            let mut old = Vec::new();
            for id in working.workspaces.there() {
                if !used.contains(&id) && !working.workspaces.drop_empty(&id) {
                    old.extend(working.workspace_of(&id, &used)?);
                }
            }
            old.retain(|one| one.expires_at.is_some_and(|then| then <= now()));
            Ok(old)
        });
        let old = looks.await.map_err(Into::into).flatten();
        let old: Vec<Workspace> = old.unwrap_or_else(|error: anyhow::Error| {
            warn!("can't look after the folders of conversations: {error:#}");
            Vec::new()
        });
        for one in old {
            match self.throw_away(&one.id, one.name).await {
                Ok(()) => info!("a folder that nobody used for a while is in the Trash now"),
                Err(error) => warn!("a folder that nobody used for a while stays: {error:#}"),
            }
        }
    }

    /// Whether another conversation works in it too. It's also when nobody knows.
    fn is_shared(&self, id: &str) -> bool {
        let Ok(all) = self.all_work() else {
            return true;
        };
        let mut others = all.iter().filter(|one| one.id != id);
        others.any(|one| {
            let mut folders = folders_of(one, &self.workspaces.folder).skip(usize::from(
                // Its own, which is another one.
                one.metadata.get("workspace").is_none(),
            ));
            folders.any(|folder| self.workspaces.holding(&folder).as_deref() == Some(id))
        })
    }

    /// The IDs of those where someone isn't done yet.
    async fn in_use(&self) -> HashSet<String> {
        self.used(|session| !session.is_resting()).await
    }

    /// The IDs of those where one of these agents works, or one that's open outside of Starfen.
    async fn used(&self, by: impl Fn(&Session) -> bool) -> HashSet<String> {
        let mut workers = self.workers();
        workers.retain(|(session, _)| by(session));
        let outside = self.elsewhere().await.into_iter();
        let outside = outside.filter_map(|(_, open)| self.workspaces.holding(&open.workspace));
        let here = workers.into_iter().flat_map(|(_, folders)| folders);
        here.chain(outside).collect()
    }

    /// Our sessions with agents, each with the IDs of those that it may use.
    fn workers(&self) -> Vec<(Arc<Session>, Vec<String>)> {
        let sessions: Vec<_> = self.sessions().values().cloned().collect();
        let workers = sessions.into_iter().filter_map(|session| {
            let conversation = self.store.conversation(&session.conversation).ok()??;
            let folders = folders_of(&conversation, &self.workspaces.folder);
            let folders = folders.filter_map(|one| self.workspaces.holding(&one));
            Some((session, folders.collect()))
        });
        workers.collect()
    }
}

impl Look {
    /// Links aren't followed, because they could lead anywhere.
    fn at(folder: &Path) -> Self {
        let mut look = Self {
            is_empty: true,
            bytes: 0,
            changed_at: 0,
        };
        let mut open = vec![folder.to_owned()];
        while let Some(place) = open.pop() {
            let Ok(about) = place.symlink_metadata() else {
                continue;
            };
            look.bytes += about.blocks() * 512;
            look.changed_at = look.changed_at.max(about.mtime());
            if about.is_dir() {
                let entries = fs::read_dir(&place).into_iter().flatten().flatten();
                let before = open.len();
                open.extend(entries.map(|one| one.path()));
                look.is_empty &= open.len() == before;
            }
        }
        // Someone may have set a clock wrong.
        look.changed_at = look.changed_at.min(now());
        look
    }
}

fn in_use() -> Invalid {
    let message = "Someone still works in this folder. Wait until that's done, or stop it.";
    Invalid::new("workspace", message).with_code("workspace_in_use")
}

fn title(conversation: &Conversation) -> Option<String> {
    conversation.metadata.get("title").map(str::to_owned)
}

/// The time when a folder changed is when someone used it last.
fn use_now(folder: &Path) {
    let used = fs::File::open(folder).and_then(|one| one.set_modified(SystemTime::now()));
    if let Err(error) = used {
        warn!("can't write down that a folder was used: {error}");
    }
}
