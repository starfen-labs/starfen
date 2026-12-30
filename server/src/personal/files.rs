//! Who the agent is and who the user is, as Markdown files the user can change too. What the user
//! decided is next to that folder, out of the agent's reach. The rest is up to `scopes/memory/`.

use std::{
    fs,
    io::{self, Write},
    path::{Path, PathBuf},
};

use anyhow::{Context, Result};

use crate::random::random_hex;

/// Who it is, and how it talks.
pub const SOUL: &str = "SOUL.md";
/// What it's called, and what it looks like.
pub const IDENTITY: &str = "IDENTITY.md";
/// What it knows about the user. All Personal Agents share this one.
pub const USER: &str = "USER.md";

const STARTERS: [(&str, &str); 3] = [
    (SOUL, include_str!("starters/SOUL.md")),
    (IDENTITY, include_str!("starters/IDENTITY.md")),
    (USER, include_str!("starters/USER.md")),
];

pub struct Files {
    /// Where all of them are, except for what it shares.
    pub folder: PathBuf,
    /// Everything about it that isn't for itself.
    pub outside: PathBuf,
    shared: PathBuf,
}

impl Files {
    /// `home` holds everything that Starfen keeps.
    pub fn open(home: &Path, agent: &str) -> Result<Self> {
        let outside = home.join("agents").join(agent);
        let files = Self {
            folder: outside.join("home"),
            outside,
            shared: home.into(),
        };
        for folder in [files.folder.clone(), files.skills()] {
            fs::create_dir_all(&folder)
                .with_context(|| format!("can't create {}", folder.display()))?;
        }
        for (name, text) in STARTERS {
            let path = files.path(name);
            if !path.exists() {
                files
                    .write(name, text)
                    .with_context(|| format!("can't write {}", path.display()))?;
            }
        }
        Ok(files)
    }

    pub fn path(&self, name: &str) -> PathBuf {
        match name {
            USER => self.shared.join(name),
            _ => self.folder.join(name),
        }
    }

    /// Where its skills are. It only changes them if the user agrees.
    pub fn skills(&self) -> PathBuf {
        self.outside.join("skills")
    }

    /// Nothing if it isn't there.
    pub fn read(&self, name: &str) -> String {
        fs::read_to_string(self.path(name)).unwrap_or_default()
    }

    /// It's complete before it takes the place of the old one, so nobody ever finds half of it,
    /// whatever happens in between.
    pub fn write(&self, name: &str, text: &str) -> io::Result<()> {
        replace(&self.path(name), text)
    }

    /// Take a file away. If the user made it a link, what that leads to stays, but without the text.
    pub fn remove(&self, name: &str) -> io::Result<()> {
        let path = self.path(name);
        if path.is_symlink() {
            self.write(name, "")?;
        }
        fs::remove_file(path)
    }

    /// What a file begins with, if every agent has it.
    pub fn beginning(name: &str) -> Option<String> {
        let starter = STARTERS.iter().find(|(one, _)| *one == name);
        starter.map(|(_, text)| text.trim_end().into())
    }

    /// What it's called, if it has a name yet.
    pub fn name(&self) -> Option<String> {
        self.said(IDENTITY, "Name")
    }

    pub fn emoji(&self) -> Option<String> {
        self.said(IDENTITY, "Emoji")
    }

    /// What it calls the user, once it knows.
    pub fn user(&self) -> Option<String> {
        self.said(USER, "Name")
    }

    fn said(&self, file: &str, about: &str) -> Option<String> {
        let text = self.read(file);
        let found = text.lines().rev().filter_map(thing);
        let found = found.filter(|(name, what)| *name == about.to_lowercase() && !what.is_empty());
        found
            .map(|(_, what)| what.chars().take(40).collect())
            .next()
    }
}

/// Put a text in the place of a file. If the user made that a link, it stays one, and what it leads
/// to gets the text.
fn replace(path: &Path, text: &str) -> io::Result<()> {
    let place = fs::canonicalize(path).unwrap_or_else(|_| path.into());
    let name = place.file_name().unwrap_or_default().to_string_lossy();
    let draft = place.with_file_name(format!(".{name}.{}", random_hex::<4>()));
    let written = fs::File::create_new(&draft).and_then(|mut file| {
        file.write_all(text.as_bytes())?;
        // Whoever could read it before still can.
        if let Ok(old) = fs::metadata(&place) {
            file.set_permissions(old.permissions())?;
        }
        // It has to be on the disk before it's in the place of the old one.
        file.sync_all()?;
        fs::rename(&draft, &place)
    });
    if written.is_err() {
        let _ = fs::remove_file(&draft);
    }
    written
}

/// What a line such as `- Name: Fen` is about, and what it says.
pub fn thing(line: &str) -> Option<(String, String)> {
    let (name, what) = line.trim().strip_prefix('-')?.split_once(':')?;
    let plain = |text: &str| text.replace('*', "").trim().to_owned();
    Some((plain(name).to_lowercase(), plain(what)))
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::{PermissionsExt, symlink};

    use scenarios::scenario;

    use super::*;

    #[test]
    fn a_file_is_replaced_as_a_whole() {
        let dir = tempfile::tempdir().unwrap();
        let files = Files::open(dir.path(), "personal").unwrap();
        let topic = &scenario()["agent.topic"];
        let note = files.path(topic);
        files.write(topic, "one\n").unwrap();
        fs::set_permissions(&note, fs::Permissions::from_mode(0o600)).unwrap();
        files.write(topic, "two\n").unwrap();
        assert_eq!(files.read(topic), "two\n");
        let mode = fs::metadata(&note).unwrap().permissions().mode();
        assert_eq!(mode & 0o777, 0o600);
        // No drafts stay behind.
        let names = fs::read_dir(&files.folder).unwrap().flatten();
        let names: Vec<_> = names.map(|one| one.file_name()).collect();
        assert!(
            names
                .iter()
                .all(|name| !name.to_string_lossy().starts_with('.')),
            "{names:?}"
        );

        // A folder that isn't there is still an error, and nothing is left of the try.
        assert!(
            files
                .write(&scenario().fill("nowhere/{files.note}"), "x")
                .is_err()
        );

        // The user keeps the file elsewhere, and a link leads there.
        let elsewhere = dir.path().join(&scenario()["files.note"]);
        fs::write(&elsewhere, "old\n").unwrap();
        fs::remove_file(&note).unwrap();
        symlink(&elsewhere, &note).unwrap();
        files.write(topic, "new\n").unwrap();
        assert!(fs::symlink_metadata(&note).unwrap().is_symlink());
        assert_eq!(fs::read_to_string(&elsewhere).unwrap(), "new\n");

        // What it forgets is gone there too, but the file isn't the agent's to take away.
        files.remove(topic).unwrap();
        assert!(!note.is_symlink());
        assert_eq!(fs::read_to_string(&elsewhere).unwrap(), "");
    }
}
