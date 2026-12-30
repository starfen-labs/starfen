//! What Codex does outside of Starfen: in a terminal, in an editor, or in an app. Whoever has a
//! thread open has the lock of a file, and writes down in another one all that happens.

use std::{
    collections::HashMap,
    fs::File,
    io::{BufRead, BufReader, Seek, SeekFrom},
    iter,
    os::unix::fs::MetadataExt,
    path::{Path, PathBuf},
    time::{Duration, Instant, SystemTime, UNIX_EPOCH},
};

use jiff::Timestamp;
use serde_json::Value;

use super::{
    homes::{self, Homes},
    server, text,
};
use crate::working::{
    agent::{At, Elsewhere, Left, Past, Task, TaskKind, TaskStatus},
    agents::{
        locks,
        programs::{Place, Programs, readable},
    },
};

/// Where the locks are in its home, and where the names that the user gave threads.
const LOCKS: &str = "thread-writer-locks";
const NAMES: &str = "session_index.jsonl";

/// What editors write before the user's own words when they add what is open there.
const OWN_WORDS: &str = "## My request for Codex:";

/// How often to look for one with another home.
const SEARCH: Duration = Duration::from_secs(10);

/// To tidy up, it takes the lock of one thread after the other, each for less than this.
const MOMENT: Duration = Duration::from_secs(1);

/// Whoever begins a thread has it open after this much time, in milliseconds.
const AT_ONCE: i64 = 10_000;

/// How much of the end of a thread to read, and how much of the beginning until the user says
/// something. That is long, because its instructions and what the user added come before that.
const END: u64 = 256 << 10;
const BEGINNING: u64 = 8 << 20;

/// How many copies of copies to follow back to the beginning of a thread.
const FAR: usize = 20;

/// What was seen up to now, so that the next look only has to read what is new.
#[derive(Default)]
pub struct Looks {
    searched: Option<Instant>,
    /// Those that someone has open. It's `None` for one that nobody gets to see.
    threads: HashMap<Lock, Option<Thread>>,
    /// By the folder that they are in.
    names: HashMap<PathBuf, Names>,
    /// The thread that sent each helper off, by the helper's own. One of them can send off another.
    sent_by: HashMap<String, String>,
}

/// The lock of a thread that someone has open.
#[derive(Clone, PartialEq, Eq, Hash)]
struct Lock {
    file: PathBuf,
    /// This tells the file from an earlier one at the same place.
    inode: u64,
    /// When the thread was opened, in Unix time, in milliseconds.
    since: i64,
}

impl Lock {
    fn home(&self) -> &Path {
        let folder = self.file.parent().and_then(Path::parent);
        folder.unwrap_or(&self.file)
    }

    fn thread(&self) -> &str {
        let name = self.file.file_stem().and_then(|name| name.to_str());
        name.unwrap_or_default()
    }
}

/// The locks in a home that someone has right now.
fn held(home: &Path) -> Vec<Lock> {
    let files = home.join(LOCKS).read_dir().into_iter().flatten().flatten();
    let locks = files.filter_map(|file| {
        let about = file.metadata().ok()?;
        let since = about.modified().ok()?;
        let lock = Lock {
            file: file.path(),
            inode: about.ino(),
            since: milliseconds(since)?,
        };
        let is_brief = since.elapsed().is_ok_and(|age| age < MOMENT);
        // There is one more, for all of them. Its name begins with a dot.
        let is_thread = !lock.thread().starts_with('.');
        (is_thread && !is_brief && locks::is_held(&lock.file)).then_some(lock)
    });
    locks.collect()
}

