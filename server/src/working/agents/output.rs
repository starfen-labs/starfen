//! What a command wrote so far, as text that can be read.

use std::{io::SeekFrom, path::Path};

use tokio::{
    fs::File,
    io::{AsyncReadExt, AsyncSeekExt},
};

/// How much of the end is kept, in bytes. A server can write for days.
pub const MOST: usize = 64 * 1024;

/// The end of a file that a command still writes to.
pub async fn end_of(path: &Path) -> Option<String> {
    let mut file = File::open(path).await.ok()?;
    let size = file.metadata().await.ok()?.len();
    let from = size.saturating_sub(MOST as u64);
    file.seek(SeekFrom::Start(from)).await.ok()?;
    let mut bytes = Vec::new();
    file.take(MOST as u64).read_to_end(&mut bytes).await.ok()?;
    Some(plain(&String::from_utf8_lossy(&bytes), from > 0))
}

/// Add more to what's kept of an output.
pub fn add(kept: &mut String, more: &str) {
    kept.push_str(more);
    // Not each time, or every small piece would move all of it.
    if kept.len() > 2 * MOST {
        let from = kept.ceil_char_boundary(kept.len() - MOST);
        kept.drain(..from);
    }
}

/// Without what only a terminal understands, such as colors. A line that was written over and over
/// is there once. If the beginning was `cut` off, so is the rest of its line.
pub fn plain(text: &str, cut: bool) -> String {
    let text = match text.split_once('\n') {
        Some((_, rest)) if cut => rest,
        _ => text,
    };
    let mut all = String::with_capacity(text.len());
    let mut letters = text.chars().peekable();
    let mut line = 0;
    while let Some(letter) = letters.next() {
        match letter {
            '\x1b' => match letters.next() {
                Some('[') => {
                    letters.find(|letter| ('@'..='~').contains(letter));
                }
                Some(']') => {
                    while letters
                        .next_if(|&it| it != '\x07' && it != '\x1b')
                        .is_some()
                    {}
                }
                _ => {}
            },
            '\n' => {
                all.push('\n');
                line = all.len();
            }
            '\r' if letters.peek().is_some_and(|&next| next != '\n') => all.truncate(line),
            letter if letter.is_control() && letter != '\t' => {}
            letter => all.push(letter),
        }
    }
    all
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_what_can_be_read_is_left() {
        let colors = "\x1b[1;32mready\x1b[0m\r\n\x1b]0;title\x07next";
        assert_eq!(plain(colors, false), "ready\nnext");
        assert_eq!(plain("1 %\r50 %\r100 %\ndone\r", false), "100 %\ndone");
        assert_eq!(plain("half a line\nwhole", true), "whole");
    }

    #[test]
    fn only_the_end_is_kept() {
        let mut kept = String::new();
        for _ in 0..5 {
            add(&mut kept, &"é".repeat(MOST / 2));
        }
        assert!(kept.len() <= 2 * MOST, "{}", kept.len());
        assert!(kept.chars().all(|letter| letter == 'é'));
    }
}
