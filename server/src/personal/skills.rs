//! Skills: folders with a `SKILL.md`, as in <https://agentskills.io/specification>. The agent only
//! knows what each is for until it opens it. Only the user sees, and gets back, what's put away.

mod bundle;

use std::{
    collections::BTreeMap,
    fs, io,
    path::{Path, PathBuf},
    sync::PoisonError,
    time::UNIX_EPOCH,
};

use anyhow::{Context, Error, Result};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tracing::warn;

use super::{Personal, clock::Automation, files::USER};
use crate::{
    config::save,
    objects::{Invalid, now},
    random::random_hex,
};
pub use bundle::{Bundle, LARGEST as LARGEST_BUNDLE};

/// What every skill begins with.
const FILE: &str = "SKILL.md";

/// Where they go when they're put away, in a folder that says when that was, such as `tea~1766703600`.
/// The agent never sees what begins with a dot.
const AWAY: &str = ".archive";

/// More skills than this would only distract it.
const MOST: usize = 100;

/// How many letters of a file it reads, and how many of what a skill is for.
const LONGEST: usize = 50_000;
const ABOUT: usize = 600;

/// No file that someone wrote is larger than this many bytes.
const LARGEST: u64 = 4 << 20;

/// How many folders can be in one another in all that belongs to a skill, and in what the agent
/// hears of it.
const DEEPEST: usize = 16;
const NEAREST: usize = 3;

#[derive(Default)]
pub struct Skill {
    /// The name of its folder.
    pub name: String,
    /// What it's for.
    pub about: String,
    /// What can come after its name in a message.
    pub hint: String,
    /// The agent may decide to use it.
    pub for_agent: bool,
    /// The user can ask for it by name.
    pub for_user: bool,
}

/// What happened with each of them, by the path of its folder.
pub type Notes = BTreeMap<String, Note>;

#[derive(Clone, Debug, Default, Deserialize, Serialize)]
#[serde(default)]
pub struct Note {
    /// The agent wrote it. If nobody noted that, it's the user's.
    by_agent: bool,
    uses: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    used_at: Option<i64>,
}

impl Note {
    fn by_agent() -> Self {
        Self {
            by_agent: true,
            ..Self::default()
        }
    }
}

/// What the agent wants to write down. `text` is all of it, or takes the place of the part `old`.
/// What it doesn't say stays as it is.
#[derive(Default)]
pub struct Edit<'a> {
    pub about: Option<&'a str>,
    pub old: Option<&'a str>,
    pub text: Option<&'a str>,
}

/// All skills in a folder, by name.
pub fn all(folder: &Path) -> Vec<Skill> {
    let mut names = names(folder);
    names.sort_unstable();
    let skills = names.into_iter().filter_map(|name| skill(folder, &name));
    skills.take(MOST).collect()
}

/// What's in a folder, but nothing that's hidden.
fn names(folder: &Path) -> Vec<String> {
    let entries = fs::read_dir(folder).into_iter().flatten().flatten();
    let names = entries.filter_map(|entry| entry.file_name().into_string().ok());
    names.filter(|name| !name.starts_with('.')).collect()
}

fn skill(folder: &Path, name: &str) -> Option<Skill> {
    let text = read(&folder.join(name).join(FILE)).ok()?;
    let (settings, _) = split(&text);
    let about = value(&settings, "description");
    Some(Skill {
        name: name.into(),
        about: about.chars().take(ABOUT).collect(),
        hint: value(&settings, "argument-hint"),
        for_agent: value(&settings, "disable-model-invocation") != "true",
        for_user: value(&settings, "user-invocable") != "false"
            && !name.contains(char::is_whitespace),
    })
}

/// Whether there's such a skill. If not, that's what the agent hears.
pub fn find(folder: &Path, name: &str) -> Result<Skill, String> {
    let skill = all(folder).into_iter().find(|skill| skill.name == name);
    skill.ok_or_else(|| format!("There's no skill called '{name}'."))
}

