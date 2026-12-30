//! A skill on its way from or to a client, as at OpenAI: all of its files, one by one or in a zip,
//! in one folder that's called like the skill.

use std::{
    fs,
    io::{self, Cursor, Read, Write},
    path::Path,
};

use anyhow::Result;
use zip::{ZipArchive, ZipWriter, write::SimpleFileOptions};

use super::FILE;
use crate::objects::Invalid;

/// How many files it can have, and how many bytes all of them together.
pub const MOST: usize = 500;
pub const LARGEST: usize = 50 << 20;

/// What nobody wants from a zip that the Finder made.
const FINDERS: &str = "__MACOSX";

pub struct Bundle {
    /// The name of the folder, if there is one.
    pub name: Option<String>,
    /// The path of each file in there, and what's in it.
    pub files: Vec<(String, Vec<u8>)>,
}

impl Bundle {
    /// Put together what a client sent. Each path can begin with the folder of the skill. Nothing
    /// that's hidden comes along.
    pub fn new(sent: Vec<(String, Vec<u8>)>) -> Result<Self, Invalid> {
        let mut files = Vec::new();
        for (path, content) in sent {
            let parts: Vec<_> = path.split('/').filter(|part| *part != ".").collect();
            if parts.iter().any(|part| ["", ".."].contains(part)) {
                return Err(wrong(format!(
                    "'{path}' isn't a file in the skill's folder."
                )));
            }
            let is_hidden = |part: &&str| part.starts_with('.') || *part == FINDERS;
            if !parts.iter().any(is_hidden) {
                files.push((parts.join("/"), content));
            }
        }
        let size: usize = files.iter().map(|(_, content)| content.len()).sum();
        if files.len() > MOST || size > LARGEST {
            return Err(too_large());
        }
        let folder = |path: &str| path.split_once('/').map(|(folder, _)| folder.to_owned());
        let name = files.first().and_then(|(path, _)| folder(path));
        let name = name.filter(|name| {
            files
                .iter()
                .all(|(path, _)| folder(path).as_ref() == Some(name))
        });
        if let Some(name) = &name {
            for (path, _) in &mut files {
                path.drain(..=name.len());
            }
        }
        let mut firsts = files
            .iter_mut()
            .filter(|(path, _)| path.eq_ignore_ascii_case(FILE));
        let (Some((first, _)), None) = (firsts.next(), firsts.next()) else {
            return Err(wrong(format!(
                "A skill has one {FILE}, at the top of its folder."
            )));
        };
        *first = FILE.into();
        Ok(Self { name, files })
    }

    /// The same out of a zip.
    pub fn unpack(zip: Vec<u8>) -> Result<Self, Invalid> {
        let broken = |error| wrong(format!("This zip can't be read: {error}."));
        let mut zip = ZipArchive::new(Cursor::new(zip)).map_err(broken)?;
        let (mut files, mut room) = (Vec::new(), LARGEST as u64);
        for place in 0..zip.len() {
            let file = zip.by_index(place).map_err(broken)?;
            if !file.is_file() {
                continue;
            }
            let path = file.name().map_err(broken)?.into_owned();
            // What it says about its size may not be true.
            let mut content = Vec::new();
            let read = file.take(room + 1).read_to_end(&mut content);
            read.map_err(|error| broken(error.into()))?;
            room = room
                .checked_sub(content.len() as u64)
                .ok_or_else(too_large)?;
            files.push((path, content));
            if files.len() > MOST * 2 {
                return Err(too_large());
            }
        }
        Self::new(files)
    }

    /// Write all of it into a new folder.
    pub fn write(&self, home: &Path) -> io::Result<()> {
        for (path, content) in &self.files {
            let path = home.join(path);
            fs::create_dir_all(path.parent().unwrap_or(home))?;
            fs::write(path, content)?;
        }
        Ok(())
    }
}

/// The files with these paths in the folder of a skill, as a zip.
pub fn pack(name: &str, home: &Path, paths: &[String]) -> Result<Vec<u8>> {
    if paths.len() > MOST {
        return Err(too_large().into());
    }
    let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
    let mut room = LARGEST as u64;
    for path in paths {
        let file = home.join(path).canonicalize()?;
        // A link can lead anywhere, but only what's in the folder belongs to the skill.
        if !file.starts_with(home) || !file.is_file() {
            continue;
        }
        let size = fs::metadata(&file)?.len();
        room = room.checked_sub(size).ok_or_else(too_large)?;
        zip.start_file(format!("{name}/{path}"), SimpleFileOptions::default())?;
        zip.write_all(&fs::read(file)?)?;
    }
    Ok(zip.finish()?.into_inner())
}

