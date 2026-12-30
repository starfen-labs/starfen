//! What the owner does in a terminal: pair devices, and look after the keys. Each command goes
//! through the owner's socket, so it needs no key, and works on a server without a screen.

use std::{
    io::{self, IsTerminal, Write},
    process,
};

use anyhow::{Context, Result, bail, ensure};
use clap::Subcommand;
use qrcode::{Color, EcLevel, QrCode};
use reqwest::{Client, Method};
use serde_json::{Value, json};
use starfen::config::Home;
use tokio::{signal::ctrl_c, task::spawn_blocking};

#[derive(Subcommand)]
pub enum Keys {
    /// Make a key for a script. It's shown once
    New {
        /// What it's for, so you know later
        #[arg(long)]
        name: String,
        /// Where the script reaches this server, if it runs on another computer, such as
        /// https://mac.example.ts.net
        #[arg(long)]
        at: Option<String>,
        /// Print the answer as JSON, for a program that reads it
        #[arg(long)]
        json: bool,
        /// What it may do, such as "shared:write uploads:write" for files only. Without it,
        /// everything
        #[arg(long, value_name = "SCOPES")]
        scopes: Vec<String>,
    },
    /// Take a key away, and with it every device that it let in
    Remove {
        /// Such as key_8f3k2m9q4x7d
        id: String,
    },
}

#[derive(Subcommand)]
pub enum Forward {
    /// Have Starfen set Tailscale's forward to itself, now and whenever it starts
    On,
    /// Take the forward away, and leave Tailscale alone from now on
    Off,
}

#[derive(Subcommand)]
pub enum Near {
    /// Let devices on the network that this computer is on now reach Starfen, unencrypted
    On,
    /// Close it again, on every network
    Off,
}

const NOT_RUNNING: &str = "Starfen isn't running here. Start it with: starfen serve";

/// The server, through the owner's socket.
struct Server(Client);

impl Server {
    fn of(home: &Home) -> Result<Self> {
        let socket = home.socket();
        ensure!(socket.exists(), NOT_RUNNING);
        Ok(Self(Client::builder().unix_socket(socket).build()?))
    }

    async fn ask(&self, method: Method, path: &str, body: Option<Value>) -> Result<Value> {
        // The name means nothing: the socket leads to one server only.
        let request = self.0.request(method, format!("http://starfen{path}"));
        let request = match body {
            Some(body) => request.json(&body),
            None => request,
        };
        let response = request.send().await.context(NOT_RUNNING)?;
        let is_fine = response.status().is_success();
        let answer: Value = response
            .json()
            .await
            .context("the server's answer can't be read")?;
        if !is_fine {
            bail!(
                "{}",
                answer["error"]["message"]
                    .as_str()
                    .unwrap_or("the server said no")
            );
        }
        Ok(answer)
    }
}

/// `starfen open`: a browser on this computer gets a code that needs nobody to allow it.
pub async fn open(home: &Home) -> Result<()> {
    let server = Server::of(home)?;
    let wanted = json!({ "trusted": true });
    let pairing = server
        .ask(Method::POST, "/v1/pairings", Some(wanted))
        .await?;
    let link = text(&pairing, "link");
    let opener = if cfg!(target_os = "macos") {
        "open"
    } else {
        "xdg-open"
    };
    // The link isn't on the command line, where every user of this computer could read it.
    let opened = process::Command::new(opener).arg(home.door(link)?).status();
    if !opened.is_ok_and(|status| status.success()) {
        println!("There's no browser to open on this computer.");
        println!("If its port is forwarded to yours, open this there, within a minute:");
        println!("  {link}");
        println!("For a device elsewhere, run: starfen pair --at https://…");
    }
    Ok(())
}

