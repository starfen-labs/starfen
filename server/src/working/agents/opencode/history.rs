//! What OpenCode remembers: its sessions, and what was said in them.

use std::{
    fs,
    path::{Path, PathBuf},
    sync::Arc,
    time::{Duration, Instant, SystemTime},
};

use anyhow::{Result, ensure};
use serde_json::Value;
use tokio::{sync::Mutex, time::timeout};

use super::{
    ABOUT, info, list, message,
    reader::Reader,
    server::{Http, MARK, Refusal, Server, WAIT},
    text,
};
use crate::{
    objects::{Item, Status},
    store::{Listing, Page},
    working::{
        agent::{Past, Step},
        agents::visits::Visits,
        writer::Writer,
    },
};

/// How many sessions to look at, and how many of a folder to list.
const ALL: usize = 500;
const RECENT: usize = 50;

/// How many messages of a session to read.
const ENOUGH: usize = 800;

/// How long what it told counts at most, in case that one day it keeps its sessions in other files.
const COUNTS: Duration = Duration::from_secs(60);

/// The sessions in all folders, newest first, without those of helpers. Whoever looks through the folders
/// asks for each of them, so what it told once counts until something changes in its files.
#[derive(Default)]
pub struct Sessions {
    last: Mutex<Last>,
}

#[derive(Default)]
struct Last {
    told: Option<Told>,
    /// When it couldn't tell.
    failed: Option<Instant>,
}

struct Told {
    sessions: Arc<[Session]>,
    at: Instant,
    /// As they were then.
    files: Files,
}

impl Told {
    fn counts(&self, data: &Path) -> bool {
        self.at.elapsed() < COUNTS && files(data).as_ref() == Some(&self.files)
    }
}

struct Session {
    folder: PathBuf,
    /// `None` if there's nothing to show.
    past: Option<Past>,
}

/// The name of each file with sessions, how long it is, and when it was changed.
type Files = Vec<(PathBuf, u64, SystemTime)>;

/// What is in `data` now, or `None` if it keeps its sessions somewhere else.
fn files(data: &Path) -> Option<Files> {
    let mut files = Files::new();
    for file in fs::read_dir(data).ok()?.flatten() {
        let name = file.file_name();
        let name = name.to_string_lossy();
        // Whoever only looks changes the third one too.
        if !name.contains(".db") || name.ends_with("-shm") {
            continue;
        }
        let about = file.metadata().ok()?;
        // Nothing here tells of a change where a link leads to.
        if about.is_symlink() {
            return None;
        }
        // Whoever only looks also leaves an empty one there for a while.
        if about.len() > 0 {
            files.push((file.path(), about.len(), about.modified().ok()?));
        }
    }
    files.sort_unstable();
    (!files.is_empty()).then_some(files)
}

impl Sessions {
    /// The folders that have one.
    pub async fn workspaces(&self, visits: &Visits<Server>, data: &Path) -> Result<Vec<PathBuf>> {
        let mut folders = Vec::new();
        for session in self.all(visits, data).await?.iter() {
            if !folders.contains(&session.folder) {
                folders.push(session.folder.clone());
            }
        }
        Ok(folders)
    }

    /// The newest ones in a folder.
    pub async fn of(
        &self,
        visits: &Visits<Server>,
        data: &Path,
        folder: &Path,
    ) -> Result<Vec<Past>> {
        let folder = folder.canonicalize().unwrap_or_else(|_| folder.into());
        let all = self.all(visits, data).await?;
        let here = all.iter().filter(|session| session.folder == folder);
        let past = here.filter_map(|session| session.past.clone());
        Ok(past.take(RECENT).collect())
    }

    async fn all(&self, visits: &Visits<Server>, data: &Path) -> Result<Arc<[Session]>> {
        let since = Instant::now();
        // Someone else may be asking the same right now. What fails for them would also fail here, and
        // if it hangs, each one would take as long again.
        let mut last = self.last.lock().await;
        ensure!(last.failed.is_none_or(|at| at < since), "it can't tell");
        if let Some(told) = last.told.as_ref().filter(|told| told.counts(data)) {
            return Ok(told.sessions.clone());
        }
        let told = Self::ask(visits, data).await;
        let (files, sessions) = told.inspect_err(|_| last.failed = Some(Instant::now()))?;
        last.told = files.map(|files| Told {
            sessions: sessions.clone(),
            at: Instant::now(),
            files,
        });
        Ok(sessions)
    }