fn wrong(message: String) -> Invalid {
    Invalid::new("files", message)
}

fn too_large() -> Invalid {
    let megabytes = LARGEST >> 20;
    wrong(format!(
        "A skill has up to {MOST} files, and {megabytes} MB in all of them."
    ))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn bundle(paths: &[&str]) -> Result<(Option<String>, Vec<String>), String> {
        let sent = paths.iter().map(|path| ((*path).to_owned(), Vec::new()));
        let bundle = Bundle::new(sent.collect()).map_err(|error| error.message)?;
        let paths = bundle.files.into_iter().map(|(path, _)| path);
        Ok((bundle.name, paths.collect()))
    }

    #[test]
    fn it_finds_the_folder_of_a_skill() {
        let named = |name: Option<&str>| {
            let paths = [FILE, "kinds/green"].map(str::to_owned);
            Ok((name.map(str::to_owned), paths.to_vec()))
        };
        let small = FILE.to_lowercase();
        let [again, other] = ["tea", "coffee"].map(|name| format!("{name}/{small}"));
        let found = bundle(&[
            &again,
            "./tea/kinds/green",
            "tea/.git/config",
            "__MACOSX/tea/kinds",
        ]);
        assert_eq!(found, named(Some("tea")));
        assert_eq!(bundle(&[&small, "kinds/green"]), named(None));
        for paths in [
            &["tea/kinds"][..],
            &["tea/SKILL.md", &other],
            &["tea/SKILL.md", &again],
            &["tea/SKILL.md", "tea/../../secret"],
            &["/tea/SKILL.md"],
            &["tea/SKILL.md", "tea/"],
            &[],
        ] {
            assert!(bundle(paths).is_err(), "{paths:?}");
        }
        let many: Vec<_> = (0..MOST).map(|number| format!("tea/{number}")).collect();
        let mut many: Vec<_> = many.iter().map(|path| &**path).collect();
        many.push("tea/SKILL.md");
        assert!(bundle(&many).is_err() && bundle(&many[1..]).is_ok());
    }

    #[test]
    fn a_zip_has_the_same_files_again() {
        let dir = tempfile::tempdir().unwrap();
        let home = dir.path().canonicalize().unwrap().join("tea");
        fs::create_dir_all(home.join("kinds")).unwrap();
        fs::write(home.join(FILE), "Boil it.").unwrap();
        fs::write(home.join("kinds/green"), "Green. ".repeat(1_000)).unwrap();
        fs::write(dir.path().join("secret"), "Coffee.").unwrap();
        std::os::unix::fs::symlink("../secret", home.join("link")).unwrap();
        let paths = [FILE, "kinds/green", "link"].map(str::to_owned);
        let zip = pack("tea", &home, &paths).unwrap();
        assert!(zip.len() < 1_000, "{}", zip.len());
        let again = Bundle::unpack(zip).unwrap();
        assert_eq!(again.name.as_deref(), Some("tea"));
        let expected = [
            (FILE.to_owned(), b"Boil it.".to_vec()),
            (
                "kinds/green".to_owned(),
                "Green. ".repeat(1_000).into_bytes(),
            ),
        ];
        assert_eq!(again.files, expected);
        assert!(Bundle::unpack(b"Tea.".to_vec()).is_err());
    }

    #[test]
    fn a_zip_isnt_larger_than_it_may_be() {
        let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
        for name in ["tea/SKILL.md", "tea/more"] {
            zip.start_file(name, SimpleFileOptions::default()).unwrap();
            zip.write_all(&vec![0; LARGEST / 2 + 1]).unwrap();
        }
        let zip = zip.finish().unwrap().into_inner();
        assert!(zip.len() < LARGEST / 100);
        let error = Bundle::unpack(zip).map(|_| ()).unwrap_err();
        assert!(error.message.contains("50 MB"), "{error}");
    }
}