/// The text of a skill, or of another file that comes with it.
fn open(folder: &Path, name: &str, file: Option<&str>) -> Result<String, String> {
    let skill = find(folder, name)?;
    let file = file.unwrap_or(FILE);
    let missing = |_: io::Error| format!("This skill has no file '{file}' that you can read.");
    // The skill can be a link to another place. What's in it has to stay there.
    let home = folder.join(&skill.name).canonicalize().map_err(missing)?;
    let path = home.join(file).canonicalize().map_err(missing)?;
    if !path.starts_with(&home) {
        return Err(missing(io::ErrorKind::PermissionDenied.into()));
    }
    let mut text = read(&path).map_err(missing)?;
    if file == FILE {
        text = split(&text).1.trim().to_owned();
        if text.contains("$ARGUMENTS") {
            text.insert_str(
                0,
                "(`$ARGUMENTS` is what the user wrote after the skill's name.)\n\n",
            );
        }
        let others = others(&home).into_iter();
        let others: Vec<_> = others.map(|file| format!("`{file}`")).collect();
        if !others.is_empty() {
            text.push_str("\n\n(Other files of this skill that you can open: ");
            text.push_str(&others.join(", "));
            text.push_str(".)");
        }
    }
    Ok(cut(text))
}

/// As much of a text as it reads.
fn cut(mut text: String) -> String {
    if let Some((end, _)) = text.char_indices().nth(LONGEST) {
        text.truncate(end);
        text.push_str("… (cut)");
    }
    text
}

/// The file of a skill with this name, how it is now, and how it would be after this. What else is
/// set in it stays.
pub fn draft(folder: &Path, name: &str, edit: &Edit) -> Result<(PathBuf, String, String), String> {
    let is_plain = |letter: char| matches!(letter, 'a'..='z' | '0'..='9' | '-');
    let is_name = (1..=64).contains(&name.len()) && name.chars().all(is_plain);
    if !is_name || name.starts_with('-') || name.ends_with('-') {
        let rule = "A skill's name has up to 64 small letters, digits, and hyphens.";
        return Err(rule.into());
    }
    let path = folder.join(name).join(FILE);
    let old = match read(&path) {
        Err(error) if error.kind() != io::ErrorKind::NotFound => {
            return Err(format!("This skill can't be read: {error}."));
        }
        old => old.unwrap_or_default(),
    };
    let is_new = old.is_empty();
    if is_new && all(folder).len() >= MOST {
        return Err(format!("There's only room for {MOST} skills."));
    }
    let (settings, body) = split(&old);
    let is = |one: &str, name: &str| one.split(':').next() == Some(name);
    let about = match edit.about {
        Some(about) if about.chars().count() > ABOUT => {
            return Err(format!("A description has up to {ABOUT} letters."));
        }
        Some(about) => format!("description: {}", Value::from(about)),
        None => {
            let known = settings.iter().find(|one| is(one, "description"));
            known.ok_or("'description' is missing.")?.trim_end().into()
        }
    };
    let text = match (edit.old, edit.text) {
        (Some(_), _) if is_new => return Err(format!("There's no skill called '{name}'.")),
        (Some(part), text) => changed(body, part, text.unwrap_or_default())?,
        (None, Some(text)) => text.into(),
        (None, None) if is_new || edit.about.is_none() => return Err("'text' is missing.".into()),
        (None, None) => body.into(),
    };
    if text.chars().count() > LONGEST {
        return Err(format!("A skill has up to {LONGEST} letters."));
    }
    let others = settings.iter();
    let others = others.filter(|one| !is(one, "name") && !is(one, "description"));
    let others: String = others.map(|one| format!("{}\n", one.trim_end())).collect();
    let new = format!(
        "---\nname: {name}\n{about}\n{others}---\n\n{}\n",
        text.trim()
    );
    Ok((path, old, new))
}

