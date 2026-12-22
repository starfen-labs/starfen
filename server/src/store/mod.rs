//! Everything Starfen remembers, in one SQLite file.
//! The tables are in `schema.sql`. Each kind of object has its own file here.

mod conversations;
mod files;
mod items;
mod keys;
mod page;
mod search;

pub use files::Upload;
pub use keys::Key;
pub use page::{Listing, Page};
pub use search::{Found, Words};

use std::{
    path::Path,
    sync::{Mutex, MutexGuard, PoisonError},
};

use anyhow::Result;
use rusqlite::Connection;

const SCHEMA: &str = include_str!("schema.sql");

/// One connection behind a lock. Queries are short, so async handlers call it directly.
pub struct Store(Mutex<Connection>);

impl Store {
    /// Open the database, and make the tables that aren't there yet.
    pub fn open(path: &Path) -> Result<Self> {
        let db = Connection::open(path)?;
        db.execute_batch(
            "PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;",
        )?;
        db.execute_batch(SCHEMA)?;
        Ok(Self(Mutex::new(db)))
    }

    fn db(&self) -> MutexGuard<'_, Connection> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }
}
