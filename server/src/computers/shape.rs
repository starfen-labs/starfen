//! While it's the user's turn, a screen can have the shape of their phone. That lasts as long as the
//! turn, and as the client that wants it is there. `linux::SHAPE` lets the windows fit into it.

use std::{ops::RangeInclusive, sync::Arc, time::Duration};

use anyhow::{Context, Result, ensure};
use serde::Deserialize;
use tokio::{
    io::{AsyncBufReadExt, AsyncWriteExt, BufReader},
    process::{Child, ChildStdin},
    sync::watch,
    time::timeout,
};
use tracing::debug;

use super::{
    ALMOST_STILL, Computer, Computers, Hand,
    commands::{AGENT, AS_AGENT},
    hold::PYTHON,
    images,
    linux::{SHAPE, SIZE},
    screen::Screen,
};

/// How wide and how high a client may make it. Programs don't fit into less.
const SIDES: RangeInclusive<u16> = 320..=2048;

/// How long the windows may take.
const PATIENCE: Duration = Duration::from_secs(5);

/// Stands for one client. Nothing's in there, but it's different from all others.
type Client = Arc<()>;

/// How large a client wants a screen.
#[derive(Clone, Copy, Debug, Deserialize)]
pub struct Shape {
    pub width: u16,
    pub height: u16,
    /// So many dots stand next to each other for what programs take for one. A phone has several.
    #[serde(default = "once")]
    pub scale: u16,
}

fn once() -> u16 {
    1
}

/// A screen that isn't as agents know it.
#[derive(Default)]
pub struct Shaped {
    /// Who asked for that last.
    by: Client,
    /// Lets the windows fit until its input ends.
    windows: Option<(Child, ChildStdin)>,
}

impl Computers {
    /// Give the screen the shape that a client wants, in each of the user's turns. Once the client is
    /// gone, that's over.
    pub async fn follow(&self, computer: &Computer, mut wishes: watch::Receiver<Option<Shape>>) {
        let (client, mut hands) = (Client::default(), computer.hands());
        while tokio::select! {
            wish = wishes.changed() => wish.is_ok(),
            turn = hands.changed() => turn.is_ok(),
        } {
            let is_users = *hands.borrow_and_update() == Hand::User;
            let wish = *wishes.borrow_and_update();
            match wish.filter(|_| is_users) {
                Some(shape) => {
                    if let Err(error) = self.shape(computer, &client, shape).await {
                        debug!("{} keeps its shape: {error:#}", computer.id);
                    }
                }
                // Whoever watches sees how everything goes back to its place.
                None => self.unshape(computer, is_users.then_some(&client)).await,
            }
        }
        self.unshape(computer, Some(&client)).await;
    }

    async fn shape(&self, computer: &Computer, client: &Client, shape: Shape) -> Result<()> {
        let Shape {
            width,
            height,
            scale,
        } = shape;
        let fits = SIDES.contains(&width) && SIDES.contains(&height) && matches!(scale, 1 | 2);
        ensure!(fits, "a screen can't be {width} by {height}");
        let mut now = computer.shape.lock().await;
        if computer.hand() != Hand::User {
            return Ok(());
        }
        let mut screen = Screen::open(&self.lima()?.screen(&computer.id)).await?;
        let shaped = now.get_or_insert_default();
        shaped.by = client.clone();
        // Only this desktop knows how to draw everything larger.
        let is_desktop =
            images::known(&computer.about().image).is_some_and(|one| one.kind == "desktop");
        if is_desktop && scale > 1 && shaped.windows.is_none() {
            let fit = self.fit(computer, scale).await;
            let fit = fit.inspect_err(|error| debug!("{}: {error:#}", computer.id));
            shaped.windows = fit.ok();
        }
        let times = if shaped.windows.is_some() { scale } else { 1 };
        screen.resize((width * times, height * times)).await
    }

    /// Give the screen the shape back that agents know, and wait until all is in its place. With a
    /// client, only if nobody else asked for another one since then.
    pub(super) async fn unshape(&self, computer: &Computer, client: Option<&Client>) {
        let mut now = computer.shape.lock().await;
        let is_meant = |one: &Shaped| client.is_none_or(|client| Arc::ptr_eq(client, &one.by));
        let Some(shaped) = now.as_mut().filter(|one| is_meant(one)) else {
            return;
        };
        if let Some((mut program, line)) = shaped.windows.take() {
            drop(line);
            let _ = timeout(PATIENCE, program.wait()).await;
        }
        let done = async {
            let mut screen = Screen::open(&self.lima()?.screen(&computer.id)).await?;
            screen.resize(SIZE).await?;
            screen.settle(ALMOST_STILL).await
        };
        match done.await {
            Ok(()) => *now = None,
            Err(error) => debug!("{} keeps its shape: {error:#}", computer.id),
        }
    }

    /// Let the windows fit, and draw everything so many times as large.
    async fn fit(&self, computer: &Computer, scale: u16) -> Result<(Child, ChildStdin)> {
        let order = [&AGENT[..], &PYTHON, &["shape"]].concat();
        let mut program = self.lima()?.open(&computer.id, &order)?;
        let mut line = program.stdin.take().context("it has an input")?;
        let answers = program.stdout.take().context("it has an output")?;
        let script = format!("{AS_AGENT}\0{}\n{SHAPE}{scale}\n", SHAPE.len());
        let ready = async {
            line.write_all(script.as_bytes()).await?;
            BufReader::new(answers).lines().next_line().await
        };
        let ready = timeout(PATIENCE, ready)
            .await
            .context("it took too long")??;
        ready.context("the windows don't fit")?;
        Ok((program, line))
    }
}
