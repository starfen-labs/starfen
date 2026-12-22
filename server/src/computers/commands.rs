//! Runs commands in a computer. What one writes goes to a file in there, which an agent can read
//! while it runs. Whoever began a command can end it, and it ends when they're gone.

use std::{str, sync::Arc, time::Duration};

use anyhow::{Context, Result, bail, ensure};
use tokio::{
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    process::{Child, ChildStdin, ChildStdout},
    task::JoinHandle,
    time::timeout,
};

use super::{Computer, Computers, Hand, Stay};
use crate::random::random_hex;

/// How many bytes of what a command wrote an agent gets to read, from its begin and its end.
const BEGIN: usize = 6_000;
const END: usize = 14_000;

/// How long it may take until a command begins, or until it's known what it wrote.
const PATIENCE: Duration = Duration::from_secs(20);

/// A command that runs, or that ended a moment ago.
pub struct Running {
    /// Its number in there. `kill` ends it, with everything that it started.
    pub process: u32,
    /// Where all that it writes is.
    pub file: String,
    /// The command ends as soon as this is closed.
    line: Option<ChildStdin>,
    output: BufReader<ChildStdout>,
    read: Vec<u8>,
    problems: JoinHandle<String>,
    program: Child,
    _stay: Stay,
}

/// How a command ended, and what it wrote.
pub struct Ended {
    pub code: Option<i32>,
    pub text: String,
}

impl Computers {
    /// Run a command in a terminal of its own, as the user who works there. This returns as soon as
    /// it runs.
    pub async fn run(&self, computer: &Arc<Computer>, command: &str) -> Result<Running> {
        ensure!(!command.contains('\0'), "a command can't have a NUL in it");
        self.begin(computer, true, command).await
    }

    /// Install software from where the system gets it.
    pub async fn install(&self, computer: &Arc<Computer>, names: &[String]) -> Result<Running> {
        let is_plain = |name: &&String| {
            let mut letters = name.bytes();
            letters
                .next()
                .is_some_and(|first| first.is_ascii_alphanumeric())
                && letters.all(|letter| letter.is_ascii_alphanumeric() || b"+.-".contains(&letter))
        };
        ensure!(!names.is_empty(), "the names are missing");
        if let Some(name) = names.iter().find(|name| !is_plain(name)) {
            bail!("'{name}' isn't the name of a package");
        }
        let command = format!("{INSTALL} {}", names.join(" "));
        self.begin(computer, false, &command).await
    }

    /// What a command wrote up to now.
    pub async fn written(&self, computer: &Computer, file: &str) -> Result<String> {
        computer.check(false)?;
        let [begin, end] = [BEGIN, END].map(|size| size.to_string());
        let order = [
            &AGENT[..],
            &["bash", "-c", READ, "show", file, &begin, &end],
        ]
        .concat();
        let input = format!("{AS_AGENT}\0{SHOW}\nshow \"$@\"\0");
        let lima = self.lima()?;
        let output = lima.shell(&computer.id, &order, &input, PATIENCE).await?;
        read(&output.stdout, file).context("there's nothing to read")
    }

    /// The agent has no rights there. Otherwise, it's root who runs this.
    async fn begin(
        &self,
        computer: &Arc<Computer>,
        is_agent: bool,
        command: &str,
    ) -> Result<Running> {
        computer.check(false)?;
        let file = format!("/tmp/run-{}.log", random_hex::<4>());
        let [begin, end] = [BEGIN, END].map(|size| size.to_string());
        let mut order = vec!["bash", "-c", READ, "run", &file, &begin, &end];
        let mut input = format!("{SHOW}\n{RUN}\0{command}\0");
        if is_agent {
            order.splice(..0, AGENT);
            input.insert_str(0, &format!("{AS_AGENT}\0"));
        }
        let mut program = self.lima()?.open(&computer.id, &order)?;
        let mut line = program.stdin.take().context("it has an input")?;
        let mut problems = program.stderr.take().context("it has a second output")?;
        let problems = tokio::spawn(async move {
            let mut text = String::new();
            let _ = problems.read_to_string(&mut text).await;
            text
        });
        let mut output = BufReader::new(program.stdout.take().context("it has an output")?);
        let mut first = String::new();
        let began = async {
            // If this breaks off, it's clear from what comes back.
            let _ = line.write_all(input.as_bytes()).await;
            output.read_line(&mut first).await
        };
        let began = timeout(PATIENCE, began).await;
        began.context("the computer doesn't answer")??;
        let Ok(process) = first.trim().parse() else {
            let problems = problems.await.unwrap_or_default();
            let last = problems.lines().rfind(|line| !line.trim().is_empty());
            bail!("it didn't get there: {}", last.unwrap_or("it broke off"));
        };
        if computer.hand() == Hand::User {
            computer.begun.notify_one();
        }
        Ok(Running {
            process,
            file,
            line: Some(line),
            output,
            read: Vec::new(),
            problems,
            program,
            _stay: computer.keep_on(),
        })
    }
}

impl Running {
    /// Wait until it's over. It's fine to stop waiting, and to come back later.
    pub async fn over(&mut self) -> Result<Ended> {
        self.output.read_to_end(&mut self.read).await?;
        let status = self.program.wait().await?;
        let text = read(&self.read, &self.file).context("the connection to it broke off")?;
        Ok(Ended {
            code: status.code(),
            text,
        })
    }

    /// End it. If it doesn't listen, that takes five seconds. After that, it's over.
    pub fn stop(&mut self) {
        self.line.take();
    }
}

