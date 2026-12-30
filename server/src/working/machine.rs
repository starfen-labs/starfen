//! What the user decided about the agents on this computer: which there are, who takes work, the
//! shared folder, what's blocked, and the time zone. In `machine.json`, read when Starfen starts.

use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
};

use anyhow::Result;
use jiff::tz::TimeZone;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::{
    agent::{About, Permissions},
    expand,
};
use crate::{
    config::{load, patched},
    objects::{Invalid, Metadata, choose_zone, zone_called},
};

/// How much given work the user can allow at the same time.
const MOST: usize = 10;

/// The most days that a folder can wait for someone to use it.
const LONGEST: u32 = 365;

/// How deep to look for a folder by its name, and in how many folders at each depth.
const DEPTH: usize = 3;
const WIDTH: usize = 3_000;

/// Folders that nobody means, and with far too much in them.
const CLUTTER: [&str; 3] = ["node_modules", "target", "Library"];

#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(default)]
pub struct Machine {
    /// By the IDs of the agents.
    pub agents: BTreeMap<String, Rules>,
    /// The folders of the user that given work can go into, with all that's inside. Other work only
    /// gets new ones.
    pub folders: Vec<PathBuf>,
    /// How much given work can go on at the same time.
    pub at_once: usize,
    /// When the folders go to the Trash that conversations got from Starfen.
    pub workspaces: Tidy,
    /// The folder that the user shares. Clients can change everything in it.
    pub shared: Option<PathBuf>,
    /// What clients can't get to in any way, with all that's inside. `None` is what Starfen blocks by
    /// itself.
    pub blocked: Option<Vec<PathBuf>>,
    /// The user's time zone, such as `Asia/Taipei`. Without that, it's this computer's own.
    pub time_zone: Option<String>,
}

/// Whether what nobody uses goes by itself, and after how many days.
#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(default)]
pub struct Tidy {
    pub on: bool,
    pub keep_days: u32,
}

/// What the user decided about one agent.
#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(default)]
pub struct Rules {
    /// Whether anyone can use it.
    pub on: bool,
    /// Whether it takes work from other agents. It does, until the user says otherwise.
    pub led: bool,
    /// What it may do without asking the user when it has such work.
    pub permissions: Permissions,
    /// The model that everything new with it begins with, and how much it should think. `None`
    /// leaves that to the agent.
    pub model: Option<String>,
    pub effort: Option<String>,
}

impl Default for Machine {
    fn default() -> Self {
        Self {
            agents: BTreeMap::new(),
            folders: Vec::new(),
            at_once: 3,
            workspaces: Tidy::default(),
            shared: None,
            blocked: None,
            time_zone: None,
        }
    }
}

impl Default for Tidy {
    fn default() -> Self {
        Self {
            on: true,
            keep_days: 30,
        }
    }
}

impl Default for Rules {
    fn default() -> Self {
        Self {
            on: true,
            led: true,
            permissions: Permissions::default(),
            model: None,
            effort: None,
        }
    }
}

impl Machine {
    pub fn rules(&self, agent: &str) -> Rules {
        self.agents.get(agent).cloned().unwrap_or_default()
    }

    /// Something new with an agent begins with the model that the user chose for it, and thinks as
    /// much as they chose. What's in the metadata by then counts more.
    pub fn begin(&self, metadata: &mut Metadata) {
        let is_new = metadata.get("session").is_none() && metadata.get("model").is_none();
        let Some(agent) = metadata.get("agent").filter(|_| is_new) else {
            return;
        };
        let Rules { model, effort, .. } = self.rules(agent);
        metadata.set("model", model);
        if metadata.get("effort").is_none() {
            metadata.set("effort", effort);
        }
    }

