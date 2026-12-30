//! The user's Trash. Whatever goes there can come back until they empty it, and nothing here ever
//! does that.

use std::{
    env, fs, io,
    os::unix::ffi::OsStrExt,
    path::{Path, PathBuf},
};

use rustix::fs::{CWD, RenameFlags, renameat_with};

use super::uploads::parts;
use crate::objects::here;

/// How many letters a name can have there.
const LONGEST: usize = 80;

pub struct Trash {
    files: PathBuf,
    /// Where each of them needs a note, everywhere but on a Mac.
    notes: Option<PathBuf>,
}

impl Trash {
    pub fn of_user() -> Self {
        let home = env::home_dir().unwrap_or_default();
        if cfg!(target_os = "macos") {
            return Self::at(home.join(".Trash"));
        }
        let data = env::var_os("XDG_DATA_HOME").map(PathBuf::from);
        let data = data.filter(|one| one.is_absolute());
        let trash = data.unwrap_or(home.join(".local/share")).join("Trash");
        Self {
            files: trash.join("files"),
            notes: Some(trash.join("info")),
        }
    }

    /// Any other folder, for tests.
    pub fn at(files: impl Into<PathBuf>) -> Self {
        Self {
            files: files.into(),
            notes: None,
        }
    }

    /// Move a folder or a file there. It gets this name, or one with a number if that's taken. Returns
    /// where it is now. This fails if it's on another disk.
    pub fn take(&self, from: &Path, name: &str) -> io::Result<PathBuf> {
        fs::create_dir_all(&self.files)?;
        // Only what a file is called ends with what kind it is.
        let (stem, end) = match from.is_dir() {
            true => (name, ""),
            false => parts(name),
        };
        let place = self.move_there(from, &readable(stem), end)?;
        if let Some(note) = self.note_of(&place) {
            let text = format!(
                "[Trash Info]\nPath={}\nDeletionDate={}\n",
                encoded(from),
                here().strftime("%Y-%m-%dT%H:%M:%S")
            );
            fs::create_dir_all(note.parent().unwrap_or(&note))?;
            fs::write(note, text)?;
        }
        Ok(place)
    }

    /// Move something back to where it was. `false` if it's no longer there.
    pub fn give_back(&self, place: &Path, folder: &Path) -> io::Result<bool> {
        match fs::rename(place, folder) {
            Ok(()) => {}
            Err(_) if is_gone(place) => return Ok(false),
            Err(error) => return Err(error),
        }
        if let Some(note) = self.note_of(place) {
            let _ = fs::remove_file(note);
        }
        Ok(true)
    }

    fn move_there(&self, from: &Path, stem: &str, end: &str) -> io::Result<PathBuf> {
        let mut place = self.files.join(format!("{stem}{end}"));
        for number in 2.. {
            if place.symlink_metadata().is_err() {
                match put(from, &place) {
                    // Whoever may not look there still hears that the name is taken.
                    Err(error) if is_taken(&error) => {}
                    done => return done.map(|()| place),
                }
            }
            place = self.files.join(format!("{stem} {number}{end}"));
        }
        unreachable!("there's always one more number")
    }

    fn note_of(&self, place: &Path) -> Option<PathBuf> {
        let name = place.file_name()?.to_string_lossy();
        Some(self.notes.as_ref()?.join(format!("{name}.trashinfo")))
    }
}

/// Give something another place, unless that's taken. For a folder, the system sees to that by itself.
fn put(from: &Path, to: &Path) -> io::Result<()> {
    match from.is_dir() {
        true => fs::rename(from, to),
        false => Ok(renameat_with(CWD, from, CWD, to, RenameFlags::NOREPLACE)?),
    }
}

fn is_taken(error: &io::Error) -> bool {
    use io::ErrorKind::{AlreadyExists, DirectoryNotEmpty, NotADirectory};
    matches!(
        error.kind(),
        AlreadyExists | DirectoryNotEmpty | NotADirectory
    )
}

