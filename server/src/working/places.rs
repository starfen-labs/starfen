//! What clients can get to: the shared folder to change, the rest of the computer to look at and
//! to change only where agents work, and never what's blocked. A client can get less than that.

use std::{
    collections::{HashMap, HashSet},
    env,
    fs::{self, DirEntry, Metadata},
    iter,
    os::unix::fs::MetadataExt,
    path::{Component, Path, PathBuf},
    sync::{MutexGuard, PoisonError},
};

use anyhow::Result;

use super::{Working, expand};
use crate::{
    objects::{Conversation, Invalid},
    random::random_hex,
    store::Page,
};

/// What's blocked until the user decides about it: where people have their keys. The files that
/// agents sign in with come on top.
const KEYS: [&str; 12] = [
    "~/.ssh",
    "~/.gnupg",
    "~/.aws",
    "~/.azure",
    "~/.kube",
    "~/.docker/config.json",
    "~/.config/gcloud",
    "~/.config/gh",
    "~/.config/anthropic",
    "~/.netrc",
    "~/.git-credentials",
    "~/.npmrc",
];

/// The same for what other programs keep, such as browsers, mail, and messages. First on a Mac, and
/// then elsewhere.
const APPS: [&[&str]; 2] = [
    &[
        "~/Library/Keychains",
        "~/Library/Application Support",
        "~/Library/Containers",
        "~/Library/Group Containers",
        "~/Library/Caches",
        "~/Library/Cookies",
        "~/Library/HTTPStorages",
        "~/Library/WebKit",
        "~/Library/Mail",
        "~/Library/Messages",
        "~/Library/Safari",
    ],
    &[
        "~/.local/share/keyrings",
        "~/.mozilla",
        "~/.thunderbird",
        "~/.config/google-chrome",
        "~/.config/chromium",
        "~/.var/app",
        "~/snap",
        "/proc",
    ],
];

/// What there is to see in Starfen's own folder: where agents work, what they know, and the files
/// that the user gave them. The rest are its keys, its own lists, and the disks of computers.
const OPEN: [&str; 4] = ["workspaces", "agents", "files", "USER.md"];

/// How a client gets to files.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Area<'a> {
    /// By their path on this computer.
    Host,
    /// By the path in the folder that the user shares.
    Shared,
    /// By the key to a folder, and the path in there. It's only for looking.
    Link(&'a str),
}

/// What a key leads to.
#[derive(Clone, Debug, PartialEq)]
pub enum Linked {
    /// A folder, with all that's in it.
    Folder(PathBuf),
    /// Only this file, and nothing that's next to it.
    File(PathBuf),
}

impl Linked {
    /// What a page at `file` can load: the smallest of the `folders` around it, or else the one
    /// that it's in. If that would be everything the user has, it's only the page itself.
    fn around(file: &Path, folders: Vec<PathBuf>, home: Option<&Path>) -> Self {
        // A folder can have more than one path, so this also goes by what it is.
        let is_all = |folder: &Path| {
            let it = id(folder);
            let holds = |one: &Path| one == folder || (it.is_some() && id(one) == it);
            let homes = home.map(paths).unwrap_or_default();
            homes.iter().any(|home| home.ancestors().any(holds))
        };
        let folders = folders.into_iter().filter(|one| !is_all(one));
        let folder = folders.max_by_key(|one| one.as_os_str().len());
        let folder = folder.unwrap_or_else(|| file.parent().unwrap_or(file).into());
        match is_all(&folder) {
            true => Self::File(file.into()),
            false => Self::Folder(folder),
        }
    }

    /// The folder that its paths start from.
    fn folder(&self) -> &Path {
        match self {
            Self::Folder(folder) => folder,
            Self::File(file) => file.parent().unwrap_or(file),
        }
    }
}

/// What each key for a browser leads to, and what its folder was when the key was made. A key is
/// for that folder, and not for whatever has its path later.
pub(super) type Links = HashMap<String, (Linked, Id)>;

/// A folder that a client was let into, with all that's in it, when that isn't everything.
#[derive(Clone, Debug, PartialEq)]
pub struct Opened {
    /// It's in the folder that the user shares. Otherwise it's among all files of this computer.
    pub shared: bool,
    /// From where that starts. Empty for all of it.
    pub folder: PathBuf,
    /// The client may change what's in there, and not only look at it.
    pub change: bool,
}

