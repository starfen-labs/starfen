//! Stands between a client and a screen. Everyone may watch, but a mouse and a keyboard only get
//! through while it's the user's turn.

use std::collections::BTreeSet;

use anyhow::{Result, bail, ensure};

/// More than this is nothing that someone copied.
const LARGEST: usize = 4 << 20;

/// What a client sends is one message after the other. See RFC 6143. Those that came later are from
/// <https://github.com/rfbproto/rfbproto>.
#[derive(Default)]
pub struct Gate {
    stage: Stage,
    /// The begin of a message that isn't complete yet.
    rest: Vec<u8>,
    /// For each key that's down, the message that lets go of it.
    keys: BTreeSet<Vec<u8>>,
    /// The same for the mouse.
    mouse: Option<Vec<u8>>,
}

#[derive(Default)]
enum Stage {
    #[default]
    Version,
    Security,
    Begin,
    Open,
}

/// What goes on to the screen.
#[derive(Debug, Default, PartialEq)]
pub struct Passed {
    pub bytes: Vec<u8>,
    /// Whether the user did something with the mouse or the keyboard.
    pub is_use: bool,
}

impl Gate {
    /// Take in what came from a client. `is_open` is whether it's the user's turn.
    pub fn pass(&mut self, bytes: &[u8], is_open: bool) -> Result<Passed> {
        self.rest.extend(bytes);
        let mut passed = Passed::default();
        while let Some(size) = self.size()? {
            if self.rest.len() < size {
                break;
            }
            let message: Vec<_> = self.rest.drain(..size).collect();
            match self.stage {
                Stage::Version => {
                    let is_known = [b"RFB 003.007\n", b"RFB 003.008\n"]
                        .iter()
                        .any(|one| message == **one);
                    ensure!(is_known, "the client speaks another version");
                    self.stage = Stage::Security;
                }
                Stage::Security => self.stage = Stage::Begin,
                Stage::Begin => {
                    // It asks for the screen. Others may go on watching, whatever it wants.
                    self.stage = Stage::Open;
                    passed.bytes.push(1);
                    continue;
                }
                Stage::Open if is_input(&message) => {
                    if !is_open {
                        continue;
                    }
                    self.remember(&message);
                    passed.is_use = true;
                }
                // The screen stays as large as it is.
                Stage::Open if message[0] == RESIZE => continue,
                Stage::Open => {}
            }
            passed.bytes.extend(message);
        }
        Ok(passed)
    }

    /// It's no longer the user's turn. Returns what lets go of everything that they hold.
    pub fn let_go(&mut self) -> Vec<u8> {
        let keys = std::mem::take(&mut self.keys);
        keys.into_iter()
            .chain(self.mouse.take())
            .flatten()
            .collect()
    }

    fn remember(&mut self, message: &[u8]) {
        let mut release = message.to_vec();
        match message[0] {
            POINTER => {
                release[1] = 0;
                self.mouse = (message[1] != 0).then_some(release);
            }
            KEY | MORE => {
                let flag = if message[0] == KEY { 1..2 } else { 2..4 };
                let is_down = message[flag.clone()].iter().any(|byte| *byte != 0);
                release[flag].fill(0);
                match is_down {
                    true => self.keys.insert(release),
                    false => self.keys.remove(&release),
                };
            }
            _ => {}
        }
    }

    /// How large the next message is. `None` if too little of it is there to tell.
    fn size(&self) -> Result<Option<usize>> {
        let at = |place: usize| self.rest.get(place).copied().map(usize::from);
        Ok(match self.stage {
            Stage::Version => Some(12),
            Stage::Security | Stage::Begin => Some(1),
            Stage::Open => {
                let Some(kind) = self.rest.first() else {
                    return Ok(None);
                };
                match *kind {
                    0 => Some(20),
                    2 => at(2)
                        .zip(at(3))
                        .map(|(high, low)| 4 + 4 * (high << 8 | low)),
                    3 | 150 => Some(10),
                    KEY => Some(8),
                    POINTER => Some(6),
                    COPIED => match self.rest.get(4..8) {
                        Some(size) => {
                            let size = i32::from_be_bytes(size.try_into()?).unsigned_abs() as usize;
                            ensure!(size <= LARGEST, "that's too much to copy");
                            Some(8 + size)
                        }
                        None => None,
                    },
                    248 => at(8).map(|size| 9 + size),
                    RESIZE => at(6).map(|screens| 8 + 16 * screens),
                    MORE => match at(1) {
                        Some(0) => Some(12),
                        Some(other) => bail!("the client sent something unknown: 255, {other}"),
                        None => None,
                    },
                    other => bail!("the client sent something unknown: {other}"),
                }
            }
        })
    }
}

const KEY: u8 = 4;
const POINTER: u8 = 5;
const COPIED: u8 = 6;
const RESIZE: u8 = 251;
/// A key with its place on the keyboard.
const MORE: u8 = 255;

fn is_input(message: &[u8]) -> bool {
    matches!(message[0], KEY | POINTER | COPIED | MORE)
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A client that's just getting started.
    const HELLO: &[u8] = b"RFB 003.008\n\x01\x00";
    const LOOK: [u8; 10] = [3, 1, 0, 0, 0, 0, 5, 0, 3, 32];
    const A_DOWN: [u8; 8] = [4, 1, 0, 0, 0, 0, 0, 97];
    const A_UP: [u8; 8] = [4, 0, 0, 0, 0, 0, 0, 97];

    #[test]
    fn everyone_can_watch_but_only_one_can_act() {
        let mut gate = Gate::default();
        let hello = gate.pass(HELLO, false).unwrap();
        assert_eq!(hello.bytes, b"RFB 003.008\n\x01\x01");

        let pressed = [&LOOK[..], &A_DOWN, &[5, 1, 0, 9, 0, 9], &LOOK].concat();
        let passed = gate.pass(&pressed, false).unwrap();
        assert_eq!(passed.bytes, [LOOK, LOOK].concat());
        assert!(!passed.is_use && gate.let_go().is_empty());

        let passed = gate.pass(&pressed, true).unwrap();
        assert_eq!(passed.bytes, pressed);
        assert!(passed.is_use);
    }

    #[test]
    fn nothing_stays_pressed_when_the_turn_is_over() {
        let mut gate = Gate::default();
        gate.pass(HELLO, true).unwrap();
        gate.pass(&[4, 1, 0, 0, 0, 0, 0, 98], true).unwrap();
        gate.pass(&[&A_DOWN[..], &[5, 1, 0, 9, 0, 9]].concat(), true)
            .unwrap();
        gate.pass(&[4, 0, 0, 0, 0, 0, 0, 98], true).unwrap();
        assert_eq!(gate.let_go(), [&A_UP[..], &[5, 0, 0, 9, 0, 9]].concat());
        assert!(gate.let_go().is_empty());
    }

    #[test]
    fn messages_come_in_any_pieces() {
        let copied = [&[6, 0, 0, 0, 0, 0, 0, 2][..], b"hi"].concat();
        let all = [HELLO, &A_DOWN, &copied, &LOOK].concat();
        let mut gate = Gate::default();
        let mut passed = Vec::new();
        for byte in &all {
            passed.extend(gate.pass(&[*byte], true).unwrap().bytes);
        }
        assert_eq!(passed[14..], all[14..]);
        assert!(gate.pass(&[77], true).is_err());
    }
}
