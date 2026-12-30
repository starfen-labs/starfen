//! The programs that run on this computer: which app each one was started from, and which files it
//! has open. An agent outside of Starfen rarely says that itself.

use std::{
    collections::HashMap,
    ffi::{OsStr, OsString},
    iter::successors,
    os::unix::ffi::{OsStrExt, OsStringExt},
    path::{Path, PathBuf},
    process::{self, Command},
    sync::{Mutex, PoisonError},
};

use rustix::process::{Pid, test_kill_process};
use sysinfo::{ProcessRefreshKind, ProcessesToUpdate, System, UpdateKind};

/// How many parents to look at, at most.
const FAR: usize = 50;

/// What people call an app whose own name is long.
const SHORT: [(&str, &str); 1] = [("Visual Studio Code", "VS Code")];

/// A program that runs, and what started it.
#[derive(Clone, Debug)]
pub struct Program {
    pub id: u32,
    pub parent: u32,
    /// Its file, or only the name of that.
    pub file: PathBuf,
    pub has_terminal: bool,
}

/// A program that runs, and what it's at.
#[derive(Clone, Debug)]
pub struct Running {
    pub id: u32,
    /// When it began, in Unix time.
    pub since: u64,
    pub folder: PathBuf,
    /// What it was started with. The first one is its own name.
    pub arguments: Vec<String>,
    /// What the variable is set to there that was asked for.
    pub variable: Option<OsString>,
}

/// Where a program runs.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Place {
    /// The app that it was started from.
    pub app: Option<String>,
    /// Whether it has a terminal, or something between it and the app does.
    pub has_terminal: bool,
    /// Whether another one of the same name started it.
    pub is_nested: bool,
    /// Whether this server started it.
    pub is_ours: bool,
}

/// Lists programs. Tests have one that makes them up.
pub trait Lists: Send + Sync {
    /// All of them. This starts a program itself.
    fn all(&self) -> Vec<Program>;

    /// Those of this name, each with one of its variables. This only takes a few milliseconds.
    fn named(&self, name: &str, variable: &str) -> Vec<Running>;
}

/// What is known about programs. Each one is looked at once, as long as it runs.
pub struct Programs {
    lists: Box<dyn Lists>,
    /// By its ID, and by what tells it from an earlier one with the same ID.
    places: Mutex<HashMap<(u32, u64), Option<Place>>>,
}

impl Programs {
    pub fn new(lists: impl Lists + 'static) -> Self {
        Self {
            lists: Box::new(lists),
            places: Mutex::default(),
        }
    }

    pub fn named(&self, name: &str, variable: &str) -> Vec<Running> {
        self.lists.named(name, variable)
    }

    /// Where each of these programs runs, or `None` if nobody knows. After its ID comes any time that
    /// stays the same as long as it runs.
    pub fn places(&self, programs: &[(u32, u64)]) -> Vec<Option<Place>> {
        let mut places = self.places.lock().unwrap_or_else(PoisonError::into_inner);
        if programs.iter().any(|one| !places.contains_key(one)) {
            let all = self.lists.all();
            places.retain(|(id, _), _| all.iter().any(|one| one.id == *id));
            for one in programs {
                let place = || place(&all, one.0, process::id());
                places.entry(*one).or_insert_with(place);
            }
        }
        let known = programs
            .iter()
            .map(|one| places.get(one).cloned().flatten());
        known.collect()
    }
}

/// Those on this computer.
impl Default for Programs {
    fn default() -> Self {
        Self::new(Here)
    }
}

struct Here;

impl Lists for Here {
    /// Only `ps` may also look at the programs of others, such as the `login` in a terminal.
    fn all(&self) -> Vec<Program> {
        let listed = Command::new("ps")
            .args(["-Ao", "pid=,ppid=,tty=,comm="])
            .output();
        let listed = listed.map(|output| output.stdout).unwrap_or_default();
        let listed = String::from_utf8_lossy(&listed);
        listed.lines().filter_map(read).collect()
    }

