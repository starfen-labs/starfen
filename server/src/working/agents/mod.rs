//! Every Working Agent that Starfen can run, each in a folder of the same files. To add one, put
//! its folder here and list it below. Nothing outside of this folder knows any agent by name.

mod claude_code;
mod codex;
mod opencode;
mod process;

pub use claude_code::ClaudeCode;
pub use codex::Codex;
pub use opencode::OpenCode;

use std::{path::Path, sync::Arc};

use super::agent::Agent;

pub fn all() -> Vec<Arc<dyn Agent>> {
    vec![
        Arc::new(ClaudeCode::installed()),
        Arc::new(Codex::installed()),
        Arc::new(OpenCode::installed()),
    ]
}

/// Folders where agents get installed, beside those in `PATH`, which is short for an app or a
/// service. `~` is the user's home.
const USUAL: [&str; 4] = [
    "~/.local/bin",
    "~/.opencode/bin",
    "/opt/homebrew/bin",
    "/usr/local/bin",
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
