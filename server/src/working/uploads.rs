//! Files the user gives agents, as in OpenAI's Files API: in `files/<day>/` with their own
//! names, never overwritten. Each is found again by its device and inode, also when moved.

use std::{
    fs::{self, Metadata},
    io::{self, ErrorKind, Read},
    os::unix::fs::MetadataExt,
    path::{Path, PathBuf},
    sync::Arc,
    time::SystemTime,
};

use anyhow::{Context, Result, bail};
use base64::{Engine, prelude::BASE64_STANDARD as BASE64};
use serde_json::{Value, json};
use tokio::task::spawn_blocking;
use tracing::{debug, warn};

use super::{
    Working,
    agent::{Attachment, Content},
};
use crate::{
    objects::{Conversation, here, now},
    random::random_hex,
    store::{Listing, Page, Store, Upload},
};

/// What files from messages are for, in OpenAI's words.
pub const FOR_MESSAGES: &str = "user_data";
/// Where files wait while they come in. It's in the same folder, so that they can move from there.
const INCOMING: &str = ".incoming";
/// The longest name, in bytes. There's still room for a number after that.
const LONGEST_NAME: usize = 200;
/// Agents see pictures and read PDFs up to this size right away.
const LARGEST: u64 = 20_000_000;
/// A longer text or PDF is opened by the agent, which reads only the parts it needs, as Claude
/// Code does: about 25,000 tokens of text, or 20 pages of a PDF, at a time.
const LONGEST_TEXT: u64 = 50 * 1024;
const MOST_PAGES: u32 = 20;
/// A file with fewer bytes takes a block of the disk or two, which isn't worth a look.
const SMALL: u64 = 16 * 1024;
/// How deep to look for a file that someone moved, and through how many entries.
const DEEPEST: usize = 4;
const MOST: usize = 100_000;

pub struct Uploads {
    folder: PathBuf,
    store: Arc<Store>,
}

/// A file that the user gave, and where it is now.
#[derive(Clone, Debug, PartialEq)]
pub struct File {
    pub id: String,
    /// What it's called now.
    pub name: String,
    pub path: PathBuf,
    pub bytes: u64,
    pub created_at: i64,
    pub purpose: String,
}

impl File {
    /// The way OpenAI's Files API shows it, and also where it is.
    pub fn object(&self) -> Value {
        json!({
            "id": self.id,
            "object": "file",
            "bytes": self.bytes,
            "created_at": self.created_at,
            "expires_at": null,
            "filename": self.name,
            "purpose": self.purpose,
            "path": self.path,
        })
    }
}

impl File {
    /// What an agent reads of it right away: pictures, PDFs, and text, unless they're large.
    pub fn attachment(self) -> Result<Attachment> {
        let content = content(&self.path, self.bytes)
            .with_context(|| format!("can't read {}", self.path.display()))?;
        Ok(Attachment {
            id: self.id,
            name: self.name,
            path: self.path,
            content,
        })
    }
}

/// What it is, going by how it begins.
fn content(path: &Path, bytes: u64) -> Result<Content> {
    if bytes == 0 || bytes > LARGEST {
        return Ok(Content::Nothing);
    }
    let data = fs::read(path)?;
    let kind = match data.as_slice() {
        [0x89, b'P', b'N', b'G', ..] => Some("image/png"),
        [0xFF, 0xD8, 0xFF, ..] => Some("image/jpeg"),
        [b'G', b'I', b'F', b'8', ..] => Some("image/gif"),
        [
            b'R',
            b'I',
            b'F',
            b'F',
            _,
            _,
            _,
            _,
            b'W',
            b'E',
            b'B',
            b'P',
            ..,
        ] => Some("image/webp"),
        [b'%', b'P', b'D', b'F', b'-', ..] => Some("application/pdf"),
        _ => None,
    };
    Ok(match kind {
        Some("application/pdf") if is_short_pdf(&data) => Content::Pdf {
            data: BASE64.encode(&data),
        },
        Some("application/pdf") => Content::Nothing,
        Some(kind) => Content::Picture {
            kind: kind.into(),
            data: BASE64.encode(&data),
        },
        None if bytes <= LONGEST_TEXT && !data.contains(&0) => {
            String::from_utf8(data).map_or(Content::Nothing, |text| Content::Text { text })
        }
        None => Content::Nothing,
    })
}

