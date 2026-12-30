//! Where Starfen keeps its files.

use std::{
    env, fs,
    io::{self, Write},
    os::unix::fs::{DirBuilderExt, MetadataExt, OpenOptionsExt},
    path::{Path, PathBuf},
    sync::{Mutex, PoisonError},
    time::{Duration, SystemTime},
};

use anyhow::{Context, Result};
use serde::{Serialize, de::DeserializeOwned};
use serde_json::{Map, Value};

use crate::random::random_hex;

/// "STAR" on a phone keypad.
pub const DEFAULT_PORT: u16 = 7827;

/// The folder that holds everything Starfen stores.
pub struct Home(PathBuf);

impl Home {
    /// `$STARFEN_HOME`, or `~/.starfen`.
    pub fn open() -> Result<Self> {
        match env::var_os("STARFEN_HOME") {
            Some(path) if !path.is_empty() => Self::at(path),
            _ => {
                let user = env::home_dir().context("can't find your home folder")?;
                Self::at(user.join(".starfen"))
            }
        }
    }

    pub fn at(path: impl Into<PathBuf>) -> Result<Self> {
        let path = path.into();
        fs::DirBuilder::new()
            .recursive(true)
            .mode(0o700)
            .create(&path)
            .with_context(|| format!("can't create {}", path.display()))?;
        Ok(Self(path))
    }

    /// The socket that only the owner can open. Commands such as `starfen pair` reach the server
    /// through it.
    pub fn socket(&self) -> PathBuf {
        self.0.join("starfen.sock")
    }

    /// A file that opens the playground with a pairing code. Not a command line argument, which
    /// every user of this computer could read. The code works once, for a minute.
    pub fn door(&self, link: &str) -> Result<PathBuf> {
        let path = self.0.join("open.html");
        let link = serde_json::to_string(link)?;
        let page = format!("<!doctype html><script>location.replace({link})</script>");
        save_private(&path, &page)?;
        Ok(path)
    }

    /// Before there was pairing, one token in a file let every client in. It doesn't anymore, so
    /// the file goes, and what was left of the last `starfen open`. `true` if there was one.
    pub fn forget_token(&self) -> bool {
        let _ = fs::remove_file(self.0.join("open.html"));
        fs::remove_file(self.0.join("token")).is_ok()
    }

    /// Holds all of the files here.
    pub fn folder(&self) -> &Path {
        &self.0
    }

    /// The database file. SQLite gives its side files the same permissions.
    pub fn database(&self) -> Result<PathBuf> {
        let path = self.0.join("starfen.db");
        create_private(&path)?;
        Ok(path)
    }
}

/// Create a file only this user can read. `None` if it already exists.
fn create_private(path: &Path) -> Result<Option<fs::File>> {
    let created = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .mode(0o600)
        .open(path);
    match created {
        Ok(file) => Ok(Some(file)),
        Err(error) if error.kind() == io::ErrorKind::AlreadyExists => Ok(None),
        Err(error) => Err(error).with_context(|| format!("can't create {}", path.display())),
    }
}

/// Write a file that only this user can read. It's complete before it takes the place of the old
/// one, so nobody ever reads half of it.
pub fn save_private(path: &Path, text: &str) -> Result<()> {
    let name = path.file_name().unwrap_or_default().to_string_lossy();
    let draft = path.with_file_name(format!(".{name}.{}", random_hex::<4>()));
    let mut file = create_private(&draft)?.context("the name is new")?;
    let saved = file.write_all(text.as_bytes());
    let saved = saved.and_then(|()| fs::rename(&draft, path));
    if saved.is_err() {
        let _ = fs::remove_file(&draft);
    }
    saved.with_context(|| format!("can't write {}", path.display()))
}

/// A file with data that may not be there yet.
pub fn load<T: Default + DeserializeOwned>(path: &Path) -> Result<T> {
    let text = match fs::read_to_string(path) {
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(T::default()),
        text => text.with_context(|| format!("can't read {}", path.display()))?,
    };
    serde_json::from_str(&text).with_context(|| format!("can't understand {}", path.display()))
}

/// A file with data that's needed all the time. People can write it by hand too, so it's read again
/// as soon as it's another one than the last time.
pub struct Kept<T> {
    path: PathBuf,
    last: Mutex<Option<(Mark, T)>>,
}

/// What's different whenever a file is: which one it is, how long, and when it changed. A folder has
/// another one once something in it came, went, or got another name.
pub type Mark = ([u64; 3], [i64; 4]);

/// Two changes that come sooner after each other may have the same time.
const SOON: Duration = Duration::from_secs(2);

