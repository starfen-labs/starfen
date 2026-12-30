//! Remembering in one file: what's new goes straight into `MEMORY.md`, or into `USER.md` if it's
//! about the user. The agent always has both in mind.

use anyhow::Result;

use super::{Way, Wording, folder};
use crate::personal::files::{Files, IDENTITY, SOUL, USER};

const FOLDER: &str = "memory/direct";

/// Everything that isn't about the user.
const MEMORY: &str = "memory/direct/MEMORY.md";

pub struct Direct;

static WORDING: Wording = Wording {
    read: "Read one of your files. You see what's in most of them here already.",
    example: "Such as `memory/direct/MEMORY.md`.",
    files: "- `memory/direct/MEMORY.md`: everything new that you will need again.\n\
        - `USER.md`: who the user is, what they like, who matters to them.\n\
        - `IDENTITY.md`: your own name, vibe, and emoji.\n\
        - `SOUL.md`: who you are and how you talk. Change it only when the user wants you to be \
        different.",
    summing_up: "First use `edit` to write down what will still matter in a month and isn't in your \
        files yet. Often that's nothing.",
    tidying: "go through `memory/direct/MEMORY.md` and `USER.md`. Merge what's there twice, make \
        long parts shorter, and drop what's over or no longer true. What's about the user belongs \
        into `USER.md`.",
    kept: "`memory/direct/MEMORY.md`",
};

impl Way for Direct {
    fn id(&self) -> &str {
        "direct"
    }

    fn name(&self) -> &str {
        "Direct"
    }

    fn about(&self) -> &str {
        "One file, MEMORY.md. It always has all of it in mind."
    }

    fn folder(&self) -> &str {
        FOLDER
    }

    fn open(&self, files: &Files) -> Result<()> {
        folder::open(FOLDER, files)?;
        folder::begin(MEMORY, files)
    }

    fn wording(&self) -> &Wording {
        &WORDING
    }

    fn head(&self) -> &[(&str, &str)] {
        &[("What you learned", MEMORY)]
    }

    fn work(&self) -> (&str, Option<&str>) {
        (MEMORY, None)
    }

    fn own(&self, name: &str, _: &Files) -> Result<(), String> {
        match name == MEMORY {
            true => Ok(()),
            false => Err(format!(
                "You have no file '{name}'. There are `{USER}`, `{MEMORY}`, `{IDENTITY}`, and `{SOUL}`."
            )),
        }
    }

    fn room(&self, _: &str) -> usize {
        10_000
    }

    fn beginning(&self, _: &str, _: &str) -> String {
        folder::STARTER.trim_end().into()
    }
}