    /// Change only what's in `patch`, as in RFC 7396. `agents` are those that Starfen can run.
    pub fn patch(&self, patch: Value, agents: &[&About]) -> Result<Self, Invalid> {
        let invalid = |message: String| Invalid::new("machine", message);
        let mut new: Self = patched(self, patch).map_err(|error| invalid(format!("{error}.")))?;
        for (id, rules) in &new.agents {
            let Some(about) = agents.iter().find(|about| about.id == id) else {
                // Another version of Starfen may know this one.
                if self.agents.contains_key(id) {
                    continue;
                }
                return Err(invalid(format!(
                    "Starfen can't run an agent called '{id}'."
                )));
            };
            let modes = about.permissions;
            if !modes.iter().any(|mode| mode.id == rules.permissions) {
                let modes: Vec<_> = modes.iter().map(|mode| mode.id.id()).collect();
                let modes = modes.join(", ");
                return Err(invalid(format!(
                    "The 'permissions' of {} are one of {modes}.",
                    about.name
                )));
            }
        }
        let mut folders = Vec::new();
        for folder in &new.folders {
            let place = whole(folder);
            check_folder(&place, self.folders.contains(&place))?;
            if !folders.contains(&place) {
                folders.push(place);
            }
        }
        new.folders = folders;
        if let Some(shared) = new.shared.take() {
            let place = whole(&shared);
            check_folder(&place, self.shared.as_ref() == Some(&place))?;
            new.shared = Some(place);
        }
        if let Some(blocked) = &mut new.blocked {
            let mut places = Vec::new();
            for place in blocked.iter().map(|one| whole(one)) {
                if !place.is_absolute() {
                    let place = place.display();
                    return Err(invalid(format!("'{place}' isn't a whole path.")));
                }
                if !places.contains(&place) {
                    places.push(place);
                }
            }
            *blocked = places;
        }
        if !(1..=MOST).contains(&new.at_once) {
            return Err(invalid(format!("'at_once' is a number from 1 to {MOST}.")));
        }
        if !(1..=LONGEST).contains(&new.workspaces.keep_days) {
            return Err(invalid(format!(
                "'keep_days' is a number from 1 to {LONGEST}."
            )));
        }
        if let Some(name) = &new.time_zone {
            let zone = zone_called(name)?;
            new.time_zone = zone.iana_name().map(str::to_owned);
        }
        Ok(new)
    }

    /// The time zone that the user chose, if they did.
    pub fn zone(&self) -> Option<TimeZone> {
        let name = self.time_zone.as_deref()?;
        zone_called(name).ok()
    }

    /// Whether given work can go into this folder without a word from the user. Neither path has
    /// links in it.
    pub fn is_open(&self, folder: &Path) -> bool {
        self.open().iter().any(|one| folder.starts_with(one))
    }

    /// The folders that the user opened, as far as they're there.
    fn open(&self) -> Vec<PathBuf> {
        let folders = self.folders.iter();
        folders.filter_map(|one| one.canonicalize().ok()).collect()
    }

    /// The folder that's meant. Its name is enough, because people say that and not where it is. It
    /// counts for what's in an open folder, and then for the `known` ones.
    pub fn find(&self, wanted: &str, known: &[PathBuf]) -> Result<PathBuf, Invalid> {
        let invalid = |message: String| Err(Invalid::new("folder", message));
        let path = expand(wanted);
        if path.is_absolute() {
            let place = path.canonicalize().ok().filter(|place| place.is_dir());
            return place.map_or_else(|| invalid(format!("There is no folder '{wanted}'.")), Ok);
        }
        let only = |found: &[&PathBuf]| match found {
            [] => None,
            [only] => Some(Ok((*only).clone())),
            several => Some(invalid(format!(
                "More than one folder is called that. Write the whole path: {}.",
                list(several)
            ))),
        };
        let open = self.open();
        let mut level = open.clone();
        for _ in 0..=DEPTH {
            level.sort();
            level.dedup();
            level.truncate(WIDTH);
            let found: Vec<_> = level.iter().filter(|one| is_called(one, wanted)).collect();
            if let Some(found) = only(&found) {
                return found;
            }
            level = level.iter().flat_map(|one| inside(one)).collect();
        }
        let found: Vec<_> = known.iter().filter(|one| is_called(one, wanted)).collect();
        if let Some(found) = only(&found) {
            return found;
        }
        let names = open.iter().flat_map(|one| inside(one));
        let names = names.filter_map(|one| Some(one.file_name()?.to_string_lossy().into_owned()));
        let names: Vec<_> = names.take(60).collect();
        let there = match names.is_empty() {
            true => String::new(),
            false => format!(
                " These are in {}: {}.",
                list(&self.folders),
                names.join(", ")
            ),
        };
        invalid(format!(
            "There is no folder '{wanted}' where work usually goes.{there} Its whole path works for \
             any other. Ask the user if you don't know that."
        ))
    }
}