/// A text with something else in the place of a part, or without that part. If nothing else was in
/// its lines but what a list begins them with, they go too.
fn changed(text: &str, part: &str, new: &str) -> Result<String, String> {
    let mut places = text.match_indices(part);
    let (Some((mut start, _)), None) = (places.next(), places.next()) else {
        let wrong = "`old` isn't there exactly once. Open the skill to see what's there now.";
        return Err(wrong.into());
    };
    let mut end = start + part.len();
    if new.is_empty() {
        let first = text[..start].rfind('\n').map_or(0, |at| at + 1);
        let last = text[end..].find('\n').map_or(text.len(), |at| end + at + 1);
        let lead = text[first..start].trim();
        let number = lead.strip_suffix(['.', ')']).map(str::parse::<u32>);
        let is_bare = matches!(lead, "" | "-" | "*" | "+") || matches!(number, Some(Ok(_)));
        if is_bare && text[end..last].trim().is_empty() {
            (start, end) = (first, last);
        }
    }
    let rest = format!("{}{new}{}", &text[..start], &text[end..]);
    match rest.trim().is_empty() {
        true => Err("Nothing would be left of this skill. To be rid of it, remove it.".into()),
        false => Ok(rest),
    }
}

fn write(path: &Path, text: &str) -> io::Result<()> {
    if let Some(folder) = path.parent() {
        fs::create_dir_all(folder)?;
    }
    fs::write(path, text)
}

fn read(path: &Path) -> io::Result<String> {
    if fs::metadata(path)?.len() > LARGEST {
        return Err(io::ErrorKind::FileTooLarge.into());
    }
    fs::read_to_string(path)
}

/// Put a skill into its place, by way of a folder that nobody sees. Returns its name.
fn take_in(folder: &Path, bundle: &Bundle, new: &Path) -> Result<String> {
    let wrong = |message: String| Error::from(Invalid::new("files", message));
    if all(folder).len() >= MOST {
        return Err(wrong(format!("There's only room for {MOST} skills.")));
    }
    bundle.write(new)?;
    let text = read(&new.join(FILE));
    let text = text.map_err(|error| wrong(format!("{FILE} can't be read: {error}.")))?;
    let name = bundle.name.clone();
    let name = name.unwrap_or_else(|| value(&split(&text).0, "name"));
    let is_odd = |letter: char| letter == '/' || letter.is_control();
    if !(1..=64).contains(&name.chars().count()) || name.starts_with('.') || name.contains(is_odd) {
        let rule =
            "Put the files into a folder that's called like the skill, with up to 64 letters.";
        return Err(wrong(rule.into()));
    }
    let home = folder.join(&name);
    if home.symlink_metadata().is_ok() {
        let message = format!("There's a skill called '{name}' already. Put that one away first.");
        return Err(wrong(message));
    }
    fs::rename(new, home)?;
    Ok(name)
}

/// Put a skill away. Returns what its folder there is called.
fn put_away(folder: &Path, name: &str, now: i64) -> io::Result<String> {
    let away = folder.join(AWAY);
    fs::create_dir_all(&away)?;
    let (mut at, mut id) = (now, format!("{name}~{now}"));
    while away.join(&id).symlink_metadata().is_ok() {
        at += 1;
        id = format!("{name}~{at}");
    }
    fs::rename(folder.join(name), away.join(&id))?;
    Ok(id)
}

/// What was put away, the last of them at the end: when that was, the name of the skill, and what
/// its folder there is called.
fn away(folder: &Path) -> Vec<(i64, String, String)> {
    let found = names(&folder.join(AWAY)).into_iter().filter_map(|id| {
        let (name, at) = id.rsplit_once('~')?;
        Some((at.parse().ok()?, name.to_owned(), id))
    });
    let mut found: Vec<_> = found.collect();
    found.sort_unstable();
    found
}

/// Since when a skill is there, as far as its file tells. In Unix time.
fn created_at(home: &Path) -> Option<i64> {
    let about = fs::metadata(home.join(FILE)).ok()?;
    let time = about.created().or_else(|_| about.modified()).ok()?;
    let time = time.duration_since(UNIX_EPOCH).ok()?;
    i64::try_from(time.as_secs()).ok()
}

