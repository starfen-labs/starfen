//! The folders where a Codex keeps everything. Usually there is one, but an app can give a Codex of
//! its own another one, such as for each account that the user has.

use std::{
    fs,
    path::{Path, PathBuf},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
};

use jiff::{Span, Timestamp, tz::TimeZone};
use tracing::warn;

use super::server::{Host, Server};
use crate::working::agents::visits::Visits;

/// One of them, to look up what was said there and where.
pub type Home = Arc<Visits<Server>>;

/// All that are known. The first one is the user's.
pub struct Homes {
    all: Mutex<Vec<Home>>,
    /// The file with the others, one in each line. A conversation can go on there later.
    list: PathBuf,
}

impl Homes {
    pub fn new(host: Host, list: PathBuf) -> Self {
        let others = fs::read_to_string(&list).unwrap_or_default();
        let homes = Self {
            all: Mutex::new(vec![Arc::new(Visits::new(host))]),
            list,
        };
        for home in others.lines() {
            homes.learn(Path::new(home));
        }
        homes
    }

    pub fn all(&self) -> Vec<Home> {
        self.lock().clone()
    }

    pub fn usual(&self) -> Home {
        self.lock()[0].clone()
    }

    /// There's a Codex that has this one.
    pub fn add(&self, home: &Path) {
        if !self.learn(home) {
            return;
        }
        let others = self.all().into_iter().skip(1);
        let others = others.map(|one| format!("{}\n", one.host.home.display()));
        let folder = self.list.parent().unwrap_or(&self.list);
        let written = fs::create_dir_all(folder)
            .and_then(|()| fs::write(&self.list, others.collect::<String>()));
        if let Err(error) = written {
            warn!("can't write down where a Codex keeps its threads: {error}");
        }
    }

    /// Returns whether this is a new one.
    fn learn(&self, home: &Path) -> bool {
        let Ok(home) = home.canonicalize() else {
            return false;
        };
        let mut all = self.lock();
        let is_it = |one: &Home| one.host.home.canonicalize().is_ok_and(|one| one == home);
        let is_new = !all.iter().any(is_it);
        if is_new {
            let program = all[0].host.program.clone();
            all.push(Arc::new(Visits::new(Host { program, home })));
        }
        is_new
    }

    /// The one that has a thread.
    pub fn of(&self, thread: &str) -> Home {
        let all = self.all();
        let has_it = |home: &&Home| rollout(&home.host.home, thread).is_some();
        let others = all[1..].iter().find(has_it);
        others.unwrap_or(&all[0]).clone()
    }

    fn lock(&self) -> MutexGuard<'_, Vec<Home>> {
        self.all.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// The file where everything is written down that happens in a thread. After the user went back in
/// it, there's another one, which has an ID of its own. Either is named after when that was.
pub fn rollout(home: &Path, id: &str) -> Option<PathBuf> {
    let began = Timestamp::from_millisecond(began(id)?).ok()?;
    let day = began.to_zoned_datetime(TimeZone::system()).date();
    // The time zone can have been another one.
    [0, -1, 1].into_iter().find_map(|days| {
        let day = day.checked_add(Span::new().days(days)).ok()?;
        let folder = home.join(day.strftime("sessions/%Y/%m/%d").to_string());
        let files = fs::read_dir(folder).ok()?.flatten();
        let mut files = files.map(|file| file.path());
        files.find(|file| {
            let name = file.file_name().and_then(|name| name.to_str());
            // One that nobody opened for long is packed, and that is in its name after this.
            let name = name.and_then(|name| name.split_once(".jsonl"));
            name.is_some_and(|(name, _)| name.ends_with(id))
        })
    })
}

/// When something with this ID began, in Unix time, in milliseconds. RFC 9562 puts that first in it.
pub fn began(id: &str) -> Option<i64> {
    let has_time = id.len() == 36 && id.as_bytes()[14] == b'7';
    let time = id.get(..13).filter(|_| has_time)?.replace('-', "");
    i64::from_str_radix(&time, 16).ok()
}
