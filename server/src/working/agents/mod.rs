//! Every Working Agent that Starfen can run, each in a folder of the same files. To add one, put
//! its folder here and list it below. Nothing outside of this folder knows any agent by name.

mod claude_code;
mod codex;
mod helpers;
mod locks;
mod opencode;
pub mod output;
mod process;
pub mod programs;
mod visits;

pub use claude_code::ClaudeCode;
pub use codex::Codex;
pub use opencode::OpenCode;

use std::{path::Path, sync::Arc};

use super::agent::Agent;
use programs::Programs;

/// `folder` is where Starfen keeps things.
pub fn all(folder: &Path) -> Vec<Arc<dyn Agent>> {
    let programs = Arc::new(Programs::default());
    vec![
        Arc::new(ClaudeCode::installed(programs.clone())),
        Arc::new(Codex::installed(folder, programs.clone())),
        Arc::new(OpenCode::installed(programs)),
    ]
}

/// Folders where agents get installed, beside those in `PATH`, which is short for an app or a
/// service. `~` is the user's home, and `*` each version that is there, the newest first.
const USUAL: [&str; 13] = [
    "~/.local/bin",
    "~/.opencode/bin",
    "/opt/homebrew/bin",
    "/usr/local/bin",
    "~/.npm-global/bin",
    "~/.bun/bin",
    "~/Library/pnpm",
    "~/.local/share/pnpm",
    "~/.volta/bin",
    "~/.asdf/shims",
    "~/.local/share/mise/shims",
    "~/.nvm/versions/node/*/bin",
    "~/.local/share/fnm/node-versions/*/installation/bin",
];

/// Agents that Starfen can't run yet: the program, and what people call it. Only names that mean
/// nothing else are good here.
const OTHERS: [(&str, &str); 5] = [
    ("cursor-agent", "Cursor"),
    ("gemini", "Gemini CLI"),
    ("qwen", "Qwen Code"),
    ("auggie", "Auggie"),
    ("aider", "Aider"),
];

/// Those of them that this computer has.
pub fn others() -> Vec<&'static str> {
    let others = OTHERS.into_iter();
    let here = others.filter(|(program, _)| process::is_installed(Path::new(program)));
    here.map(|(_, name)| name).collect()
}

/// The command that a message starts with, such as `/compact`, and what comes after that.
fn split(message: &str) -> (&str, &str) {
    let message = message.trim();
    let end = message.find(char::is_whitespace).unwrap_or(message.len());
    let (name, rest) = message.split_at(end);
    (name, rest.trim())
}