/// Follow the time zone that the user chose, before anything else looks at the clock. `home` is the
/// folder that holds everything Starfen keeps.
pub fn follow_zone(home: &Path) -> Result<()> {
    let machine: Machine = load(&home.join(super::MACHINE))?;
    choose_zone(machine.zone());
    Ok(())
}

/// A path as it's meant, and without a slash at the end.
fn whole(path: &Path) -> PathBuf {
    expand(&path.to_string_lossy()).components().collect()
}

/// A folder has to be there. But one that the user chose before and that's gone by now is no reason
/// to refuse something else.
fn check_folder(folder: &Path, is_known: bool) -> Result<(), Invalid> {
    if is_known || (folder.is_absolute() && folder.is_dir()) {
        return Ok(());
    }
    let folder = folder.display();
    let message = format!("There is no folder '{folder}' on this computer.");
    Err(Invalid::new("machine", message))
}

/// Whether this is the name of a folder, or the end of its path.
fn is_called(folder: &Path, name: &str) -> bool {
    let name = name.trim_matches('/').to_lowercase();
    let path = folder.to_string_lossy().to_lowercase();
    path.strip_suffix(&*name)
        .is_some_and(|rest| rest.ends_with('/'))
}

/// The folders in a folder. Links don't count, because they could lead anywhere.
fn inside(folder: &Path) -> Vec<PathBuf> {
    let entries = fs::read_dir(folder).into_iter().flatten().flatten();
    let folders = entries.filter(|entry| {
        let name = entry.file_name().to_string_lossy().into_owned();
        let is_folder = entry.file_type().is_ok_and(|kind| kind.is_dir());
        is_folder && !name.starts_with('.') && !CLUTTER.contains(&&*name)
    });
    let mut folders: Vec<_> = folders.map(|entry| entry.path()).collect();
    folders.sort();
    folders
}

fn list(folders: &[impl AsRef<Path>]) -> String {
    let folders = folders.iter().map(|one| one.as_ref().display().to_string());
    folders.collect::<Vec<_>>().join(", ")
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn a_folder_is_found_by_its_name_but_only_where_work_can_go() {
        let dir = tempfile::tempdir().unwrap();
        let home = dir.path().canonicalize().unwrap();
        for folder in [
            "code/shop/web",
            "code/blog/web",
            "code/blog/.git",
            "private",
        ] {
            fs::create_dir_all(home.join(folder)).unwrap();
        }
        let none = Machine::default();
        assert!(none.find("shop", &[]).is_err());

        let machine = none.patch(json!({ "folders": [home.join("code/")] }), &[]);
        let machine = machine.unwrap();
        let shop = home.join("code/shop");
        for wanted in ["shop", "Shop", "code/shop/", &shop.to_string_lossy()] {
            let found = machine.find(wanted, &[]).unwrap();
            assert_eq!(found, shop, "{wanted}");
            assert!(machine.is_open(&found) && !none.is_open(&found));
        }
        let web = machine.find("shop/web", &[]).unwrap();
        assert_eq!(web, shop.join("web"));
        // Any other can be meant too, but the user has to decide about that.
        let private = home.join("private");
        for wanted in [private.clone(), home.join("code/../private")] {
            let found = machine.find(wanted.to_str().unwrap(), &[]).unwrap();
            assert_eq!(found, private);
            assert!(!machine.is_open(&found));
        }
        let known = [private.clone(), home.join("elsewhere/shop")];
        assert_eq!(machine.find("private", &known).unwrap(), private);
        assert_eq!(machine.find("shop", &known).unwrap(), shop);

        let why = machine.find("web", &[]).unwrap_err().message;
        assert!(why.contains("More than one"), "{why}");
        for unknown in ["private", "op", ".git"] {
            let why = machine.find(unknown, &[]).unwrap_err().message;
            assert!(why.contains("code: blog, shop."), "{why}");
        }
    }
}