/// Whether a model can read all of a PDF at once. It can't read one that's locked.
fn is_short_pdf(data: &[u8]) -> bool {
    let about = lopdf::Document::load_metadata_mem(data);
    about.is_ok_and(|about| !about.encrypted && (1..=MOST_PAGES).contains(&about.page_count))
}

/// A file that's coming in. Nobody sees it until it's kept, and it's gone if it isn't.
pub struct Incoming(PathBuf);

impl Incoming {
    pub fn path(&self) -> &Path {
        &self.0
    }
}

impl Drop for Incoming {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.0);
    }
}

impl Uploads {
    /// `home` holds everything that Starfen keeps.
    pub fn new(home: &Path, store: Arc<Store>) -> Self {
        let folder = home.join("files");
        // What was still coming in when Starfen ended. No file takes a day.
        for left in fs::read_dir(folder.join(INCOMING))
            .into_iter()
            .flatten()
            .flatten()
        {
            let changed = left.metadata().and_then(|about| about.modified()).ok();
            let age = changed.and_then(|changed| changed.elapsed().ok());
            if age.is_some_and(|age| age.as_secs() > 24 * 60 * 60) {
                let _ = fs::remove_file(left.path());
            }
        }
        Self { folder, store }
    }

    pub fn folder(&self) -> &Path {
        &self.folder
    }

    /// A place for a file that's coming in.
    pub fn incoming(&self) -> Result<Incoming> {
        let folder = self.folder.join(INCOMING);
        fs::create_dir_all(&folder)
            .with_context(|| format!("can't create {}", folder.display()))?;
        Ok(Incoming(folder.join(random_hex::<8>())))
    }

    /// If the user gave the same file before, this one can take no room of its own, where the file
    /// system knows how to do that. They stay two files: who changes one of them changes only that.
    pub fn share(&self, incoming: &Incoming) {
        let path = incoming.path();
        let bytes = fs::metadata(path).map_or(0, |about| about.len());
        if bytes < SMALL {
            return;
        }
        let before = self.store.uploads_of(bytes).unwrap_or_default();
        let mut before = before.iter().map(|before| self.folder.join(before));
        if let Some(before) = before.find(|before| is_same(before, path).unwrap_or(false)) {
            let twin = Incoming(path.with_extension("twin"));
            let shared = clone(&before, twin.path()).and_then(|()| fs::rename(twin.path(), path));
            if let Err(error) = shared {
                debug!("a file that was here already takes its room again: {error}");
            }
        }
    }

    /// Keep a file that came in, under the name that the user gave it, in the folder of today.
    pub fn keep(&self, incoming: &Incoming, name: &str, purpose: &str) -> Result<File> {
        let day = here().date().to_string();
        let folder = self.folder.join(&day);
        fs::create_dir_all(&folder)
            .with_context(|| format!("can't create {}", folder.display()))?;
        let cleaned = clean(name);
        let (stem, end) = parts(&cleaned);
        for n in 1..10_000 {
            let name = match n {
                1 => format!("{stem}{end}"),
                n => format!("{stem} {n}{end}"),
            };
            let place = folder.join(&name);
            // Another name for the same file. It fails if there's one already.
            match fs::hard_link(incoming.path(), &place) {
                Ok(()) => {}
                Err(error) if error.kind() == ErrorKind::AlreadyExists => continue,
                Err(error) => return Err(error).context(format!("can't keep '{name}'")),
            }
            let about = fs::metadata(&place)?;
            let upload = Upload {
                id: format!("file-{}", random_hex::<16>()),
                path: format!("{day}/{name}"),
                bytes: about.len(),
                created_at: now(),
                purpose: purpose.into(),
                device: about.dev(),
                inode: about.ino(),
            };
            if let Err(error) = self.store.add_upload(&upload) {
                let _ = fs::remove_file(&place);
                return Err(error);
            }
            return Ok(self.file(&upload, &about));
        }
        bail!("there are too many files called '{stem}{end}' today")
    }

    /// Keep what came as data, such as a picture in a message.
    pub fn save(&self, name: &str, data: &[u8], purpose: &str) -> Result<File> {
        let incoming = self.incoming()?;
        fs::write(incoming.path(), data)?;
        self.keep(&incoming, name, purpose)
    }

    /// A file and what an agent reads of it right away. `None` if it's gone.
    pub fn attachment(&self, id: &str) -> Result<Option<Attachment>> {
        self.find(id)?.map(File::attachment).transpose()
    }