    fn named(&self, name: &str, variable: &str) -> Vec<Running> {
        let Ok(mut system) = System::new() else {
            return Vec::new();
        };
        let little = ProcessRefreshKind::nothing().without_tasks();
        system.refresh_processes_specifics(ProcessesToUpdate::All, true, little);
        let found = system.processes().iter();
        let found = found.filter(|(_, one)| is_called(one.name(), name));
        let found: Vec<_> = found.map(|(id, _)| *id).collect();
        if found.is_empty() {
            return Vec::new();
        }
        let more = little
            .with_cwd(UpdateKind::Always)
            .with_cmd(UpdateKind::Always)
            .with_environ(UpdateKind::Always);
        system.refresh_processes_specifics(ProcessesToUpdate::Some(&found), true, more);
        let found = found.iter().filter_map(|id| system.process(*id));
        let found = found.filter_map(|one| {
            let arguments = one.cmd().iter();
            let arguments = arguments.map(|one| one.to_string_lossy().into_owned());
            let mut variables = one.environ().iter().map(|one| one.as_bytes());
            let value = variables.find_map(|one| {
                let value = one.strip_prefix(variable.as_bytes())?;
                value.strip_prefix(b"=")
            });
            Some(Running {
                id: one.pid().as_u32(),
                since: one.start_time(),
                folder: one.cwd()?.to_owned(),
                arguments: arguments.collect(),
                variable: value.map(|value| OsString::from_vec(value.to_vec())),
            })
        });
        found.collect()
    }
}

pub fn is_running(id: u32) -> bool {
    let id = Pid::from_raw(id.cast_signed());
    id.is_some_and(|id| test_kill_process(id).is_ok())
}

/// Whether a file is the program of this name. Some are hidden, or say more after a dash.
fn is_called(file: &OsStr, name: &str) -> bool {
    let file = file.as_bytes();
    let file = file.strip_prefix(b".").unwrap_or(file);
    let rest = file.strip_prefix(name.as_bytes());
    rest.is_some_and(|rest| rest.is_empty() || rest.starts_with(b"-"))
}

/// A line of `ps`: the ID, that of the parent, the terminal or `?`, and the file.
fn read(line: &str) -> Option<Program> {
    let mut rest = line.trim_start();
    let mut word = || {
        let (word, after) = rest.split_once(char::is_whitespace)?;
        rest = after.trim_start();
        Some(word)
    };
    Some(Program {
        id: word()?.parse().ok()?,
        parent: word()?.parse().ok()?,
        has_terminal: !word()?.starts_with(['?', '-']),
        file: rest.trim_end().into(),
    })
}

/// Where one of these programs runs. `me` is this server.
fn place(all: &[Program], id: u32, me: u32) -> Option<Place> {
    let all: HashMap<u32, &Program> = all.iter().map(|one| (one.id, one)).collect();
    let program = all.get(&id)?;
    let mut place = Place {
        has_terminal: program.has_terminal,
        ..Place::default()
    };
    let parents = successors(all.get(&program.parent), |one| all.get(&one.parent));
    for one in parents.take(FAR) {
        if place.app.is_none() {
            place.app = app(&one.file);
            place.has_terminal |= one.has_terminal;
        }
        place.is_nested |= one.file.file_name() == program.file.file_name();
        place.is_ours |= one.id == me;
    }
    Some(place)
}

/// The app that a file is in. It can have more of them inside, and one in a framework isn't an app
/// that people open.
fn app(file: &Path) -> Option<String> {
    let mut folders = file.iter().map(Path::new);
    let is = |folder: &Path, kind: &str| folder.extension().is_some_and(|one| one == kind);
    let bundle = folders.find(|folder| is(folder, "app") || is(folder, "framework"))?;
    let name = bundle.file_stem().filter(|_| is(bundle, "app"))?;
    let name = name.to_str()?;
    let short = SHORT.iter().find(|(long, _)| *long == name);
    Some(short.map_or(name, |(_, short)| short).to_owned())
}

/// What a program calls itself, for people: `t3-code` is T3 Code. A name with a capital letter is
/// meant for them already.
pub fn readable(name: &str) -> Option<String> {
    let name = name.trim();
    if name.is_empty() || name.contains(char::is_uppercase) {
        return Some(name.to_owned()).filter(|name| !name.is_empty());
    }
    let mut words: Vec<_> = name.split(['-', '_', ' ']).collect();
    words.retain(|word| !word.is_empty());
    // Everyone sees that it's there.
    words.pop_if(|last| *last == "desktop");
    let words = words.iter().map(|word| {
        let mut letters = word.chars();
        let first = letters.next().into_iter().flat_map(char::to_uppercase);
        first.chain(letters).collect::<String>()
    });
    let name = words.collect::<Vec<_>>().join(" ");
    Some(name).filter(|name| !name.is_empty())
}

#[cfg(test)]
mod tests {
    use std::env;

    use scenarios::scenario;

    use super::*;

