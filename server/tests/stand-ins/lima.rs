//! Stands in for `limactl`. A computer is only a folder here, and nothing runs in it. All of them
//! share one screen, which belongs to the test.

use std::{
    env,
    fs::{self, OpenOptions},
    io::{self, BufRead, Read, Write},
    os::unix::fs::symlink,
    path::Path,
    process,
    sync::mpsc,
    thread,
    time::Duration,
};

fn main() {
    // The first word only says how to write its log.
    let words: Vec<String> = env::args().skip(2).collect();
    let home = env::var("LIMA_HOME").expect("LIMA_HOME");
    fs::create_dir_all(&home).expect("a home for the computers");
    env::set_current_dir(&home).expect("the home of the computers");
    let word = |at: usize| words.get(at).map_or("", String::as_str);
    let last = words.last().map_or("", String::as_str);
    if !matches!(word(0), "shell" | "list") {
        add("told", &words.join(" "));
    }
    match word(0) {
        "list" => list(),
        "create" => create(word(2).strip_prefix("--name=").unwrap_or(word(2))),
        "clone" => go_on(copy(Path::new(word(2)), Path::new(word(3)))),
        "rename" => go_on(fs::rename(word(2), word(3))),
        "start" => {
            let link = Path::new(last).join("screen.sock");
            let _ = fs::remove_file(&link);
            go_on(symlink(format!("{home}/../screen.sock"), link));
            go_on(fs::write(Path::new(last).join("state"), "Running\n"));
        }
        "stop" => go_on(fs::write(Path::new(last).join("state"), "Stopped\n")),
        "delete" => go_on(fs::remove_dir_all(last)),
        "shell" => shell(word(3), &words),
        _ => {}
    }
}

/// Goes on after a failure, as the shell did, and only tells it.
fn go_on<T>(result: io::Result<T>) {
    if let Err(error) = result {
        eprintln!("{error}");
    }
}

fn add(path: &str, line: &str) {
    let file = OpenOptions::new().create(true).append(true).open(path);
    go_on(file.and_then(|mut file| writeln!(file, "{line}")));
}

/// Writes to the line out, right away.
fn say(text: &str) {
    let mut out = io::stdout().lock();
    let _ = out.write_all(text.as_bytes()).and_then(|()| out.flush());
}

/// A whole line, or nothing once none comes.
fn line(input: &mut impl BufRead) -> Option<String> {
    let mut line = String::new();
    match input.read_line(&mut line) {
        Ok(_) if line.ends_with('\n') => Some(line),
        _ => None,
    }
}

/// Skips a script that comes as its size on a line, then as many bytes.
fn skip(input: &mut impl BufRead) {
    let size = line(input).and_then(|size| size.trim().parse().ok());
    let _ = io::copy(&mut input.by_ref().take(size.unwrap_or(0)), &mut io::sink());
}

fn list() {
    let mut names: Vec<String> = fs::read_dir(".")
        .into_iter()
        .flatten()
        .filter_map(|entry| entry.ok()?.file_name().into_string().ok())
        .filter(|name| !name.starts_with('.') && Path::new(name).join("state").is_file())
        .collect();
    names.sort();
    for name in names {
        let state = fs::read_to_string(Path::new(&name).join("state")).unwrap_or_default();
        let state = state.trim_end_matches('\n');
        say(&format!("{{\"name\":\"{name}\",\"status\":\"{state}\"}}\n"));
    }
}

fn create(name: &str) {
    go_on(fs::create_dir(name));
    let mut settings = Vec::new();
    go_on(io::stdin().read_to_end(&mut settings));
    let folder = Path::new(name);
    go_on(fs::write(folder.join("settings.json"), settings));
    go_on(fs::write(
        folder.join("disk"),
        format!("the disk of {name}\n"),
    ));
    go_on(fs::write(folder.join("state"), "Stopped\n"));
}

/// Copies a folder as `cp -R` does, with links as links.
fn copy(from: &Path, to: &Path) -> io::Result<()> {
    fs::create_dir(to)?;
    for entry in fs::read_dir(from)? {
        let entry = entry?;
        let (source, target) = (entry.path(), to.join(entry.file_name()));
        let kind = entry.file_type()?;
        if kind.is_symlink() {
            symlink(fs::read_link(&source)?, &target)?;
        } else if kind.is_dir() {
            copy(&source, &target)?;
        } else {
            fs::copy(&source, &target)?;
        }
    }
    Ok(())
}

