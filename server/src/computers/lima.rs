//! Runs `limactl`: starts and stops virtual machines, and brings their screens here. It has a
//! folder of its own, so it never touches what the user made with Lima.

use std::{
    collections::BTreeMap,
    env, fs,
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
        let own = env::current_exe().ok().and_then(|own| came_along(&own));
        let path = env::var_os("PATH").unwrap_or_default();
        let usual = ["/opt/homebrew/bin", "/usr/local/bin"].map(PathBuf::from);
        let folders = env::split_paths(&path).chain(usual);
        let mut found = own
            .into_iter()
            .chain(folders.map(|folder| folder.join("limactl")));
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
        self.folder(name).join(OUTSIDE)
    }

    /// The file with all that's on its disk.
    pub fn disk(&self, name: &str) -> PathBuf {
        self.folder(name).join("disk")
    }

    /// Everything that belongs to one.
    pub fn folder(&self, name: &str) -> PathBuf {
        self.home.join(name)
    }

    /// The names of all that are there. It's quicker than `list`, which also knows how they are.
    pub fn names(&self) -> Vec<String> {
        let found = fs::read_dir(&self.home).into_iter().flatten().flatten();
        let folders = found.filter(|entry| entry.path().is_dir());
        folders
            .filter_map(|entry| entry.file_name().into_string().ok())
            .collect()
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

/// The `limactl` that came with Starfen, seen from Starfen's own program once links are followed:
/// beside it, in a package's `libexec`, or among the resources of the app that it is part of.
fn came_along(own: &Path) -> Option<PathBuf> {
    let own = own.canonicalize().ok()?;
    let folder = own.parent()?;
    let above = folder.parent().unwrap_or(folder);
    let places = [
        folder.join("lima"),
        above.join("libexec/lima"),
        above.join("Resources/lima"),
    ];
    let mut programs = places.into_iter().map(|lima| lima.join("bin/limactl"));
    programs.find(|program| program.is_file())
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

#[cfg(test)]
mod tests {
    use std::os::unix::fs::symlink;

    use super::*;

    /// A folder that has an empty file at each of these places.
    fn folder(places: &[&str]) -> (tempfile::TempDir, PathBuf) {
        let dir = tempfile::tempdir().unwrap();
        let root = dir.path().canonicalize().unwrap();
        for place in places {
            fs::create_dir_all(root.join(place).parent().unwrap()).unwrap();
            fs::write(root.join(place), "").unwrap();
        }
        (dir, root)
    }

    #[test]
    fn the_lima_of_a_package_is_found_through_a_link_to_starfen() {
        let lima = "package/libexec/lima/bin/limactl";
        let (_dir, root) = folder(&["package/bin/starfen", lima]);
        symlink(root.join("package/bin/starfen"), root.join("starfen")).unwrap();
        assert_eq!(came_along(&root.join("starfen")), Some(root.join(lima)));
    }

    /// In an app, the program is among the helpers, and Lima finds its files by the link to it.
    #[test]
    fn the_lima_of_an_app_is_the_link_among_its_resources() {
        let link = "Contents/Resources/lima/bin/limactl";
        let (_dir, root) = folder(&["Contents/Helpers/starfen", "Contents/Helpers/limactl"]);
        fs::create_dir_all(root.join(link).parent().unwrap()).unwrap();
        symlink("../../../Helpers/limactl", root.join(link)).unwrap();
        let own = root.join("Contents/Helpers/starfen");
        assert_eq!(came_along(&own), Some(root.join(link)));
    }

    #[test]
    fn the_lima_beside_starfen_comes_first() {
        let beside = "bin/lima/bin/limactl";
        let (_dir, root) = folder(&["bin/starfen", beside, "libexec/lima/bin/limactl"]);
        assert_eq!(
            came_along(&root.join("bin/starfen")),
            Some(root.join(beside))
        );
    }

    #[test]
    fn a_build_from_the_sources_brings_none() {
        let (_dir, root) = folder(&["target/release/starfen"]);
        assert_eq!(came_along(&root.join("target/release/starfen")), None);
    }
}