/// Whether nothing is there, which isn't the same as not being allowed to look.
pub fn is_gone(place: &Path) -> bool {
    let found = place.symlink_metadata();
    found.is_err_and(|error| error.kind() == io::ErrorKind::NotFound)
}

/// A name for a file that people can read, whatever something was called.
fn readable(name: &str) -> String {
    let name = name.replace(['/', ':', '\\'], "-");
    let name = name.chars().filter(|one| !one.is_control());
    let name: String = name.take(LONGEST).collect();
    match name.trim().trim_start_matches('.').trim() {
        "" => "Starfen".into(),
        name => name.into(),
    }
}

/// A path the way such a note has it.
fn encoded(path: &Path) -> String {
    let bytes = path.as_os_str().as_bytes().iter();
    let letters = bytes.map(|&byte| match byte {
        b'/' | b'-' | b'_' | b'.' | b'~' => char::from(byte).to_string(),
        _ if byte.is_ascii_alphanumeric() => char::from(byte).to_string(),
        _ => format!("%{byte:02X}"),
    });
    letters.collect()
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    #[test]
    fn what_goes_there_can_come_back() {
        let dir = tempfile::tempdir().unwrap();
        let (site, title) = (dir.path().join("site"), &scenario()["work.title"]);
        let trash = Trash {
            files: dir.path().join("Trash/files"),
            notes: Some(dir.path().join("Trash/info")),
        };
        let put = |text: &str| {
            fs::create_dir(&site).unwrap();
            fs::write(site.join("page"), text).unwrap();
            trash.take(&site, title).unwrap()
        };
        let (first, second) = (put("one"), put("two"));
        assert_eq!(first.file_name().unwrap().to_str(), Some(title));
        assert_ne!(first, second);
        let note = fs::read_to_string(trash.note_of(&second).unwrap()).unwrap();
        assert!(note.contains("/site\nDeletionDate=2"), "{note}");

        assert!(trash.give_back(&second, &site).unwrap());
        assert_eq!(fs::read_to_string(site.join("page")).unwrap(), "two");
        assert!(is_gone(&trash.note_of(&second).unwrap()));
        // It takes the place of nothing.
        assert!(trash.give_back(&first, &site).is_err());
        assert!(first.join("page").is_file());
        // The user emptied it.
        fs::remove_dir_all(&first).unwrap();
        assert!(!trash.give_back(&first, &dir.path().join("other")).unwrap());
    }

    #[test]
    fn a_file_keeps_its_ending_and_takes_the_place_of_nothing() {
        let dir = tempfile::tempdir().unwrap();
        let sheet = &scenario()["files.sheet"];
        let (file, trash) = (dir.path().join(sheet), Trash::at(dir.path().join("Trash")));
        let throw = |text: &str, name: &str| {
            fs::write(&file, text).unwrap();
            trash.take(&file, name).unwrap()
        };
        let (first, second) = (throw("one", sheet), throw("two", sheet));
        let (stem, end) = parts(sheet);
        assert_eq!(first, trash.files.join(sheet));
        assert_eq!(second, trash.files.join(format!("{stem} 2{end}")));
        let long = throw("three", &format!("{}{end}", "a".repeat(200)));
        assert_eq!(long, trash.files.join(format!("{}{end}", "a".repeat(80))));

        // Also if nobody could see that the name is taken.
        fs::write(&file, "four").unwrap();
        assert!(is_taken(&put(&file, &first).unwrap_err()));
        for (place, text) in [(first, "one"), (second, "two"), (long, "three")] {
            assert_eq!(fs::read_to_string(place).unwrap(), text);
        }
    }

    #[test]
    fn a_name_there_is_one_that_people_can_read() {
        assert_eq!(readable(" ../a/b: c\n"), "-a-b- c");
        assert_eq!(readable("..."), "Starfen");
        assert_eq!(readable(&"a".repeat(300)).len(), LONGEST);
        assert_eq!(encoded(Path::new("/a b/é")), "/a%20b/%C3%A9");
    }
}
