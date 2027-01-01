//! Computers for agents and people: virtual machines on this one, which any agent can use. This
//! file knows all of them, and whose turn it is.

mod backups;
mod commands;
mod folders;
mod gate;
mod hold;
mod images;
mod lima;
mod linux;
mod parts;
mod room;
pub mod screen;
mod settings;
mod shape;

use std::{
    fs,
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex, MutexGuard, PoisonError, Weak,
        atomic::{AtomicUsize, Ordering},
    },
    time::Duration,
};

use anyhow::{Context, Result, ensure};
use futures_util::future::join_all;
use jiff::civil::Time;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};
use tokio::{
    net::UnixStream,
    sync::{Mutex as Turnstile, Notify, OwnedMutexGuard, watch},
    task::JoinHandle,
    time::{Instant, sleep},
};
use tracing::{debug, error, info, warn};

use crate::{
    config::{load, save},
    objects::{Invalid, now, zone},
    random::random_hex,
};
use backups::Backups;
pub use backups::last_due;
pub use commands::{Ended, Running};
pub use folders::Folder;
pub use gate::Gate;
use images::{Image, Images};
use lima::{Lima, State};
use linux::SETUP;
pub use parts::Part;
use parts::Parts;
use room::leave_out;
use screen::{Act, Screen};
pub use settings::Settings;
use settings::{Host, Size};
pub use shape::Shape;
use shape::Shaped;

/// Nobody uses it for this many minutes, so it's switched off. All that's in it stays.
const IDLE: i64 = 30;

/// Nobody watches or does anything for this many minutes, so the user isn't using it any longer.
const AWAY: i64 = 10;

/// What a new computer needs, in bytes. Later it can become more.
const ROOM: u64 = 8 << 30;

/// How often to look for what nobody will use again.
const TIDY: Duration = Duration::from_secs(24 * 60 * 60);

/// What the user decided about all of them.
const SETTINGS: &str = "settings.json";

/// How long a screen may take to come up.
const SCREEN: Duration = Duration::from_secs(60);

/// How long to wait at most until nothing moves on a screen, before an agent sees it, and before it
/// presses something that could have moved.
const STILL: Duration = Duration::from_secs(4);
const ALMOST_STILL: Duration = Duration::from_millis(1_500);

/// The longest part of making one, so it's good to know that it's not stuck.
const FIRST_START: &str = "Starting it for the first time";

/// Where things come from.
pub struct Sources {
    /// Where `limactl` is, if not at one of the usual places.
    pub limactl: Option<PathBuf>,
    /// The folder with Debian's images.
    pub debian: String,
}

impl Default for Sources {
    fn default() -> Self {
        Self {
            limactl: None,
            debian: images::DEBIAN.into(),
        }
    }
}

pub struct Computers {
    me: Weak<Self>,
    folder: PathBuf,
    /// The files that the user gave agents. Each computer sees them, unless the user chose otherwise.
    files: PathBuf,
    lima: Option<Arc<Lima>>,
    images: Images,
    settings: Mutex<Settings>,
    host: Host,
    backups: Backups,
    all: Mutex<Vec<Arc<Computer>>>,
    /// Only one at a time is prepared, because that keeps the connection and the disk busy.
    making: Arc<Turnstile<()>>,
}

pub struct Computer {
    pub id: String,
    about: Mutex<About>,
    status: watch::Sender<Status>,
    /// How far it is, while it's made.
    progress: Mutex<Progress>,
    hand: watch::Sender<Hand>,
    /// What the agent needs the user to do there, while it waits for that.
    request: Mutex<Option<String>>,
    /// How many clients look at its screen.
    viewers: AtomicUsize,
    /// How many commands run in it.
    commands: AtomicUsize,
    /// Those that wait until the user is done. See [`Computer::held`].
    held: watch::Sender<Vec<u32>>,
    /// Says that one has begun while it was already the user's turn.
    begun: Notify,
    /// What agents were told about its screen.
    parts: Mutex<Parts>,
    /// How its screen is, if not as agents know it.
    shape: Turnstile<Option<Shaped>>,
    /// What's happening with it.
    work: Mutex<Option<JoinHandle<()>>>,
}