/// An order for a computer. The name of each script is in the order, and its text comes through
/// the line.
fn shell(computer: &str, words: &[String]) {
    let order = words.join(" ");
    if order.contains(" bash -s ") {
        let last_two = words[words.len().saturating_sub(2)..].join(" ");
        add("told", &format!("setup {last_two}"));
        say("@get 50\n@install 100\n");
    } else if order.contains(" show ") {
        say("5\nabout");
    } else if order.ends_with(" hold") {
        hold(computer);
    } else if order.ends_with(" parts") {
        parts();
    } else if order.ends_with(" shape") {
        shape();
    } else if order.contains(" run ") {
        run(
            computer,
            words.get(8).is_some_and(|word| word == "as-agent"),
        );
    }
}

/// All commands wait. After each line, it tells again which ones there are.
fn hold(computer: &str) {
    let mut input = io::stdin().lock();
    skip(&mut input);
    loop {
        let mut runs: Vec<String> = fs::read_dir(computer)
            .into_iter()
            .flatten()
            .filter_map(|entry| {
                let name = entry.ok()?.file_name().into_string().ok()?;
                Some(name.strip_prefix("runs-")?.to_owned())
            })
            .collect();
        runs.sort();
        say(&format!("{}\n", runs.join(" ")));
        if line(&mut input).is_none() {
            break;
        }
    }
}

/// What the screen says is up to the test. Without that, it says nothing.
fn parts() {
    let mut input = io::stdin().lock();
    let _ = input.read_until(0, &mut Vec::new());
    skip(&mut input);
    while Path::new("parts").is_file() {
        let Some(part) = line(&mut input) else {
            break;
        };
        let file = if part.trim().is_empty() {
            "parts"
        } else {
            "corner"
        };
        say(&fs::read_to_string(file).unwrap_or_default());
    }
}

/// Everything is drawn larger until the input ends.
fn shape() {
    let mut input = io::stdin().lock();
    let _ = input.read_until(0, &mut Vec::new());
    skip(&mut input);
    let scale = line(&mut input).unwrap_or_default();
    add("told", &format!("drawn {}", scale.trim()));
    say("ready\n");
    while line(&mut input).is_some() {}
    add("told", "drawn 1");
}

/// Runs a command, which only `sleep` really does. Its number stays in the computer meanwhile.
fn run(computer: &str, as_agent: bool) {
    let mut input = io::stdin().lock();
    if as_agent {
        let _ = input.read_until(0, &mut Vec::new());
    }
    let _ = input.read_until(0, &mut Vec::new());
    let mut command = Vec::new();
    let _ = input.read_until(0, &mut command);
    if command.last() == Some(&0) {
        command.pop();
    }
    drop(input);
    let command = String::from_utf8_lossy(&command).into_owned();
    let number = process::id();
    say(&format!("{number}\n"));
    let runs = Path::new(computer).join(format!("runs-{number}"));
    go_on(fs::write(&runs, ""));
    let code = command.strip_prefix("sleep ").map_or(0, sleep);
    let text = format!("ran {command} in {computer}");
    say(&format!("{}\n{text}", text.len()));
    go_on(fs::remove_file(&runs));
    process::exit(code);
}

/// Sleeps as `sleep` would, and ends early once a line comes or the line is closed.
fn sleep(seconds: &str) -> i32 {
    let seconds = seconds.trim().parse::<f64>().ok();
    let Some(seconds) = seconds.filter(|seconds| seconds.is_finite() && *seconds >= 0.0) else {
        return 1;
    };
    let (heard, waiting) = mpsc::channel();
    thread::spawn(move || {
        let _ = io::stdin().lock().read_line(&mut String::new());
        let _ = heard.send(());
    });
    match waiting.recv_timeout(Duration::from_secs_f64(seconds)) {
        Err(mpsc::RecvTimeoutError::Timeout) => 0,
        _ => 143,
    }
}