    /// `None` if it's gone.
    pub fn find(&self, id: &str) -> Result<Option<File>> {
        let upload = self.store.upload(id)?;
        upload.map_or(Ok(None), |upload| self.now(upload))
    }

    /// What was kept, as it is now, or `None` if it's gone.
    fn now(&self, mut upload: Upload) -> Result<Option<File>> {
        let about = match fs::metadata(self.folder.join(&upload.path)) {
            Ok(about) if is(&about, &upload) => about,
            there => {
                let (path, about) = match (self.look_for(&upload), there) {
                    (Some(found), _) => found,
                    // Many programs save a file anew, which makes it another one to the system. But
                    // it may also be one that the user gave again, after this one was deleted.
                    (None, Ok(about))
                        if about.is_file()
                            && self.store.upload_of(about.dev(), about.ino())?.is_none() =>
                    {
                        (upload.path.clone(), about)
                    }
                    _ => return Ok(None),
                };
                self.store
                    .move_upload(&upload.id, &path, about.dev(), about.ino())?;
                upload.path = path;
                about
            }
        };
        Ok(Some(self.file(&upload, &about)))
    }

    /// Those that are gone aren't in there.
    pub fn list(&self, page: &Page) -> Result<Option<Listing<File>>> {
        let Some(Listing { data, has_more }) = self.store.uploads(page)? else {
            return Ok(None);
        };
        let mut files = Vec::new();
        for upload in data {
            files.extend(self.now(upload)?);
        }
        Ok(Some(Listing {
            data: files,
            has_more,
        }))
    }

    /// `false` if there was no such file.
    pub fn delete(&self, id: &str) -> Result<bool> {
        self.take_away(id, |file| match fs::remove_file(&file.path) {
            Err(error) if error.kind() != ErrorKind::NotFound => Err(error),
            _ => Ok(()),
        })
    }

    fn take_away(&self, id: &str, how: impl FnOnce(&File) -> io::Result<()>) -> Result<bool> {
        if let Some(file) = self.find(id)? {
            how(&file)?;
            // An empty day isn't worth a folder.
            if let Some(day) = file.path.parent().filter(|day| *day != self.folder) {
                let _ = fs::remove_dir(day);
            }
        }
        self.store.delete_upload(id)
    }

    fn file(&self, upload: &Upload, about: &Metadata) -> File {
        let path = self.folder.join(&upload.path);
        let name = path.file_name().unwrap_or_default().to_string_lossy();
        File {
            id: upload.id.clone(),
            name: name.into_owned(),
            bytes: about.len(),
            created_at: upload.created_at,
            purpose: upload.purpose.clone(),
            path,
        }
    }

    /// Where a file is now that someone moved or renamed it, in the folder.
    fn look_for(&self, upload: &Upload) -> Option<(String, Metadata)> {
        let mut folders = vec![(self.folder.clone(), String::new(), 0)];
        let mut seen = 0;
        while let Some((folder, path, depth)) = folders.pop() {
            let Ok(entries) = fs::read_dir(&folder) else {
                continue;
            };
            for entry in entries.flatten() {
                seen += 1;
                if seen > MOST {
                    return None;
                }
                let name = entry.file_name().to_string_lossy().into_owned();
                let (Ok(kind), true) = (entry.file_type(), name != INCOMING) else {
                    continue;
                };
                let inside = if path.is_empty() {
                    name
                } else {
                    format!("{path}/{name}")
                };
                if kind.is_dir() && depth < DEEPEST {
                    folders.push((entry.path(), inside, depth + 1));
                } else if kind.is_file()
                    && let Ok(about) = entry.metadata()
                    && is(&about, upload)
                {
                    return Some((inside, about));
                }
            }
        }
        None
    }
}

impl Working {
    /// Only this conversation was given these files, and it's deleted. They go to the Trash, unless an
    /// agent needs one. The Personal Agent can pass on what it was given, so that always stays.
    pub async fn leave_files(self: &Arc<Self>, conversation: &Conversation, files: Vec<String>) {
        let agent = conversation.metadata.get("agent");
        if files.is_empty() || !self.programs().any(|one| Some(one.about().id) == agent) {
            return;
        }
        let working = self.clone();
        let leave = move || {
            for id in files {
                if let Err(error) = working.leave_file(&id) {
                    warn!("a file that nobody needs stays: {error:#}");
                }
            }
        };
        let _ = spawn_blocking(leave).await;
    }

