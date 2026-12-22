//! A notification on this computer, for when no client is there to show one.

use std::process::Stdio;

use tokio::process::Command;
use tracing::warn;

/// The texts come as arguments, so nothing in them is ever run.
const SCRIPT: &str = "on run argv
display notification (item 2 of argv) with title (item 1 of argv) sound name \"Glass\"
end run";

pub fn notify(title: &str, text: &str) {
    let text: String = text.chars().take(240).collect();
    let mut command = if cfg!(target_os = "macos") {
        let mut command = Command::new("osascript");
        command.args(["-e", SCRIPT, "--", title, &text]);
        command
    } else {
        let mut command = Command::new("notify-send");
        command.args(["--app-name=Starfen", "--", title, &text]);
        command
    };
    command
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    tokio::spawn(async move {
        if !command.status().await.is_ok_and(|status| status.success()) {
            warn!("can't show a notification on this computer");
        }
    });
}
