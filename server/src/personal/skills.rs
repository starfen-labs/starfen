//! Skills: folders with a `SKILL.md`, as in <https://agentskills.io/specification>. The agent
//! only knows what each one is for, until it opens it.

use std::{
    fs, io,
    path::{Path, PathBuf},
};

/// What every skill begins with.
const FILE: &str = "SKILL.md";

/// More skills than this would only distract it.
const MOST: usize = 100;

/// How many letters of a file it reads, and how many of what a skill is for.
const LONGEST: usize = 50_000;
const ABOUT: usize = 600;

/// No file that someone wrote is larger than this many bytes.
const LARGEST: u64 = 4 << 20;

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

/// All skills in a folder, by name.
pub fn all(folder: &Path) -> Vec<Skill> {
    let entries = fs::read_dir(folder).into_iter().flatten().flatten();
    let names = entries.filter_map(|entry| entry.file_name().into_string().ok());
    let mut names: Vec<_> = names.filter(|name| !name.starts_with('.')).collect();
    names.sort_unstable();
    let skills = names.into_iter().filter_map(|name| {
        let text = read(&folder.join(&name).join(FILE)).ok()?;
        let (settings, _) = split(&text);
        Some(Skill {
            about: value(&settings, "description")
                .chars()
                .take(ABOUT)
                .collect(),
            hint: value(&settings, "argument-hint"),
            for_agent: value(&settings, "disable-model-invocation") != "true",
            for_user: value(&settings, "user-invocable") != "false"
                && !name.contains(char::is_whitespace),
            name,
        })
    });
    skills.take(MOST).collect()
}

/// The text of a skill, or of another file that comes with it.
pub fn open(folder: &Path, name: &str, file: Option<&str>) -> Result<String, String> {
    let skill = all(folder).into_iter().find(|skill| skill.name == name);
    let skill = skill.ok_or_else(|| format!("There's no skill called '{name}'."))?;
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
        let others = others(&home);
        if !others.is_empty() {
            text.push_str("\n\n(Other files of this skill that you can open: ");
            text.push_str(&others.join(", "));
            text.push_str(".)");
        }
    }
    if let Some((end, _)) = text.char_indices().nth(LONGEST) {
        text.truncate(end);
        text.push_str("… (cut)");
    }
    Ok(text)
}

/// The file of a skill with this name, how it is now, and how it would be with another text. What
/// else is set in it stays.
pub fn draft(
    folder: &Path,
    name: &str,
    about: &str,
    text: &str,
) -> Result<(PathBuf, String, String), String> {
    let is_plain = |letter: char| matches!(letter, 'a'..='z' | '0'..='9' | '-');
    let is_name = (1..=64).contains(&name.len()) && name.chars().all(is_plain);
    if !is_name || name.starts_with('-') || name.ends_with('-') {
        let rule = "A skill's name has up to 64 small letters, digits, and hyphens.";
        return Err(rule.into());
    }
    let path = folder.join(name).join(FILE);
    let old = read(&path).unwrap_or_default();
    let (settings, _) = split(&old);
    let others = settings.iter().filter(|one| {
        let name = one.split(':').next().unwrap_or_default();
        !["name", "description"].contains(&name)
    });
    let others: String = others.map(|one| format!("{}\n", one.trim_end())).collect();
    let about = serde_json::Value::from(about);
    let new = format!(
        "---\nname: {name}\ndescription: {about}\n{others}---\n\n{}\n",
        text.trim()
    );
    Ok((path, old, new))
}

pub fn write(path: &Path, text: &str) -> io::Result<()> {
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

/// The other files in the folder of a skill.
fn others(home: &Path) -> Vec<String> {
    let mut found = Vec::new();
    let mut folders = vec![(home.to_owned(), 0)];
    while let Some((folder, depth)) = folders.pop() {
        for entry in fs::read_dir(folder).into_iter().flatten().flatten() {
            let (path, name) = (entry.path(), entry.file_name());
            if name.to_string_lossy().starts_with('.') || found.len() >= MOST {
                continue;
            }
            if entry.file_type().is_ok_and(|kind| kind.is_dir()) {
                if depth < 3 {
                    folders.push((path, depth + 1));
                }
            } else if let Ok(path) = path.strip_prefix(home)
                && path != Path::new(FILE)
            {
                found.push(format!("`{}`", path.display()));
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
        let (path, old, new) = draft(&folder, name, about, first).unwrap();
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
            assert!(draft(&folder, name, "", "").is_err(), "{name}");
        }
    }

    #[test]
    fn a_new_text_leaves_the_other_settings() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("tea").join(FILE);
        let old = "---\nname: tea\ndescription: |\n  Old.\nmetadata:\n  by: me\n---\nOld.\n";
        write(&path, old).unwrap();
        let (_, _, new) = draft(dir.path(), "tea", "New.", "New.").unwrap();
        let expected = "---\nname: tea\ndescription: \"New.\"\nmetadata:\n  by: me\n---\n\nNew.\n";
        assert_eq!(new, expected);
    }
}