/// What clients can get to right now.
pub struct Places<'a> {
    working: &'a Working,
    /// By the paths that the user wrote, so there can be links in them.
    blocked: Vec<Place>,
    /// Starfen's own folder.
    own: Option<Place>,
    /// What this client was let into, and where each of those really is, if it's there. `None`
    /// is everything.
    only: Option<Vec<(Opened, Option<Place>)>>,
}

/// What a file or folder is, whatever it's called. On a Mac, upper and lower case are the same, and
/// `/Users` is also in `/System/Volumes/Data`.
type Id = (u64, u64);

/// A folder that's there: its path, and what it is.
type Place = (PathBuf, Id);

/// On a Mac, what the user has is also in here, under the same paths.
const DATA: &str = "/System/Volumes/Data";

/// The folders that the agent of a conversation may use. There can be links in their paths. `own`
/// holds those that Starfen made.
pub(super) fn folders_of(conversation: &Conversation, own: &Path) -> impl Iterator<Item = PathBuf> {
    let metadata = &conversation.metadata;
    let workspace = metadata.get("workspace").map(expand);
    let workspace = workspace.unwrap_or_else(|| own.join(&conversation.id));
    let folders = metadata.get("folders").unwrap_or_default().lines();
    iter::once(workspace).chain(folders.map(expand))
}

/// The paths that a folder has, as far as that's known.
fn paths(folder: &Path) -> Vec<PathBuf> {
    let mut all = vec![folder.to_owned()];
    let rest = folder.strip_prefix("/").unwrap_or(folder);
    let other = Path::new(DATA).join(rest);
    if let Some(it) = id(&other)
        && id(folder) == Some(it)
    {
        all.push(other);
    }
    all
}

fn id(place: &Path) -> Option<Id> {
    let about = fs::metadata(place).ok()?;
    Some((about.dev(), about.ino()))
}