/// Whether a text names a skill, also with spaces in place of its hyphens.
fn names_it(text: &str, name: &str) -> bool {
    let [text, name] = [text, name].map(|text| text.to_lowercase().replace('-', " "));
    let is_letter = |letter: char| letter.is_ascii_alphanumeric();
    text.match_indices(&name).any(|(at, _)| {
        !text[..at].ends_with(is_letter) && !text[at + name.len()..].starts_with(is_letter)
    })
}

/// The other files in the folder of a skill.
fn others(home: &Path) -> Vec<String> {
    let mut others = files(home, NEAREST);
    others.retain(|path| path != FILE);
    others.truncate(MOST);
    others
}

/// All files in the folder of a skill, but nothing that's hidden, and not deeper than this.
fn files(home: &Path, deepest: usize) -> Vec<String> {
    let mut found = Vec::new();
    let mut folders = vec![(home.to_owned(), 0)];
    while let Some((folder, depth)) = folders.pop() {
        for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
            let (path, name) = (entry.path(), entry.file_name());
            if name.to_string_lossy().starts_with('.') || found.len() > bundle::MOST {
                continue;
            }
            if entry.file_type().is_ok_and(|kind| kind.is_dir()) {
                if depth < deepest {
                    folders.push((path, depth + 1));
                }
            } else if let Ok(path) = path.strip_prefix(home) {
                found.push(path.display().to_string());
            }
        }
    }
    found.sort_unstable();
    found
}

/// The settings at the top of a file, one by one with all of their lines, and the text below them.
fn split(text: &str) -> (Vec<&str>, &str) {
    let mut lines = text.split_inclusive('\n');
    if lines.next().is_none_or(|line| line.trim_end() != "---") {
        return (Vec::new(), text);
    }
    let start = text.find('\n').map_or(text.len(), |end| end + 1);
    let (mut settings, mut begins, mut place) = (Vec::new(), start, start);
    for line in lines {
        let is_end = line.trim_end() == "---";
        let is_new = !line.starts_with([' ', '\t', '\n', '\r', '#']);
        if (is_end || is_new) && place > begins {
            settings.push(&text[begins..place]);
            begins = place;
        }
        place += line.len();
        if is_end {
            return (settings, &text[place..]);
        }
    }
    (Vec::new(), text)
}

/// What a setting says, in one line. It's YAML, but nobody needs more of that than a text.
fn value(settings: &[&str], name: &str) -> String {
    let find = |one: &&str| one.strip_prefix(name)?.strip_prefix(':').map(str::to_owned);
    let found = settings.iter().find_map(find).unwrap_or_default();
    let mut words: Vec<_> = found.split_whitespace().collect();
    if words
        .first()
        .is_some_and(|word| word.starts_with(['>', '|']) && word.len() < 4)
    {
        words.remove(0);
    }
    let text = words.join(" ");
    let quoted = text
        .strip_prefix('\'')
        .and_then(|text| text.strip_suffix('\''));
    match quoted {
        Some(text) => text.replace("''", "'"),
        None => serde_json::from_str(&text).unwrap_or(text),
    }
}

impl Personal {
    /// Read a skill, to do something that way.
    pub fn use_skill(&self, name: &str, file: Option<&str>) -> Result<String, String> {
        let text = open(&self.files.skills(), name, file)?;
        // What comes with it is a part of the same use.
        if file.is_none_or(|file| file == FILE) {
            let noted = self.change_skills(|_, notes| {
                let note = notes.entry(name.into()).or_default();
                note.uses += 1;
                note.used_at = Some(now());
                Ok(())
            });
            if let Err(error) = noted {
                warn!("can't note that a skill was used: {error:#}");
            }
        }
        Ok(text)
    }