/// What's written down about a computer.
#[derive(Clone, Deserialize, Serialize)]
pub struct About {
    id: String,
    pub name: String,
    /// The ID of an image that Starfen prepares, or the address of another one.
    image: String,
    created_at: i64,
    last_active_at: i64,
    pub has_screen: bool,
    is_set_up: bool,
    /// Which `linux::SETUP` that was.
    #[serde(default)]
    setup: String,
    /// The user doesn't want it any longer, but it may still be there.
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    is_gone: bool,
    /// How large it is, or will be when it starts again. Without that, it's what Lima gives.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    size: Option<Size>,
    /// How large Lima made it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    sized: Option<Size>,
    /// The folders of this computer that it sees, or will when it starts again. Only the user
    /// chooses them. Without that, it only sees the files that the user gave agents.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    folders: Option<Vec<Folder>>,
    /// Those that Lima gave it.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    mounted: Option<Vec<Folder>>,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Status {
    Stopped,
    /// It's made for the first time. See [`Progress`].
    Preparing,
    Starting,
    Running,
    Stopping,
    Failed(String),
}

/// How far something is that takes minutes.
#[derive(Clone, Default, Serialize)]
struct Progress {
    doing: &'static str,
    percent: u8,
}

/// Whose turn it is. Only one of them can use the mouse and the keyboard.
#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Hand {
    #[default]
    Agent,
    User,
}

/// Something to do on a screen, and the part that it's for, if the agent said that by its number.
pub struct Step {
    pub act: Act,
    pub part: Option<Part>,
}

/// What came of something that the agent did on a screen.
pub enum Acted {
    Done(Seen),
    /// What the next thing was for isn't there any longer. This many were done before.
    Gone(usize, Seen),
    /// It's the user's turn since then. This many things were done before.
    Interrupted(usize),
}

/// How a screen looks now.
pub struct Seen {
    /// As a PNG.
    pub picture: Vec<u8>,
    /// What can be pressed or filled in, in words for a model. Not every screen says that.
    pub list: Option<String>,
}

impl Computers {
    /// `home` is the folder that holds everything Starfen keeps.
    pub fn open(home: &Path, sources: Sources) -> Result<Arc<Self>> {
        let folder = home.join("computers");
        let all: Vec<About> = load(&folder.join("computers.json"))?;
        let images = Images::open(folder.join("images"), sources.debian)?;
        let settings = load(&folder.join(SETTINGS))?;
        let computers = Arc::new_cyclic(|me: &Weak<Self>| Self {
            me: me.clone(),
            lima: Lima::find(sources.limactl, folder.join("lima")).map(Arc::new),
            images,
            settings: Mutex::new(settings),
            host: Host::find(),
            backups: Backups::new(folder.join("backups")),
            folder,
            files: home.join("files"),
            all: Mutex::new(all.into_iter().map(Computer::new).map(Arc::new).collect()),
            making: Arc::default(),
        });
        tokio::spawn(keep_up(computers.me.clone()));
        for computer in lock(&computers.all).iter() {
            computers.look_after(computer);
        }
        Ok(computers)
    }

    /// What a computer can begin with, for clients.
    pub fn images(&self) -> Vec<Value> {
        let images = images::ALL.iter().map(|image| {
            json!({
                "id": image.id,
                "object": "image",
                "name": image.name,
                "description": image.about,
            })
        });
        images.collect()
    }

    /// All of them, the oldest first.
    pub fn all(&self) -> Vec<Arc<Computer>> {
        let all = lock(&self.all);
        let there = all.iter().filter(|one| !lock(&one.about).is_gone);
        there.cloned().collect()
    }

    pub fn get(&self, id: &str) -> Option<Arc<Computer>> {
        self.all().into_iter().find(|one| one.id == id)
    }

    /// What clients can know about a computer.
    pub fn show(&self, computer: &Computer) -> Value {
        let (about, status) = (computer.about(), computer.status());
        let progress = (status == Status::Preparing).then(|| lock(&computer.progress).clone());
        let stops_after = json!({ "anchor": "last_active_at", "minutes": IDLE });
        json!({
            "id": about.id,
            "object": "computer",
            "created_at": about.created_at,
            "name": about.name,
            "image": about.image,
            "status": match &status {
                Status::Stopped => "stopped",
                Status::Preparing => "preparing",
                Status::Starting => "starting",
                Status::Running => "running",
                Status::Stopping => "stopping",
                Status::Failed(_) => "failed",
            },
            "progress": progress,
            "error": match status {
                Status::Failed(reason) => Some(reason),
                _ => None,
            },
            "has_screen": about.has_screen,
            "size": about.size.unwrap_or_else(|| self.host.usual()),
            "folders": self.folders(&about),
            "backups": self.backups.of(&about.id),
            "controlled_by": computer.hand(),
            "request": *lock(&computer.request),
            "last_active_at": about.last_active_at,
            "stops_after": (!computer.is_at_work()).then_some(stops_after),
        })
    }

