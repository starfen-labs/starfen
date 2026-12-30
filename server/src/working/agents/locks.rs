//! Who has the lock of a file (`flock`), and which files a program has open. Looking at a lock never
//! takes it, not even for a moment: a program that wants it just then would be refused.

use std::{
    collections::HashMap,
    fs,
    os::unix::fs::MetadataExt,
    path::{Path, PathBuf},
    process::Command,
};

/// All locks on Linux, one in each line.
const LOCKS: &str = "/proc/locks";

/// Whether a program has the lock of a file. This takes far less than finding out which one.
#[cfg(target_os = "macos")]
pub fn is_held(file: &Path) -> bool {
    use nix::{
        fcntl::{FcntlArg, fcntl},
        libc,
    };
    let Ok(file) = fs::File::open(file) else {
        return false;
    };
    // This asks what would be in the way of another kind of lock on all of the file.
    let mut lock = libc::flock {
        l_start: 0,
        l_len: 0,
        l_pid: 0,
        l_type: libc::F_WRLCK,
        l_whence: 0,
    };
    fcntl(&file, FcntlArg::F_GETLK(&mut lock)).is_ok() && lock.l_type != libc::F_UNLCK
}

#[cfg(not(target_os = "macos"))]
pub fn is_held(file: &Path) -> bool {
    holder(&fs::read_to_string(LOCKS).unwrap_or_default(), file).is_some()
}

/// The programs that have the locks of these files. On a Mac, this starts a program itself.
pub fn holders(files: &[&Path]) -> HashMap<PathBuf, u32> {
    if cfg!(target_os = "macos") {
        // Nobody opens the file of a lock for anything else.
        return listed(&lsof(&["-Fpn"], files));
    }
    let locks = fs::read_to_string(LOCKS).unwrap_or_default();
    let holder = |file: &&Path| Some((file.to_path_buf(), holder(&locks, file)?));
    files.iter().filter_map(holder).collect()
}

/// The files that these programs have open. On a Mac, this starts a program itself.
pub fn open_files(programs: &[u32]) -> Vec<PathBuf> {
    if cfg!(target_os = "macos") {
        let programs: Vec<_> = programs.iter().map(u32::to_string).collect();
        let open = lsof(&["-a", "-Fpn", "-p", &programs.join(",")], &[]);
        return listed(&open).into_keys().collect();
    }
    let folders = programs.iter().map(|id| format!("/proc/{id}/fd"));
    let open = folders.filter_map(|folder| fs::read_dir(folder).ok());
    let open = open.flatten().flatten();
    open.filter_map(|one| fs::read_link(one.path()).ok())
        .collect()
}

/// What `lsof` says, without warnings. It doesn't wait long for a disk that doesn't answer.
fn lsof(options: &[&str], files: &[&Path]) -> String {
    let mut command = Command::new("/usr/sbin/lsof");
    command.args(["-nPw", "-S", "2"]).args(options);
    // Otherwise it writes the letters that not all languages have as numbers.
    command.env("LC_ALL", "en_US.UTF-8");
    let said = command.arg("--").args(files).output();
    let said = said.map(|output| output.stdout).unwrap_or_default();
    String::from_utf8_lossy(&said).into_owned()
}

/// The files in what `lsof` says, each with a program that has it open. Each line begins with a letter
/// that says what it is: `p` comes before the ID of a program, and `n` before each of its files.
fn listed(said: &str) -> HashMap<PathBuf, u32> {
    let mut program = None;
    let mut files = HashMap::new();
    for line in said.lines() {
        if let Some(id) = line.strip_prefix('p') {
            program = id.parse().ok();
        } else if let (Some(file), Some(program)) = (line.strip_prefix('n'), program) {
            // A command that it starts has the same files for a moment. That comes after it.
            files.entry(file.into()).or_insert(program);
        }
    }
    files
}

/// Who has the lock of a file, in a list such as `1: FLOCK ADVISORY WRITE 861 08:02:70412 0 EOF`.
fn holder(locks: &str, file: &Path) -> Option<u32> {
    let inode = file.metadata().ok()?.ino().to_string();
    locks.lines().find_map(|line| {
        // Those that wait for it have an arrow after the number.
        let words: Vec<_> = line.split_whitespace().skip(1).collect();
        let [kind, _, _, program, place, ..] = words[..] else {
            return None;
        };
        let is_it = kind == "FLOCK" && place.rsplit(':').next() == Some(&inode);
        program.parse().ok().filter(|_| is_it)
    })
}

#[cfg(test)]
mod tests {
    use std::process;

    use tempfile::tempdir;

    use super::*;

    #[test]
    fn a_lock_is_seen_and_left_alone() {
        let folder = tempdir().unwrap();
        let folder = folder.path().canonicalize().unwrap();
        let [held, free] = ["held in a café", "free"].map(|name| folder.join(name));
        let lock = fs::File::create(&held).unwrap();
        fs::write(&free, "").unwrap();
        lock.lock().unwrap();
        assert!(is_held(&held));
        assert!(!is_held(&free) && !is_held(&folder.join("gone")));
        let holders = holders(&[&held, &free]);
        assert_eq!(holders.get(&held), Some(&process::id()));
        assert_eq!(holders.len(), 1);
        assert!(open_files(&[process::id()]).contains(&held));

        // Nobody took it, so it's still the same one, and free after that.
        assert!(fs::File::open(&held).unwrap().try_lock().is_err());
        lock.unlock().unwrap();
        assert!(!is_held(&held));
        fs::File::open(&held).unwrap().try_lock().unwrap();
    }

    #[test]
    fn a_file_belongs_to_the_first_program_that_has_it() {
        let said = "p861\nf5\nn/one\nf6\nn/two\np900\nf5\nn/one\nn/three\n";
        let expected = [("/one", 861), ("/two", 861), ("/three", 900)];
        let expected = expected.map(|(file, program)| (file.into(), program));
        assert_eq!(listed(said), HashMap::from(expected));
        assert_eq!(listed("n/nobody has it\n"), HashMap::new());
    }

    #[test]
    fn a_list_of_locks_tells_who_has_one() {
        let folder = tempdir().unwrap();
        let file = folder.path().join("lock");
        fs::write(&file, "").unwrap();
        let inode = file.metadata().unwrap().ino();
        let list = |kind: &str| format!("1: POSIX  ADVISORY  READ 5 08:02:1 128 128\n{kind}\n");
        let held = list(&format!(
            "2: FLOCK  ADVISORY  WRITE 861 08:02:{inode} 0 EOF"
        ));
        assert_eq!(holder(&held, &file), Some(861));
        for other in [
            format!("2: -> FLOCK  ADVISORY  WRITE 861 08:02:{inode} 0 EOF"),
            format!("2: POSIX  ADVISORY  WRITE 861 08:02:{inode} 0 EOF"),
            format!("2: FLOCK  ADVISORY  WRITE 861 08:02:9{inode} 0 EOF"),
            "2: FLOCK".into(),
        ] {
            assert_eq!(holder(&list(&other), &file), None, "{other}");
        }
    }
}