    /// The agent makes a skill, or changes one. Returns whether it's new.
    pub fn write_skill(&self, name: &str, edit: &Edit) -> Result<bool> {
        let is_new = self.change_skills(|folder, notes| {
            let (path, old, new) = draft(folder, name, edit).map_err(Error::msg)?;
            write(&path, &new)?;
            let is_new = old.is_empty();
            if is_new {
                notes.insert(name.into(), Note::by_agent());
            }
            Ok(is_new)
        });
        self.has_changed();
        is_new
    }

    /// Take in a skill that the user brings. Returns its name.
    pub fn add_skill(&self, bundle: &Bundle) -> Result<String> {
        let name = self.change_skills(|folder, _| {
            // It's complete before the agent sees it.
            let new = folder.join(format!(".new-{}", random_hex::<6>()));
            let name = take_in(folder, bundle, &new);
            if name.is_err() {
                let _ = fs::remove_dir_all(&new);
            }
            name
        })?;
        self.has_changed();
        Ok(name)
    }

    /// All files of a skill in a zip. `None` if there is no such skill.
    pub fn pack_skill(&self, id: &str) -> Result<Option<Vec<u8>>> {
        let Some(shown) = self.show_skill(id)? else {
            return Ok(None);
        };
        let home = self.home_of(id, !shown["put_away_at"].is_null());
        let Ok(home) = home.canonicalize() else {
            return Ok(None);
        };
        let name = shown["name"].as_str().unwrap_or(id);
        bundle::pack(name, &home, &files(&home, DEEPEST)).map(Some)
    }

    /// Its skills, or those that were put away, from old to new. What they say is left out.
    pub fn list_skills(&self, are_away: bool) -> Result<Vec<Value>> {
        let (folder, notes) = (self.files.skills(), self.kept_skills.load()?);
        let plans = self.plans()?.automations;
        let show = |id: String, skill: Skill, place: PathBuf, put_away_at: Option<i64>| {
            let note = notes.get(&*place.to_string_lossy());
            let note = note.cloned().unwrap_or_default();
            json!({
                "id": id,
                "object": "skill",
                "created_at": created_at(&folder.join(place)),
                "name": skill.name,
                "description": skill.about,
                "written_by": if note.by_agent { "agent" } else { "user" },
                "uses": note.uses,
                "used_at": note.used_at,
                "put_away_at": put_away_at,
                "automations": with(&plans, &skill.name).map(|one| &one.id).collect::<Vec<_>>(),
            })
        };
        if are_away {
            let away = away(&folder).into_iter().map(|(at, name, id)| {
                let place = Path::new(AWAY).join(&id);
                // It can also be a link that leads nowhere from there.
                let known = skill(&folder.join(AWAY), &id).unwrap_or_default();
                show(id, Skill { name, ..known }, place, Some(at))
            });
            return Ok(away.collect());
        }
        let here = all(&folder).into_iter().map(|skill| {
            let name = skill.name.clone();
            show(name.clone(), skill, name.into(), None)
        });
        let mut here: Vec<_> = here.collect();
        here.sort_by_key(|one| one["created_at"].as_i64());
        Ok(here)
    }

    /// One of them, with what it says, and the names of its other files.
    pub fn show_skill(&self, id: &str) -> Result<Option<Value>> {
        for are_away in [false, true] {
            let mut found = self.list_skills(are_away)?.into_iter();
            if let Some(mut shown) = found.find(|one| one["id"] == id) {
                let home = self.home_of(id, are_away);
                let text = read(&home.join(FILE)).unwrap_or_default();
                shown["text"] = json!(cut(split(&text).1.trim().into()));
                shown["files"] = json!(others(&home));
                shown["path"] = json!(home.to_string_lossy());
                return Ok(Some(shown));
            }
        }
        Ok(None)
    }

    fn home_of(&self, id: &str, is_away: bool) -> PathBuf {
        let folder = self.files.skills();
        match is_away {
            true => folder.join(AWAY).join(id),
            false => folder.join(id),
        }
    }