impl Drop for Running {
    fn drop(&mut self) {
        self.problems.abort();
    }
}

/// Understand what [`SHOW`] writes: how many bytes there are, and then the first and the last ones.
fn read(answer: &[u8], file: &str) -> Option<String> {
    let first = answer.iter().position(|byte| *byte == b'\n')?;
    let size: usize = str::from_utf8(&answer[..first]).ok()?.trim().parse().ok()?;
    let text = &answer[first + 1..];
    // This can be in the middle of a letter.
    let say = |bytes| String::from_utf8_lossy(bytes).into_owned();
    let is_half = |letter| letter == char::REPLACEMENT_CHARACTER;
    if size <= BEGIN + END || text.len() <= BEGIN {
        return Some(say(text).trim_end().to_owned());
    }
    let (begin, end) = text.split_at(BEGIN);
    let (begin, end) = (say(begin), say(end));
    let missing = size - BEGIN - END;
    Some(format!(
        "{}\n\n… ({missing} bytes are missing here. All of it is in {file}) …\n\n{}",
        begin.trim_end_matches(is_half).trim_end(),
        end.trim_start_matches(is_half).trim_end()
    ))
}

/// Runs a script that it reads first. All of these end with the byte 0. If their text was in here, it
/// would be in the list of processes, and in the way of everyone who looks for something there.
const READ: &str = r#"IFS= read -r -d "" it; eval "$it""#;

/// With this before it, an order is for the user `agent`. What it reads first is [`AS_AGENT`] then.
pub const AGENT: [&str; 4] = ["bash", "-c", READ, "as-agent"];

/// Goes on as that user, in their home folder. Programs with windows find the screen. `linux::HOLD`
/// knows by `STARFEN_OWN` what belongs to Starfen, and not to a command.
pub const AS_AGENT: &str = r#"home=$(getent passwd agent | cut -d: -f6)
cd "$home" || exit 1
exec runuser --user agent -- env --ignore-environment STARFEN_OWN=1 HOME="$home" USER=agent \
  LOGNAME=agent SHELL=/bin/bash LANG=C.UTF-8 TERM=dumb PATH=/usr/local/bin:/usr/bin:/bin \
  $(cat /etc/starfen/screen 2>/dev/null) "$@""#;

/// Tells how large a file is, and shows its first and last bytes.
const SHOW: &str = r#"show() {
  size=$(stat -c %s "$1") || return
  echo "$size"
  if [ "$size" -gt $(($2 + $3)) ]; then head -c "$2" "$1"; tail -c "$3" "$1"; else cat "$1"; fi
}"#;

/// Runs the command that it reads next. It answers with the number of the process at once, and with
/// what [`SHOW`] writes when it's over.
const RUN: &str = r#"file=$1
IFS= read -r -d '' command
exec 4<&0 </dev/null
# With this, what runs in the background hears Ctrl+C as usual.
set -m
# Nothing waits for long because nobody answers. What a command says about that counts more.
[ -e ~/.curlrc ] ||
  printf '%s\n' 'connect-timeout = 10' 'speed-limit = 1' 'speed-time = 20' >~/.curlrc
[ -e ~/.wgetrc ] ||
  printf '%s\n' 'dns_timeout = 10' 'connect_timeout = 10' 'read_timeout = 20' 'tries = 3' >~/.wgetrc
# What it writes goes there at once, because it may not live to see the end. What's far too much is
# dropped.
now=$(command -v stdbuf) && now="$now -o0"
exec 3> >(exec >"$file" 2>/dev/null 4<&-; $now head -c 10000000; exec cat >/dev/null)
reader=$!
timeout --kill-after=5 0 env -u STARFEN_OWN bash -lc "$command" >&3 2>&3 3>&- 4<&- &
run=$!
exec 3>&-
echo "$run"
# Whoever began it ends it by closing this line.
(read -r _; kill "$run") <&4 >/dev/null 2>&1 &
line=$!
exec 4<&-
wait "$run"
code=$?
kill "$line" 2>/dev/null
# What it left in the background can still write there. Nobody waits for that.
for _ in {1..10}; do kill -0 "$reader" 2>/dev/null || break; sleep .05; done
show "$@"
exit "$code""#;

/// If the last time broke off, that has to be put in order first.
const INSTALL: &str = r#"command -v apt-get >/dev/null || { echo "This computer doesn't have apt."; exit 1; }
export DEBIAN_FRONTEND=noninteractive
dpkg --configure -a
apt-get update -qq
exec apt-get install -y -q --"#;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn what_is_too_long_loses_its_middle() {
        assert_eq!(read(b"6\nhello\n", "f").unwrap(), "hello");
        assert_eq!(read(b"0\n", "f").unwrap(), "");
        assert_eq!(read(b"", "f"), None);

        // Each is three bytes, so both cuts fall in the middle of one.
        let begin = "€".repeat(BEGIN / 3 + 1);
        let end = "—".repeat(END / 3 + 1);
        let all = [
            b"90000\n",
            &begin.as_bytes()[..BEGIN - 1],
            b"x",
            &end.as_bytes()[end.len() - END..],
        ]
        .concat();
        let file = format!("/tmp/run-{}.log", 1);
        let text = read(&all, &file).unwrap();
        let (begin, end) = text
            .split_once("\n\n… (70000 bytes are missing here.")
            .unwrap();
        assert!(begin.ends_with('x') && end.ends_with('—'), "{text}");
        assert!(end.contains(&file) && end.contains("…\n\n—"));
    }
}