    async fn ask(visits: &Visits<Server>, data: &Path) -> Result<(Option<Files>, Arc<[Session]>)> {
        let server = visits.one().await?;
        // One that has just begun may have changed something by now.
        let files = files(data);
        let path = format!("/api/session?parentID=null&order=desc&limit={ALL}");
        let sessions = timeout(WAIT, server.http.get(&path)).await;
        visits.done(server, matches!(sessions, Ok(Ok(_))));
        Ok((files, list(&sessions??).map(Session::new).collect()))
    }
}

impl Session {
    fn new(told: &Value) -> Self {
        let past = || {
            let updated_at = told["time"]["updated"].as_i64()? / 1000;
            Past::new(text(&told["id"]), told["title"].as_str()?, updated_at)
        };
        Self {
            folder: text(&told["location"]["directory"]).into(),
            past: past(),
        }
    }
}

/// What was said in a session, oldest first, or only what came before the message `until`.
pub async fn read(
    visits: &Visits<Server>,
    session: &str,
    until: Option<&str>,
) -> Result<Vec<Item>> {
    let (mut writer, _) = write(visits, session, until, ENOUGH).await?;
    writer.end(Status::Completed);
    Ok(stored(writer))
}

/// All of that up to now. While the session `goes_on`, a call without a result is still at it.
pub async fn so_far(visits: &Visits<Server>, session: &str, goes_on: bool) -> Result<Vec<Item>> {
    let (mut writer, _) = write(visits, session, None, ENOUGH).await?;
    if !goes_on {
        writer.end(Status::Completed);
    }
    Ok(stored(writer))
}

/// A page of that. This only reads as much of the session as it takes. While the session `goes_on`, a
/// call without a result is still at it.
pub async fn page(
    visits: &Visits<Server>,
    session: &str,
    page: &Page,
    goes_on: bool,
) -> Result<Option<Listing<Item>>> {
    // Most messages have something to show. If those aren't enough, it takes all of them.
    let few = 3 * page.limit as usize;
    let mut found = None;
    for limit in [few.min(ENOUGH), ENOUGH] {
        let (mut writer, is_all) = write(visits, session, None, limit).await?;
        if !goes_on {
            writer.end(Status::Completed);
        }
        found = page.of(&stored(writer), Item::id);
        let is_there = page.newest_first && found.as_ref().is_some_and(|found| found.has_more);
        if is_all || is_there {
            break;
        }
    }
    Ok(found)
}

fn stored(writer: Writer) -> Vec<Item> {
    let items = writer.response.output.into_iter();
    items.map(Item::stored).collect()
}

/// Write down what was said in the newest messages of a session. Also returns whether those are all
/// that count.
async fn write(
    visits: &Visits<Server>,
    session: &str,
    until: Option<&str>,
    limit: usize,
) -> Result<(Writer, bool)> {
    let server = visits.one().await?;
    let look = async {
        let said = Said::newest(&server.http, session, limit).await?;
        // To look at the user's servers starts them, so only do that if it can matter.
        let servers = match said.messages.iter().any(names_a_server) {
            true => server.http.look("/api/mcp", &said.folder).await?,
            false => Value::Null,
        };
        Ok((said, servers))
    };
    let found = timeout(WAIT, look).await;
    visits.done(server, matches!(found, Ok(Ok(_))));
    let (mut said, servers) = match found? {
        Err(refusal) if Refusal::is_lost(&refusal) => return Ok((Writer::past(ABOUT.id), true)),
        found => found?,
    };
    if let Some(end) = until.and_then(|message| find(&said.messages, message)) {
        said.messages.truncate(end);
    }
    let mut reader = Reader::new(&said.folder);
    reader.servers = info::prefixes(&servers);
    Ok((items(reader, &said), said.is_all))
}

/// What was said in a session, the oldest first.
pub struct Said {
    pub folder: PathBuf,
    pub messages: Vec<Value>,
    /// What the user typed for some of these.
    typed: Value,
    /// Whether that's all that counts.
    is_all: bool,
}

