//! What OpenCode does outside of Starfen, such as in a terminal. It never says which session someone
//! has open there, so that's the one in its folder where something happened last, since it began.

use std::{
    cmp::Reverse,
    collections::HashMap,
    hash::{DefaultHasher, Hash, Hasher},
    path::{Path, PathBuf},
    sync::Arc,
    time::{Duration, Instant, UNIX_EPOCH},
};

use anyhow::Result;
use serde_json::{Value, json};
use tokio::{task::spawn_blocking, time::timeout, try_join};

use super::{
    DATA, NAME, history, list,
    server::{Http, MARK, Refusal, Server, WAIT},
    text,
};
use crate::objects::Item;
use crate::working::{
    agent::{At, Elsewhere, Helped, Left, Past, Task, TaskKind, TaskStatus},
    agents::{
        programs::{Place, Programs, Running, is_running},
        visits::Visits,
    },
};

/// Where all of them write down what happens.
const FILES: [&str; 2] = ["opencode.db", "opencode.db-wal"];

/// What it's told to do if nobody has a session open in it: work for a script or an editor, or be the
/// server.
const OTHERS: [&str; 5] = ["run", "acp", "serve", "service", "api"];

/// How long a look may take, and how much of that to wait for a program that is busy. If one comes to
/// nothing, the next one has to wait.
const PATIENCE: Duration = Duration::from_secs(10);
const A_MOMENT: Duration = Duration::from_secs(2);
const PAUSE: Duration = Duration::from_secs(60);

/// What was seen up to now. It stays like this until something changes in those files.
#[derive(Default)]
pub struct Looks {
    files: Option<Files>,
    open: Vec<Elsewhere>,
    sessions: HashMap<String, Seen>,
    failed: Option<Instant>,
    /// What it tells about each session that is at work and not in its list: those are helpers.
    sent: HashMap<String, Value>,
    /// The file that each command in the background writes to.
    shells: HashMap<String, PathBuf>,
}

/// How long each file is, and when it was changed, in Unix time, in nanoseconds.
type Files = [(u64, u128); FILES.len()];

fn files(data: &Path) -> Option<Files> {
    let look = |name: &str| {
        let file = data.join(name).metadata().ok()?;
        let changed = file.modified().ok()?.duration_since(UNIX_EPOCH).ok()?;
        Some((file.len(), changed.as_nanos()))
    };
    let [all, newest] = FILES.map(look);
    Some([all?, newest.unwrap_or_default()])
}

impl Looks {
    /// The sessions that people have open.
    pub async fn look(
        &mut self,
        data: &Path,
        visits: &Visits<Server>,
        programs: &Arc<Programs>,
    ) -> Vec<Elsewhere> {
        let files = files(data);
        let may_look = self.failed.is_none_or(|then| then.elapsed() > PAUSE);
        // It doesn't write down that it waits for someone, nor that a helper is done.
        let helps = |open: &Elsewhere| open.background.iter().any(|one| is(one, TaskKind::Agent));
        let goes_on = self
            .open
            .iter()
            .any(|open| open.at != At::Rest || helps(open));
        if (files != self.files || goes_on) && may_look {
            let changed = files.map(|files| files.map(|(_, changed)| changed));
            let changed = changed.into_iter().flatten().max().unwrap_or_default();
            let version = u64::try_from(changed / 1_000_000).unwrap_or_default();
            let look = self.ask(data, visits, programs, version);
            let found = timeout(PATIENCE, look).await.ok().and_then(Result::ok);
            self.failed = found.is_none().then(Instant::now);
            self.files = files.filter(|_| found.is_some());
            self.open = found.unwrap_or_default();
        }
        self.open.retain(|open| is_running(open.process));
        self.open.clone()
    }

    async fn ask(
        &mut self,
        data: &Path,
        visits: &Visits<Server>,
        programs: &Arc<Programs>,
        version: u64,
    ) -> Result<Vec<Elsewhere>> {
        let (programs, data) = (programs.clone(), data.to_owned());
        let running = spawn_blocking(move || running(&programs, &data)).await?;
        if running.is_empty() {
            return Ok(Vec::new());
        }
        let server = visits.one_within(A_MOMENT).await?;
        let found = self.read(&server.http, running, version).await;
        visits.done(server, found.is_ok());
        Ok(found?)
    }