impl Looks {
    /// The threads that people have open.
    pub fn look(&mut self, homes: &Homes, programs: &Programs) -> Vec<Elsewhere> {
        if self.searched.is_none_or(|then| then.elapsed() > SEARCH) {
            self.searched = Some(Instant::now());
            for one in programs.named("codex", server::HOME) {
                let home = one.variable.filter(|home| !home.is_empty());
                home.iter().for_each(|home| homes.add(Path::new(home)));
            }
        }
        let homes = homes.all();
        let homes = homes
            .iter()
            .filter_map(|one| one.host.home.canonicalize().ok());
        let held: Vec<_> = homes.flat_map(|home| held(&home)).collect();
        self.threads.retain(|lock, _| held.contains(lock));
        let new = held
            .into_iter()
            .filter(|lock| !self.threads.contains_key(lock));
        self.meet(new.collect(), programs);
        let (mut open, mut helpers) = (Vec::new(), Vec::new());
        self.sent_by.clear();
        for (lock, thread) in &mut self.threads {
            let Some(thread) = thread.as_mut() else {
                continue;
            };
            if !thread.has_rollout(lock) {
                continue;
            }
            if let Some((parent, task)) = thread.helps(lock) {
                self.sent_by.insert(lock.thread().to_owned(), parent);
                helpers.extend(task);
                continue;
            }
            let names = self.names.entry(lock.home().to_owned()).or_default();
            open.extend(thread.look(lock, names));
        }
        // They come in no order, and a list that changes all the time is hard to read.
        helpers.sort_by(|a: &Task, b| (a.started_at, &a.id).cmp(&(b.started_at, &b.id)));
        for task in helpers {
            let top = self.top(&task.id).to_owned();
            if let Some(one) = open.iter_mut().find(|one| one.session.id == top) {
                one.background.push(Left::helper(task));
            }
        }
        open
    }

    /// The thread that people have open, if this is its helper, or a helper of one of those.
    fn top<'a>(&'a self, thread: &'a str) -> &'a str {
        let mut top = thread;
        for _ in 0..FAR {
            match self.sent_by.get(top) {
                Some(above) => top = above,
                None => break,
            }
        }
        top
    }

    /// The task of a helper that this thread sent off, or `None` if it's none of those. One that
    /// isn't at work is done, and so is one that nobody has open anymore.
    pub fn helper(&self, home: &Path, thread: &str, helper: &str) -> Option<Task> {
        let mut known = self.threads.iter();
        let known = known.find(|(lock, _)| lock.thread() == helper);
        let open = known.and_then(|(lock, one)| Some((lock, one.as_ref()?.rollout.as_ref()?)));
        // The thread that began it all is told too, which is this one for a helper's helper.
        let is_its = |rollout: &Rollout| {
            let above = [rollout.sent_by(), rollout.about["session_id"].as_str()];
            rollout.sent_by().is_some()
                && (above.contains(&Some(thread)) || self.top(helper) == thread)
        };
        let mut task = match open {
            Some((lock, rollout)) => {
                let mut task = is_its(rollout).then(|| rollout.task(helper, lock.since))?;
                if rollout.at(lock) == At::Rest {
                    task.status = TaskStatus::Completed;
                }
                task
            }
            None => {
                let rollout = Rollout::open(home, &homes::rollout(home, helper)?)?;
                let opened = homes::began(helper).unwrap_or_default();
                let mut task = is_its(&rollout).then(|| rollout.task(helper, opened))?;
                task.status = TaskStatus::Completed;
                task
            }
        };
        task.kind = Some(TaskKind::Agent);
        Some(task)
    }

    /// The call that asks the user something in a thread that someone has open, if they didn't answer
    /// yet.
    pub fn question(&self, thread: &str) -> Option<Value> {
        let mut open = self.threads.iter();
        let (_, thread) = open.find(|(lock, _)| lock.thread() == thread)?;
        thread.as_ref()?.rollout.as_ref()?.question.clone()
    }

