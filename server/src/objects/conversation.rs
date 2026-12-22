use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

use super::{Invalid, new_id, now};

/// A conversation with an agent. What was said is in its items.
#[derive(Debug, Serialize)]
pub struct Conversation {
    pub id: String,
    pub object: &'static str,
    pub created_at: i64,
    pub metadata: Metadata,
}

impl Conversation {
    pub fn new(metadata: Metadata) -> Self {
        Self::stored(new_id("conv"), now(), metadata)
    }

    pub fn stored(id: String, created_at: i64, metadata: Metadata) -> Self {
        Self {
            id,
            object: "conversation",
            created_at,
            metadata,
        }
    }
}

/// Free-form notes on an object. A Working Agent's conversation reads `agent`, `workspace`,
/// `folders`, `permissions`, `model`, `effort`, `session`, `fork`, `rewind`, `title`, `given_by`.
#[derive(Clone, Debug, Default, Serialize, Deserialize)]
pub struct Metadata(BTreeMap<String, String>);

impl Metadata {
    /// OpenAI's limits: 16 pairs, keys up to 64 characters, values up to 512.
    pub fn check(self) -> Result<Self, Invalid> {
        let fits = |(key, value): (&String, &String)| {
            key.chars().count() <= 64 && value.chars().count() <= 512
        };
        if self.0.len() <= 16 && self.0.iter().all(fits) {
            return Ok(self);
        }
        Err(Invalid::new(
            "metadata",
            "Metadata holds up to 16 pairs, with keys up to 64 characters and values up to 512.",
        ))
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        self.0.get(key).map(String::as_str)
    }

    /// `None` removes it.
    pub fn set(&mut self, key: &str, value: Option<impl Into<String>>) {
        match value {
            Some(value) => self.0.insert(key.into(), value.into()),
            None => self.0.remove(key),
        };
    }
}