impl Places<'_> {
    /// The same for a client that was only let into these folders. `None` is everything.
    pub fn only(mut self, opened: Option<Vec<Opened>>) -> Self {
        let real = |one: Opened| {
            let real = self.real(&one);
            (one, real)
        };
        self.only = opened.map(|all| all.into_iter().map(real).collect());
        self
    }

    /// Where a folder really is that a client was let into, and what it is. Nothing on the way to
    /// it may be a link: that could lead to what the one who let the client in can't get to.
    fn real(&self, opened: &Opened) -> Option<Place> {
        let root = match opened.shared {
            true => self.working.decisions().shared.clone()?,
            false => "/".into(),
        };
        let mut place = root.canonicalize().ok()?;
        for part in opened.folder.components() {
            let Component::Normal(name) = part else {
                return None;
            };
            place.push(name);
            if fs::symlink_metadata(&place).ok()?.is_symlink() {
                return None;
            }
        }
        let place = place.canonicalize().ok()?;
        let id = id(&place)?;
        Some((place, id))
    }

    /// Whether the client may look at, or `change`, the real `place`. A change counts against the
    /// folder it's in, so a link beside an allowed folder, leading into it, can't be changed.
    fn reaches(&self, area: Area, place: &Path, change: bool) -> bool {
        let Some(only) = &self.only else {
            return true;
        };
        let shared = match area {
            Area::Shared => true,
            Area::Host => false,
            // A link is a key of its own, to what the one who asked for it could see.
            Area::Link(_) => return true,
        };
        let from = match change {
            true => place.parent().unwrap_or(place),
            false => place,
        };
        let is_in = |folder: Id| from.ancestors().any(|one| id(one) == Some(folder));
        only.iter().any(|(one, real)| {
            let is_meant = one.shared == shared && (one.change || !change);
            is_meant && real.as_ref().is_some_and(|(_, folder)| is_in(*folder))
        })
    }

    /// Of the folders around a file, those that the client was let into, and the ones it was let
    /// into that are around the file.
    fn narrow(&self, area: Area, file: &Path, folders: Vec<PathBuf>) -> Vec<PathBuf> {
        let Some(only) = &self.only else {
            return folders;
        };
        let is_open = |one: &PathBuf| self.reaches(area, one, false);
        let mut kept: Vec<_> = folders.into_iter().filter(is_open).collect();
        let opened = only
            .iter()
            .filter(|(one, _)| one.shared == (area == Area::Shared));
        let opened = opened.filter_map(|(_, real)| real.as_ref().map(|(place, _)| place));
        let around = opened.filter(|place| place.is_dir() && file.starts_with(place));
        kept.extend(around.cloned());
        kept
    }

    /// Where a file or folder really is, if a client can look at it.
    pub fn find(&self, area: Area, path: &Path) -> Option<PathBuf> {
        let (root, path) = self.way(area, path)?;
        let place = root.join(path).canonicalize().ok()?;
        let is_there = match self.single(area) {
            // The key is for this file, and for nothing that's next to it.
            Some(file) => place == file,
            None => place.starts_with(root),
        };
        let is_open = is_there && !self.is_blocked(&place) && self.reaches(area, &place, false);
        is_open.then_some(place)
    }

    /// Why there's no shared folder to look at, for a client that's let into all of it.
    pub fn unshared(&self) -> Option<&'static str> {
        let is_all = |one: &Opened| one.shared && one.folder.as_os_str().is_empty();
        let only = self.only.as_ref();
        if !only.is_none_or(|only| only.iter().any(|(one, _)| is_all(one))) {
            return None;
        }
        let Some(shared) = self.working.decisions().shared.clone() else {
            return Some("No folder is shared yet.");
        };
        match shared.canonicalize() {
            Ok(place) if self.is_blocked(&place) => {
                Some("The shared folder is blocked, so nobody gets to see what's in it.")
            }
            Ok(_) => None,
            Err(_) => Some(
                "The shared folder isn't there. It was moved or deleted, or its disk isn't connected.",
            ),
        }
    }

    /// What something is that's in a folder that `find` found, if a client can look at it too.
    pub fn look(&self, area: Area, path: &Path, entry: &DirEntry) -> Option<Metadata> {
        let about = entry.metadata().ok()?;
        if about.is_symlink() {
            return fs::metadata(self.find(area, path)?).ok();
        }
        // Nothing around it is blocked, so only it can be.
        let is = |(_, one): &Place| *one == (about.dev(), about.ino());
        let is_blocked = self.blocked.iter().chain(&self.own).any(is);
        (!is_blocked).then_some(about)
    }

    /// The file that a key is for, if it's for a single one.
    fn single(&self, area: Area) -> Option<PathBuf> {
        let Area::Link(key) = area else {
            return None;
        };
        match &self.working.links().get(key)?.0 {
            Linked::File(file) => Some(file.clone()),
            Linked::Folder(_) => None,
        }
    }

    /// The same places without what this client is limited to: what the owner gets to.
    pub fn for_all(&self) -> Places<'_> {
        Places {
            working: self.working,
            blocked: self.blocked.clone(),
            own: self.own.clone(),
            only: None,
        }
    }

    /// Where a client can put something, or what it can take away. With `follow`, a link leads to
    /// what's behind it. `None` is also for places in folders that aren't there.
    pub fn place(&self, area: Area, path: &Path, follow: bool) -> Result<Option<PathBuf>> {
        let Some((root, path)) = self.way(area, path) else {
            return Ok(None);
        };
        let path = root.join(path);
        let (Some(folder), Some(name)) = (path.parent(), path.file_name()) else {
            return Ok(None);
        };
        let Ok(folder) = folder.canonicalize() else {
            return Ok(None);
        };
        let mut place = folder.join(name);
        if follow && let Ok(real) = place.canonicalize() {
            place = real;
        }
        // This looks at what it's in, so that the folders that someone shares or works in are safe.
        let folder = place.parent().unwrap_or(&folder);
        let may = match area {
            // Starfen's own folder stays in order, also if it's in the one that's shared.
            Area::Shared if !self.is_own(&place) => folder.starts_with(&root),
            Area::Shared | Area::Host => {
                !self.working.work_around(folder)?.is_empty() || self.working.is_followed(&path)
            }
            Area::Link(_) => false,
        };
        let may = may && !self.is_blocked(&place) && self.reaches(area, &place, true);
        Ok(may.then_some(place))
    }

    /// A key to the folder around a file, if a client can look at that, and the path from there. A
    /// browser can then load what's in this folder without the token, until Starfen ends.
    pub fn link(&self, area: Area, path: &Path) -> Result<Option<(String, PathBuf)>> {
        let file = self.find(area, path).filter(|place| place.is_file());
        let (Some(file), Some((root, _))) = (file, self.way(area, path)) else {
            return Ok(None);
        };
        let around = file.parent().unwrap_or(&file);
        // A page may use files above its folder, up to the shared one or an agent's. If that's all
        // the user has, the key is only for the file.
        let folders = match area {
            Area::Host => self.working.work_around(around)?,
            Area::Shared | Area::Link(_) => vec![root],
        };
        // A client that was only let into some folders gets a key to no more than those.
        let folders = self.narrow(area, &file, folders);
        let home = env::home_dir().and_then(|home| home.canonicalize().ok());
        let linked = match Linked::around(&file, folders, home.as_deref()) {
            Linked::Folder(folder) if !self.reaches(area, &folder, false) => {
                Linked::File(file.clone())
            }
            linked => linked,
        };
        let rest = file
            .strip_prefix(linked.folder())
            .unwrap_or(&file)
            .to_owned();
        let Some(is) = id(linked.folder()) else {
            return Ok(None);
        };
        let kept = (linked, is);
        let mut links = self.working.links();
        if let Some((key, _)) = links.iter().find(|(_, one)| **one == kept) {
            return Ok(Some((key.clone(), rest)));
        }
        let key = random_hex::<16>();
        links.insert(key.clone(), kept);
        Ok(Some((key, rest)))
    }

    /// Whether something in a folder is blocked. If that went elsewhere, it no longer would be.
    pub fn has_blocked(&self, folder: &Path) -> bool {
        let folder = id(folder);
        let all = self.blocked.iter().chain(&self.own);
        let mut all = all.filter_map(|(place, _)| place.canonicalize().ok());
        all.any(|place| place.ancestors().any(|one| id(one) == folder))
    }

    /// Whether this is Starfen's own folder, or in there.
    fn is_own(&self, place: &Path) -> bool {
        let own = self.own.as_ref().map(|(_, own)| *own);
        own.is_some() && place.ancestors().any(|one| id(one) == own)
    }

    /// The folder that a path starts from, and the rest of the path. It only goes down: with a way
    /// up and back, someone could find out what's next to a folder.
    fn way<'a>(&self, area: Area, path: &'a Path) -> Option<(PathBuf, &'a Path)> {
        if path.components().any(|part| part == Component::ParentDir) {
            return None;
        }
        let (root, path): (PathBuf, _) = match area {
            Area::Host => ("/".into(), path),
            Area::Link(key) => {
                let links = self.working.links();
                let (linked, was) = links.get(key)?;
                let folder = linked.folder();
                // If the folder went elsewhere, or something else has its path by now, such as a
                // link that leads out of it, the key leads nowhere anymore.
                let is_same = folder.canonicalize().is_ok_and(|real| real == folder);
                if !is_same || id(folder) != Some(*was) {
                    return None;
                }
                (folder.into(), path)
            }
            Area::Shared => (self.working.decisions().shared.clone()?, path),
        };
        Some((root.canonicalize().ok()?, path))
    }

    /// Whether this is blocked, or in something that is. It has no links in its path.
    fn is_blocked(&self, place: &Path) -> bool {
        place.ancestors().any(|one| {
            let Some(it) = id(one) else {
                return false; // It isn't there yet.
            };
            let rest = place.strip_prefix(one).unwrap_or(place);
            let is_open = || OPEN.iter().any(|open| rest.starts_with(open));
            let is = |(_, one): &Place| *one == it;
            self.blocked.iter().any(is) || (self.own.as_ref().is_some_and(is) && !is_open())
        })
    }
}