    /// Make a new computer, and begin to start it. Without a template, that takes a few minutes. `size`
    /// has what should be different from what the user set for new ones.
    pub fn create(
        &self,
        name: Option<&str>,
        image: Option<&str>,
        size: Option<Value>,
    ) -> Result<Arc<Computer>> {
        self.lima()?;
        let mut wanted = lock(&self.settings).size(self.host);
        if let Some(size) = size {
            wanted = wanted.patch(size, self.host)?;
        }
        let image = image.unwrap_or(images::ALL[0].id);
        let is_known = images::known(image).is_some();
        if !is_known && !image.starts_with("https://") {
            let message =
                format!("There's no image '{image}'. An address has to begin with https://.");
            return Err(Invalid::new("image", message).into());
        }
        let name = name.map(str::trim).filter(|name| !name.is_empty());
        let name = match name {
            Some(name) => name.chars().take(60).collect(),
            None => self.new_name(),
        };
        let computer = Arc::new(Computer::new(About {
            id: format!("computer_{}", random_hex::<4>()),
            name,
            image: image.into(),
            created_at: now(),
            last_active_at: now(),
            has_screen: is_known,
            is_set_up: is_known,
            setup: if is_known { print() } else { String::new() },
            is_gone: false,
            size: Some(wanted),
            sized: None,
            folders: None,
            mounted: None,
        }));
        self.look_after(&computer);
        lock(&self.all).push(computer.clone());
        self.save()?;
        self.start(&computer)?;
        Ok(computer)
    }

    fn look_after(&self, computer: &Arc<Computer>) {
        let computer = Arc::downgrade(computer);
        tokio::spawn(hold::look_after(self.me.clone(), computer));
    }

    fn new_name(&self) -> String {
        let all = self.all();
        let names = (2..).map(|n| format!("Computer {n}"));
        let mut names = ["Computer".to_owned()].into_iter().chain(names);
        let is_free = |name: &String| all.iter().all(|one| lock(&one.about).name != *name);
        names.find(is_free).unwrap_or_default()
    }

    /// Call it something else.
    pub fn rename(&self, computer: &Computer, name: &str) -> Result<()> {
        let name = name.trim();
        if name.is_empty() {
            return Err(Invalid::new("name", "A computer needs a name.").into());
        }
        lock(&computer.about).name = name.chars().take(60).collect();
        self.save()
    }

    /// Make it larger or smaller, with what's in `patch`. It is, once it starts again. Its disk can
    /// only grow.
    pub fn resize(&self, computer: &Computer, patch: Value) -> Result<()> {
        let about = computer.about();
        let usual = self.host.usual();
        let size = about.size.unwrap_or(usual).patch(patch, self.host)?;
        let has = about.sized.unwrap_or(usual).disk_gb;
        if size.disk_gb < has {
            let message = format!("A disk can only grow, and this one holds {has} GB already.");
            return Err(Invalid::new("size", message).into());
        }
        lock(&computer.about).size = Some(size);
        self.save()
    }

    /// Let it see these folders of this computer, once it starts again. Each one has to be there,
    /// and Starfen's own folder and all that's blocked must not be in there. The caller checks that.
    pub fn show_folders(&self, computer: &Computer, folders: Vec<Folder>) -> Result<()> {
        folders::check(&folders)?;
        lock(&computer.about).folders = Some(folders);
        self.save()
    }

    /// The folders that it sees, or will see.
    fn folders(&self, about: &About) -> Vec<Folder> {
        let usual = || vec![Folder::read_only(self.files.clone())];
        about.folders.clone().unwrap_or_else(usual)
    }

    /// Put a copy of its disk back, from when it was taken. It has to be off. What's on the disk now
    /// is copied before, so that this can be undone too.
    pub fn restore(&self, computer: &Computer, backup: i64) -> Result<()> {
        let lima = self.lima()?;
        if !self.backups.of(&computer.id).contains(&backup) {
            let message = format!("There's no copy of it from {backup}.");
            return Err(Invalid::new("backup", message).into());
        }
        let work = lock(&computer.work);
        if computer.is_busy_with(&work) || !computer.status().is_off() {
            return Err(Invalid::new("backup", "Turn it off first.").into());
        }
        self.backups
            .restore(&computer.id, backup, &lima.disk(&computer.id), now())?;
        // It may have broken because of what was on its disk.
        computer.status.send_replace(Status::Stopped);
        drop(work);
        info!("{} is back to how it was at {backup}", computer.id);
        Ok(())
    }