    /// Put a skill away. Returns the ID that it has there, or `None` if there is no such skill.
    pub fn put_skill_away(&self, name: &str) -> Result<Option<String>> {
        let id = self.change_skills(|folder, notes| {
            if find(folder, name).is_err() {
                return Ok(None);
            }
            let id = put_away(folder, name, now())?;
            if let Some(note) = notes.remove(name) {
                notes.insert(format!("{AWAY}/{id}"), note);
            }
            Ok(Some(id))
        })?;
        self.has_changed();
        Ok(id)
    }

    /// Bring back what was put away. Returns its name, or `None` if there is no such thing.
    pub fn bring_skill_back(&self, id: &str) -> Result<Option<String>> {
        let name = self.change_skills(|folder, notes| {
            let found = away(folder).into_iter().find(|(.., one)| one == id);
            let Some((_, name, _)) = found else {
                return Ok(None);
            };
            let path = folder.join(&name);
            if path.symlink_metadata().is_ok() {
                let message = format!("There's another skill called '{name}' by now.");
                return Err(Invalid::new("put_away", message).into());
            }
            fs::rename(folder.join(AWAY).join(id), path)?;
            if let Some(note) = notes.remove(&format!("{AWAY}/{id}")) {
                notes.insert(name.clone(), note);
            }
            Ok(Some(name))
        })?;
        self.has_changed();
        Ok(name)
    }

    /// Delete a skill that was put away. `false` if there is no such thing.
    pub fn delete_skill(&self, id: &str) -> Result<bool> {
        self.change_skills(|folder, notes| {
            if !away(folder).iter().any(|(.., one)| one == id) {
                if find(folder, id).is_ok() {
                    let message = "Put this skill away before you delete it.";
                    return Err(Invalid::new("skill", message).into());
                }
                return Ok(false);
            }
            // Of a link, only the link goes.
            fs::remove_dir_all(folder.join(AWAY).join(id))?;
            notes.remove(&format!("{AWAY}/{id}"));
            Ok(true)
        })
    }

    /// What the user should know before a skill goes.
    pub fn needs_skill(&self, name: &str) -> Option<String> {
        let plans = self.plans().unwrap_or_default().automations;
        let titles: Vec<_> = with(&plans, name)
            .map(|one| format!("“{}”", one.title))
            .collect();
        let what = if titles.len() == 1 { "plan" } else { "plans" };
        (!titles.is_empty()).then(|| format!("Used in the {what} {}.", titles.join(", ")))
    }

    /// Whether one of its notes says this, or one of its skills, also of those that are put away.
    pub fn has_noted(&self, is_it: impl Fn(&str) -> bool) -> bool {
        let skills = self.files.skills();
        let of_skills = [skills.join(AWAY), skills.clone()];
        let mut left = vec![self.files.path(USER), self.files.folder.clone(), skills];
        while let Some(path) = left.pop() {
            let Ok(inside) = fs::read_dir(&path) else {
                if read(&path).is_ok_and(|text| is_it(&text)) {
                    return true;
                }
                continue;
            };
            // A skill can be a link to another place. Any other link could lead back to where it is.
            let is_of_skills = of_skills.contains(&path);
            let inside = inside.flatten().map(|one| one.path());
            left.extend(inside.filter(|one| is_of_skills || !one.is_symlink() || one.is_file()));
        }
        false
    }

    /// Change something about the skills, and what's noted about them. Of those that someone deleted
    /// by hand, nothing is kept.
    fn change_skills<R>(&self, change: impl FnOnce(&Path, &mut Notes) -> Result<R>) -> Result<R> {
        let one_at_a_time = self.writing.lock().unwrap_or_else(PoisonError::into_inner);
        let (folder, mut notes) = (self.files.skills(), self.kept_skills.load()?);
        notes.retain(|place, _| folder.join(place).symlink_metadata().is_ok());
        let result = change(&folder, &mut notes)?;
        save(self.kept_skills.path(), &notes).context("can't note what happened with a skill")?;
        drop(one_at_a_time);
        Ok(result)
    }
}

