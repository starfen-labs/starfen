//! Copies of what the agent knows, one a day like the computers', in `backups` next to its
//! folder, out of its reach. To take a change back, the user puts a file from there in its place.

use std::{
    fs, io,
    path::{Path, PathBuf},
    time::UNIX_EPOCH,
};

use anyhow::{Context, Result};
use jiff::{Timestamp, tz::TimeZone};

use super::files::{Files, USER};

const DAY: i64 = 24 * 60 * 60;

/// What a copy is called: when it was taken, the way the user's clock showed it then. With how far
/// that was from UTC, it still says when that was after the user moved elsewhere.
const NAME: &str = "%Y-%m-%d %H.%M.%S %z";

/// How many folders can be in one another. What it knows is never that deep.
const DEEPEST: usize = 8;

pub struct Backups {
    folder: PathBuf,
    /// The agent's own folder.
    own: PathBuf,
    /// What it knows about the user. That's outside, because all Personal Agents share it.
    user: PathBuf,
}

impl Backups {
    pub fn new(files: &Files) -> Self {
        Self {
            folder: files.outside.join("backups"),
            own: files.folder.clone(),
            user: files.path(USER),
        }
    }

    /// When the copies were taken, and where they are. The newest first, in Unix time.
    fn all(&self) -> Vec<(i64, PathBuf)> {
        let found = fs::read_dir(&self.folder).into_iter().flatten().flatten();
        let copies = found.filter_map(|entry| {
            let name = entry.file_name().into_string().ok()?;
            Some((time(&name)?, entry.path()))
        });
        let mut copies: Vec<_> = copies.collect();
        copies.sort_unstable_by(|a, b| b.cmp(a));
        copies
    }

    /// When the copies were taken, the newest first. In Unix time.
    pub fn of(&self) -> Vec<i64> {
        self.all().into_iter().map(|(at, _)| at).collect()
    }

    /// Whether to copy now: the last copy is older than `due`, and something changed since. A
    /// change in this very second waits for the next look, so none as old as a copy is missed.
    pub fn is_due(&self, due: i64, now: i64) -> bool {
        let last = self.of().first().copied().unwrap_or(0);
        if last >= due {
            return false;
        }
        let changed = self.changed_at();
        changed >= last && changed != now
    }

    /// Copy everything. Returns when that was. `zone` is where the user is, for its name.
    pub fn take(&self, now: i64, zone: &TimeZone) -> Result<i64> {
        fs::create_dir_all(&self.folder)?;
        // What's left of a copy that Starfen didn't get to finish.
        for entry in fs::read_dir(&self.folder)?.flatten() {
            let name = entry.file_name().to_string_lossy().into_owned();
            if name.strip_prefix('.').and_then(time).is_some() {
                let _ = fs::remove_dir_all(entry.path());
            }
        }
        // Each one needs a name of its own.
        let at = self.of().first().map_or(now, |last| now.max(last + 1));
        let name = name(at, zone);
        // It's only there once all of it is.
        let draft = self.folder.join(format!(".{name}"));
        let copied = copy(&self.own, &draft, DEEPEST).and_then(|()| {
            match fs::copy(&self.user, draft.join(USER)) {
                Err(error) if error.kind() != io::ErrorKind::NotFound => Err(error),
                _ => Ok(()),
            }
        });
        let copied = copied.and_then(|()| fs::rename(&draft, self.folder.join(name)));
        if copied.is_err() {
            let _ = fs::remove_dir_all(&draft);
        }
        copied.with_context(|| format!("can't copy {}", self.own.display()))?;
        Ok(at)
    }

    /// Take away those that are older than this many days, but never the newest one.
    pub fn keep(&self, days: u32, now: i64) {
        let oldest = now - i64::from(days) * DAY;
        for (_, copy) in self
            .all()
            .into_iter()
            .skip(1)
            .filter(|(at, _)| *at < oldest)
        {
            let _ = fs::remove_dir_all(copy);
        }
    }