    /// Copy a computer's disk, if that's due and it's off. Old copies go.
    fn back_up(&self, computer: &Computer, lima: &Lima) {
        let (id, now) = (&computer.id, now());
        let backups = lock(&self.settings).backups.clone();
        let disk = lima.disk(id);
        let due = backups.time().map(|at| last_due(now, at, &zone()));
        if let Some(due) = due
            && self
                .backups
                .is_due(id, &disk, due, computer.about().created_at)
        {
            let work = lock(&computer.work);
            if computer.is_busy_with(&work) || !computer.status().is_off() {
                return;
            }
            match self.backups.take(id, &disk, now) {
                Ok(_) => info!("{id} is copied"),
                Err(error) => warn!("can't copy {id}: {error:#}"),
            }
        }
        self.backups.keep(id, backups.keep_days, now);
    }

    /// At which time of day copies are taken, if they are, and for how many days they're kept.
    /// Everything that Starfen copies follows this, not only the computers.
    pub fn copies(&self) -> (Option<Time>, u32) {
        let backups = &lock(&self.settings).backups;
        (backups.time(), backups.keep_days)
    }

    /// What the user decided about all of them, for clients.
    pub fn show_settings(&self) -> Value {
        let mut settings = lock(&self.settings).show(self.host);
        // Each one sees it, unless the user chose otherwise.
        settings["files"] = json!(self.files);
        settings
    }

    /// The same with what's in `patch`, as in RFC 7396, if that's possible. Nothing changes yet.
    pub fn check_settings(&self, patch: Value) -> Result<Settings, Invalid> {
        lock(&self.settings).patch(patch, self.host)
    }

    /// From now on, this is what the user decided.
    pub fn keep_settings(&self, settings: Settings) -> Result<()> {
        let mut kept = lock(&self.settings);
        fs::create_dir_all(&self.folder)?;
        save(&self.folder.join(SETTINGS), &settings)?;
        *kept = settings;
        drop(kept);
        // A copy that's due by now is taken at once.
        let this = self.me.upgrade().context("it's on its way out")?;
        tokio::spawn(async move {
            if let Err(error) = this.look_around().await {
                warn!("can't look after the computers: {error:#}");
            }
        });
        Ok(())
    }

    /// Begin to start a computer, if it's off. [`Computer::ready`] waits for it.
    pub fn start(&self, computer: &Arc<Computer>) -> Result<()> {
        self.lima()?;
        let this = self.me.upgrade().context("it's on its way out")?;
        let one = computer.clone();
        computer.change(Status::Starting, |now| !now.is_on(), async move {
            let status = match this.bring_up(&one).await {
                Ok(()) => Status::Running,
                Err(error) => {
                    warn!("{} doesn't start: {error:#}", one.id);
                    Status::Failed(format!("{error:#}."))
                }
            };
            one.touch();
            one.status.send_replace(status);
            this.save_or_warn();
        });
        Ok(())
    }

    /// Begin to switch a computer off.
    pub fn stop(&self, computer: &Arc<Computer>) -> Result<()> {
        let lima = self.lima()?.clone();
        let this = self.me.upgrade().context("it's on its way out")?;
        let one = computer.clone();
        computer.change(Status::Stopping, Status::is_on, async move {
            if let Err(error) = lima.stop(&one.id).await {
                // It may not even have been made yet.
                info!("{} didn't have to stop: {error:#}", one.id);
            }
            one.hand.send_replace(Hand::default());
            one.status.send_replace(Status::Stopped);
            this.save_or_warn();
        });
        Ok(())
    }

    /// Take a computer away, with all that's in it.
    pub fn remove(&self, computer: &Arc<Computer>) -> Result<()> {
        lock(&computer.about).is_gone = true;
        self.save()?;
        let this = self.me.upgrade().context("it's on its way out")?;
        let one = computer.clone();
        computer.change(Status::Stopping, |_| true, async move {
            this.take_away(&one).await;
            one.status.send_replace(Status::Stopped);
        });
        Ok(())
    }

    async fn take_away(&self, computer: &Computer) {
        let Some(lima) = &self.lima else { return };
        let deleted = async {
            if lima.list().await?.contains_key(&computer.id) {
                lima.delete(&computer.id).await?;
            }
            self.images.forget(&computer.id).await;
            self.backups.forget(&computer.id);
            lock(&self.all).retain(|one| one.id != computer.id);
            self.save()
        };
        if let Err(error) = deleted.await {
            warn!("{} is still there: {error:#}", computer.id);
        }
    }

    /// Switch all of them off, because Starfen ends.
    pub async fn close_all(&self) {
        for computer in lock(&self.all).iter() {
            if let Some(work) = lock(&computer.work).take() {
                work.abort();
            }
        }
        let Some(lima) = self.lima.as_ref().filter(|_| !lock(&self.all).is_empty()) else {
            return;
        };
        let all = lima.list().await.unwrap_or_default();
        let running = all.iter().filter(|(_, state)| **state != State::Stopped);
        join_all(running.map(|(name, _)| lima.stop(name))).await;
        self.save_or_warn();
    }

