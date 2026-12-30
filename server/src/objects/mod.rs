//! The objects Starfen works with, shaped like OpenAI's, and the rules they follow.
//! Nothing here knows about HTTP or SQLite.

mod conversation;
mod decision;
mod event;
mod item;
mod response;
mod state;
mod zone;

pub use conversation::{Conversation, Metadata};
pub use decision::Decision;
pub use event::Event;
pub use item::Item;
pub use response::{Response, Status, Usage};
pub use state::{Changed, ClientState};
pub use zone::{choose_zone, here, host_zone, name_of, zone, zone_called};

use std::{
    error, fmt,
    time::{SystemTime, UNIX_EPOCH},
};

use crate::random::random_hex;

/// Something a client sent breaks a rule. `param` names the field at fault.
#[derive(Debug)]
pub struct Invalid {
    pub param: &'static str,
    pub code: Option<&'static str>,
    pub message: String,
}

impl Invalid {
    pub fn new(param: &'static str, message: impl Into<String>) -> Self {
        Self {
            param,
            code: None,
            message: message.into(),
        }
    }

    /// `code` lets a client recognize this without reading the message.
    pub fn with_code(self, code: &'static str) -> Self {
        Self {
            code: Some(code),
            ..self
        }
    }
}

impl error::Error for Invalid {}

impl fmt::Display for Invalid {
    fn fmt(&self, f: &mut fmt::Formatter) -> fmt::Result {
        f.write_str(&self.message)
    }
}

/// IDs say what they belong to, such as `conv_` for a conversation.
pub fn new_id(prefix: &str) -> String {
    format!("{prefix}_{}", random_hex::<16>())
}

/// Unix time in seconds.
pub fn now() -> i64 {
    let elapsed = SystemTime::now().duration_since(UNIX_EPOCH);
    elapsed.map_or(0, |time| time.as_secs().cast_signed())
}