    /// When any of it was last changed, in Unix time.
    fn changed_at(&self) -> i64 {
        newest(&self.own, DEEPEST).max(changed_at(&self.user))
    }
}

fn name(at: i64, zone: &TimeZone) -> String {
    let time = Timestamp::from_second(at).unwrap_or(Timestamp::UNIX_EPOCH);
    let there = time.to_zoned_datetime(zone.clone());
    there.strftime(NAME).to_string()
}

/// When a copy with this name was taken, in Unix time.
fn time(name: &str) -> Option<i64> {
    let time = Timestamp::strptime(NAME, name).ok()?;
    Some(time.as_second())
}

/// Copy a folder with all that's in it. Files that are only being written stay behind, and so does
/// what a link to a folder leads to.
fn copy(from: &Path, to: &Path, deeper: usize) -> io::Result<()> {
    fs::create_dir_all(to)?;
    for entry in fs::read_dir(from)? {
        let entry = entry?;
        let (from, to) = (entry.path(), to.join(entry.file_name()));
        if is_hidden(&from) {
            continue;
        }
        if entry.file_type()?.is_dir() {
            if deeper > 0 {
                copy(&from, &to, deeper - 1)?;
            }
        } else if from.is_file() {
            fs::copy(&from, &to)?;
        }
    }
    Ok(())
}

/// When a folder, or anything in it that gets copied, was last changed. Taking a file away changes
/// its folder.
fn newest(folder: &Path, deeper: usize) -> i64 {
    let found = fs::read_dir(folder).into_iter().flatten().flatten();
    let inside = found.map(|entry| {
        let path = entry.path();
        let is_folder = entry.file_type().is_ok_and(|kind| kind.is_dir());
        match () {
            () if is_hidden(&path) => 0,
            () if is_folder && deeper > 0 => newest(&path, deeper - 1),
            () if path.is_file() => changed_at(&path),
            () => 0,
        }
    });
    inside.fold(changed_at(folder), i64::max)
}

fn is_hidden(path: &Path) -> bool {
    let name = path.file_name().unwrap_or_default();
    name.to_string_lossy().starts_with('.')
}

/// When a file was last changed, in Unix time. 0 if it isn't there.
fn changed_at(path: &Path) -> i64 {
    let changed = fs::metadata(path).and_then(|data| data.modified()).ok();
    let changed = changed.and_then(|changed| changed.duration_since(UNIX_EPOCH).ok());
    changed.map_or(0, |changed| i64::try_from(changed.as_secs()).unwrap_or(0))
}

#[cfg(test)]
mod tests {
    use std::{os::unix::fs::symlink, time::SystemTime};

    use scenarios::scenario;

    use super::*;

    /// Say that a file was changed at this time.
    fn touch(path: &Path, at: i64) {
        let time = UNIX_EPOCH + std::time::Duration::from_secs(at.cast_unsigned());
        let file = fs::File::options().write(true).open(path).unwrap();
        file.set_modified(time).unwrap();
    }

    fn now() -> i64 {
        let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap();
        now.as_secs().cast_signed()
    }