    async fn read(
        &mut self,
        http: &Http,
        mut running: Vec<Open>,
        version: u64,
    ) -> Result<Vec<Elsewhere>, Refusal> {
        let since = running.iter().map(Open::began).min().unwrap_or_default();
        let path = format!("/api/session?parentID=null&order=desc&limit={MOST}");
        let (all, active) = try_join!(http.get(&path), http.get("/api/session/active"))?;
        let is_new = |session: &&Value| updated(session) >= since;
        let mut sessions: Vec<_> = list(&all).filter(is_new).cloned().collect();
        for named in running.iter().filter_map(|one| one.named.as_ref()) {
            if !sessions.iter().any(|session| session["id"] == **named)
                && let Ok(session) = http.get(&format!("/api/session/{named}")).await
            {
                sessions.push(session);
            }
        }
        sessions.sort_by_key(|session| Reverse(updated(session)));
        let mut before = std::mem::take(&mut self.sessions);
        let mut found = Vec::new();
        let mut is_news = false;
        for session in &sessions {
            let id = text(&session["id"]);
            let before = before.remove(&id);
            let Some(one) = whose(session, before.as_ref(), &mut running) else {
                continue;
            };
            let is_active = !active[&id].is_null();
            let is_same = |seen: &Seen| seen.updated == updated(session) && seen.at == At::Rest;
            let seen = match before {
                Some(seen) if !is_active && is_same(&seen) => seen,
                before => {
                    is_news = true;
                    match look_at(http, session, is_active, one, before, version).await? {
                        Some(seen) => seen,
                        None => continue,
                    }
                }
            };
            // It can go on with one that the user doesn't look at any more.
            if !one.has_one || seen.at != At::Rest {
                one.has_one = true;
                found.extend(seen.show(session, one));
            }
            self.sessions.insert(id, seen);
        }
        self.help(http, &all, &active, &mut found).await;
        // A command can only begin where something happens. Its end changes nothing in its session.
        let had = |open: &Elsewhere| open.background.iter().any(|one| is(one, TaskKind::Command));
        if !found.is_empty() && (is_news || self.open.iter().any(had)) {
            self.run(http, &mut found).await;
        }
        Ok(found)
    }

    /// The helpers that are at work for those sessions: each has a session of its own.
    async fn help(&mut self, http: &Http, listed: &Value, active: &Value, found: &mut [Elsewhere]) {
        let is_listed = |id: &&String| list(listed).any(|session| session["id"] == ***id);
        let at_work = active.as_object().into_iter().flat_map(|all| all.keys());
        let at_work: Vec<_> = at_work.filter(|id| !is_listed(id)).take(MOST).collect();
        self.sent.retain(|id, _| at_work.contains(&id));
        for id in at_work {
            // Whose it is doesn't change. One that it can't tell about now is asked for next time.
            if !self.sent.contains_key(id)
                && let Ok(about) = http.get(&format!("/api/session/{id}")).await
            {
                self.sent.insert(id.clone(), about);
            }
        }
        for (id, about) in &self.sent {
            let sender = sender(&self.sent, about);
            if let Some(open) = found.iter_mut().find(|open| open.session.id == sender) {
                open.background.push(Left::helper(task(id, about)));
            }
        }
        for open in found {
            let order = |one: &Left| (one.task.started_at, one.task.id.clone());
            open.background.sort_by_key(order);
        }
    }

    /// The commands that run in the background of those sessions, or of their helpers.
    async fn run(&mut self, http: &Http, found: &mut [Elsewhere]) {
        let mut running = Vec::new();
        for open in found {
            let whose = format!("sessionID={}&descendants=true", open.session.id);
            let path = format!("/api/experimental/job?{whose}&status=running");
            // An older one doesn't know this question. Then it only has no commands here.
            let jobs = http.get(&path).await.unwrap_or_default();
            for job in list(&jobs).filter(|job| job["shellID"].is_string()) {
                let shell = text(&job["shellID"]);
                let path = match self.shells.remove(&shell) {
                    Some(path) => path,
                    None => written(http, &shell, &open.workspace).await,
                };
                let task = command(job);
                open.background.push(Left {
                    task,
                    path: path.clone(),
                });
                running.push((shell, path));
            }
        }
        // Where one writes to doesn't change. One that couldn't be asked about is asked for next time.
        let known = running.into_iter();
        self.shells = known.filter(|(_, path)| path.is_absolute()).collect();
    }
}

fn is(one: &Left, kind: TaskKind) -> bool {
    one.task.kind == Some(kind)
}

/// How far up to look for who sent a helper off: a helper can send off one of its own.
const DEEP: usize = 4;