impl<T: Clone + Default + DeserializeOwned> Kept<T> {
    pub fn new(path: PathBuf) -> Self {
        let last = Mutex::default();
        Self { path, last }
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn load(&self) -> Result<T> {
        self.load_at(SystemTime::now())
    }

    fn load_at(&self, now: SystemTime) -> Result<T> {
        let mark = mark(&self.path, now);
        let mut last = self.last.lock().unwrap_or_else(PoisonError::into_inner);
        if let (Some(mark), Some((known, data))) = (&mark, &*last)
            && mark == known
        {
            return Ok(data.clone());
        }
        let data: T = load(&self.path)?;
        *last = mark.map(|mark| (mark, data.clone()));
        Ok(data)
    }
}

/// `None` if there's no way to tell, because the file isn't there, or it has only just changed.
pub fn mark(path: &Path, now: SystemTime) -> Option<Mark> {
    let about = fs::metadata(path).ok()?;
    let changed = Duration::new(
        about.ctime().try_into().ok()?,
        about.ctime_nsec().try_into().ok()?,
    );
    let age = now.duration_since(SystemTime::UNIX_EPOCH + changed);
    age.is_ok_and(|age| age > SOON).then(|| {
        let times = [
            about.mtime(),
            about.mtime_nsec(),
            about.ctime(),
            about.ctime_nsec(),
        ];
        ([about.dev(), about.ino(), about.len()], times)
    })
}

pub fn save(path: &Path, data: &impl Serialize) -> Result<()> {
    save_private(path, &format!("{}\n", serde_json::to_string_pretty(data)?))
}

/// The same data, but with what's in `patch`, as in RFC 7396.
pub fn patched<T: Serialize + DeserializeOwned>(data: &T, patch: Value) -> serde_json::Result<T> {
    let mut all = serde_json::to_value(data)?;
    merge(&mut all, patch);
    serde_json::from_value(all)
}

fn merge(old: &mut Value, patch: Value) {
    let Value::Object(patch) = patch else {
        *old = patch;
        return;
    };
    if !old.is_object() {
        *old = Value::Object(Map::new());
    }
    let Value::Object(old) = old else { return };
    for (name, value) in patch {
        if value.is_null() {
            old.shift_remove(&name);
        } else {
            merge(old.entry(name).or_insert(Value::Null), value);
        }
    }
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::PermissionsExt;

    use super::*;

    fn mode(path: &Path) -> u32 {
        fs::metadata(path).unwrap().permissions().mode() & 0o777
    }

    #[test]
    fn files_are_private() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("home");
        let home = Home::at(&path).unwrap();

        let door = home
            .door("http://127.0.0.1:7827/#pair=K7QF3MXA9TBDW2HP")
            .unwrap();
        let page = fs::read_to_string(&door).unwrap();
        assert!(
            page.contains(r#"location.replace("http://127.0.0.1:7827/#pair=K7QF3MXA9TBDW2HP")"#)
        );
        // The next one takes its place, also if someone made the old one readable.
        fs::set_permissions(&door, fs::Permissions::from_mode(0o644)).unwrap();
        home.door("http://127.0.0.1:7827/#pair=second").unwrap();

        assert_eq!(mode(&path), 0o700);
        assert_eq!(mode(&door), 0o600);
        assert_eq!(mode(&home.database().unwrap()), 0o600);
    }

    #[test]
    fn what_someone_writes_by_hand_counts_at_once() {
        let dir = tempfile::tempdir().unwrap();
        let kept = Kept::<Vec<u32>>::new(dir.path().join("kept"));
        let write = |text: &str| fs::write(&kept.path, text).unwrap();
        let (now, later) = (SystemTime::now(), SystemTime::now() + 2 * SOON);
        assert!(kept.load().unwrap().is_empty());
        // Right after a change there may be another one, so it isn't kept yet.
        write("[1]");
        assert_eq!(kept.load_at(now).unwrap(), [1]);
        assert!(kept.last.lock().unwrap().is_none());
        assert_eq!(kept.load_at(later).unwrap(), [1]);
        assert!(kept.last.lock().unwrap().is_some());
        assert_eq!(kept.load_at(later).unwrap(), [1]);
        write("[2]");
        assert_eq!(kept.load_at(later).unwrap(), [2]);
        write("[");
        assert!(kept.load_at(later).is_err());
        fs::remove_file(&kept.path).unwrap();
        assert!(kept.load_at(later).unwrap().is_empty());
    }

    #[test]
    fn the_token_from_before_goes() {
        let dir = tempfile::tempdir().unwrap();
        let home = Home::at(dir.path()).unwrap();
        assert!(!home.forget_token());
        fs::write(dir.path().join("token"), "sf-0f0f\n").unwrap();
        fs::write(dir.path().join("open.html"), "sf-0f0f").unwrap();
        assert!(home.forget_token());
        assert!(!dir.path().join("token").exists() && !dir.path().join("open.html").exists());
    }
}
