//! The folders of this computer that one of them sees. Each one is at the same path in there, so
//! that a path means the same everywhere.

use std::path::PathBuf;

use serde::{Deserialize, Serialize};

use crate::objects::Invalid;

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
pub struct Folder {
    pub path: PathBuf,
    /// Whether it may change what's in there.
    pub writable: bool,
}

impl Folder {
    pub fn read_only(path: PathBuf) -> Self {
        Self {
            path,
            writable: false,
        }
    }
}

/// Where a computer has its own files. A folder there would hide them.
const ITS_OWN: &[&str] = &[
    "/bin", "/boot", "/dev", "/etc", "/home", "/lib", "/proc", "/root", "/run", "/sbin", "/srv",
    "/sys", "/tmp", "/usr", "/var",
];

/// Whether a computer can see all of these at once. Lima can't show one folder inside another.
pub fn check(folders: &[Folder]) -> Result<(), Invalid> {
    let invalid = |message: String| Err(Invalid::new("folders", message));
    for (n, folder) in folders.iter().enumerate() {
        let path = &folder.path;
        let is_its_own = ITS_OWN.iter().any(|own| path.starts_with(own));
        if !path.is_absolute() || path.parent().is_none() || is_its_own {
            let path = path.display();
            return invalid(format!("'{path}' is where the computer has its own files."));
        }
        let before = folders[..n].iter();
        let mut overlapping =
            before.filter(|one| one.path.starts_with(path) || path.starts_with(&one.path));
        if let Some(other) = overlapping.next() {
            let (one, other) = (path.display(), other.path.display());
            return invalid(format!(
                "'{one}' and '{other}' overlap. Choose one of them."
            ));
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn folders_neither_overlap_nor_hide_what_the_computer_has() {
        let folders = |paths: &[&str]| -> Vec<Folder> {
            paths
                .iter()
                .map(|path| Folder::read_only(path.into()))
                .collect()
        };
        assert!(check(&folders(&["/Users/kim/.starfen/files", "/Users/kim/Taxes"])).is_ok());
        for wrong in [
            &["/Users/kim", "/Users/kim/Taxes"][..],
            &["/Users/kim/Taxes", "/Users/kim/Taxes"],
            &["/"],
            &["/usr/local/share"],
            &["Taxes"],
        ] {
            assert!(check(&folders(wrong)).is_err(), "{wrong:?}");
        }
    }
}
