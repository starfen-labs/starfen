//! What a computer can begin with. Images come from those who make them, and only once.

use std::{
    env::consts::ARCH,
    path::{Path, PathBuf},
    time::Duration,
};

use anyhow::{Context, Result, bail, ensure};
use reqwest::{
    Client, StatusCode,
    header::{ETAG, HeaderValue, IF_RANGE, RANGE},
};
use sha2::{Digest, Sha512};
use tokio::{
    fs,
    io::{AsyncReadExt, AsyncWriteExt},
    time::sleep,
};
use tracing::info;

use super::room::leave_out;

/// Where Debian's own images are. The newest are always there.
pub const DEBIAN: &str = "https://cloud.debian.org/images/cloud/trixie/latest";

/// How many times in a row nothing may come before it gives up.
const TRIES: u64 = 5;

/// How long an image stays for the next computer that begins with it, and what's made of it as well.
/// By then, Debian has a newer one, and what broke off halfway isn't wanted any longer.
pub const KEPT: Duration = Duration::from_secs(14 * 24 * 60 * 60);

pub struct Image {
    pub id: &'static str,
    pub name: &'static str,
    pub about: &'static str,
    /// What `linux::SETUP` makes of it.
    pub kind: &'static str,
}

/// Those that Starfen prepares. The first one is what most people want.
pub const ALL: [Image; 2] = [
    Image {
        id: "debian-desktop",
        name: "Debian with a desktop",
        about: "A browser, a terminal, and room for files",
        kind: "desktop",
    },
    Image {
        id: "debian",
        name: "Debian with a terminal",
        about: "Nothing but a terminal. Smaller, and ready sooner",
        kind: "terminal",
    },
];

pub fn known(id: &str) -> Option<&'static Image> {
    ALL.iter().find(|image| image.id == id)
}

pub struct Images {
    folder: PathBuf,
    debian: String,
    http: Client,
}

impl Images {
    pub fn open(folder: PathBuf, debian: String) -> Result<Self> {
        let http = Client::builder()
            .connect_timeout(Duration::from_secs(20))
            .read_timeout(Duration::from_secs(30))
            .build()?;
        Ok(Self {
            folder,
            debian,
            http,
        })
    }

    /// Get Debian if it isn't here yet. `tell` hears how far that is, in percent.
    pub async fn debian(&self, tell: impl Fn(u8)) -> Result<PathBuf> {
        let arch = match ARCH {
            "aarch64" => "arm64",
            _ => "amd64",
        };
        let name = format!("debian-13-genericcloud-{arch}.qcow2");
        let before = self.all("debian-", ".qcow2").await;
        let sum = match self.sum_of(&name).await {
            Ok(sum) => sum,
            Err(error) => {
                let last = before.into_iter().next();
                return last.ok_or_else(|| error.context("can't reach Debian"));
            }
        };
        // The name says exactly which one it is.
        let path = self.folder.join(format!("debian-{}.qcow2", &sum[..16]));
        if !before.contains(&path) {
            let from = format!("{}/{name}", self.debian);
            self.get(&from, &path, Some(&sum), tell).await?;
            for old in before {
                let _ = fs::remove_file(old).await;
            }
        }
        Ok(path)
    }

    /// Get an image that the user wants, for one computer. Nobody can say here whether it's the
    /// right one.
    pub async fn from(&self, address: &str, computer: &str, tell: impl Fn(u8)) -> Result<PathBuf> {
        let name = address.split(['?', '#']).next().unwrap_or_default();
        let name = name.rsplit('/').next().unwrap_or_default();
        let is_plain = |letter: &char| letter.is_ascii_alphanumeric() || ".-_".contains(*letter);
        let name: String = name.chars().filter(is_plain).collect();
        self.forget(computer).await;
        // Its ending tells Lima what's in it.
        let path = self.folder.join(format!("{computer}-{name}"));
        self.get(address, &path, None, tell).await?;
        Ok(path)
    }

    /// The computer has all of it now, or is gone.
    pub async fn forget(&self, computer: &str) {
        for path in self.all(computer, "").await {
            let _ = fs::remove_file(path).await;
        }
    }

    /// Take away those that are too old for another computer.
    pub async fn tidy(&self) {
        for path in self.all("", "").await {
            let changed = fs::metadata(&path).await.and_then(|about| about.modified());
            let age = changed.ok().and_then(|changed| changed.elapsed().ok());
            if age.is_some_and(|age| age > KEPT) {
                let _ = fs::remove_file(path).await;
            }
        }
    }

    /// What's here already, the newest first.
    async fn all(&self, begin: &str, end: &str) -> Vec<PathBuf> {
        let mut found = Vec::new();
        let Ok(mut files) = fs::read_dir(&self.folder).await else {
            return Vec::new();
        };
        while let Ok(Some(file)) = files.next_entry().await {
            let name = file.file_name().to_string_lossy().into_owned();
            let changed = file.metadata().await.and_then(|about| about.modified());
            if let (true, Ok(changed)) = (name.starts_with(begin) && name.ends_with(end), changed) {
                found.push((changed, file.path()));
            }
        }
        found.sort_unstable_by(|a, b| b.cmp(a));
        found.into_iter().map(|(_, path)| path).collect()
    }