/// `starfen pair`: show a code, wait for a device to send it, and ask whether to let it in.
pub async fn pair(
    home: &Home,
    at: Option<String>,
    here: bool,
    as_json: bool,
    scopes: Vec<String>,
) -> Result<()> {
    let server = Server::of(home)?;
    let mut wanted = if here {
        json!({ "trusted": true })
    } else {
        json!({ "address": at })
    };
    if !scopes.is_empty() {
        wanted["scopes"] = json!(scopes);
    }
    let mut pairing = server
        .ask(Method::POST, "/v1/pairings", Some(wanted))
        .await?;
    if as_json {
        pairing
            .as_object_mut()
            .map(|pairing| pairing.shift_remove("qr"));
        println!("{pairing}");
        return Ok(());
    }
    let (id, link, address) = (
        text(&pairing, "id"),
        text(&pairing, "link"),
        text(&pairing, "address"),
    );
    if io::stdout().is_terminal() && !here {
        println!("{}", picture(link)?);
    }
    println!("  {link}");
    println!("  or the code {}", text(&pairing, "code"));
    if here {
        println!("For a program on this computer. It works once, within a minute.");
        return Ok(());
    }
    if address.starts_with("http://127.0.0.1") {
        println!("This one is for this computer. For a device elsewhere, say where it reaches");
        println!("this server: starfen pair --at https://…");
        println!("With Tailscale, Starfen sets that up itself. Once: starfen tailscale on");
    } else if address.starts_with("http://") {
        println!("This one is for a device on the same network. Nothing encrypts what it sends");
        println!("there: anyone on that network could read it.");
    }
    println!("Scan it with the new device, or open the link there. It works once, for 5 minutes.");
    println!("Waiting for the device…");

    let path = format!("/v1/pairings/{id}");
    let decide = async {
        let asked = loop {
            let pairing = server
                .ask(Method::GET, &format!("{path}?wait=25"), None)
                .await?;
            match text(&pairing, "status") {
                "waiting" => {}
                "claimed" => break pairing,
                _ => bail!("Nobody used the code in time. Run it again for a new one."),
            }
        };
        let device = &asked["device"];
        let from = device["from"].as_str().map(|from| format!(", from {from}"));
        println!();
        println!(
            "\"{}\" ({}) wants in, through {address}{}.",
            text(device, "name"),
            text(device, "platform"),
            from.unwrap_or_default()
        );
        if let Some(scopes) = limits(&asked) {
            println!("It will only be able to do this: {scopes}.");
        }
        println!(
            "It shows a number. Allow it only if that's {}.",
            text(&asked, "check")
        );
        ensure!(
            io::stdin().is_terminal(),
            "Allowing a device takes a person at a terminal."
        );
        print!("Allow it? [y/N] ");
        io::stdout().flush()?;
        let answer = spawn_blocking(|| {
            let mut answer = String::new();
            io::stdin().read_line(&mut answer).map(|_| answer)
        });
        let answer = answer.await??;
        Ok(["y", "yes"].contains(&&*answer.trim().to_ascii_lowercase()))
    };
    // Whatever happens, the code doesn't stay good after this.
    let allowed = tokio::select! {
        allowed = decide => allowed,
        _ = ctrl_c() => Ok(false),
    };
    if matches!(allowed, Ok(true)) {
        let approve = format!("{path}/approve");
        server.ask(Method::POST, &approve, None).await?;
        println!("Allowed. `starfen keys` lists what's let in, and removes it again.");
        return Ok(());
    }
    let _ = server.ask(Method::DELETE, &path, None).await;
    allowed?;
    println!("Not allowed.");
    Ok(())
}

/// `starfen keys`: list them, make one for a script, or take one away.
pub async fn keys(home: &Home, command: Option<Keys>) -> Result<()> {
    let server = Server::of(home)?;
    match command {
        None => {
            let keys = server.ask(Method::GET, "/v1/keys", None).await?;
            let keys = keys["data"].as_array().cloned().unwrap_or_default();
            if keys.is_empty() {
                println!("Nothing is let in yet. `starfen open` pairs a browser on this computer,");
                println!("and `starfen pair` another device.");
            }
            let now = starfen::objects::now();
            for key in keys {
                let used = ago(now - key["last_used_at"].as_i64().unwrap_or(now));
                println!(
                    "{}  {:<24}  {:<10}  used {used:<16}  {}",
                    text(&key, "id"),
                    text(&key, "name"),
                    text(&key, "platform"),
                    key["address"].as_str().unwrap_or("this computer"),
                );
                // Most keys may do everything, so only the others say what they may.
                if let Some(scopes) = limits(&key) {
                    println!("{:18}only: {scopes}", "");
                }
            }
        }
        Some(Keys::New {
            name,
            at,
            json: as_json,
            scopes,
        }) => {
            let mut wanted = json!({ "name": name, "address": at });
            if !scopes.is_empty() {
                wanted["scopes"] = json!(scopes);
            }
            let key = server.ask(Method::POST, "/v1/keys", Some(wanted)).await?;
            if as_json {
                println!("{key}");
                return Ok(());
            }
            // Only the key goes where a script would read it.
            println!("{}", text(&key, "key"));
            let id = text(&key, "id");
            eprintln!("This is the only time it's shown. Keep it like a password.");
            match limits(&key) {
                Some(scopes) => eprintln!("Whoever has it can do this, and no more: {scopes}."),
                None => {
                    eprintln!("Whoever has it can do everything here. For less, make one with");
                    eprintln!("--scopes, such as: --scopes \"shared:write uploads:write\"");
                }
            }
            eprintln!("To take it away: starfen keys remove {id}");
        }
        Some(Keys::Remove { id }) => {
            let gone = server
                .ask(Method::DELETE, &format!("/v1/keys/{id}"), None)
                .await?;
            println!("Removed {id}. What it had open is closed.");
            let also: Vec<_> = gone["also"].as_array().into_iter().flatten().collect();
            let also: Vec<_> = also.iter().filter_map(|id| id.as_str()).collect();
            if !also.is_empty() {
                println!("With it went what it let in: {}.", also.join(", "));
            }
        }
    }
    Ok(())
}