    /// Make it run, however far it is.
    async fn bring_up(&self, computer: &Computer) -> Result<()> {
        let lima = self.lima()?;
        let id = &computer.id;
        let state = lima.list().await?.get(id).copied();
        if state.is_none() {
            computer.status.send_replace(Status::Preparing);
            self.make(computer, lima).await?;
        }
        if state == Some(State::Broken) {
            lima.stop(id).await?;
        }
        lock(&computer.parts).forget();
        // Nobody knows what happened to one that's still on from the last time.
        *computer.shape.lock().await = (state == Some(State::Running)).then(Shaped::default);
        let about = computer.about();
        // The user brought their own image, so nobody prepared it yet.
        let is_new = !about.is_set_up;
        if is_new {
            computer.status.send_replace(Status::Preparing);
            computer.tell(FIRST_START, 45);
        } else {
            computer.status.send_replace(Status::Starting);
        }
        if state != Some(State::Running) {
            let usual = self.host.usual();
            let size = about.size.unwrap_or(usual);
            if about.sized.unwrap_or(usual) != size {
                lima.resize(id, size).await?;
                lock(&computer.about).sized = Some(size);
            }
            // Starfen's own folder is always there. One of the user's may be gone by now.
            fs::create_dir_all(&self.files)?;
            let folders = self
                .folders(&about)
                .into_iter()
                .filter(|one| one.path.is_dir());
            let folders: Vec<_> = folders.collect();
            if about.mounted.as_ref() != Some(&folders) {
                lima.mount(id, &folders).await?;
                lock(&computer.about).mounted = Some(folders);
            }
            lima.start(id).await?;
        }
        if about.setup != print() {
            let mut has_screen = about.has_screen;
            let hear = |line: &str| {
                has_screen |= line == "@screen";
                computer.hear(line);
            };
            let kind = images::known(&about.image).map_or("own", |image| image.kind);
            let order = [kind, if is_new { "new" } else { "again" }];
            match lima.script(id, SETUP, &order, hear).await {
                Ok(()) => {
                    let mut about = lock(&computer.about);
                    (about.is_set_up, about.has_screen) = (true, has_screen);
                    about.setup = print();
                }
                Err(error) if is_new => return Err(error),
                // It still works as before. The next time, it tries again.
                Err(error) => warn!("{id} didn't get what's new: {error:#}"),
            }
            if is_new {
                self.images.forget(id).await;
            }
            computer.status.send_replace(Status::Starting);
        }
        if computer.about().has_screen {
            let end = Instant::now() + SCREEN;
            while let Err(error) = Screen::open(&lima.screen(id)).await {
                ensure!(Instant::now() < end, "there's no screen: {error:#}");
                sleep(Duration::from_millis(200)).await;
            }
        }
        Ok(())
    }

    /// Make a computer that isn't there yet.
    async fn make(&self, computer: &Computer, lima: &Arc<Lima>) -> Result<()> {
        computer.tell("Waiting for another one", 0);
        let one_at_a_time = self.making.clone().lock_owned().await;
        computer.tell("Getting ready", 0);
        fs::create_dir_all(&self.folder)?;
        let room = rustix::fs::statvfs(&self.folder)?;
        ensure!(
            room.f_bavail * room.f_frsize >= ROOM,
            "there isn't enough room on the disk. A new computer needs {} GB",
            ROOM >> 30
        );
        let about = computer.about();
        let Some(image) = images::known(&about.image) else {
            let get = |percent| computer.tell("Downloading the image", scale(percent, 0, 45));
            let file = self.images.from(&about.image, &computer.id, get).await?;
            return lima.create(&computer.id, &file).await;
        };
        let base = base_of(image);
        let there = lima.list().await?;
        if !there.contains_key(&base) {
            let draft = Draft::new(lima, one_at_a_time);
            let get = |percent| computer.tell("Downloading Debian", scale(percent, 0, 45));
            let file = self.images.debian(get).await?;
            computer.tell(FIRST_START, 45);
            lima.create(Draft::NAME, &file).await?;
            lima.start(Draft::NAME).await?;
            let hear = |line: &str| computer.hear(line);
            let order = [image.kind, "template"];
            lima.script(Draft::NAME, SETUP, &order, hear).await?;
            computer.tell("Almost ready", 95);
            lima.stop(Draft::NAME).await?;
            lima.rename(Draft::NAME, &base).await?;
            leave_out(&lima.folder(&base));
            drop(draft);
            // An older Starfen may have prepared it in another way.
            let kind = format!("base-{}-", image.kind);
            for old in there.keys().filter(|name| name.starts_with(&kind)) {
                let _ = lima.delete(old).await;
            }
        }
        lima.copy(&base, &computer.id).await
    }

