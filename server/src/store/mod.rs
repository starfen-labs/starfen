//! Everything Starfen remembers, in one SQLite file.
//! The tables are in `schema.sql`. Each kind of object has its own file here.

mod conversations;
mod decisions;
mod files;
mod items;
mod keys;
mod page;
mod search;
mod sessions;
mod states;

pub use files::Upload;
pub use keys::Key;
pub use page::{Listing, Page};
pub use search::{Found, Words};

use std::{
    path::{Path, PathBuf},
    sync::{Mutex, MutexGuard, PoisonError, atomic::AtomicU64},
};

use anyhow::Result;
use rusqlite::{Connection, OpenFlags, OptionalExtension, Params, Row, config::DbConfig};

const SCHEMA: &str = include_str!("schema.sql");

/// How many connections to keep for the next who reads. More than that are only there while they're
/// needed.
const READERS: usize = 8;

/// How many statements each connection keeps ready. That's more than there are in this folder.
const STATEMENTS: usize = 64;

/// How many empty bytes in the file are worth writing it anew. Fewer are soon full again.
const EMPTY: u64 = 16 << 20;

/// One connection that changes things, behind a lock, and more that only read. Those wait for
/// nobody. Almost all queries are short, so async handlers call them directly.
pub struct Store {
    path: PathBuf,
    writer: Mutex<Connection>,
    /// Those that nobody uses right now.
    readers: Mutex<Vec<Connection>>,
    /// How often a conversation came, changed or went since Starfen began.
    turns: AtomicU64,
}

impl Store {
    /// Open the database, and make the tables that aren't there yet.
    pub fn open(path: &Path) -> Result<Self> {
        let writer = Connection::open(path)?;
        keep_statements(&writer)?;
        // After something large, what's written beside the file becomes small again.
        writer.execute_batch(
            "PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;
             PRAGMA journal_size_limit = 4194304;",
        )?;
        writer.execute_batch(SCHEMA)?;
        Ok(Self {
            path: path.into(),
            writer: Mutex::new(writer),
            readers: Mutex::default(),
            turns: AtomicU64::new(0),
        })
    }

    /// Give back what's empty since something was deleted, if that's much. SQLite keeps it. Whoever
    /// changes something waits meanwhile, a second for some hundred megabytes.
    pub fn shrink(&self) -> Result<bool> {
        let db = self.db();
        let number = |name| db.pragma_query_value(None, name, |row| row.get::<_, i64>(0));
        let (empty, all) = (number("freelist_count")?, number("page_count")?);
        let bytes = (empty * number("page_size")?).cast_unsigned();
        let is_worth_it = bytes >= EMPTY && empty >= all / 4;
        if is_worth_it {
            db.execute_batch("VACUUM; PRAGMA wal_checkpoint(TRUNCATE);")?;
        }
        Ok(is_worth_it)
    }

    /// For whatever changes something.
    fn db(&self) -> MutexGuard<'_, Connection> {
        self.writer.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// For whatever only reads. It sees all that was changed before it began.
    fn read<T>(&self, look: impl FnOnce(&Connection) -> Result<T>) -> Result<T> {
        let readers = || self.readers.lock().unwrap_or_else(PoisonError::into_inner);
        let idle = readers().pop();
        let Ok(db) = idle.map_or_else(|| reader(&self.path), Ok) else {
            return look(&self.db()); // There can't be more, but there's always that one.
        };
        let found = look(&db);
        let mut readers = readers();
        if readers.len() < READERS {
            readers.push(db);
        }
        found
    }
}

fn reader(path: &Path) -> rusqlite::Result<Connection> {
    // The file is there already. What only reads can't write what it learns about it either.
    let flags = OpenFlags::SQLITE_OPEN_READ_WRITE | OpenFlags::SQLITE_OPEN_NO_MUTEX;
    let db = Connection::open_with_flags(path, flags)?;
    keep_statements(&db)?;
    db.execute_batch("PRAGMA query_only = ON;")?;
    Ok(db)
}

/// Statements are only made once. Without the second line, SQLite makes one with a `LIMIT ?` again
/// each time, in case that another number needs another plan. Here, none does.
fn keep_statements(db: &Connection) -> rusqlite::Result<()> {
    db.set_prepared_statement_cache_capacity(STATEMENTS);
    db.set_db_config(DbConfig::SQLITE_DBCONFIG_ENABLE_QPSG, true)?;
    Ok(())
}

/// The first row that a query finds. The statement stays ready for the next time.
fn first<T>(
    db: &Connection,
    sql: &str,
    params: impl Params,
    read: impl FnOnce(&Row) -> rusqlite::Result<T>,
) -> rusqlite::Result<Option<T>> {
    db.prepare_cached(sql)?.query_row(params, read).optional()
}