    /// What Debian says about one of its files.
    async fn sum_of(&self, name: &str) -> Result<String> {
        let sums = self.http.get(format!("{}/SHA512SUMS", self.debian));
        let sums = sums.send().await?.error_for_status()?.text().await?;
        let mut lines = sums.lines().filter_map(|line| line.split_once("  "));
        let sum = lines.find(|(_, file)| *file == name);
        let (sum, _) = sum.with_context(|| format!("Debian has no {name}"))?;
        let is_whole = sum.len() == 128 && sum.bytes().all(|byte| byte.is_ascii_hexdigit());
        ensure!(is_whole, "Debian's list of files makes no sense");
        Ok(sum.to_lowercase())
    }

    /// Get a file. Some servers break off often, so it goes on where that happened.
    async fn get(&self, from: &str, to: &Path, sum: Option<&str>, tell: impl Fn(u8)) -> Result<()> {
        fs::create_dir_all(&self.folder).await?;
        leave_out(&self.folder);
        let part = part_of(to);
        let (mut failures, mut version) = (0, None);
        loop {
            let before = size_of(&part).await;
            let Err(error) = self.go_on(from, &part, &mut version, &tell).await else {
                break;
            };
            let status = error
                .downcast_ref()
                .and_then(|error: &reqwest::Error| error.status());
            if status.is_some_and(|status| status.is_client_error()) {
                return Err(error.context("there's no such image"));
            }
            let has_more = size_of(&part).await > before;
            failures = if has_more { 0 } else { failures + 1 };
            if failures == TRIES {
                return Err(error.context("the image didn't come through"));
            }
            info!("getting an image broke off, so it goes on: {error:#}");
            sleep(Duration::from_secs(1 + failures)).await;
        }
        if let Some(sum) = sum
            && sum_up(&part).await? != sum
        {
            fs::remove_file(&part).await?;
            bail!("the image came here damaged, so it's gone again");
        }
        fs::rename(&part, to).await?;
        Ok(())
    }

    /// Get what's still missing. `version` is which one it was the last time.
    async fn go_on(
        &self,
        from: &str,
        part: &Path,
        version: &mut Option<HeaderValue>,
        tell: &impl Fn(u8),
    ) -> Result<()> {
        let mut way = fs::OpenOptions::new();
        let mut file = way.create(true).append(true).open(part).await?;
        let mut done = file.metadata().await?.len();
        let mut request = self.http.get(from);
        if done > 0 {
            request = request.header(RANGE, format!("bytes={done}-"));
            if let Some(version) = version {
                request = request.header(IF_RANGE, &*version);
            }
        }
        let answer = request.send().await?;
        if answer.status() == StatusCode::RANGE_NOT_SATISFIABLE {
            return Ok(()); // There's nothing after what's here.
        }
        let mut answer = answer.error_for_status()?;
        if answer.status() != StatusCode::PARTIAL_CONTENT {
            file.set_len(0).await?;
            done = 0;
        }
        *version = answer.headers().get(ETAG).cloned();
        let all = answer.content_length().map(|rest| done + rest);
        while let Some(piece) = answer.chunk().await? {
            file.write_all(&piece).await?;
            done += piece.len() as u64;
            tell((done * 100 / all.unwrap_or(done).max(1)).min(100) as u8);
        }
        file.flush().await?;
        ensure!(all.is_none_or(|all| done >= all), "it broke off");
        Ok(())
    }
}

fn part_of(path: &Path) -> PathBuf {
    let mut name = path.as_os_str().to_owned();
    name.push(".part");
    name.into()
}

async fn size_of(path: &Path) -> u64 {
    fs::metadata(path).await.map_or(0, |about| about.len())
}

async fn sum_up(path: &Path) -> Result<String> {
    let mut file = fs::File::open(path).await?;
    let mut sum = Sha512::new();
    let mut piece = vec![0; 1 << 20];
    loop {
        let size = file.read(&mut piece).await?;
        if size == 0 {
            break;
        }
        sum.update(&piece[..size]);
        tokio::task::yield_now().await;
    }
    Ok(sum
        .finalize()
        .iter()
        .map(|byte| format!("{byte:02x}"))
        .collect())
}

#[cfg(test)]
mod tests {
    use std::{fs::File, time::SystemTime};

    use super::*;

    #[tokio::test]
    async fn an_image_stays_for_the_next_computer_and_not_for_ever() {
        let dir = tempfile::tempdir().unwrap();
        let folder = dir.path().join("images");
        let images = Images::open(folder.clone(), DEBIAN.into()).unwrap();
        images.tidy().await; // There may be none at all.
        std::fs::create_dir(&folder).unwrap();
        for (name, days) in [
            ("debian-a.qcow2", 13),
            ("debian-b.qcow2", 15),
            ("c.img.part", 15),
        ] {
            let then = SystemTime::now() - Duration::from_secs(days * 24 * 60 * 60);
            let file = File::create(folder.join(name)).unwrap();
            file.set_modified(then).unwrap();
        }
        images.tidy().await;
        assert_eq!(images.all("", "").await, [folder.join("debian-a.qcow2")]);
    }
}