/// The plans that name a skill.
fn with<'a>(plans: &'a [Automation], name: &str) -> impl Iterator<Item = &'a Automation> {
    plans.iter().filter(move |one| names_it(&one.task, name))
}

#[cfg(test)]
mod tests {
    use std::os::unix::fs::symlink;

    use scenarios::scenario;

    use super::*;

    #[test]
    fn settings_can_be_written_in_many_ways() {
        let text = "---\nname: tea\ndescription: >-\n  Make tea.\n\n  Not coffee.\nargument-hint: \"[kind: \\\"green\\\"]\"\n\
                    title: 'It''s tea'\n---\n\n# Tea\n";
        let (settings, rest) = split(text);
        assert_eq!(settings.len(), 4, "{settings:?}");
        assert_eq!(value(&settings, "description"), "Make tea. Not coffee.");
        assert_eq!(value(&settings, "argument-hint"), "[kind: \"green\"]");
        assert_eq!(value(&settings, "title"), "It's tea");
        assert_eq!(value(&settings, "arg"), "");
        assert_eq!(rest.trim(), "# Tea");

        for text in ["# Tea\n", "---\nname: tea\n", "", "---"] {
            assert_eq!(split(text), (Vec::new(), text));
        }
    }

    #[test]
    fn a_skill_stays_in_its_folder() {
        let dir = tempfile::tempdir().unwrap();
        let folder = dir.path().join("skills");
        let s = scenario();
        let (name, about, first, more) = (
            &s["skill.name"],
            &s["skill.about"],
            &s["skill.first"],
            &s["skill.more"],
        );
        let edit = |about, text| Edit {
            about: Some(about),
            text: Some(text),
            old: None,
        };
        let (path, old, new) = draft(&folder, name, &edit(about, first)).unwrap();
        assert_eq!(old, "");
        write(&path, &new).unwrap();
        fs::write(folder.join(name).join(more), "Green.").unwrap();
        fs::write(dir.path().join("secret"), "Coffee.").unwrap();
        let link = &s["files.note"];
        symlink(dir.path().join("secret"), folder.join(name).join(link)).unwrap();

        let skills = all(&folder);
        assert_eq!(skills.len(), 1);
        assert_eq!(skills[0].about, *about);
        let text = open(&folder, name, None).unwrap();
        assert!(text.starts_with(first) && text.contains(&format!("`{more}`")));
        assert_eq!(open(&folder, name, Some(more)).unwrap(), "Green.");
        let gone = &s["agent.topic"];
        for file in ["../../secret", link, "/etc/hosts", gone, "..", ""] {
            assert!(open(&folder, name, Some(file)).is_err(), "{file}");
        }
        for name in ["..", &format!("{name}/.."), "", "."] {
            assert!(open(&folder, name, None).is_err(), "{name}");
            assert!(draft(&folder, name, &edit(about, first)).is_err(), "{name}");
        }
    }

    #[test]
    fn a_new_text_leaves_the_other_settings() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("tea").join(FILE);
        let old = "---\nname: tea\ndescription: |\n  Old.\nmetadata:\n  by: me\n---\nOld.\n";
        write(&path, old).unwrap();
        let new = |edit: Edit| draft(dir.path(), "tea", &edit).unwrap().2;
        let (about, text) = (Some("New."), Some("New."));
        let expected = "---\nname: tea\ndescription: \"New.\"\nmetadata:\n  by: me\n---\n\nNew.\n";
        let old = None;
        assert_eq!(new(Edit { about, old, text }), expected);