    fn leave_file(&self, id: &str) -> Result<()> {
        let file = self.uploads.find(id)?;
        if file.is_some_and(|file| self.agents.iter().any(|agent| agent.needs(&file))) {
            return Ok(());
        }
        let throw_away = |file: &File| self.trash().take(&file.path, &file.name).map(drop);
        self.uploads.take_away(id, throw_away).map(drop)
    }
}

/// Whether each byte is the same.
fn is_same(one: &Path, other: &Path) -> io::Result<bool> {
    let (mut one, mut other) = (fs::File::open(one)?, fs::File::open(other)?);
    if one.metadata()?.len() != other.metadata()?.len() {
        return Ok(false);
    }
    let (mut here, mut there) = (vec![0; 1 << 18], vec![0; 1 << 18]);
    loop {
        let size = one.read(&mut here)?;
        if size == 0 {
            return Ok(true);
        }
        other.read_exact(&mut there[..size])?;
        if here[..size] != there[..size] {
            return Ok(false);
        }
    }
}

/// Make a copy that shares its room with the first one, or none at all.
fn clone(from: &Path, to: &Path) -> io::Result<()> {
    let from = fs::File::open(from)?;
    #[cfg(target_os = "macos")]
    rustix::fs::fclonefileat(&from, rustix::fs::CWD, to, rustix::fs::CloneFlags::empty())?;
    #[cfg(not(target_os = "macos"))]
    rustix::fs::ioctl_ficlone(fs::File::create(to)?, &from)?;
    // It's a new file, whenever the other one was changed.
    fs::File::open(to)?.set_modified(SystemTime::now())
}

/// Whether this is the file that was kept.
fn is(about: &Metadata, upload: &Upload) -> bool {
    about.is_file() && about.dev() == upload.device && about.ino() == upload.inode
}

/// A name that a file can have: only the last part of a path, without what can't be in a name.
fn clean(name: &str) -> String {
    let name = name.rsplit(['/', '\\']).next().unwrap_or_default();
    let name: String = name.chars().filter(|letter| !letter.is_control()).collect();
    let name = match name.trim() {
        "" | "." | ".." => "File",
        name => name,
    };
    if name.len() <= LONGEST_NAME {
        return name.into();
    }
    let (stem, end) = parts(name);
    let mut stem = stem.to_owned();
    while stem.len() + end.len() > LONGEST_NAME {
        stem.pop();
    }
    format!("{stem}{end}")
}