impl Working {
    /// A folder that a computer may see: one that's there, not blocked, and with nothing blocked in
    /// it. The path can begin with `~/`.
    pub fn folder_to_show(&self, path: &str) -> Result<PathBuf, Invalid> {
        let invalid = |message: String| Err(Invalid::new("folders", message));
        let wanted = expand(path);
        let real = wanted.canonicalize().ok();
        let Some(real) = real.filter(|real| wanted.is_absolute() && real.is_dir()) else {
            return invalid(format!("There's no folder '{path}' on this computer."));
        };
        let places = self.places();
        if places.find(Area::Host, &real).is_none() || places.has_blocked(&real) {
            return invalid(format!("'{path}' is blocked, or something in it is."));
        }
        Ok(real)
    }

    pub fn places(&self) -> Places<'_> {
        let own = self.agents.iter().filter(|agent| !agent.is_program());
        let own = own.flat_map(|agent| agent.secrets());
        // Every request for a file begins with this, so it only looks what they are. Finding out
        // where they really are takes much longer.
        let there = |place: PathBuf| id(&place).map(|id| (place, id));
        Places {
            working: self,
            blocked: own.chain(self.blocked()).filter_map(there).collect(),
            own: there(self.home.clone()),
            only: None,
        }
    }

    /// What nobody gets to see, as the user decided it, or as it is at first.
    pub(super) fn blocked(&self) -> Vec<PathBuf> {
        let blocked = self.decisions().blocked.clone();
        blocked.unwrap_or_else(|| {
            let apps = APPS[usize::from(!cfg!(target_os = "macos"))];
            let usual = KEYS.iter().chain(apps).map(|one| expand(one));
            let logins = self.programs().flat_map(|agent| agent.secrets());
            usual.chain(logins).collect()
        })
    }

    /// All conversations with agents that are there.
    pub(super) fn all_work(&self) -> Result<Vec<Conversation>> {
        let all = Page {
            limit: 100_000,
            after: None,
            newest_first: true,
        };
        let here: Vec<_> = self.agents().iter().map(|about| about.id).collect();
        let all = self.store.conversations(&all)?.map(|all| all.data);
        let mut all = all.unwrap_or_default();
        all.retain(|one| {
            let agent = one.metadata.get("agent");
            agent.is_some_and(|id| here.contains(&id))
        });
        Ok(all)
    }

    /// The folders around this one where agents work. It can be one of them itself.
    fn work_around(&self, folder: &Path) -> Result<Vec<PathBuf>> {
        let all = self.all_work()?;
        // Finding out where a folder really is takes long. Many conversations share one, and those
        // with one of their own can't be around this folder, unless it's in there, or that's a link.
        let own = self.workspaces.folder().to_owned();
        let entries = fs::read_dir(&own).into_iter().flatten().flatten();
        let links = entries.filter(|one| one.file_type().is_ok_and(|kind| kind.is_symlink()));
        let links: HashSet<_> = links.map(|one| one.file_name()).collect();
        let real = own.canonicalize().ok();
        let inside = real.and_then(|own| folder.strip_prefix(own).ok()?.components().next());
        let may_be_around = |one: &PathBuf| {
            let name = one.file_name().filter(|_| one.parent() == Some(&own));
            name.is_none_or(|name| {
                let is_it = inside.is_some_and(|one| one.as_os_str().eq_ignore_ascii_case(name));
                is_it || links.contains(name)
            })
        };
        let mut work = HashSet::new();
        for one in all {
            work.extend(folders_of(&one, &own).filter(may_be_around));
        }
        let real = work.iter().filter_map(|one| one.canonicalize().ok());
        Ok(real.filter(|one| folder.starts_with(one)).collect())
    }

    /// Whether a file has instructions that an agent always keeps in mind.
    fn is_followed(&self, file: &Path) -> bool {
        self.sessions().values().any(|one| one.follows(file))
    }

    fn links(&self) -> MutexGuard<'_, Links> {
        self.links.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// No link leads anywhere after this. They belong to no client, so when one of them isn't let
    /// in anymore, all links go, and the others ask for new ones.
    pub fn forget_links(&self) {
        self.links().clear();
    }
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    #[test]
    fn a_key_never_opens_everything_the_user_has() {
        let s = scenario();
        let home = &s["owner.home"];
        let project = s.fill("{owner.home}/{folders.project}");
        let site = s.fill("{owner.home}/{folders.project}/{folders.site}");
        let around = |file: &str, folders: &[&str]| {
            let folders = folders.iter().map(PathBuf::from).collect();
            Linked::around(Path::new(file), folders, Some(Path::new(home)))
        };
        let folder = |path: &str| Linked::Folder(path.into());
        let file = |path: &str| Linked::File(path.into());

        // A page can use what's next to it, and what's above it where an agent works.
        let page = format!("{site}/index.html");
        assert_eq!(around(&page, &[]), folder(&site));
        assert_eq!(around(&page, &[&project]), folder(&project));
        // The smallest of them is enough.
        assert_eq!(around(&page, &[&project, &site]), folder(&site));
        // An agent works in the home folder, or the user shares it. That isn't for a page.
        assert_eq!(around(&page, &[home]), folder(&site));
        assert_eq!(around(&page, &["/"]), folder(&site));

        // Right in the home folder or above it, there's no folder that's small enough.
        let at_home = s.fill("{owner.home}/{files.page}");
        for one in [
            &at_home,
            &s.fill("/Users/{files.page}"),
            &s.fill("/{files.page}"),
        ] {
            assert_eq!(around(one, &[]), file(one));
            assert_eq!(around(one, &[home, "/"]), file(one));
        }
        // Elsewhere, it's the folder as before.
        assert_eq!(
            around(&s.fill("/tmp/try/{files.page}"), &[]),
            folder("/tmp/try")
        );

        assert_eq!(folder(&project).folder(), Path::new(&project));
        assert_eq!(file(&at_home).folder(), Path::new(home));
    }
}
