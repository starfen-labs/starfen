//! Copies of the computers' disks, one a day while they're off, in `computers/backups`. On macOS
//! a copy takes no time, and at first hardly any room.

use std::{
    fs,
    path::{Path, PathBuf},
    time::UNIX_EPOCH,
};

use anyhow::{Context, Result};
use jiff::{Timestamp, civil::Time, tz::TimeZone};

use super::room::leave_out;

const DAY: i64 = 24 * 60 * 60;

pub struct Backups {
    folder: PathBuf,
}

impl Backups {
    pub fn new(folder: PathBuf) -> Self {
        Self { folder }
    }

    /// When the copies of a computer were taken, the newest first. In Unix time.
    pub fn of(&self, id: &str) -> Vec<i64> {
        let found = fs::read_dir(self.folder.join(id))
            .into_iter()
            .flatten()
            .flatten();
        let names = found.filter_map(|entry| entry.file_name().into_string().ok());
        let times = names.filter_map(|name| name.strip_suffix(".disk")?.parse().ok());
        let mut times: Vec<i64> = times.collect();
        times.sort_unstable_by(|a, b| b.cmp(a));
        times
    }

    /// Whether a computer's disk should be copied now: it changed since it was last copied, and
    /// that's longer ago than `due`. Without a copy, it counts as copied when it was `made`.
    pub fn is_due(&self, id: &str, disk: &Path, due: i64, made: i64) -> bool {
        let last = self.of(id).first().copied().unwrap_or(made);
        last < due && changed_at(disk).is_some_and(|changed| changed > last)
    }

    /// Copy a disk. Returns when that was.
    pub fn take(&self, id: &str, disk: &Path, now: i64) -> Result<i64> {
        let folder = self.folder.join(id);
        fs::create_dir_all(&folder)?;
        leave_out(&self.folder);
        // Each one needs a name of its own.
        let at = self.of(id).first().map_or(now, |last| now.max(last + 1));
        let draft = folder.join(format!(".{at}.disk"));
        fs::copy(disk, &draft).with_context(|| format!("can't copy {}", disk.display()))?;
        fs::rename(&draft, self.path(id, at))?;
        Ok(at)
    }

    /// Put a copy in the place of a disk. What's on the disk now is copied before, so that this can
    /// be undone too.
    pub fn restore(&self, id: &str, at: i64, disk: &Path, now: i64) -> Result<()> {
        let copy = self.path(id, at);
        self.take(id, disk, now)?;
        let draft = disk.with_file_name(".disk.restored");
        fs::copy(&copy, &draft).with_context(|| format!("can't copy {}", copy.display()))?;
        fs::rename(&draft, disk)?;
        Ok(())
    }

    /// Take away those that are older than this many days, but never the newest one.
    pub fn keep(&self, id: &str, days: u32, now: i64) {
        let oldest = now - i64::from(days) * DAY;
        for at in self.of(id).into_iter().skip(1).filter(|at| *at < oldest) {
            let _ = fs::remove_file(self.path(id, at));
        }
    }

    /// Take away copies that broke off halfway, because Starfen ended.
    pub fn tidy(&self) {
        leave_out(&self.folder);
        let folders = fs::read_dir(&self.folder).into_iter().flatten().flatten();
        let files = folders.flat_map(|folder| fs::read_dir(folder.path()).into_iter().flatten());
        for file in files.flatten() {
            let is_draft = file.file_name().to_string_lossy().starts_with('.');
            let changed = file.metadata().and_then(|data| data.modified()).ok();
            let age = changed.and_then(|changed| changed.elapsed().ok());
            // One that's still being made is younger.
            if is_draft && age.is_some_and(|age| age.as_secs() > DAY.unsigned_abs()) {
                let _ = fs::remove_file(file.path());
            }
        }
    }

    /// Take away all copies of a computer that isn't there any longer.
    pub fn forget(&self, id: &str) {
        let _ = fs::remove_dir_all(self.folder.join(id));
    }

    fn path(&self, id: &str, at: i64) -> PathBuf {
        self.folder.join(id).join(format!("{at}.disk"))
    }
}

/// The last time when copies were due, at a time of each day where the user is.
pub fn last_due(now: i64, at: Time, zone: &TimeZone) -> i64 {
    let here = Timestamp::from_second(now).unwrap_or_default();
    let today = here.to_zoned_datetime(zone.clone()).date();
    let then = |day| {
        let then = at.to_datetime(day).to_zoned_datetime(zone.clone());
        then.map_or(now - DAY, |then| then.timestamp().as_second())
    };
    match then(today) {
        today if today <= now => today,
        _ => today.yesterday().map_or(now - DAY, then),
    }
}

