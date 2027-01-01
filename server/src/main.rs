mod owner;

use std::{
    env, fs,
    io::{self, ErrorKind, IsTerminal},
    net::Ipv4Addr,
    process::Stdio,
    sync::Arc,
    time::Duration,
};

use anyhow::{Context, Result, bail};
use clap::{Parser, Subcommand};
use starfen::{
    api::{self, Ends, Owners, Plain},
    computers::{Computers, Sources},
    config::{DEFAULT_PORT, Home},
    keys::Keys,
    network::{self, Network},
    personal::{Personal, providers},
    store::Store,
    tailscale::Tailscale,
    working::{Trash, Working, agent::Agent, agents, follow_zone},
};
use tokio::{
    net::{TcpListener, UnixStream},
    process,
    signal::{
        ctrl_c,
        unix::{SignalKind, signal},
    },
    sync::watch,
    task::spawn_blocking,
    time::{sleep, timeout},
};
use tracing::{info, level_filters::LevelFilter, warn};
use tracing_subscriber::{filter::Targets, layer::SubscriberExt, util::SubscriberInitExt};

/// An Open Agent Environment you run yourself.
#[derive(Parser)]
#[command(version = starfen::version::version())]
struct Cli {
    #[command(subcommand)]
    command: Command,
}

#[derive(Subcommand)]
enum Command {
    /// Start the server on this computer
    Serve {
        #[arg(long, env = "STARFEN_PORT", default_value_t = DEFAULT_PORT)]
        port: u16,
    },
    /// Open Starfen in a browser on this computer
    Open,
    /// Let another device in: shows a code for it, then asks you to allow it
    Pair {
        /// Where that device reaches this server, such as https://mac.example.ts.net
        #[arg(long)]
        at: Option<String>,
        /// For a program on this computer: a code that works at once, for a minute
        #[arg(long, conflicts_with = "at")]
        here: bool,
        /// Print the answer as JSON, for a program that reads it
        #[arg(long, requires = "here")]
        json: bool,
        /// What the device may do, such as "*:write": use everything, manage nothing. That guards
        /// against a slip, and "shared:write uploads:write" is files only. Without it, everything
        #[arg(long, value_name = "SCOPES")]
        scopes: Vec<String>,
    },
    /// List the keys of devices and scripts. `new` makes one for a script, `remove` takes one away
    #[command(alias = "key")]
    Keys {
        #[command(subcommand)]
        command: Option<owner::Keys>,
    },
    /// Show whether Starfen keeps Tailscale's forward to itself. `on` has it set the forward when
    /// it starts and take it away when it stops, `off` leaves Tailscale alone
    Tailscale {
        #[command(subcommand)]
        command: Option<owner::Forward>,
    },
    /// Show whether devices on the local network reach Starfen directly. `on` lets in the network
    /// that this computer is on now, over plain HTTP, and `off` closes it on all of them
    Network {
        #[command(subcommand)]
        command: Option<owner::Near>,
    },
}

#[tokio::main]
async fn main() -> Result<()> {
    let cli = Cli::parse();
    let home = Home::open()?;
    match cli.command {
        Command::Serve { port } => serve(&home, port).await,
        Command::Open => owner::open(&home).await,
        Command::Pair {
            at,
            here,
            json,
            scopes,
        } => owner::pair(&home, at, here, json, scopes).await,
        Command::Keys { command } => owner::keys(&home, command).await,
        Command::Tailscale { command } => owner::tailscale(&home, command).await,
        Command::Network { command } => owner::network(&home, command).await,
    }
}