/// `starfen network`: whether devices on the local network reach Starfen directly, and switching
/// that. It says plainly what that costs, as nobody asks first here.
pub async fn network(home: &Home, command: Option<Near>) -> Result<()> {
    let server = Server::of(home)?;
    let machine = match command {
        None => server.ask(Method::GET, "/v1/machine", None).await?,
        Some(turn) => {
            let wanted = json!({ "network": { "on": matches!(turn, Near::On) } });
            server
                .ask(Method::POST, "/v1/machine", Some(wanted))
                .await?
        }
    };
    let near = &machine["network"];
    match (near["on"].as_bool(), near["address"].as_str()) {
        (Some(true), Some(address)) => {
            println!("Devices on this network reach Starfen at {address}");
            println!("Nothing encrypts what they send: anyone on this network could read it and");
            println!("take control. Only devices that you paired get in, and on another network");
            println!("it waits until you run this there too. To close it: starfen network off");
            println!("To let a device in, run: starfen pair");
        }
        (Some(true), None) if near["paused"] == true => {
            println!("It's on, but not for the network that this computer is on now.");
            println!("To let this one in too, run: starfen network on");
        }
        (Some(true), None) => {
            println!("It's on, but nothing reaches Starfen on this network right now.");
        }
        _ => {
            println!("Devices on the local network don't reach Starfen directly.");
            if let Some(here) = near["here"].as_str() {
                println!("To let them in at {here}, unencrypted, run: starfen network on");
            }
        }
    }
    if let Some(problem) = near["problem"].as_str() {
        println!("{problem}");
    }
    Ok(())
}

/// `starfen tailscale`: whether Starfen keeps Tailscale's forward to itself, and switching that.
pub async fn tailscale(home: &Home, command: Option<Forward>) -> Result<()> {
    let server = Server::of(home)?;
    let machine = match command {
        None => server.ask(Method::GET, "/v1/machine", None).await?,
        Some(turn) => {
            let wanted = json!({ "tailscale": { "on": matches!(turn, Forward::On) } });
            server
                .ask(Method::POST, "/v1/machine", Some(wanted))
                .await?
        }
    };
    let forward = &machine["tailscale"];
    match (forward["on"].as_bool(), forward["address"].as_str()) {
        (Some(true), Some(address)) => {
            println!("Devices on your tailnet reach Starfen at {address}");
            println!("Starfen keeps it set while it runs. What it set itself goes when it stops.");
            println!("To let a device in, run: starfen pair");
        }
        (Some(true), None) => {
            println!("Starfen keeps Tailscale's forward to itself, but it isn't set right now.");
        }
        _ => {
            println!("Starfen leaves Tailscale alone. To have it set the forward that brings");
            println!("your other devices here, run: starfen tailscale on");
        }
    }
    if let Some(problem) = forward["problem"].as_str() {
        println!("{problem}");
    }
    Ok(())
}

/// What a key may do, if that isn't everything.
fn limits(key: &Value) -> Option<String> {
    let scopes = key["scopes"].as_array()?;
    let scopes: Vec<_> = scopes.iter().filter_map(Value::as_str).collect();
    (scopes != ["*"]).then(|| scopes.join(" "))
}

fn text<'a>(object: &'a Value, name: &str) -> &'a str {
    object[name].as_str().unwrap_or_default()
}

/// How long ago, roughly.
fn ago(seconds: i64) -> String {
    let (amount, unit) = match seconds {
        ..120 => return "just now".into(),
        120..7200 => (seconds / 60, "minutes"),
        7200..172_800 => (seconds / 3600, "hours"),
        _ => (seconds / 86_400, "days"),
    };
    format!("{amount} {unit} ago")
}

/// A link as a QR code that a terminal can show: two rows of dots in each line of text, dark on
/// light whatever the colors of the terminal are.
fn picture(link: &str) -> Result<String> {
    const EDGE: usize = 4;
    let code = QrCode::with_error_correction_level(link, EcLevel::M)?;
    let (width, dots) = (code.width(), code.to_colors());
    let size = width + 2 * EDGE;
    let is_dark = |x: usize, y: usize| {
        let inside = (EDGE..EDGE + width).contains(&x) && (EDGE..EDGE + width).contains(&y);
        inside && dots[(y - EDGE) * width + x - EDGE] == Color::Dark
    };
    let mut picture = String::new();
    for y in (0..size).step_by(2) {
        picture += "\x1b[48;5;231m\x1b[38;5;16m";
        for x in 0..size {
            picture.push(match (is_dark(x, y), is_dark(x, y + 1)) {
                (true, true) => '█',
                (true, false) => '▀',
                (false, true) => '▄',
                (false, false) => ' ',
            });
        }
        picture += "\x1b[0m\n";
    }
    Ok(picture)
}
