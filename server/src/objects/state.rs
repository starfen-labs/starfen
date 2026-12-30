use std::{error, fmt};

use serde::Serialize;
use serde_json::Value;

use super::Invalid;

/// How long an ID can be, and how much a state can take, as JSON.
const LONGEST: usize = 200;
const MOST: usize = 1 << 20;

/// What clients remember here, so that the user's other devices have it too. Only they know what
/// it means. Nothing here looks into it, so a new kind of it, or more in it, needs no change.
#[derive(Debug, Serialize)]
pub struct ClientState {
    /// A client chose it, such as `personal.look`.
    pub id: String,
    pub object: &'static str,
    /// `None` in a list, which only tells what there is.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub value: Option<Value>,
    /// Goes up with each change.
    pub version: i64,
    pub updated_at: i64,
}

impl ClientState {
    pub fn stored(id: String, value: Option<Value>, version: i64, updated_at: i64) -> Self {
        Self {
            id,
            object: "state",
            value,
            version,
            updated_at,
        }
    }

    /// An ID stands in an address as it is.
    pub fn check(id: &str) -> Result<(), Invalid> {
        let fits = |letter: char| letter.is_ascii_alphanumeric() || "._:-".contains(letter);
        if (1..=LONGEST).contains(&id.len()) && id.chars().all(fits) {
            return Ok(());
        }
        Err(Invalid::new(
            "id",
            format!(
                "The ID of a state has up to {LONGEST} letters, digits, and '.', '_', ':' or '-', \
                 such as 'personal.look'."
            ),
        ))
    }

    /// A value the way it's kept.
    pub fn text(value: &Value) -> Result<String, Invalid> {
        let text = value.to_string();
        if text.len() > MOST {
            return Err(Invalid::new("value", "A state takes up to 1 MB, as JSON."));
        }
        Ok(text)
    }
}

/// A client wanted to change a state that it had read, and something else changed that first.
/// It's at this version by now, where 0 is none.
#[derive(Debug)]
pub struct Changed(pub i64);

impl error::Error for Changed {}

impl fmt::Display for Changed {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        match self.0 {
            0 => f.write_str("This state isn't there anymore."),
            now => write!(
                f,
                "Something else changed this state. It's at version {now} now."
            ),
        }
    }
}
