//! Runs an agent that is a program. It reads and writes one JSON object per line.

use std::{
    env,
    ffi::OsStr,
    path::{Path, PathBuf},
    process::Stdio,
    time::Duration,
};

use anyhow::{Context, Result};
use rustix::process::{Pid, Signal, kill_process};
use serde_json::Value;
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader, Lines},
    process::{Child, ChildStderr, ChildStdin, ChildStdout, Command},
    sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel},
    task::JoinHandle,
    time::{Instant, sleep_until, timeout},
};

/// How long a program gets to stop or leave once it was told to.
pub const PATIENCE: Duration = Duration::from_secs(5);

/// How long it must be quiet before something is taken as complete.
pub const SILENCE: Duration = Duration::from_millis(300);

pub struct Process {
    child: Child,
    lines: Lines<BufReader<ChildStdout>>,
    /// What to tell it. Once this is gone, the program sees the end of its input.
    input: Option<UnboundedSender<Value>>,
    complaint: JoinHandle<String>,
    has_exited: bool,
    /// When to stop waiting for it.
    deadline: Option<Instant>,
}

impl Process {
    pub fn start(mut command: Command) -> Result<Self> {
        command
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            // Ctrl-C in Starfen's terminal is for Starfen, which then stops its agents in order.
            .process_group(0)
            .kill_on_drop(true);
        // So its name is found in the usual folders too, and it finds there what it needs itself.
        if let Ok(path) = env::join_paths(folders()) {
            command.env("PATH", path);
        }
        let mut child = command.spawn().with_context(|| {
            let program = command.as_std().get_program();
            format!("can't run {}", program.display())
        })?;
        let (input, messages) = unbounded_channel();
        tokio::spawn(write(child.stdin.take().expect("stdin is piped"), messages));
        let stdout = child.stdout.take().expect("stdout is piped");
        let stderr = child.stderr.take().expect("stderr is piped");
        Ok(Self {
            child,
            lines: BufReader::new(stdout).lines(),
            input: Some(input),
            complaint: tokio::spawn(last_line(stderr)),
            has_exited: false,
            deadline: None,
        })
    }

    /// The next thing it says, or `None` once it's gone, or should be.
    pub async fn hear(&mut self) -> Option<Value> {
        loop {
            if let Ok(line) = serde_json::from_str(&self.line().await?) {
                return Some(line);
            }
        }
    }

    /// The next line that it writes, whatever that is.
    pub async fn line(&mut self) -> Option<String> {
        loop {
            tokio::select! {
                line = self.lines.next_line() => return line.ok()?,
                // Something it started may keep its output open, so don't wait for the end of that.
                _ = self.child.wait(), if !self.has_exited => {
                    self.has_exited = true;
                    self.deadline = Some(Instant::now() + SILENCE);
                }
                () = sleep_until(self.deadline.unwrap_or_else(Instant::now)),
                    if self.deadline.is_some() => return None,
            }
        }
    }

    /// If it's gone, this does nothing. Listening to it will tell.
    pub fn tell(&self, message: Value) {
        if let Some(input) = &self.input {
            let _ = input.send(message);
        }
    }

    /// Don't wait much longer for it.
    pub fn hurry(&mut self) {
        self.deadline = Some(Instant::now() + PATIENCE);
    }

    /// It did what it had to hurry for.
    pub fn calm_down(&mut self) {
        if !self.is_leaving() && !self.has_exited {
            self.deadline = None;
        }
    }

    /// There's nothing more to tell it, so it should leave.
    pub fn send_away(&mut self) {
        self.input = None;
        self.hurry();
    }

    pub fn is_leaving(&self) -> bool {
        self.input.is_none()
    }

    /// Make sure that it's gone. Returns the last thing it complained about.
    pub async fn end(mut self) -> String {
        self.input = None;
        // Usually it's gone by now. If not, ask it to clean up and leave, because killing it would
        // leave behind what it started.
        if timeout(SILENCE, self.child.wait()).await.is_err() {
            let pid = self.child.id();
            if let Some(pid) = pid.and_then(|id| Pid::from_raw(id.cast_signed())) {
                let _ = kill_process(pid, Signal::TERM);
            }
            if timeout(PATIENCE, self.child.wait()).await.is_err() {
                let _ = self.child.kill().await;
            }
        }
        let complaint = timeout(SILENCE, self.complaint).await;
        complaint.ok().and_then(Result::ok).unwrap_or_default()
    }
}

/// Whether there is such a program. `program` is a path, or a name to look up in `PATH` and the
/// usual folders.
pub fn is_installed(program: &Path) -> bool {
    if program.components().count() > 1 {
        return program.is_file();
    }
    let is_there = |folder: &PathBuf| folder.join(program).is_file();
    folders().iter().any(is_there)
}

/// Where a program is looked up by name: in `PATH`, and then in the usual folders.
fn folders() -> Vec<PathBuf> {
    let path = env::var_os("PATH").unwrap_or_default();
    search(&path, &env::home_dir().unwrap_or_default())
}

/// The same for any `PATH` and home. A part of `PATH` that's empty would be the current folder.
fn search(path: &OsStr, home: &Path) -> Vec<PathBuf> {
    let named = env::split_paths(path).filter(|folder| !folder.as_os_str().is_empty());
    let mut folders: Vec<PathBuf> = named.collect();
    for usual in super::USUAL {
        let folder = match usual.strip_prefix("~/") {
            Some(rest) => home.join(rest),
            None => PathBuf::from(usual),
        };
        if !folders.contains(&folder) {
            folders.push(folder);
        }
    }
    folders
}

/// Write each message as one line. This has its own task, so that a program that doesn't read can't
/// hold up anything else.
async fn write(mut stdin: ChildStdin, mut messages: UnboundedReceiver<Value>) {
    while let Some(message) = messages.recv().await {
        if let Err(_gone) = stdin.write_all(format!("{message}\n").as_bytes()).await {
            return;
        }
    }
}

async fn last_line(stderr: ChildStderr) -> String {
    let mut lines = BufReader::new(stderr).lines();
    let mut last = String::new();
    while let Ok(Some(line)) = lines.next_line().await {
        if !line.trim().is_empty() {
            last = line;
        }
    }
    last
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_name_is_looked_up_in_the_path_and_then_where_programs_usually_are() {
        let path = OsStr::new("/usr/bin::/opt/homebrew/bin");
        let folders = search(path, Path::new("/Users/me"));
        let first = ["/usr/bin", "/opt/homebrew/bin"].map(PathBuf::from);
        assert_eq!(folders[..2], first);
        assert!(folders.contains(&PathBuf::from("/Users/me/.local/bin")));
        assert!(folders.contains(&PathBuf::from("/usr/local/bin")));
        let brew = folders.iter().filter(|one| one.ends_with("homebrew/bin"));
        assert_eq!(brew.count(), 1);
    }
}
