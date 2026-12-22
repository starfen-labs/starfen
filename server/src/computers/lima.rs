//! Runs `limactl`: starts and stops virtual machines, and brings their screens here. It has a
//! folder of its own, so it never touches what the user made with Lima.

use std::{
    collections::BTreeMap,
    env,
    path::{Path, PathBuf},
    process::{Output, Stdio},
    time::Duration,
};

use anyhow::{Context, Result, bail, ensure};
use serde_json::{Value, json};
use tokio::{
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    process::{Child, Command},
    time::timeout,
};

use super::{folders::Folder, settings::Size};

/// How long something may take that doesn't start anything.
const PATIENCE: Duration = Duration::from_secs(60);

/// How long a computer may take to start.
const START: Duration = Duration::from_secs(300);

/// Where the screen is inside a computer, and what it's called out here.
const INSIDE: &str = "/run/screen/vnc.sock";
const OUTSIDE: &str = "screen.sock";

pub struct Lima {
    program: PathBuf,
    home: PathBuf,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum State {
    Running,
    Stopped,
    Broken,
}

impl Lima {
    /// `program` is where `limactl` is. Without that, it's the one that came with Starfen, or else
    /// the one that the user installed.
    pub fn find(program: Option<PathBuf>, home: PathBuf) -> Option<Self> {
        let own = env::current_exe().ok();
        let own = own.and_then(|own| Some(own.parent()?.join("lima/bin")));
        let path = env::var_os("PATH").unwrap_or_default();
        let usual = ["/opt/homebrew/bin", "/usr/local/bin"].map(PathBuf::from);
        let folders = own.into_iter().chain(env::split_paths(&path)).chain(usual);
        let mut found = folders.map(|folder| folder.join("limactl"));
        let program = program.or_else(|| found.find(|program| program.is_file()))?;
        Some(Self { program, home })
    }

    /// All computers that it has, by name.
    pub async fn list(&self) -> Result<BTreeMap<String, State>> {
        let output = self.run(&["list", "--json"], "", PATIENCE).await?;
        let lines = output.lines().filter(|line| !line.trim().is_empty());
        let all = lines.map(|line| {
            let one: Value = serde_json::from_str(line).context("can't understand Lima")?;
            let state = match one["status"].as_str() {
                Some("Running") => State::Running,
                Some("Stopped" | "Uninitialized") => State::Stopped,
                _ => State::Broken,
            };
            Ok((one["name"].as_str().unwrap_or_default().to_owned(), state))
        });
        all.collect()
    }

    /// Make a new one from an image. It doesn't start yet.
    pub async fn create(&self, name: &str, image: &Path) -> Result<()> {
        let settings = settings(image).to_string();
        let name = format!("--name={name}");
        let order = ["create", "--tty=false", &name, "-"];
        self.run(&order, &settings, PATIENCE).await.map(drop)
    }

    /// Make a copy of one that's stopped. That takes no time and hardly any room.
    pub async fn copy(&self, from: &str, to: &str) -> Result<()> {
        let order = ["clone", "--tty=false", from, to];
        self.run(&order, "", START).await.map(drop)
    }

    /// Make one that's off as large as this. It is, once it starts again. A disk can only grow.
    pub async fn resize(&self, name: &str, size: Size) -> Result<()> {
        let numbers = [size.cpus, size.memory_gb, size.disk_gb].map(|number| number.to_string());
        let [cpus, memory, disk] = numbers.each_ref().map(String::as_str);
        let order = [
            "edit",
            "--tty=false",
            "--cpus",
            cpus,
            "--memory",
            memory,
            "--disk",
            disk,
            name,
        ];
        self.run(&order, "", PATIENCE).await.map(drop)
    }

    /// Which folders of this computer one that's off sees, once it starts again. Each one is at the
    /// same path in there.
    pub async fn mount(&self, name: &str, folders: &[Folder]) -> Result<()> {
        let mounts = folders.iter().map(|folder| {
            json!({ "location": folder.path, "mountPoint": folder.path, "writable": folder.writable })
        });
        let set = format!("--set=.mounts = {}", Value::Array(mounts.collect()));
        let order = ["edit", "--tty=false", &set, name];
        self.run(&order, "", PATIENCE).await.map(drop)
    }

    pub async fn rename(&self, from: &str, to: &str) -> Result<()> {
        let order = ["rename", "--tty=false", from, to];
        self.run(&order, "", START).await.map(drop)
    }

    /// Returns once commands work in it.
    pub async fn start(&self, name: &str) -> Result<()> {
        let order = ["start", "--tty=false", "--timeout=4m", name];
        self.run(&order, "", START).await.map(drop)
    }

    pub async fn stop(&self, name: &str) -> Result<()> {
        if self.run(&["stop", name], "", PATIENCE).await.is_ok() {
            return Ok(());
        }
        let order = ["stop", "--force", name];
        self.run(&order, "", PATIENCE).await.map(drop)
    }

    pub async fn delete(&self, name: &str) -> Result<()> {
        let order = ["delete", "--force", "--tty=false", name];
        self.run(&order, "", PATIENCE).await.map(drop)
    }