    /// A picture of a screen for the user, as a PNG.
    pub async fn look(&self, computer: &Computer) -> Result<Vec<u8>> {
        computer.check(true)?;
        Screen::open(&self.lima()?.screen(&computer.id))
            .await?
            .picture()
    }

    /// Do something on a screen for the agent, one thing after the other, and see what came of it.
    /// While it's the user's turn, the agent doesn't even see the screen.
    pub async fn act(&self, computer: &Computer, steps: &[Step]) -> Result<Acted> {
        let mut done = 0;
        let seen = self.while_turn(computer, Hand::Agent, async |screen| {
            let mut reader = self.reader(computer).await.ok();
            let mut is_still = true;
            for Step { act, part } in steps {
                let Some(part) = part else {
                    screen.act(act).await?;
                    is_still &= act.is_calm(false);
                    done += 1;
                    continue;
                };
                if !is_still {
                    screen.settle(ALMOST_STILL).await?;
                }
                let place = match &mut reader {
                    Some(reader) => reader.find(part).await,
                    None => Ok(None),
                };
                let Some(place) = place.unwrap_or_default() else {
                    break;
                };
                screen.act_at(act, place).await?;
                is_still = act.is_calm(part.is_field());
                done += 1;
            }
            screen.settle(STILL).await?;
            let list = match &mut reader {
                Some(reader) => reader.list(computer).await,
                None => Ok(None),
            };
            Ok(Seen {
                picture: screen.picture()?,
                list: list.unwrap_or_else(|error| {
                    debug!("{} only has a picture: {error:#}", computer.id);
                    None
                }),
            })
        });
        Ok(match seen.await? {
            Some(seen) if done < steps.len() => Acted::Gone(done, seen),
            Some(seen) => Acted::Done(seen),
            None => Acted::Interrupted(done),
        })
    }

    /// The same for the user, who sees the screen anyway. Returns whether it was their turn.
    pub async fn act_for_user(&self, computer: &Computer, acts: &[Act]) -> Result<bool> {
        let done = self.while_turn(computer, Hand::User, async |screen| {
            for act in acts {
                screen.act(act).await?;
            }
            Ok(())
        });
        Ok(done.await?.is_some())
    }

    /// Do something on a screen, but drop it at once when it's someone else's turn.
    async fn while_turn<T>(
        &self,
        computer: &Computer,
        by: Hand,
        work: impl AsyncFnOnce(&mut Screen) -> Result<T>,
    ) -> Result<Option<T>> {
        computer.check(true)?;
        let mut hand = computer.hand.subscribe();
        if by == Hand::Agent && computer.hand() == by {
            self.unshape(computer, None).await;
        }
        let mut screen = Screen::open(&self.lima()?.screen(&computer.id)).await?;
        let done = tokio::select! {
            biased;
            _ = hand.wait_for(|hand| *hand != by) => None,
            done = work(&mut screen) => Some(done?),
        };
        computer.touch();
        if done.is_none() {
            screen.let_go().await?;
        }
        Ok(done)
    }

    /// The screen itself, for a client that speaks VNC.
    pub async fn connect(&self, computer: &Computer) -> Result<UnixStream> {
        computer.check(true)?;
        let screen = UnixStream::connect(self.lima()?.screen(&computer.id)).await;
        screen.context("can't reach the screen")
    }

    fn lima(&self) -> Result<&Arc<Lima>> {
        let missing = "Starfen can't find Lima, which runs its computers. Install it with: brew \
                       install lima";
        let lima = self.lima.as_ref();
        lima.ok_or_else(|| {
            Invalid::new("image", missing)
                .with_code("lima_missing")
                .into()
        })
    }

    fn save(&self) -> Result<()> {
        // Others can't change the list until it's written down.
        let all = lock(&self.all);
        fs::create_dir_all(&self.folder)?;
        let about: Vec<_> = all.iter().map(|one| one.about()).collect();
        save(&self.folder.join("computers.json"), &about)
    }

    fn save_or_warn(&self) {
        if let Err(error) = self.save() {
            error!("can't write down the computers: {error:#}");
        }
    }

