//! What the user decided about computers: how large a new one is, and when each one is copied.
//! It's in `computers/settings.json`.

use std::{fs, process::Command, thread};

use jiff::civil::Time;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use crate::{config::patched, objects::Invalid};

/// A disk holds at least this much, in GB. New computers are copies of one with such a disk, and a
/// disk can grow, but not shrink.
const SMALLEST_DISK: u32 = 40;
const LARGEST_DISK: u32 = 2_000;

/// How many days copies can be kept at most.
const LONGEST: u32 = 90;

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(default)]
pub struct Settings {
    /// What a new one gets, unless the user says otherwise. Without that, it's what Lima gives.
    size: Option<Size>,
    pub backups: Backups,
}

/// How large a computer is.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
pub struct Size {
    pub cpus: u32,
    pub memory_gb: u32,
    /// The most that its disk can hold. It takes only as much room as what's on it.
    pub disk_gb: u32,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(default)]
pub struct Backups {
    pub on: bool,
    /// The time of day where the user is, such as `03:00`. One that's on then is copied once it's
    /// off.
    pub at: String,
    /// For how long copies are kept. The newest one always stays.
    pub keep_days: u32,
}

/// What this computer has. All of its computers share that.
#[derive(Clone, Copy, Debug)]
pub struct Host {
    pub cpus: u32,
    pub memory_gb: u32,
}

impl Settings {
    /// What a new computer gets.
    pub fn size(&self, host: Host) -> Size {
        self.size.unwrap_or_else(|| host.usual())
    }

    /// The same with what's in `patch`, as in RFC 7396.
    pub fn patch(&self, patch: Value, host: Host) -> Result<Self, Invalid> {
        let Value::Object(mut patch) = patch else {
            return Err(Invalid::new("computers", "'computers' is an object."));
        };
        let mut new = self.clone();
        if let Some(size) = patch.remove("size") {
            new.size = Some(self.size(host).patch(size, host)?);
        }
        if let Some(backups) = patch.remove("backups") {
            new.backups = self.backups.patch(backups)?;
        }
        if let Some(name) = patch.keys().next() {
            let message = format!("There's no setting '{name}' for computers.");
            return Err(Invalid::new("computers", message));
        }
        Ok(new)
    }

    /// For clients, with what's possible here.
    pub fn show(&self, host: Host) -> Value {
        json!({
            "size": self.size(host),
            "smallest": Size { cpus: 1, memory_gb: 1, disk_gb: SMALLEST_DISK },
            "largest": host.largest(),
            "backups": self.backups,
        })
    }
}

impl Size {
    /// The same with what's in `patch`, if this computer has that much.
    pub fn patch(self, patch: Value, host: Host) -> Result<Self, Invalid> {
        let invalid = |message: String| Invalid::new("size", message);
        let new: Self = patched(&self, patch).map_err(|error| invalid(format!("{error}.")))?;
        let largest = host.largest();
        let limits = [
            ("cpus", new.cpus, 1, largest.cpus),
            ("memory_gb", new.memory_gb, 1, largest.memory_gb),
            ("disk_gb", new.disk_gb, SMALLEST_DISK, largest.disk_gb),
        ];
        for (name, value, least, most) in limits {
            if !(least..=most).contains(&value) {
                return Err(invalid(format!(
                    "'{name}' is a number from {least} to {most} on this computer."
                )));
            }
        }
        Ok(new)
    }
}

impl Default for Backups {
    fn default() -> Self {
        Self {
            on: true,
            at: "03:00".into(),
            keep_days: 7,
        }
    }
}

impl Backups {
    /// When they're taken each day, if they are.
    pub fn time(&self) -> Option<Time> {
        let (hour, minute) = self.at.trim().split_once(':')?;
        let [hour, minute] = [hour, minute].map(|part| part.parse::<i8>().ok());
        Time::new(hour?, minute?, 0, 0).ok().filter(|_| self.on)
    }

    fn patch(&self, patch: Value) -> Result<Self, Invalid> {
        let invalid = |message: String| Invalid::new("backups", message);
        let mut new: Self = patched(self, patch).map_err(|error| invalid(format!("{error}.")))?;
        let Some(time) = Self {
            on: true,
            ..new.clone()
        }
        .time() else {
            let at = &new.at;
            return Err(invalid(format!("'{at}' isn't a time of day like 03:00.")));
        };
        new.at = time.strftime("%H:%M").to_string();
        if !(1..=LONGEST).contains(&new.keep_days) {
            return Err(invalid(format!(
                "'keep_days' is a number from 1 to {LONGEST}."
            )));
        }
        Ok(new)
    }
}