/// Changes something, and returns how many rows that was.
fn change(db: &Connection, sql: &str, params: impl Params) -> rusqlite::Result<usize> {
    db.prepare_cached(sql)?.execute(params)
}

#[cfg(test)]
mod tests {
    use std::{sync::Barrier, thread};

    use base64::{Engine, prelude::BASE64_STANDARD};
    use serde_json::json;

    use super::*;
    use crate::objects::{Conversation, Item, Metadata};

    #[test]
    fn whoever_reads_keeps_nobody_waiting() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(&dir.path().join("starfen.db")).unwrap();
        let add = || {
            let new = Conversation::new(Metadata::default());
            store.add_conversation(&new, &[]).unwrap();
            new.id
        };
        let count = |db: &Connection| -> Result<i64> {
            Ok(first(db, "SELECT count(*) FROM conversations", [], |row| {
                row.get(0)
            })?
            .unwrap())
        };
        add();
        let (begins, goes_on) = (Barrier::new(2), Barrier::new(2));
        thread::scope(|scope| {
            let slow = scope.spawn(|| {
                store.read(|db| {
                    let mut rows = db.prepare("SELECT id FROM conversations")?;
                    let mut rows = rows.query([])?;
                    let _ = rows.next()?;
                    begins.wait();
                    goes_on.wait();
                    count(db)
                })
            });
            begins.wait();
            // It's still at it, and everyone else goes on: whoever writes, and whoever reads.
            let new = store.conversation(&add());
            let now = store.read(count);
            goes_on.wait();
            assert!(new.unwrap().is_some() && now.unwrap() == 2);
            // What it reads is still as it was when it began.
            assert_eq!(slow.join().unwrap().unwrap(), 1);
        });
        assert_eq!(store.read(count).unwrap(), 2);
        assert_eq!(store.readers.lock().unwrap().len(), 2);
    }

    #[test]
    fn a_word_is_looked_for_in_the_last_items_of_one_conversation() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(&dir.path().join("starfen.db")).unwrap();
        let all = [(); 2].map(|()| Conversation::new(Metadata::default()).id);
        for (n, conversation) in all.iter().enumerate() {
            let made = Conversation::stored(conversation.clone(), 0, Metadata::default());
            store.add_conversation(&made, &[]).unwrap();
            for place in 0..12 {
                let kind = ["message", "reasoning"][usize::from(place % 3 == 0)];
                let item = json!({ "id": format!("{n}_{place}"), "type": kind });
                store
                    .add_items(conversation, &[Item::stored(item)])
                    .unwrap();
            }
        }
        let found = |word, most| {
            let found = store.naming(&all[1], word, most).unwrap();
            let ids: Vec<_> = found.iter().map(|item| item.id().to_owned()).collect();
            ids.join(" ")
        };
        assert_eq!(found("reasoning", 100), "1_0 1_3 1_6 1_9");
        assert_eq!(found("reasoning", 6), "1_6 1_9");
        assert_eq!(found("reasoning", 2), "");
        assert_eq!(found("what", 100), "");
    }

    #[test]
    fn what_was_deleted_takes_no_room() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("starfen.db");
        let store = Store::open(&path).unwrap();
        let size = || std::fs::metadata(&path).unwrap().len();
        let all = [(); 2].map(|()| Conversation::new(Metadata::default()));
        let mut picture = vec![0; 1 << 20];
        getrandom::fill(&mut picture).unwrap();
        let picture = BASE64_STANDARD.encode(picture);
        for (conversation, count) in all.iter().zip([1, 16]) {
            store.add_conversation(conversation, &[]).unwrap();
            for n in 0..count {
                let id = format!("{}_{n}", conversation.id);
                let item = json!({ "id": id, "type": "message", "picture": picture });
                store
                    .add_items(&conversation.id, &[Item::stored(item)])
                    .unwrap();
            }
        }
        assert!(!store.shrink().unwrap());
        store.delete_conversation(&all[1].id).unwrap();
        assert!(store.shrink().unwrap());
        assert!(size() < 2 << 20, "{}", size());
        assert!(!store.shrink().unwrap());
        assert!(store.has_items(&all[0].id).unwrap());
    }

    #[test]
    fn whoever_only_reads_changes_nothing() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(&dir.path().join("starfen.db")).unwrap();
        let deleted = store.read(|db| Ok(change(db, "DELETE FROM server", [])?));
        assert!(deleted.is_err());
    }
}