    /// Find out who has these open. Whoever has one keeps it, so this is only needed once.
    fn meet(&mut self, new: Vec<Lock>, programs: &Programs) {
        if new.is_empty() {
            return;
        }
        let files: Vec<_> = new.iter().map(|lock| &*lock.file).collect();
        let holders = locks::holders(&files);
        let holder = |lock: &Lock| holders.get(&lock.file).copied().unwrap_or_default();
        let since = |lock: &Lock| lock.since.cast_unsigned();
        let running: Vec<_> = new.iter().map(|lock| (holder(lock), since(lock))).collect();
        let open = locks::open_files(&running.iter().map(|(id, _)| *id).collect::<Vec<_>>());
        for (lock, place) in new.into_iter().zip(programs.places(&running)) {
            // Those that Starfen started are conversations of its own.
            let thread = place.filter(|place| !place.is_ours).map(|place| {
                let name = |file: &&PathBuf| file.file_name().map(ToOwned::to_owned);
                let is_it = |file: &&PathBuf| {
                    let name = file.file_name().and_then(|name| name.to_str());
                    let name = name.filter(|name| name.ends_with(".jsonl"));
                    let is_its = name.is_some_and(|name| name.contains(lock.thread()));
                    is_its && file.starts_with(lock.home())
                };
                let file = open.iter().filter(is_it).max_by_key(name);
                Thread {
                    process: holder(&lock),
                    place,
                    rollout: file.and_then(|file| Rollout::open(lock.home(), file)),
                }
            });
            self.threads.insert(lock, thread);
        }
    }
}

/// A thread that someone has open.
struct Thread {
    process: u32,
    place: Place,
    /// There's none as long as nothing was said.
    rollout: Option<Rollout>,
}

impl Thread {
    /// Whether it has a file by now. There's none as long as nothing was said there.
    fn has_rollout(&mut self, lock: &Lock) -> bool {
        if self.rollout.is_none() {
            let file = homes::rollout(lock.home(), lock.thread());
            self.rollout = file.and_then(|file| Rollout::open(lock.home(), &file));
        }
        self.rollout.is_some()
    }

    /// The thread that sent it off, if it's a helper, and its task as long as it's at work.
    fn helps(&mut self, lock: &Lock) -> Option<(String, Option<Task>)> {
        let rollout = self.rollout.as_mut()?;
        let parent = rollout.sent_by()?.to_owned();
        let size = rollout.file.metadata().map_or(0, |about| about.len());
        rollout.read_on(size);
        let is_at_work = rollout.at(lock) != At::Rest;
        let task = is_at_work.then(|| rollout.task(lock.thread(), lock.since));
        Some((parent, task))
    }

    /// `None` if it isn't for people to see.
    fn look(&mut self, lock: &Lock, names: &mut Names) -> Option<Elsewhere> {
        let rollout = self.rollout.as_mut()?;
        if !rollout.is_shown() {
            return None;
        }
        let about = rollout.file.metadata().ok()?;
        rollout.read_on(about.len());
        names.read_on(lock.home());
        let title = names.of(lock.thread()).or(rollout.title.as_deref())?;
        let updated_at = milliseconds(about.modified().ok()?)? / 1000;
        Some(Elsewhere {
            session: Past::new(lock.thread().to_owned(), title, updated_at)?,
            workspace: rollout.folder.clone(),
            app: rollout.app(lock, &self.place),
            process: self.process,
            at: rollout.at(lock),
            since: lock.since / 1000,
            size: about.len(),
            background: Vec::new(),
        })
    }
}

/// The file with everything that happened in a thread, as far as it was read.
struct Rollout {
    home: PathBuf,
    file: PathBuf,
    /// What it says about the thread before anything else.
    about: Value,
    /// What the user said first.
    title: Option<String>,
    folder: PathBuf,
    /// Where the next line begins.
    read: u64,
    /// When its newest turn began, in Unix time, in milliseconds. `None` if that is over.
    turn: Option<i64>,
    /// The call that asks the user something, as long as they didn't answer.
    question: Option<Value>,
}

impl Rollout {
    fn open(home: &Path, file: &Path) -> Option<Self> {
        let (_, mut first) = lines(file, 0).next()?;
        let about = first["payload"].take();
        let mut rollout = Self {
            home: home.into(),
            file: file.into(),
            title: None,
            folder: about["cwd"].as_str()?.into(),
            about,
            read: 0,
            turn: None,
            question: None,
        };
        rollout.title = rollout.beginning();
        Some(rollout)
    }