        // What isn't said stays too.
        let expected = "---\nname: tea\ndescription: |\n  Old.\nmetadata:\n  by: me\n---\n\nNew.\n";
        let about = None;
        assert_eq!(new(Edit { about, old, text }), expected);
        let expected = "---\nname: tea\ndescription: \"New.\"\nmetadata:\n  by: me\n---\n\nOld.\n";
        let (about, text) = (Some("New."), None);
        assert_eq!(new(Edit { about, old, text }), expected);
    }

    #[test]
    fn a_part_of_the_text_can_change() {
        let steps = "Before.\n\n1. Boil it.\n2. Pour it.\n\n- Wait.\n- Drink it.\n";
        for (part, new, expected) in [
            ("Boil", "Heat", steps.replace("Boil", "Heat")),
            (
                "- Wait.",
                "- Wait.\n- Stir.",
                steps.replace("- Wait.", "- Wait.\n- Stir."),
            ),
            // A line with nothing left goes, with what a list begins it with.
            ("Pour it.", "", steps.replace("2. Pour it.\n", "")),
            ("- Wait.", "", steps.replace("- Wait.\n", "")),
            ("Drink it.", "", steps.replace("- Drink it.\n", "")),
            (
                "Boil it.\n2. Pour it.",
                "",
                steps.replace("1. Boil it.\n2. Pour it.\n", ""),
            ),
            // There's something else in it.
            ("Drink", "", steps.replace("Drink", "")),
        ] {
            assert_eq!(changed(steps, part, new).unwrap(), expected, "{part}");
        }
        // It has to be there, and only once, and something has to be left.
        for part in ["it.", "Coffee", "", steps] {
            assert!(changed(steps, part, "").is_err(), "{part}");
        }

        // A new skill has to say what it's for, and what to do.
        let dir = tempfile::tempdir().unwrap();
        let (about, text) = (Some("Tea."), Some(steps));
        let new = |about, old, text| draft(dir.path(), "tea", &Edit { about, old, text });
        assert!(new(None, None, text).is_err());
        assert!(new(about, None, None).is_err());
        assert!(new(about, Some("Boil"), text).is_err());
        let [longer, longest] = [ABOUT, LONGEST].map(|most| "a".repeat(most + 1));
        assert!(new(Some(&longer), None, text).is_err());
        assert!(new(about, None, Some(&longest)).is_err());
        assert!(new(about, None, text).is_ok());
    }

    #[test]
    fn a_skill_can_be_put_away() {
        let dir = tempfile::tempdir().unwrap();
        let folder = dir.path().join("skills");
        let add = |name: &str, about: &str| {
            let text = format!("---\ndescription: {about}\n---\n");
            write(&folder.join(name).join(FILE), &text).unwrap();
        };
        assert!(away(&folder).is_empty());
        // Another one with the same name can follow, even in the same second.
        for about in ["First.", "Second."] {
            add("tea", about);
            put_away(&folder, "tea", 1_000).unwrap();
        }
        add("cake~1", "Cake.");
        put_away(&folder, "cake~1", 2_000).unwrap();
        assert!(all(&folder).is_empty());
        let found = away(&folder);
        let found: Vec<_> = found
            .iter()
            .map(|(at, name, id)| (*at, &**name, &**id))
            .collect();
        let expected = [
            (1_000, "tea", "tea~1000"),
            (1_001, "tea", "tea~1001"),
            (2_000, "cake~1", "cake~1~2000"),
        ];
        assert_eq!(found, expected);
        let about = |id| skill(&folder.join(AWAY), id).unwrap().about;
        assert_eq!(
            (about("tea~1000"), about("tea~1001")),
            ("First.".into(), "Second.".into())
        );
        // What someone else put there stays there.
        fs::create_dir_all(folder.join(AWAY).join("mine")).unwrap();
        assert_eq!(away(&folder).len(), 3);
    }

    #[test]
    fn a_plan_can_need_a_skill() {
        for task in [
            "Do it with `weekly-report`.",
            "weekly-report",
            "Write the Weekly report!",
            // Letters of a script that has no spaces between words stand right beside it.
            "\u{4e00}weekly-report\u{4e00}",
        ] {
            assert!(names_it(task, "weekly-report"), "{task}");
        }
        for task in [
            "Write the weekly reports.",
            "biweekly-report",
            "Report weekly.",
            "",
        ] {
            assert!(!names_it(task, "weekly-report"), "{task}");
        }
        assert!(names_it("Make tea.", "tea") && !names_it("Ask the team.", "tea"));
    }
}
