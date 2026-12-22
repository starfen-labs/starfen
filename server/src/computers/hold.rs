//! While it's the user's turn, the agent's commands in that computer wait, so none can see what
//! the user types. `linux::HOLD` holds them in there, until this file closes the line to it.

use std::{sync::Weak, time::Duration};

use anyhow::{Context, Result, bail};
use tokio::{
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    sync::watch,
    time::{sleep, timeout},
};
use tracing::warn;

use super::{Computer, Computers, Hand, linux::HOLD};

/// Runs a script in Python that comes through the line, after a line that says how long it is. So its
/// text isn't in the list of processes.
pub const PYTHON: [&str; 4] = [
    "python3",
    "-I",
    "-c",
    "import sys; line = sys.stdin.buffer; exec(line.read(int(line.readline())))",
];

/// How long it may take until all of them go on again.
const PATIENCE: Duration = Duration::from_secs(5);

/// How long it waits before it tries again.
const PAUSE: Duration = Duration::from_secs(5);

/// Do this for as long as there is such a computer.
pub async fn look_after(all: Weak<Computers>, computer: Weak<Computer>) {
    let Some(mut hands) = computer.upgrade().map(|one| one.hands()) else {
        return;
    };
    while hands.wait_for(|hand| *hand == Hand::User).await.is_ok() {
        let Some((all, computer)) = all.upgrade().zip(computer.upgrade()) else {
            return;
        };
        // If it's off, or has no screen, the user types nothing there.
        if computer.check(true).is_err() {
            drop((all, computer));
            let _ = hands.wait_for(|hand| *hand == Hand::Agent).await;
        } else if let Err(error) = all.hold(&computer).await {
            warn!("commands in {} don't wait: {error:#}", computer.id);
            drop((all, computer));
            sleep(PAUSE).await;
        }
    }
}

impl Computers {
    /// Let commands wait until it's the agent's turn again.
    async fn hold(&self, computer: &Computer) -> Result<()> {
        let mut hands = computer.hands();
        let order = [&PYTHON[..], &["hold"]].concat();
        let mut program = self.lima()?.open(&computer.id, &order)?;
        let mut line = program.stdin.take().context("it has an input")?;
        let mut problems = program.stderr.take().context("it has a second output")?;
        let answers = program.stdout.take().context("it has an output")?;
        let mut answers = BufReader::new(answers).lines();
        // If this breaks off, it's clear from what comes back.
        let script = format!("{}\n{HOLD}", HOLD.len());
        let _ = line.write_all(script.as_bytes()).await;
        let looks_again = async {
            loop {
                computer.begun.notified().await;
                let _ = line.write_all(b"\n").await;
            }
        };
        let holds = async {
            while let Some(answer) = answers.next_line().await? {
                let commands: Result<_, _> = answer.split_whitespace().map(str::parse).collect();
                computer.held.send_replace(commands?);
            }
            let mut text = String::new();
            problems.read_to_string(&mut text).await?;
            let last = text.lines().rfind(|line| !line.trim().is_empty());
            bail!("{}", last.unwrap_or("it broke off"))
        };
        let held = tokio::select! {
            held = holds => held,
            () = looks_again => Ok(()),
            _ = hands.wait_for(|hand| *hand == Hand::Agent) => Ok(()),
        };
        drop(line);
        let _ = timeout(PATIENCE, program.wait()).await;
        computer.held.send_replace(Vec::new());
        held
    }
}

impl Computer {
    /// The commands that wait until the user is done, by the numbers of their processes.
    pub fn held(&self) -> watch::Receiver<Vec<u32>> {
        self.held.subscribe()
    }
}