    /// What the user said first. A helper can be a copy of the thread that sent it off, and what
    /// that began with isn't what the helper was asked.
    fn beginning(&self) -> Option<String> {
        let far = match self.sent_by() {
            Some(_) => 0,
            None => FAR,
        };
        beginning(&self.home, &self.file, BEGINNING, far)
    }

    /// The thread that sent it off, if it's a helper.
    fn sent_by(&self) -> Option<&str> {
        self.about["source"]["subagent"]["thread_spawn"]["parent_thread_id"].as_str()
    }

    /// The task that a helper is for whoever sent it off. It's called as where it runs in Starfen:
    /// by its place among the agents, or else by the first line of what it was asked.
    fn task(&self, id: &str, opened: i64) -> Task {
        let spawned = &self.about["source"]["subagent"]["thread_spawn"];
        let told = |name: &str| self.about[name].as_str().or(spawned[name].as_str());
        let asked = self.title.as_deref().and_then(|asked| {
            let mut lines = asked.lines().map(str::trim);
            lines.find(|line| !line.is_empty())
        });
        let names = [
            told("agent_path"),
            asked,
            told("agent_nickname"),
            told("agent_role"),
        ];
        let mut names = names.into_iter().flatten();
        let name = names.find(|name| !name.is_empty()).unwrap_or("A helper");
        let mut task = Task::new(id.to_owned(), name.to_owned());
        task.started_at = Some(self.turn.unwrap_or(opened) / 1000);
        task
    }

    /// Whether people see it where it's open. Scripts and helpers have threads too.
    fn is_shown(&self) -> bool {
        let source = &self.about["source"];
        // An app doesn't have to say that it is one.
        let is_open = matches!(source.as_str(), Some("cli" | "vscode"))
            || source.is_null()
            || source["custom"].is_string();
        let whose = &self.about["thread_source"];
        let is_side_talk = self.about["attached_thread"] == true;
        is_open && (whose.is_null() || whose == "user") && !is_side_talk
    }

    fn read_on(&mut self, size: u64) {
        if size.saturating_sub(self.read) > END {
            // Only the end tells what it's at. A turn that began before that goes on there.
            self.title = self.title.take().or_else(|| self.beginning());
            self.read = size - END;
            self.turn = lines(&self.file, self.read).find_map(|(_, line)| time(&line));
            self.question = None;
        }
        if size > self.read {
            for (end, line) in lines(&self.file, self.read) {
                self.take(&line);
                self.read = end;
            }
        }
    }

    fn take(&mut self, line: &Value) {
        let what = &line["payload"];
        if line["type"] == "turn_context"
            && let Some(folder) = what["cwd"].as_str()
        {
            self.folder = folder.into();
        }
        match what["type"].as_str() {
            Some("task_started" | "turn_started") => {
                self.turn = time(line);
                self.question = None;
            }
            Some("task_complete" | "turn_complete" | "turn_aborted") => {
                self.turn = None;
                self.question = None;
            }
            Some("function_call") if what["name"] == "request_user_input" => {
                self.question = Some(what.clone());
            }
            Some("function_call_output") => {
                let is_answer = |asked: &mut Value| asked["call_id"] == what["call_id"];
                self.question.take_if(is_answer);
            }
            _ if self.title.is_none() => self.title = said(line),
            _ => {}
        }
    }

    /// What it's at. It never writes down that it waits for permission, so then it seems to work.
    fn at(&self, lock: &Lock) -> At {
        // What it did when it was opened before is over, even if it had no time to say so.
        match self.turn.filter(|began| *began >= lock.since) {
            None => At::Rest,
            Some(_) if self.question.is_some() => At::Question,
            Some(_) => At::Work,
        }
    }