impl Said {
    pub async fn all(http: &Http, session: &str) -> Result<Self, Refusal> {
        Self::newest(http, session, ENOUGH).await
    }

    /// Only the newest of that.
    async fn newest(http: &Http, session: &str, limit: usize) -> Result<Self, Refusal> {
        let path = format!("/api/session/{session}");
        let (session, newest) = tokio::try_join!(http.get(&path), http.newest(session, limit))?;
        let (mut messages, is_all) = newest;
        messages.reverse();
        let is_all = is_all || limit == ENOUGH;
        // The user went back in a terminal. What came after that is still there, but it doesn't
        // count.
        if let Some(end) = session["revert"]["messageID"].as_str() {
            match find(&messages, end) {
                Some(end) => messages.truncate(end),
                None if !is_all => messages.clear(),
                None => {}
            }
        }
        Ok(Self {
            folder: text(&session["location"]["directory"]).into(),
            messages,
            typed: session["metadata"][MARK].clone(),
            is_all,
        })
    }
}

/// The place of a message.
pub fn find(messages: &[Value], message: &str) -> Option<usize> {
    messages.iter().position(|one| one["id"] == message)
}

/// Whether a tool in a message can be one of the user's servers.
fn names_a_server(message: &Value) -> bool {
    let mut names = list(&message["content"]).filter_map(|part| part["name"].as_str());
    names.any(|name| name.contains('_') && name != "apply_patch")
}

fn items(mut reader: Reader, said: &Said) -> Writer {
    let mut writer = Writer::past(ABOUT.id);
    // Why its last turn didn't work out, if it told that already.
    let mut told = Value::Null;
    for message in &said.messages {
        let id = text(&message["id"]);
        if message["type"] == "user" {
            let typed = said.typed[&id].as_str();
            if let Some(message) = message::read(message, typed) {
                writer.add_item(message);
            }
        }
        let mut steps = reader.recall(message);
        // Unless the user stopped it, that's all that is left of a turn that didn't work out.
        let error = &message["error"];
        if let Some(delta) = error["message"].as_str()
            && message["type"] != "compaction"
            && error["type"] != "aborted"
            && error["message"] != told
        {
            let id = format!("error-{id}");
            let delta = delta.to_owned();
            let done = Step::TextDone { id: id.clone() };
            steps.extend([Step::Text { id, delta }, done]);
        }
        told = error["message"].clone();
        for step in steps {
            writer.write(step);
        }
    }
    writer
}

#[cfg(test)]
mod tests {
    use tokio::join;

    use super::{super::server::Host, *};

    #[tokio::test]
    async fn what_fails_for_one_fails_for_all_who_wait_with_them() {
        // This is a program that ends at once.
        let visits = Visits::new(Host {
            program: "false".into(),
            state: "/nowhere".into(),
            shell: None,
        });
        let sessions = Sessions::default();
        let ask = async || {
            let all = sessions.all(&visits, Path::new("/nowhere")).await;
            all.err().unwrap().to_string()
        };
        let (first, second, third) = join!(ask(), ask(), ask());
        assert_eq!([&*second, &*third], ["it can't tell"; 2]);
        assert_ne!(first, second);
        // Whoever comes later tries again.
        assert_eq!(ask().await, first);
    }

    #[test]
    fn what_it_told_counts_until_its_files_change() {
        let folder = tempfile::tempdir().unwrap();
        let data = folder.path();
        let write = |name: &str, text: &str| fs::write(data.join(name), text).unwrap();
        let told = || Told {
            sessions: Arc::default(),
            at: Instant::now(),
            files: files(data).unwrap(),
        };
        assert!(files(data).is_none());
        write("opencode.db", "one");
        let first = told();
        // Neither of these says that something changed in it.
        write("opencode.db-shm", "who looks");
        write("opencode.db-wal", "");
        assert!(first.counts(data));
        write("opencode.db-wal", "more");
        assert!(!first.counts(data));
        let old = Instant::now().checked_sub(COUNTS).unwrap();
        assert!(!Told { at: old, ..told() }.counts(data));
        // What a link leads to can change without anybody seeing that here.
        std::os::unix::fs::symlink(data.join("opencode.db"), data.join("other.db")).unwrap();
        assert!(files(data).is_none());
    }
}
