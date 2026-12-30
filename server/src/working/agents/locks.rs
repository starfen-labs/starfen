//! Who has the lock of a file (`flock`), and which files a program has open. Looking at a lock never
//! takes it, not even for a moment: a program that wants it just then would be refused.

use std::{
    collections::HashMap,
    fs,
    io::{ErrorKind, Read},
    os::unix::fs::MetadataExt,
    path::{Path, PathBuf},
    process::Command,
};

/// All locks on Linux, one in each line.
const LOCKS: &str = "/proc/locks";
/// What one read asks for. Linux gives a page of the list at most, as it was at one moment.
const PIECE: usize = 1 << 16;
/// A first read of half a page. Every piece after it begins at other locks than it would otherwise.
const HALF: usize = 1 << 11;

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
    !holders_in(all, &[file]).is_empty()
}

/// The programs that have the locks of these files. On a Mac, this starts a program itself.
pub fn holders(files: &[&Path]) -> HashMap<PathBuf, u32> {
    if cfg!(target_os = "macos") {
        // Nobody opens the file of a lock for anything else.
        return listed(&lsof(&["-Fpn"], files));
    }
    holders_in(all, files)
}

/// The list of all locks on Linux. `first` is how much the first read asks for.
fn all(first: usize) -> String {
    read(Path::new(LOCKS), first)
}

/// All of a file that changes while it's read, in pieces as large as they come.
fn read(file: &Path, first: usize) -> String {
    let (mut all, mut piece) = (Vec::new(), vec![0; PIECE]);
    let Ok(mut file) = fs::File::open(file) else {
        return String::new();
    };
    let mut room = first.min(PIECE);
    loop {
        match file.read(&mut piece[..room]) {
            Ok(0) => break,
            Ok(size) => all.extend_from_slice(&piece[..size]),
            Err(error) if error.kind() == ErrorKind::Interrupted => continue,
            Err(_) => break,
        }
        room = PIECE;
    }
    String::from_utf8_lossy(&all).into_owned()
}

/// Who has the locks of these files. A lock that goes between two reads leaves out the ones that the
/// next piece would begin with. So what isn't in the list is looked for in one that's cut elsewhere.
fn holders_in(list: impl Fn(usize) -> String, files: &[&Path]) -> HashMap<PathBuf, u32> {
    let mut found = HashMap::new();
    for first in [PIECE, HALF] {
        let is_missing = |file: &&&Path| !found.contains_key(**file);
        let missing: Vec<_> = files.iter().filter(is_missing).collect();
        if missing.is_empty() {
            break;
        }
        let list = list(first);
        let holder = |file: &&Path| Some((file.to_path_buf(), holder(&list, file)?));
        found.extend(missing.into_iter().filter_map(holder));
    }
    found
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
    use std::{
        cell::RefCell,
        process,
        sync::atomic::{AtomicBool, Ordering},
        thread,
        time::{Duration, Instant},
    };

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

    #[test]
    fn a_lock_that_one_list_leaves_out_is_found_in_the_next() {
        let folder = tempdir().unwrap();
        let [held, free] = ["held", "free"].map(|name| folder.path().join(name));
        fs::write(&held, "").unwrap();
        fs::write(&free, "").unwrap();
        let inode = held.metadata().unwrap().ino();
        let line = format!("2: FLOCK  ADVISORY  WRITE 861 08:02:{inode} 0 EOF\n");
        // Whether each list has it, the first one first, and how the lists that were read are cut.
        for (has, expected, cuts) in [
            ([true, true], Some(861), &[PIECE][..]),
            ([false, true], Some(861), &[PIECE, HALF][..]),
            ([false, false], None, &[PIECE, HALF][..]),
        ] {
            let asked = RefCell::new(Vec::new());
            let list = |first| {
                asked.borrow_mut().push(first);
                let has = has[asked.borrow().len() - 1];
                if has { line.clone() } else { String::new() }
            };
            assert_eq!(holders_in(list, &[&held]).get(&held).copied(), expected);
            assert_eq!(asked.into_inner(), cuts, "{has:?}");
        }
        let holders = holders_in(|_| line.clone(), &[&held, &free]);
        assert_eq!(holders, HashMap::from([(held, 861)]));
    }

    #[test]
    fn a_list_is_whole_however_it_is_cut() {
        let folder = tempdir().unwrap();
        let file = folder.path().join("list");
        let long = "1: FLOCK  ADVISORY  WRITE 861 08:02:70412 0 EOF\n".repeat(3_000);
        fs::write(&file, &long).unwrap();
        for first in [1, HALF, PIECE, 2 * PIECE] {
            assert_eq!(read(&file, first), long, "{first}");
        }
        assert_eq!(read(&folder.path().join("gone"), PIECE), "");
    }

    /// On Linux, other locks that came and went while the list was read hid one that stayed.
    #[test]
    fn a_lock_stays_seen_while_others_come_and_go() {
        let folder = tempdir().unwrap();
        let file = folder.path().join("held");
        let held = fs::File::create(&file).unwrap();
        held.lock().unwrap();
        let is_over = AtomicBool::new(false);
        let missed = thread::scope(|scope| {
            for n in 0..3 {
                let other = fs::File::create(folder.path().join(n.to_string())).unwrap();
                let is_over = &is_over;
                scope.spawn(move || {
                    while !is_over.load(Ordering::Relaxed) {
                        other.lock().unwrap();
                        other.unlock().unwrap();
                    }
                });
            }
            let until = Instant::now() + Duration::from_millis(250);
            let (mut looks, mut missed) = (0, None);
            while missed.is_none() && Instant::now() < until {
                looks += 1;
                missed = (!is_held(&file)).then_some(looks);
            }
            is_over.store(true, Ordering::Relaxed);
            missed
        });
        assert_eq!(missed, None, "the look that didn't see it");
    }
}