/// A name, and the ending that says what kind of file it is, such as `.xlsx`.
pub fn parts(name: &str) -> (&str, &str) {
    let dot = name
        .rfind('.')
        .filter(|&dot| dot > 0 && name.len() - dot <= 16);
    name.split_at(dot.unwrap_or(name.len()))
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use scenarios::scenario;

    use super::*;

    #[test]
    fn a_name_is_only_a_name() {
        assert_eq!(clean("../../etc/passwd"), "passwd");
        let s = scenario();
        let (sheet, plan) = (&s["files.sheet"], &s["files.plan"]);
        let windows = format!("C:\\Users\\{}\\{sheet}", &s["owner.name"]);
        assert_eq!(clean(&windows), *sheet);
        assert_eq!(clean(" .. "), "File");
        assert_eq!(clean(&format!("{}\n{}", &plan[..1], &plan[1..])), *plan);
        let long = format!("{}.pdf", "€".repeat(100));
        let short = clean(&long);
        assert!(
            short.len() <= LONGEST_NAME && short.ends_with("€.pdf"),
            "{short}"
        );
        assert_eq!(parts(sheet), (&sheet[..sheet.len() - 5], ".xlsx"));
        assert_eq!(parts(".env"), (".env", ""));
        assert_eq!(parts("archive.tar.gz"), ("archive.tar", ".gz"));
    }

    /// A PDF with this many empty pages.
    fn pdf(pages: u32) -> Vec<u8> {
        use lopdf::{Document, Object, dictionary};
        let mut pdf = Document::with_version("1.7");
        let tree = pdf.new_object_id();
        let kids: Vec<Object> = (0..pages)
            .map(|_| {
                let page = dictionary! { "Type" => "Page", "Parent" => tree, "MediaBox" => vec![0.into(), 0.into(), 595.into(), 842.into()] };
                pdf.add_object(page).into()
            })
            .collect();
        let count = i64::from(pages);
        let tree_itself = dictionary! { "Type" => "Pages", "Kids" => kids, "Count" => count };
        pdf.objects.insert(tree, Object::Dictionary(tree_itself));
        let catalog = pdf.add_object(dictionary! { "Type" => "Catalog", "Pages" => tree });
        pdf.trailer.set("Root", catalog);
        let mut data = Vec::new();
        pdf.save_to(&mut data).unwrap();
        data
    }

    #[test]
    #[cfg_attr(not(target_os = "macos"), ignore = "not every disk can share")]
    fn a_file_that_was_given_before_takes_no_room_again() {
        let dir = tempfile::tempdir().unwrap();
        let store = Arc::new(Store::open(&dir.path().join("starfen.db")).unwrap());
        let uploads = Uploads::new(dir.path(), store);
        let inode = |path: &Path| fs::metadata(path).unwrap().ino();
        let long = scenario()["chat.answer"].repeat(1_000);
        let comes = |data: &str| {
            let incoming = uploads.incoming().unwrap();
            fs::write(incoming.path(), data).unwrap();
            let before = inode(incoming.path());
            uploads.share(&incoming);
            let is_shared = inode(incoming.path()) != before;
            let name = &scenario()["files.sheet"];
            let file = uploads.keep(&incoming, name, FOR_MESSAGES).unwrap();
            assert_eq!(fs::read_to_string(&file.path).unwrap(), data);
            is_shared
        };
        assert!(!comes(&long));
        assert!(comes(&long));
        assert!(!comes(&long.to_uppercase()));
        assert!(!comes("short") && !comes("short"));
    }

    /// Linux gives the number of a deleted file to the next one. No Mac does, so here it's made up.
    #[test]
    fn a_new_file_with_the_number_of_a_deleted_one_is_another_file() {
        let s = scenario();
        let (sheet, plan) = (&s["files.sheet"], &s["files.plan"]);
        // The new one comes to the place of the old one, or to another.
        for name in [sheet, plan] {
            let dir = tempfile::tempdir().unwrap();
            let store = Arc::new(Store::open(&dir.path().join("starfen.db")).unwrap());
            let uploads = Uploads::new(dir.path(), store.clone());
            let old = uploads.save(sheet, b"one", FOR_MESSAGES).unwrap();
            fs::remove_file(&old.path).unwrap();
            let incoming = uploads.incoming().unwrap();
            fs::write(incoming.path(), "two").unwrap();
            let about = fs::metadata(incoming.path()).unwrap();
            let place = store.upload(&old.id).unwrap().unwrap().path;
            let (device, inode) = (about.dev(), about.ino());
            store.move_upload(&old.id, &place, device, inode).unwrap();
            let new = uploads.keep(&incoming, name, FOR_MESSAGES).unwrap();
            assert_eq!(uploads.find(&old.id).unwrap(), None, "{name}");
            assert_eq!(uploads.find(&new.id).unwrap(), Some(new), "{name}");
        }
    }

    #[test]
    fn what_was_still_coming_in_does_not_stay_for_ever() {
        let dir = tempfile::tempdir().unwrap();
        let store = Arc::new(Store::open(&dir.path().join("starfen.db")).unwrap());
        let folder = dir.path().join("files").join(INCOMING);
        fs::create_dir_all(&folder).unwrap();
        for (name, hours) in [("old", 25), ("new", 1)] {
            let then = SystemTime::now() - Duration::from_secs(hours * 60 * 60);
            let file = fs::File::create(folder.join(name)).unwrap();
            file.set_modified(then).unwrap();
        }
        Uploads::new(dir.path(), store);
        assert!(folder.join("new").exists() && !folder.join("old").exists());
    }

    #[test]
    fn of_a_long_text_or_pdf_an_agent_only_hears_where_it_is() {
        let s = scenario();
        let (plan, tickets) = (&s["files.plan"], &s["files.tickets"]);
        let folder = tempfile::tempdir().unwrap();
        let read = |name: &str, data: &[u8]| {
            let path = folder.path().join(name);
            fs::write(&path, data).unwrap();
            content(&path, data.len() as u64).unwrap()
        };
        let text = "a".repeat(50 * 1024);
        assert!(matches!(read(plan, text.as_bytes()), Content::Text { .. }));
        let longer = format!("{text}a");
        assert!(matches!(read(plan, longer.as_bytes()), Content::Nothing));
        assert!(matches!(read(tickets, &pdf(20)), Content::Pdf { .. }));
        assert!(matches!(read(tickets, &pdf(21)), Content::Nothing));
        assert!(matches!(
            read(tickets, b"%PDF-1.7 and nothing else"),
            Content::Nothing
        ));
    }
}