impl Host {
    pub fn find() -> Self {
        let cpus = thread::available_parallelism().map_or(4, |cpus| cpus.get());
        let memory = memory().unwrap_or(8 << 30);
        Self {
            cpus: u32::try_from(cpus).unwrap_or(4),
            memory_gb: u32::try_from(memory >> 30).unwrap_or(8),
        }
    }

    /// What Lima gives a computer when nobody says otherwise.
    pub fn usual(self) -> Size {
        Size {
            cpus: self.cpus.min(4),
            memory_gb: (self.memory_gb / 2).clamp(1, 4),
            disk_gb: SMALLEST_DISK,
        }
    }

    /// The largest that one can be here. They share the processors with this computer. But memory
    /// that one of them used is only given back when it's off, so a quarter stays for this one.
    pub fn largest(self) -> Size {
        Size {
            cpus: self.cpus,
            memory_gb: (self.memory_gb * 3 / 4).max(1),
            disk_gb: LARGEST_DISK,
        }
    }
}

/// How much memory this computer has, in bytes.
fn memory() -> Option<u64> {
    if cfg!(target_os = "macos") {
        let output = Command::new("/usr/sbin/sysctl")
            .args(["-n", "hw.memsize"])
            .output();
        return String::from_utf8_lossy(&output.ok()?.stdout)
            .trim()
            .parse()
            .ok();
    }
    let info = fs::read_to_string("/proc/meminfo").ok()?;
    let line = info.lines().find(|line| line.starts_with("MemTotal:"))?;
    let kilobytes: u64 = line.split_whitespace().nth(1)?.parse().ok()?;
    Some(kilobytes << 10)
}

#[cfg(test)]
mod tests {
    use super::*;

    const HOST: Host = Host {
        cpus: 10,
        memory_gb: 32,
    };

    #[test]
    fn a_new_computer_gets_what_lima_gives_unless_the_user_says_otherwise() {
        let settings = Settings::default();
        let usual = Size {
            cpus: 4,
            memory_gb: 4,
            disk_gb: 40,
        };
        assert_eq!(settings.size(HOST), usual);
        let small = Host {
            cpus: 2,
            memory_gb: 4,
        };
        assert_eq!((small.usual().cpus, small.usual().memory_gb), (2, 2));

        let patch = json!({ "size": { "memory_gb": 8 } });
        let settings = settings.patch(patch, HOST).unwrap();
        assert_eq!(settings.size(HOST).memory_gb, 8);
        assert_eq!(settings.size(HOST).cpus, 4);

        for (size, wrong) in [
            (json!({ "cpus": 11 }), "from 1 to 10"),
            (json!({ "memory_gb": 25 }), "from 1 to 24"),
            (json!({ "disk_gb": 20 }), "from 40 to"),
            (json!({ "cpus": "many" }), "invalid type"),
        ] {
            let why = settings.patch(json!({ "size": size }), HOST).unwrap_err();
            assert!(why.message.contains(wrong), "{}", why.message);
        }
    }

    #[test]
    fn copies_are_taken_at_a_time_of_day() {
        let settings = Settings::default();
        assert_eq!(settings.backups.time(), Some(Time::constant(3, 0, 0, 0)));
        let patch = json!({ "backups": { "at": "4:5", "keep_days": 14 } });
        let settings = settings.patch(patch, HOST).unwrap();
        assert_eq!(settings.backups.at, "04:05");
        assert_eq!(settings.backups.keep_days, 14);

        let off = settings.patch(json!({ "backups": { "on": false } }), HOST);
        assert_eq!(off.unwrap().backups.time(), None);
        for (backups, wrong) in [
            (json!({ "at": "25:00" }), "isn't a time"),
            (json!({ "at": "noon" }), "isn't a time"),
            (json!({ "keep_days": 0 }), "from 1 to 90"),
        ] {
            let why = settings.patch(json!({ "backups": backups }), HOST);
            let why = why.unwrap_err().message;
            assert!(why.contains(wrong), "{why}");
        }
        let why = settings
            .patch(json!({ "colour": "red" }), HOST)
            .unwrap_err();
        assert!(why.message.contains("'colour'"), "{}", why.message);
    }
}