    #[test]
    fn a_program_is_listed_with_what_started_it() {
        let listed = [
            "    1     0 ??       /sbin/launchd",
            "  861 70412 ttys002  /Users/me/With two spaces/run",
            "70412     1 pts/0    -zsh",
            "  900     1 ?        kworker/0:1",
            "half a line",
        ];
        let read: Vec<_> = listed.iter().filter_map(|line| read(line)).collect();
        let read: Vec<_> = read
            .iter()
            .map(|one| {
                (
                    one.id,
                    one.parent,
                    one.has_terminal,
                    one.file.to_str().unwrap(),
                )
            })
            .collect();
        let expected = [
            (1, 0, false, "/sbin/launchd"),
            (861, 70412, true, "/Users/me/With two spaces/run"),
            (70412, 1, true, "-zsh"),
            (900, 1, false, "kworker/0:1"),
        ];
        assert_eq!(read, expected);
    }

    #[test]
    fn a_program_is_in_the_app_that_started_it() {
        let s = scenario();
        let find = |chain: &[(&str, bool)]| {
            let all = chain
                .iter()
                .zip(1..)
                .map(|((file, has_terminal), id)| Program {
                    id,
                    parent: id + 1,
                    file: file.into(),
                    has_terminal: *has_terminal,
                });
            place(&all.collect::<Vec<_>>(), 1, 99).unwrap()
        };
        let (app, terminal) = (&s["apps.file"], &s["apps.terminal_file"]);
        let shown = find(&[
            ("run", false),
            ("node", false),
            (app, false),
            ("init", true),
        ]);
        assert_eq!(shown.app.as_deref(), Some(&s["apps.name"]));
        assert!(!shown.has_terminal && !shown.is_nested && !shown.is_ours);
        let typed = find(&[
            ("run", true),
            ("/bin/zsh", true),
            ("login", true),
            (terminal, false),
        ]);
        assert_eq!(typed.app.as_deref(), Some(&s["apps.terminal"]));
        assert!(typed.has_terminal);
        let script = find(&[
            ("run", false),
            ("/bin/sh", false),
            ("/bin/run", true),
            (terminal, false),
        ]);
        assert!(script.has_terminal && script.is_nested);
        assert_eq!(
            find(&[("run", false), (&s["apps.runtime"], false)]).app,
            None
        );
        assert_eq!(
            find(&[(app, false)]),
            Place::default(),
            "only its parents count"
        );

        // Two that started each other can't be, but nothing waits for the end of that.
        let round = [(1, 2), (2, 1)].map(|(id, parent)| Program {
            id,
            parent,
            file: "run".into(),
            has_terminal: false,
        });
        assert!(place(&round, 1, 2).unwrap().is_ours);
        assert_eq!(place(&round, 3, 2), None);
    }

    #[test]
    fn what_a_program_calls_itself_is_made_readable() {
        let s = scenario();
        for (name, wanted) in [
            (&s["apps.id"], &s["apps.name"]),
            ("t3-code", "T3 Code"),
            ("orca_desktop", "Orca"),
            ("some  new_app", "Some New App"),
            ("Pear for Desktop", "Pear for Desktop"),
            ("élan", "Élan"),
        ] {
            assert_eq!(readable(name).as_deref(), Some(wanted));
        }
        for nothing in ["", "  ", "-", "desktop"] {
            assert_eq!(readable(nothing), None, "{nothing:?}");
        }
    }

    #[test]
    fn a_program_has_its_name_with_more_around_it() {
        for file in ["run", ".run", "run-arm64", "run-aarch64-apple-darwin"] {
            assert!(is_called(OsStr::new(file), "run"), "{file}");
        }
        for file in ["runner", "re-run", "ru", "Run", "..run", ""] {
            assert!(!is_called(OsStr::new(file), "run"), "{file}");
        }
    }

    /// This asks the computer itself about a program of this test.
    #[test]
    fn a_program_that_runs_here_is_found() {
        let folder = env::temp_dir().canonicalize().unwrap();
        let mut child = Command::new("sleep")
            .arg("60.25")
            .current_dir(&folder)
            .spawn()
            .unwrap();
        let programs = Programs::default();
        let id = child.id();
        let place = programs.places(&[(id, 1)]).remove(0);
        let running = programs.named("sleep", "HOME");
        child.kill().unwrap();
        child.wait().unwrap();
        assert!(place.unwrap().is_ours);
        let running = running.iter().find(|one| one.id == id).unwrap();
        assert_eq!(running.folder, folder);
        assert_eq!(running.arguments[1..], ["60.25"]);
        assert!(running.since > 1_700_000_000);
        // Nobody looks a second time, unless it's another one with the same ID.
        assert!(programs.places(&[(id, 1)])[0].is_some());
        assert_eq!(programs.places(&[(id, 2)]), [None]);
    }
}