/// When a file was last changed, in Unix time.
fn changed_at(path: &Path) -> Option<i64> {
    let changed = fs::metadata(path).and_then(|data| data.modified()).ok()?;
    let changed = changed.duration_since(UNIX_EPOCH).ok()?;
    i64::try_from(changed.as_secs()).ok()
}

#[cfg(test)]
mod tests {
    use std::{
        fs::File,
        time::{Duration, SystemTime},
    };

    use jiff::civil::date;

    use super::*;

    #[test]
    fn copies_are_due_once_a_day_where_the_user_is() {
        let taipei = TimeZone::get("Asia/Taipei").unwrap();
        let at = Time::constant(3, 0, 0, 0);
        let time = |hour, minute| {
            let then = date(2026, 12, 18).at(hour, minute, 0, 0);
            then.to_zoned_datetime(taipei.clone())
                .unwrap()
                .timestamp()
                .as_second()
        };
        assert_eq!(last_due(time(3, 0), at, &taipei), time(3, 0));
        assert_eq!(last_due(time(23, 59), at, &taipei), time(3, 0));
        assert_eq!(last_due(time(2, 59), at, &taipei), time(3, 0) - DAY);
        let tokyo = TimeZone::get("Asia/Tokyo").unwrap();
        assert_eq!(last_due(time(2, 30), at, &tokyo), time(2, 0));
    }

    #[test]
    fn a_copy_can_be_put_back_and_old_ones_go() {
        let dir = tempfile::tempdir().unwrap();
        let backups = Backups::new(dir.path().join("backups"));
        let disk = dir.path().join("disk");
        fs::write(&disk, "monday").unwrap();
        let made = changed_at(&disk).unwrap() - 10;
        assert!(backups.is_due("one", &disk, made + 5, made));
        assert!(!backups.is_due("one", &disk, made - 5, made));

        let monday = backups.take("one", &disk, made + 20).unwrap();
        assert!(!backups.is_due("one", &disk, made + 30, made));
        fs::write(&disk, "tuesday").unwrap();
        let tuesday = backups.take("one", &disk, made + 20).unwrap();
        assert_eq!(tuesday, monday + 1);
        assert_eq!(backups.of("one"), [tuesday, monday]);

        File::create(dir.path().join("backups/one/.5.disk")).unwrap();
        fs::write(&disk, "broken").unwrap();
        backups.restore("one", monday, &disk, made + 40).unwrap();
        assert_eq!(fs::read_to_string(&disk).unwrap(), "monday");
        let all = backups.of("one");
        assert_eq!(all.len(), 3);
        assert_eq!(
            fs::read_to_string(backups.path("one", all[0])).unwrap(),
            "broken"
        );

        backups.keep("one", 1, monday + DAY + 1);
        assert_eq!(backups.of("one"), all[..2]);
        backups.keep("one", 1, all[0] + 2 * DAY);
        assert_eq!(backups.of("one"), all[..1]);
        backups.forget("one");
        assert!(backups.of("one").is_empty());
    }

    #[test]
    fn half_a_copy_does_not_stay() {
        let dir = tempfile::tempdir().unwrap();
        let backups = Backups::new(dir.path().join("backups"));
        backups.tidy(); // There may be none at all.
        let disk = dir.path().join("disk");
        fs::write(&disk, "monday").unwrap();
        let monday = backups.take("one", &disk, 100).unwrap();
        let two_days_ago = SystemTime::now() - Duration::from_secs(2 * 24 * 60 * 60);
        let old = |name: &str| {
            let file = File::create(dir.path().join("backups/one").join(name)).unwrap();
            file.set_modified(two_days_ago).unwrap();
        };
        old(".200.disk");
        old("50.disk");
        File::create(dir.path().join("backups/one/.300.disk")).unwrap();
        backups.tidy();
        let left = fs::read_dir(dir.path().join("backups/one")).unwrap();
        let mut left: Vec<_> = left.map(|entry| entry.unwrap().file_name()).collect();
        left.sort();
        assert_eq!(left, [".300.disk", "100.disk", "50.disk"]);
        assert_eq!(backups.of("one"), [monday, 50]);
    }
}