/// The session that a helper works for in the end.
fn sender<'a>(sent: &'a HashMap<String, Value>, mut about: &'a Value) -> &'a str {
    for _ in 0..DEEP {
        match about["parentID"].as_str().and_then(|up| sent.get(up)) {
            Some(up) => about = up,
            None => break,
        }
    }
    about["parentID"].as_str().unwrap_or_default()
}

/// The task of a helper. Its session is called what the call that sent it off says that it does.
fn task(id: &str, about: &Value) -> Task {
    let title = about["title"].as_str().map(str::trim);
    let title = title
        .filter(|title| !title.is_empty())
        .unwrap_or("A helper");
    let mut task = Task::new(id.to_owned(), title.to_owned());
    task.started_at = about["time"]["created"].as_i64().map(|at| at / 1000);
    task
}

/// The task of a command in the background, from what OpenCode calls a job.
fn command(job: &Value) -> Task {
    let command = text(&job["command"]);
    let names = [job["title"].as_str().unwrap_or_default(), &command];
    let name = names.into_iter().find(|name| !name.is_empty());
    let mut task = Task::new(text(&job["id"]), name.unwrap_or("A command").to_owned());
    task.runs(&command);
    task.kind = Some(TaskKind::Command);
    task.started_at = job["time"]["started"].as_i64().map(|at| at / 1000);
    task
}

/// The file that a command writes to, if it's on this computer. Empty if nobody can tell.
async fn written(http: &Http, shell: &str, folder: &Path) -> PathBuf {
    let about = http.look(&format!("/api/shell/{shell}"), folder).await;
    let path = PathBuf::from(text(&about.unwrap_or_default()["file"]));
    // A file with another name isn't one of those.
    let name = format!("{shell}.out");
    match path.is_absolute() && path.file_name().is_some_and(|file| file == &*name) {
        true => path,
        false => PathBuf::new(),
    }
}

/// What OpenCode says first to a helper, before what it's asked for.
const SENT_OFF: &str = "You are a subagent spawned by another session.\n";

/// A helper of a session, with what was said and done in it. `None` if it isn't one of that session.
pub async fn helped(
    visits: &Visits<Server>,
    session: &str,
    helper: &str,
) -> anyhow::Result<Option<Helped>> {
    let server = visits.one().await?;
    let about = timeout(WAIT, about(&server.http, session, helper)).await;
    visits.done(server, matches!(about, Ok(Ok(_))));
    let about = match about? {
        Err(refusal) if refusal.is_lost() => None,
        about => about?,
    };
    let Some((about, at_work)) = about else {
        return Ok(None);
    };
    let mut task = task(helper, &about);
    task.kind = Some(TaskKind::Agent);
    if !at_work {
        task.status = TaskStatus::Completed;
    }
    let mut items = history::so_far(visits, helper, at_work).await?;
    if let Some(asked) = items.iter_mut().find(|item| item.role() == Some("user")) {
        let mut body = asked.body().clone();
        if let Some(words) = body.pointer_mut("/content/0/text")
            && let Some(own) = words.as_str().and_then(|all| all.strip_prefix(SENT_OFF))
        {
            *words = json!(own);
            *asked = Item::stored(body);
        }
    }
    Ok(Some(Helped { task, items }))
}

/// What it tells about a helper, and whether that's at work. `None` if that session didn't send it off.
async fn about(http: &Http, session: &str, helper: &str) -> Result<Option<(Value, bool)>, Refusal> {
    let path = |id: &str| format!("/api/session/{id}");
    let its = path(helper);
    let (about, active) = try_join!(http.get(&its), http.get("/api/session/active"))?;
    // A helper can send off one of its own, so the session can be further up.
    let mut sender = about["parentID"].clone();
    for _ in 1..DEEP {
        if sender == session || sender.is_null() {
            break;
        }
        let mut up = http.get(&path(&text(&sender))).await?;
        sender = up["parentID"].take();
    }
    let at_work = !active[helper].is_null();
    Ok((sender == session).then_some((about, at_work)))
}

/// One that runs, and that someone may have a session open in.
struct Open {
    program: Running,
    place: Place,
    /// The session that it was started with.
    named: Option<String>,
    /// Whether it has one that it shows.
    has_one: bool,
}

impl Open {
    /// In Unix time, in milliseconds.
    fn began(&self) -> i64 {
        self.program.since.cast_signed() * 1000
    }
}

/// How many sessions to look at.
const MOST: usize = 50;