    /// The screen of one that's running.
    pub fn screen(&self, name: &str) -> PathBuf {
        self.home.join(name).join(OUTSIDE)
    }

    /// The file with all that's on its disk.
    pub fn disk(&self, name: &str) -> PathBuf {
        self.home.join(name).join("disk")
    }

    /// Run a program in it as root. `input` is what it can read. This returns all that it wrote.
    pub async fn shell(
        &self,
        name: &str,
        order: &[&str],
        input: &str,
        patience: Duration,
    ) -> Result<Output> {
        let running = begin(self.inside(name, order), input)?;
        let output = timeout(patience, running.wait_with_output()).await;
        Ok(output.context("it took too long")??)
    }

    /// The same for one that runs for longer. It can be talked to in the meantime.
    pub fn open(&self, name: &str, order: &[&str]) -> Result<Child> {
        let program = self.inside(name, order).spawn();
        program.context("can't run Lima")
    }

    /// Run a long script in it as root, and hear each line that it writes.
    pub async fn script(
        &self,
        name: &str,
        script: &str,
        arguments: &[&str],
        mut hear: impl FnMut(&str),
    ) -> Result<()> {
        let order = [&["bash", "-s"], arguments].concat();
        let mut running = begin(self.inside(name, &order), script)?;
        let mut problems = running.stderr.take().context("it has a second output")?;
        let problems = tokio::spawn(async move {
            let mut text = String::new();
            let _ = problems.read_to_string(&mut text).await;
            text
        });
        let lines = running.stdout.take().context("it has an output")?;
        let mut lines = BufReader::new(lines).lines();
        while let Some(line) = lines.next_line().await? {
            hear(&line);
        }
        let status = running.wait().await?;
        let problems = problems.await.unwrap_or_default();
        let last = problems.lines().rfind(|line| !line.trim().is_empty());
        ensure!(status.success(), "{}", last.unwrap_or("it broke off"));
        Ok(())
    }

    fn inside(&self, name: &str, order: &[&str]) -> Command {
        let mut command = self.command(&["shell", "--workdir", "/", name, "sudo"]);
        command.args(order);
        command
    }

    async fn run(&self, order: &[&str], input: &str, patience: Duration) -> Result<String> {
        let running = begin(self.command(order), input)?;
        let output = timeout(patience, running.wait_with_output()).await;
        let output = output.context("Lima took too long")??;
        if !output.status.success() {
            bail!("{}", problem(&String::from_utf8_lossy(&output.stderr)));
        }
        Ok(String::from_utf8_lossy(&output.stdout).into_owned())
    }

    fn command(&self, order: &[&str]) -> Command {
        let mut command = Command::new(&self.program);
        command
            .arg("--log-format=json")
            .args(order)
            .env("LIMA_HOME", &self.home)
            .stdin(Stdio::piped())
            .stdout(Stdio::piped())
            .stderr(Stdio::piped())
            .kill_on_drop(true);
        command
    }
}

/// Start a program, and give it all that it can read.
fn begin(mut command: Command, input: &str) -> Result<Child> {
    let mut running = command.spawn().context("can't run Lima")?;
    let mut stdin = running.stdin.take().context("it has an input")?;
    let input = input.to_owned();
    // It may end before it read everything.
    tokio::spawn(async move { stdin.write_all(input.as_bytes()).await });
    Ok(running)
}

/// What Lima has to know about a new computer. It reads YAML, and JSON is that too.
fn settings(image: &Path) -> Value {
    let mut settings = json!({
        "minimumLimaVersion": "2.0.0",
        "images": [{ "location": image, "arch": env::consts::ARCH }],
        "disk": "40GiB",
        // Nothing of this computer is in there: no keys, and no services. Only the folders that the
        // user chose come in before it starts.
        "mounts": [],
        "ssh": { "loadDotSSHPubKeys": false },
        "propagateProxyEnv": false,
        "networkOpts": { "hostLoopback": false },
        "containerd": { "system": false, "user": false },
        "user": { "name": "starfen", "comment": "Starfen", "home": "/home/starfen", "uid": 1000 },
        // Nothing that runs in there can be reached from here, except the screen.
        "portForwards": [
            { "guestSocket": INSIDE, "hostSocket": format!("{{{{.Dir}}}}/{OUTSIDE}") },
            { "guestIP": "0.0.0.0", "proto": "any", "ignore": true },
        ],
    });
    if cfg!(target_os = "macos") {
        settings["vmType"] = json!("vz");
    }
    settings
}

/// The last thing that Lima complained about.
fn problem(log: &str) -> String {
    let lines = log.lines().rev();
    let mut lines = lines.filter_map(|line| serde_json::from_str::<Value>(line).ok());
    let last = lines.find(|line| line["level"] == "fatal" || line["level"] == "error");
    let words = last.and_then(|line| Some(line["msg"].as_str()?.to_owned()));
    words.unwrap_or_else(|| "Lima stopped without a reason".into())
}