    /// See which ones run, and switch off those that nobody uses.
    async fn look_around(&self) -> Result<()> {
        let Some(lima) = self.lima.as_ref().filter(|_| !lock(&self.all).is_empty()) else {
            return Ok(());
        };
        let all = lock(&self.all).clone();
        let before: Vec<_> = all.iter().map(|one| one.status()).collect();
        let states = lima.list().await?;
        for (computer, before) in all.into_iter().zip(before) {
            let is_running = states.get(&computer.id) == Some(&State::Running);
            computer.status.send_if_modified(|status| {
                let new = match (&before, is_running) {
                    // Something else happened to it in the meantime.
                    _ if *status != before => return false,
                    (Status::Running, false) => Status::Stopped,
                    (Status::Stopped, true) => Status::Running,
                    _ => return false,
                };
                *status = new;
                true
            });
            if !about_to_go(&computer) {
                self.back_up(&computer, lima);
            }
            let about = computer.about();
            let idle = (now() - about.last_active_at) / 60;
            let is_watched = computer.viewers.load(Ordering::Relaxed) > 0;
            if about.is_gone && !computer.is_busy() {
                self.take_away(&computer).await;
            } else if computer.status() == Status::Running && !is_watched {
                if idle >= IDLE && !computer.is_at_work() {
                    info!("nobody uses {}, so it's switched off", computer.id);
                    self.stop(&computer)?;
                } else if idle >= AWAY && lock(&computer.request).is_none() {
                    // This isn't `give`, because nobody used it.
                    computer.hand.send_replace(Hand::Agent);
                }
            }
        }
        Ok(())
    }
}

impl Computer {
    fn new(about: About) -> Self {
        Self {
            id: about.id.clone(),
            about: Mutex::new(about),
            status: watch::Sender::new(Status::Stopped),
            progress: Mutex::default(),
            hand: watch::Sender::default(),
            request: Mutex::default(),
            viewers: AtomicUsize::default(),
            commands: AtomicUsize::default(),
            held: watch::Sender::default(),
            begun: Notify::new(),
            parts: Mutex::default(),
            shape: Turnstile::default(),
            work: Mutex::default(),
        }
    }

    pub fn about(&self) -> About {
        lock(&self.about).clone()
    }

    pub fn status(&self) -> Status {
        self.status.borrow().clone()
    }

    /// Wait until it's running. The error is why it won't.
    pub async fn ready(&self) -> Result<(), String> {
        let mut status = self.status.subscribe();
        let is_settled = |status: &Status| {
            matches!(
                status,
                Status::Running | Status::Stopped | Status::Failed(_)
            )
        };
        let status = status.wait_for(is_settled).await;
        match status.map(|status| status.clone()) {
            Ok(Status::Running) => Ok(()),
            Ok(Status::Failed(reason)) => Err(reason),
            _ => Err("It was switched off.".into()),
        }
    }

    pub fn hand(&self) -> Hand {
        *self.hand.borrow()
    }

    /// Tells when it's someone else's turn.
    pub fn hands(&self) -> watch::Receiver<Hand> {
        self.hand.subscribe()
    }

    /// From now on it's their turn.
    pub fn give(&self, hand: Hand) {
        let has_changed = |old: &mut Hand| std::mem::replace(old, hand) != hand;
        if self.hand.send_if_modified(has_changed) {
            self.touch();
        }
    }

    /// The agent needs the user to do something there. It's their turn for as long as this is kept,
    /// or until they give it back.
    pub fn lend(self: &Arc<Self>, request: &str) -> Lent {
        *lock(&self.request) = Some(request.into());
        self.give(Hand::User);
        Lent(self.clone())
    }

    /// How far it is, in percent.
    fn tell(&self, doing: &'static str, percent: u8) {
        *lock(&self.progress) = Progress { doing, percent };
    }

    /// The same for what `linux::SETUP` says.
    fn hear(&self, line: &str) {
        match line.split_once(' ') {
            Some(("@get", n)) => self.tell("Downloading software", scale(number(n), 52, 80)),
            Some(("@install", n)) => self.tell("Installing software", scale(number(n), 80, 94)),
            _ => {}
        }
    }

    /// Someone uses it.
    pub fn touch(&self) {
        lock(&self.about).last_active_at = now();
    }

    /// While this is kept, someone watches.
    pub fn watch(self: &Arc<Self>) -> Stay {
        Stay::new(self, |computer| &computer.viewers)
    }

    /// While this is kept, a command runs in it.
    fn keep_on(self: &Arc<Self>) -> Stay {
        Stay::new(self, |computer| &computer.commands)
    }

    fn is_at_work(&self) -> bool {
        self.commands.load(Ordering::Relaxed) > 0
    }