/// When something happened in a session, in Unix time, in milliseconds.
fn updated(session: &Value) -> i64 {
    let time = ["updated", "busy", "idle"].map(|name| session["time"][name].as_i64());
    time.into_iter().flatten().max().unwrap_or_default()
}

/// Those that people started, the newest first.
fn running(programs: &Programs, data: &Path) -> Vec<Open> {
    let mut running = programs.named(NAME, DATA);
    running.retain(|one| {
        let is_other = one
            .arguments
            .get(1)
            .is_some_and(|word| OTHERS.contains(&&**word));
        let elsewhere = one.variable.as_ref().filter(|folder| !folder.is_empty());
        !is_other && elsewhere.is_none_or(|folder| Path::new(folder).join(NAME) == data)
    });
    running.sort_by_key(|one| Reverse(one.since));
    let ids: Vec<_> = running.iter().map(|one| (one.id, one.since)).collect();
    let places = programs.places(&ids).into_iter();
    let open = running
        .into_iter()
        .zip(places)
        .filter_map(|(program, place)| {
            let words = &program.arguments;
            // With this, it goes on in a copy.
            let is_copy = words.iter().any(|word| word == "--fork");
            let named = words
                .iter()
                .find_map(|word| Some(&word[word.find("ses_")?..]));
            let named = named.filter(|_| !is_copy).map(str::to_owned);
            Some(Open {
                place: place.filter(|place| !place.is_ours)?,
                program,
                named,
                has_one: false,
            })
        });
    open.collect()
}

/// Who has a session open: who was started with it or had it before, or else who can have it, and
/// has none yet.
fn whose<'a>(
    session: &Value,
    before: Option<&Seen>,
    running: &'a mut [Open],
) -> Option<&'a mut Open> {
    let is_named = |one: &Open| one.named.as_deref() == session["id"].as_str();
    let had_it = |one: &Open| before.is_some_and(|seen| seen.process == one.program.id);
    let known = running.iter().position(is_named);
    if let Some(at) = known.or_else(|| running.iter().position(had_it)) {
        return Some(&mut running[at]);
    }
    // Nobody chose who does the work for a script.
    if !session["metadata"][MARK].is_null() || session["agent"].is_null() {
        return None;
    }
    let folder = Path::new(session["location"]["directory"].as_str()?);
    let updated = updated(session);
    let could = running.iter_mut();
    let could = could.filter(|one| one.program.folder == folder && one.began() <= updated);
    could.min_by_key(|one| one.has_one)
}

/// A session, as it was at the last look.
struct Seen {
    process: u32,
    /// When something happened, in milliseconds.
    updated: i64,
    /// Tells its newest message from what that was before.
    newest: u64,
    at: At,
    version: u64,
}

/// `None` as long as nothing was said there.
async fn look_at(
    http: &Http,
    session: &Value,
    is_active: bool,
    one: &Open,
    before: Option<Seen>,
    version: u64,
) -> Result<Option<Seen>, Refusal> {
    let updated = updated(session);
    let path = format!("/api/session/{}", text(&session["id"]));
    let (newest, is_all) = http.newest(&text(&session["id"]), 1).await?;
    if newest.is_empty() && is_all {
        return Ok(None);
    }
    // It waits for whatever it asked for, and there's no answer to that yet.
    let waits = async |what: &str| {
        let open = http.get(&format!("{path}/{what}")).await?;
        Ok::<_, Refusal>(list(&open).next().is_some())
    };
    let at = match is_active {
        false => At::Rest,
        true if waits("form").await? || waits("permission").await? => At::Question,
        true => At::Work,
    };
    let mut print = DefaultHasher::new();
    list(&json!(newest)).for_each(|one| one.to_string().hash(&mut print));
    let print = print.finish();
    let version = match &before {
        Some(seen) if seen.newest == print && seen.at == at => seen.version,
        Some(seen) => version.max(seen.version + 1),
        None => version,
    };
    Ok(Some(Seen {
        process: one.program.id,
        updated,
        newest: print,
        at,
        version,
    }))
}

impl Seen {
    fn show(&self, session: &Value, one: &Open) -> Option<Elsewhere> {
        // It has none until it knows what this is about.
        let title = session["title"].as_str().unwrap_or("New session");
        Some(Elsewhere {
            session: Past::new(text(&session["id"]), title, self.updated / 1000)?,
            workspace: text(&session["location"]["directory"]).into(),
            app: one.place.app.clone(),
            process: one.program.id,
            at: self.at,
            since: one.began() / 1000,
            size: self.version,
            background: Vec::new(),
        })
    }
}