async fn serve(home: &Home, port: u16) -> Result<()> {
    // The library for connections writes down every step.
    let wanted = env::var("RUST_LOG").unwrap_or_else(|_| "info,rmcp=off".into());
    let wanted: Targets = wanted.parse().context("RUST_LOG can't be read")?;
    tracing_subscriber::fmt()
        .with_max_level(LevelFilter::TRACE)
        .with_target(false)
        .with_writer(io::stderr)
        .with_ansi(io::stderr().is_terminal())
        .finish()
        .with(wanted)
        .init();
    follow_zone(home.folder())?;
    // Local connections only. Other devices come through what the owner puts in front, over HTTPS,
    // or from a local network that the owner let in: that has a listener of its own, further down.
    let listener = match TcpListener::bind((Ipv4Addr::LOCALHOST, port)).await {
        Ok(listener) => listener,
        Err(error) if error.kind() == ErrorKind::AddrInUse => bail!(taken(home, port).await),
        Err(error) => return Err(error).with_context(|| format!("can't use port {port}")),
    };
    let port = listener.local_addr()?.port();
    let here = format!("http://{}", listener.local_addr()?);
    let owners = Owners::listen(&home.socket())?;

    let store = Arc::new(Store::open(&home.database()?)?);
    tokio::spawn(keep_small(store.clone()));
    let keys = Keys::open(store.clone(), &here)?;
    let computers = Computers::open(home.folder(), Sources::default())?;
    let personal = Personal::open(
        home.folder(),
        store.clone(),
        computers.clone(),
        providers::Sources::default(),
    )?;
    let mut agents: Vec<Arc<dyn Agent>> = vec![personal.clone()];
    agents.extend(agents::all(home.folder()));
    let working = Arc::new(Working::load(
        agents,
        store.clone(),
        home.folder(),
        &env::home_dir().unwrap_or_default(),
        Trash::of_user(),
    )?);
    personal.lead(&working);
    tokio::spawn(keep_tidy(working.clone()));
    let tailscale = Tailscale::open(home.folder(), &here, env::var_os("STARFEN_TAILSCALE"))?;
    let near = network::probe(port, env::var_os("STARFEN_NETWORK"));
    let near = Network::open(home.folder(), near)?;
    let api = api::routers(
        store,
        working.clone(),
        personal.clone(),
        computers.clone(),
        keys,
        tailscale.clone(),
        near.clone(),
    );

    // The Personal Agent is always there, so that it can wake up by itself.
    working.open(&personal.home()?)?;

    println!("Starfen is running at {here}");
    println!("To use it in a browser here, run: starfen open");
    println!("To let another device in, run: starfen pair");
    // If the owner wants that, other devices are passed on to the port that it really has.
    tailscale.start();
    // And those on the local network come in directly, only while the owner lets that one in.
    near.start();
    let plain_listener = Plain::new(near.clone());
    if home.forget_token() {
        println!(
            "The token from before works no more. Now every device pairs, and has its own key."
        );
    }
    // Both ways in close together.
    let (stop, stopping) = watch::channel(false);
    let closed = |mut stopping: watch::Receiver<bool>| async move {
        let _ = stopping.wait_for(|stopped| *stopped).await;
    };
    tokio::spawn(async move {
        stopped().await;
        near.close();
        // This ends their streams too, which would otherwise keep the server open. Computers can
        // take long to close, so the forward goes meanwhile, and not after them.
        let rest = async {
            working.close_all().await;
            personal.connections.close_all().await;
            computers.close_all().await;
        };
        tokio::join!(tailscale.close(), rest);
        let _ = stop.send(true);
    });
    let network =
        axum::serve(listener, api.network).with_graceful_shutdown(closed(stopping.clone()));
    let plain = api.plain.into_make_service_with_connect_info::<Ends>();
    let plain = axum::serve(plain_listener, plain).with_graceful_shutdown(closed(stopping.clone()));
    let owner = axum::serve(owners, api.owner).with_graceful_shutdown(closed(stopping));
    let served = tokio::try_join!(
        network.into_future(),
        plain.into_future(),
        owner.into_future()
    );
    let _ = fs::remove_file(home.socket());
    served?;
    Ok(())
}

/// Look each day whether conversations have folders that nobody needs any longer.
async fn keep_tidy(working: Arc<Working>) {
    // Whoever opens Starfen now gets what they want first. Many have it open only for a while.
    sleep(Duration::from_secs(60)).await;
    loop {
        working.tidy_workspaces().await;
        sleep(Duration::from_secs(24 * 60 * 60)).await;
    }
}

/// Look each day whether much of the database is empty.
async fn keep_small(store: Arc<Store>) {
    // Whoever opens Starfen now gets what they want first.
    let mut wait = Duration::from_secs(10 * 60);
    loop {
        sleep(wait).await;
        wait = Duration::from_secs(24 * 60 * 60);
        let store = store.clone();
        match spawn_blocking(move || store.shrink()).await {
            Ok(Ok(true)) => info!("the database gave back what was empty in it"),
            Ok(Err(error)) => warn!("the database stays as large as it is: {error:#}"),
            _ => {}
        }
    }
}