    /// The app that it runs in, as people call it, if anyone knows.
    fn app(&self, lock: &Lock, place: &Place) -> Option<String> {
        let named = match self.about["originator"].as_str().unwrap_or_default() {
            // That is itself, in a terminal.
            "codex-tui" | "codex_cli_rs" => None,
            // Other editors have the same extension.
            "codex_vscode" => return place.app.clone().or(Some("VS Code".into())),
            "Codex Desktop" => Some("Codex".into()),
            name => readable(name),
        };
        // This is who began the thread, and it can be open somewhere else by now.
        let began = homes::began(lock.thread()).unwrap_or_default();
        match lock.since - began < AT_ONCE {
            true => named.or(place.app.clone()),
            false => place.app.clone().or(named.filter(|_| !place.has_terminal)),
        }
    }
}

/// What the user called threads. The newest name of one comes last.
#[derive(Default)]
struct Names {
    all: HashMap<String, String>,
    read: u64,
}

impl Names {
    fn read_on(&mut self, home: &Path) {
        let file = home.join(NAMES);
        let size = file.metadata().map_or(0, |about| about.len());
        if size < self.read {
            *self = Self::default();
        }
        if size > self.read {
            for (end, line) in lines(&file, self.read) {
                let (thread, name) = (text(&line["id"]), text(&line["thread_name"]));
                self.all.insert(thread, name);
                self.read = end;
            }
        }
    }

    fn of(&self, thread: &str) -> Option<&str> {
        let name = self.all.get(thread)?.trim();
        (!name.is_empty()).then_some(name)
    }
}

/// What the user said first in a thread, if that is in the first `size` bytes of its file.
fn beginning(home: &Path, file: &Path, size: u64, far: usize) -> Option<String> {
    let mut lines = lines(file, 0).take_while(|(end, _)| *end <= size);
    // What came before is still where this was copied from.
    let base = lines.next()?.1["payload"]["history_base"].take();
    let before = base["thread_id"].as_str().filter(|_| far > 0);
    let before = before.and_then(|id| homes::rollout(home, id));
    let before = before.and_then(|file| {
        let size = base["end_byte_offset"].as_u64()?.min(BEGINNING);
        beginning(home, &file, size, far - 1)
    });
    before.or_else(|| lines.find_map(|(_, line)| said(&line)))
}

/// What the user said, if a line says that.
fn said(line: &Value) -> Option<String> {
    let what = &line["payload"];
    let said = match what["type"].as_str()? {
        "user_message" => text(&what["message"]),
        "item_completed" if what["item"]["type"] == "UserMessage" => {
            let parts = what["item"]["content"].as_array()?.iter();
            let texts = parts.filter_map(|part| part["text"].as_str());
            texts.collect::<Vec<_>>().join("\n")
        }
        _ => return None,
    };
    let said = said.split_once(OWN_WORDS).map_or(&*said, |(_, own)| own);
    // Codex calls it the same if they only gave it a picture.
    let said = match said.trim() {
        "" => "[Image]",
        said => said,
    };
    Some(said.to_owned())
}

/// The lines of a file, beginning at some place in it. Each comes with where the next one begins. One
/// that isn't written to its end yet isn't there, and what isn't JSON is null.
fn lines(file: &Path, from: u64) -> impl Iterator<Item = (u64, Value)> + use<> {
    let file = File::open(file).and_then(|mut file| {
        file.seek(SeekFrom::Start(from))?;
        Ok(BufReader::new(file))
    });
    let (mut file, mut end) = (file.ok(), from);
    iter::from_fn(move || {
        let mut line = Vec::new();
        file.as_mut()?.read_until(b'\n', &mut line).ok()?;
        if !line.ends_with(b"\n") {
            return None;
        }
        end += line.len() as u64;
        Some((end, serde_json::from_slice(&line).unwrap_or_default()))
    })
}

/// When a line was written, in Unix time, in milliseconds.
fn time(line: &Value) -> Option<i64> {
    let time: Timestamp = line["timestamp"].as_str()?.parse().ok()?;
    Some(time.as_millisecond())
}

fn milliseconds(time: SystemTime) -> Option<i64> {
    let since = time.duration_since(UNIX_EPOCH).ok()?;
    i64::try_from(since.as_millis()).ok()
}