    #[test]
    fn what_it_knows_is_copied_when_it_changed_and_old_copies_go() {
        let dir = tempfile::tempdir().unwrap();
        let files = Files::open(dir.path(), "personal").unwrap();
        let backups = Backups::new(&files);
        let s = scenario();
        let (topic, day) = (&s["agent.topic"], format!("days/{}.md", "2026-12-21"));
        let (fact, event, home) = (
            s.fill("- {owner.fact}\n"),
            s.fill("- 15:20 {owner.event}\n"),
            s.fill("- {owner.lives}\n"),
        );
        let half_written = format!(".{topic}.ab12cd34");
        fs::create_dir_all(files.folder.join("days")).unwrap();
        files.write(topic, &fact).unwrap();
        files.write(&day, &event).unwrap();
        files.write(USER, &home).unwrap();
        // A file that's only half written, and a link to a folder elsewhere.
        fs::write(files.folder.join(&half_written), "half").unwrap();
        symlink(dir.path(), files.folder.join("everything")).unwrap();

        // All of that was written just now, so it waits for a moment.
        let written = now();
        touch(&files.path(topic), written);
        assert!(backups.of().is_empty());
        assert!(!backups.is_due(written, written));
        let start = written + 60;
        assert!(backups.is_due(start, start));
        let taipei = TimeZone::fixed(jiff::tz::offset(8));
        let monday = backups.take(start, &taipei).unwrap();
        assert_eq!(backups.of(), [monday]);
        let copy = dir.path().join("agents/personal/backups");
        let copy = copy.join(name(monday, &taipei));
        let read = |name: &str| fs::read_to_string(copy.join(name)).unwrap();
        assert_eq!(read(topic), fact);
        assert_eq!(read(&day), event);
        assert_eq!(read(USER), home);
        assert!(copy.join("SOUL.md").is_file());
        assert!(!copy.join(&half_written).exists());
        assert!(!copy.join("everything").exists());

        // Nothing changed since then, so the next day brings no new one.
        assert!(!backups.is_due(monday + DAY, monday + DAY));
        // Something changed, but today's copy is already there.
        files
            .write(topic, &s.fill("- {owner.fact_changed}\n"))
            .unwrap();
        touch(&files.path(topic), monday + 60);
        assert!(!backups.is_due(monday - 60, monday + 120));
        assert!(backups.is_due(monday + DAY, monday + DAY));
        // Starfen ended in the middle of a copy once. What's left of that goes with the next one,
        // and nothing else that's there.
        let folder = dir.path().join("agents/personal/backups");
        let (half, other) = (
            folder.join(".2026-12-20 03.00.00 +0800"),
            folder.join(".DS_Store"),
        );
        fs::create_dir_all(half.join("days")).unwrap();
        fs::write(&other, "").unwrap();
        let tuesday = backups.take(monday + DAY, &taipei).unwrap();
        assert!(!half.exists() && other.exists());
        assert_eq!(backups.of(), [tuesday, monday]);
        assert_eq!(read(topic), fact);

        // So is a change to what it knows about the user, which is outside of its folder.
        assert!(!backups.is_due(tuesday + DAY, tuesday + DAY));
        touch(&files.path(USER), tuesday + 60);
        assert!(backups.is_due(tuesday + DAY, tuesday + DAY));
        // What changed in the second of a copy may not be in it, so it counts as new.
        touch(&files.path(USER), tuesday - 60);
        assert!(!backups.is_due(tuesday + DAY, tuesday + DAY));
        touch(&files.path(topic), tuesday);
        assert!(backups.is_due(tuesday + DAY, tuesday + DAY));

        // Two in the same second still have names of their own. The user is elsewhere now, and
        // it's still known when the others were taken.
        assert_eq!(backups.take(tuesday, &TimeZone::UTC).unwrap(), tuesday + 1);
        backups.keep(1, tuesday + DAY - 60);
        assert_eq!(backups.of(), [tuesday + 1, tuesday]);
        backups.keep(1, tuesday + 3 * DAY);
        assert_eq!(backups.of(), [tuesday + 1]);
    }

    #[test]
    fn a_copy_is_called_by_when_it_was_taken() {
        let taipei = TimeZone::fixed(jiff::tz::offset(8));
        // 2026-12-21 19:00:05 UTC.
        let at = 1_797_879_605;
        assert_eq!(name(at, &taipei), "2026-12-22 03.00.05 +0800");
        assert_eq!(time("2026-12-22 03.00.05 +0800"), Some(at));
        assert_eq!(time(&name(at, &TimeZone::UTC)), Some(at));
        for other in [
            ".2026-12-22 03.00.05 +0800",
            "2026-12-22",
            "1797879605",
            ".DS_Store",
        ] {
            assert_eq!(time(other), None, "{other}");
        }
    }
}