/// Why the port can't be had, and what the owner can do. Starfen never moves to another port by
/// itself: devices on this computer, and whatever passes others on, know it by this one.
async fn taken(home: &Home, port: u16) -> String {
    if UnixStream::connect(home.socket()).await.is_ok() {
        return "Starfen is already running here. To use it, run: starfen open".into();
    }
    let holder = match holder(port).await {
        Some((name, id)) => format!("'{name}' (process {id})"),
        None => "another program".into(),
    };
    let other = if port == u16::MAX { port - 1 } else { port + 1 };
    format!(
        "Port {port} is taken by {holder}, so Starfen can't start.\n\
         Stop that program, or give Starfen another port: starfen serve --port {other}\n\
         With another port, whatever you set up yourself to pass devices on to Starfen has to \
         lead there too. What `starfen tailscale on` set follows by itself."
    )
}

/// Which program is in the way at a port of this computer, if that can be found out: its name
/// and its process ID. It can't for a program of another user.
async fn holder(port: u16) -> Option<(String, String)> {
    let mut lsof = process::Command::new("lsof");
    let at = format!("-iTCP:{port}");
    lsof.args(["-nP", &at, "-sTCP:LISTEN", "-Fpcn"]);
    lsof.stdin(Stdio::null())
        .stderr(Stdio::null())
        .kill_on_drop(true);
    let found = timeout(Duration::from_secs(3), lsof.output())
        .await
        .ok()?
        .ok()?;
    let found = String::from_utf8_lossy(&found.stdout).into_owned();
    listener(&found, port)
}

/// Who already listens where Starfen wants to, from `lsof -Fpcn`: `p` and a process ID, `c` and
/// its name, then `n` for each address. The same port at another address isn't in the way.
fn listener(found: &str, port: u16) -> Option<(String, String)> {
    let (local, any) = (format!("127.0.0.1:{port}"), format!("*:{port}"));
    let (mut id, mut name) = (None, None);
    let mut all = Vec::new();
    for line in found.lines() {
        let Some(letter) = line.chars().next() else {
            continue;
        };
        let rest = &line[letter.len_utf8()..];
        match letter {
            'p' => (id, name) = (rest.parse::<u32>().ok(), None),
            'c' => {
                name = Some(
                    rest.chars()
                        .filter(|one| !one.is_control())
                        .collect::<String>(),
                )
            }
            'n' if rest == local || rest == any => {
                all.push((rest == local, id?.to_string(), name.clone()?));
            }
            _ => {}
        }
    }
    // The one at the very address comes before one that has the port at all of them.
    all.sort_by_key(|(is_local, _, _)| !is_local);
    let (_, id, name) = all.into_iter().next()?;
    Some((name, id))
}

async fn stopped() {
    let mut terminate = signal(SignalKind::terminate()).expect("SIGTERM can be watched");
    tokio::select! {
        _ = ctrl_c() => {}
        _ = terminate.recv() => {}
    }
}

#[cfg(test)]
mod tests {
    use super::listener;

    #[test]
    fn the_one_in_the_way_is_named() {
        let found = |lines: &[&str]| listener(&lines.join("\n"), 7827);
        let named = |name: &str, id: &str| Some((name.to_owned(), id.to_owned()));
        // Another program has the port at another address, and one has it where Starfen wants it.
        let both = [
            "p41",
            "cnode",
            "f20",
            "n[::1]:7827",
            "p52",
            "cPython",
            "f5",
            "n127.0.0.1:7827",
        ];
        assert_eq!(found(&both), named("Python", "52"));
        // One that has it at every address is in the way too, but less so than one at this one.
        let all = ["p41", "cnode", "f20", "n*:7827", "f21", "n*:9000"];
        assert_eq!(found(&all), named("node", "41"));
        let two = [
            "p41",
            "cnode",
            "f20",
            "n*:7827",
            "p52",
            "cPython",
            "f5",
            "n127.0.0.1:7827",
        ];
        assert_eq!(found(&two), named("Python", "52"));
        // Nobody who would be, or nothing that can be read.
        assert_eq!(found(&["p41", "cnode", "f20", "n[::1]:7827"]), None);
        assert_eq!(found(&["p41", "cnode", "f20", "n127.0.0.1:78270"]), None);
        assert_eq!(found(&[]), None);
        assert_eq!(found(&["n127.0.0.1:7827"]), None);
    }
}
