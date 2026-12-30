//! Sees to it that computers take no more of the user's disk than they have to.

use std::path::Path;

use tracing::{info, warn};

use super::{
    Computers, Draft, base_of,
    images::{self, Image},
};
use crate::objects::now;

impl Computers {
    /// Take away what nobody will use again: old images, and what was got ready for new computers, if
    /// none comes. The same if an older Starfen did that, or one that ended in the middle of it.
    pub(super) async fn tidy(&self) {
        self.images.tidy().await;
        self.backups.tidy();
        let Some(lima) = &self.lima else {
            return;
        };
        // While one is made, all of that may be in use.
        let Ok(_turn) = self.making.try_lock() else {
            return;
        };
        let wanted = images::ALL.iter().filter(|image| self.is_wanted(image));
        let ready: Vec<_> = wanted.map(base_of).collect();
        for name in lima.names() {
            if ready.contains(&name) {
                leave_out(&lima.folder(&name));
            } else if name == Draft::NAME || name.starts_with("base-") {
                match lima.delete(&name).await {
                    Ok(()) => info!("{name} is gone, because no computer would begin with it"),
                    Err(error) => warn!("can't take {name} away: {error:#}"),
                }
            }
        }
    }

    /// Whether another computer may soon begin with this. Those that did have a copy of all of it.
    fn is_wanted(&self, image: &Image) -> bool {
        let abouts = self.all().into_iter().map(|computer| computer.about());
        let began = abouts.filter(|about| about.image == image.id);
        let newest = began.map(|about| about.created_at).max();
        newest.is_some_and(|newest| now() - newest < images::KEPT.as_secs().cast_signed())
    }
}

/// Keep a folder out of Time Machine, which would write all of it again to the user's backups. That's
/// for copies, which take no room here and all of it there, and for what can be got again.
#[cfg(target_os = "macos")]
pub fn leave_out(folder: &Path) {
    use rustix::fs::{XattrFlags, getxattr, setxattr};

    // The same as `tmutil addexclusion` leaves on a folder: a property list with one word in it.
    const NAME: &str = "com.apple.metadata:com_apple_backup_excludeItem";
    const LIST: &[u8] = b"bplist00_\x10\x11com.apple.backupd\x08\
        \0\0\0\0\0\0\x01\x01\0\0\0\0\0\0\0\x01\0\0\0\0\0\0\0\0\0\0\0\0\0\0\0\x1c";
    if getxattr(folder, NAME, &mut [0_u8; 0]).is_ok_and(|size| size > 0) {
        return;
    }
    match setxattr(folder, NAME, LIST, XattrFlags::empty()) {
        Ok(()) | Err(rustix::io::Errno::NOENT) => {}
        Err(error) => warn!("Time Machine still copies {}: {error}", folder.display()),
    }
}

#[cfg(not(target_os = "macos"))]
pub fn leave_out(_folder: &Path) {}

#[cfg(all(test, target_os = "macos"))]
mod tests {
    use std::fs;

    use super::*;

    #[test]
    fn time_machine_leaves_a_folder_out() {
        let dir = tempfile::tempdir().unwrap();
        leave_out(&dir.path().join("nothing"));
        let folder = dir.path().join("images");
        fs::create_dir(&folder).unwrap();
        for _ in 0..2 {
            leave_out(&folder);
        }
        let name = "com.apple.metadata:com_apple_backup_excludeItem";
        let mut said = [0; 200];
        let size = rustix::fs::getxattr(&folder, name, &mut said).unwrap();
        let word = b"com.apple.backupd";
        assert!(size == 61 && said.windows(word.len()).any(|part| part == word));
    }
}