    /// Whether something can be done with it now.
    fn check(&self, needs_screen: bool) -> Result<()> {
        let about = self.about();
        ensure!(self.status() == Status::Running, "{} is off", about.name);
        ensure!(
            about.has_screen || !needs_screen,
            "{} has no screen",
            about.name
        );
        Ok(())
    }

    fn is_busy(&self) -> bool {
        self.is_busy_with(&lock(&self.work))
    }

    /// The same, with what's going on in hand already, so that nothing else can begin.
    fn is_busy_with(&self, work: &Option<JoinHandle<()>>) -> bool {
        work.as_ref().is_some_and(|work| !work.is_finished())
    }

    /// Begin something that takes a while, if that makes sense now. What was going on ends first.
    fn change(
        &self,
        status: Status,
        makes_sense: impl Fn(&Status) -> bool,
        task: impl Future<Output = ()> + Send + 'static,
    ) {
        let mut work = lock(&self.work);
        if !makes_sense(&self.status.borrow()) {
            return;
        }
        let before = work.take();
        if status == Status::Stopping
            && let Some(before) = &before
        {
            before.abort();
        }
        self.status.send_replace(status);
        *work = Some(tokio::spawn(async move {
            if let Some(before) = before {
                let _ = before.await;
            }
            task.await;
        }));
    }
}

impl Status {
    fn is_on(&self) -> bool {
        matches!(self, Self::Preparing | Self::Starting | Self::Running)
    }

    fn is_off(&self) -> bool {
        matches!(self, Self::Stopped | Self::Failed(_))
    }
}

/// Whether the user doesn't want it any longer.
fn about_to_go(computer: &Computer) -> bool {
    lock(&computer.about).is_gone
}

/// A reason for a computer to stay on.
pub struct Stay {
    computer: Arc<Computer>,
    /// How many there are of that kind.
    count: fn(&Computer) -> &AtomicUsize,
}

impl Stay {
    fn new(computer: &Arc<Computer>, count: fn(&Computer) -> &AtomicUsize) -> Self {
        count(computer).fetch_add(1, Ordering::Relaxed);
        let computer = computer.clone();
        Self { computer, count }
    }
}

impl Drop for Stay {
    fn drop(&mut self) {
        (self.count)(&self.computer).fetch_sub(1, Ordering::Relaxed);
        self.computer.touch();
    }
}

/// A computer that the agent lent to the user.
pub struct Lent(Arc<Computer>);

impl Drop for Lent {
    fn drop(&mut self) {
        lock(&self.0.request).take();
        self.0.give(Hand::Agent);
    }
}

/// A computer that's being prepared. If that breaks off, nothing of it stays.
struct Draft {
    lima: Arc<Lima>,
    turn: Option<OwnedMutexGuard<()>>,
}

impl Draft {
    const NAME: &str = "draft";

    fn new(lima: &Arc<Lima>, turn: OwnedMutexGuard<()>) -> Self {
        Self {
            lima: lima.clone(),
            turn: Some(turn),
        }
    }
}

impl Drop for Draft {
    fn drop(&mut self) {
        let (lima, turn) = (self.lima.clone(), self.turn.take());
        tokio::spawn(async move {
            if lima
                .list()
                .await
                .is_ok_and(|all| all.contains_key(Self::NAME))
            {
                let _ = lima.delete(Self::NAME).await;
            }
            drop(turn);
        });
    }
}

/// What a prepared image is called. If Starfen prepares it in another way, it's called something
/// else.
fn base_of(image: &Image) -> String {
    format!("base-{}-{}", image.kind, print())
}

/// Says which `linux::SETUP` this is.
fn print() -> String {
    let print = Sha256::digest(SETUP);
    print[..4]
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect()
}

fn scale(percent: u8, from: u8, to: u8) -> u8 {
    from + (u32::from(percent.min(100)) * u32::from(to - from) / 100) as u8
}

fn number(text: &str) -> u8 {
    text.trim().parse().unwrap_or_default()
}

async fn keep_up(all: Weak<Computers>) {
    let mut tidied: Option<Instant> = None;
    while let Some(computers) = all.upgrade() {
        if let Err(error) = computers.look_around().await {
            warn!("can't look after the computers: {error:#}");
        }
        if tidied.is_none_or(|then| then.elapsed() >= TIDY) {
            computers.tidy().await;
            tidied = Some(Instant::now());
        }
        drop(computers);
        sleep(Duration::from_secs(60)).await;
    }
}

fn lock<T>(place: &Mutex<T>) -> MutexGuard<'_, T> {
    place.lock().unwrap_or_else(PoisonError::into_inner)
}
