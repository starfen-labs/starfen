use std::sync::atomic::Ordering;

use anyhow::Result;
use rusqlite::{Connection, Row, params, types::FromSqlError};

use super::{Listing, Page, Store, change, files, first, items, page::Table, sessions};
use crate::objects::{Conversation, Item, Metadata};

const TABLE: Table = Table {
    name: "conversations",
    columns: "id, created_at, metadata",
    filter: "true", // Nothing owns a conversation, so list them all.
};

impl Store {
    /// Save a new conversation together with its first items.
    pub fn add_conversation(&self, conversation: &Conversation, items: &[Item]) -> Result<()> {
        let items = items::kept(items);
        let mut db = self.db();
        let tx = db.transaction()?;
        change(
            &tx,
            "INSERT INTO conversations (id, created_at, metadata) VALUES (?1, ?2, ?3)",
            params![
                conversation.id,
                conversation.created_at,
                serde_json::to_string(&conversation.metadata)?
            ],
        )?;
        items::insert(&tx, &conversation.id, &items)?;
        sessions::note(&tx, conversation)?;
        tx.commit()?;
        self.turn();
        Ok(())
    }

    pub fn conversation(&self, id: &str) -> Result<Option<Conversation>> {
        self.read(|db| find(db, id))
    }

    /// `None` if `page.after` doesn't exist.
    pub fn conversations(&self, page: &Page) -> Result<Option<Listing<Conversation>>> {
        self.read(|db| TABLE.list(db, "", page, read))
    }

    /// The oldest one with this agent.
    pub fn first_with(&self, agent: &str) -> Result<Option<Conversation>> {
        let sql = "SELECT id, created_at, metadata FROM conversations
             WHERE metadata ->> '$.agent' = ?1 ORDER BY seq LIMIT 1";
        self.read(|db| Ok(first(db, sql, [agent], read)?))
    }

    /// Nothing else can change it at the same time. `None` if the conversation doesn't exist.
    pub fn change_metadata(
        &self,
        id: &str,
        edit: impl FnOnce(&mut Metadata),
    ) -> Result<Option<Conversation>> {
        let mut db = self.db();
        let tx = db.transaction()?;
        let Some(mut conversation) = find(&tx, id)? else {
            return Ok(None);
        };
        sessions::note(&tx, &conversation)?;
        edit(&mut conversation.metadata);
        change(
            &tx,
            "UPDATE conversations SET metadata = ?2 WHERE id = ?1",
            params![id, serde_json::to_string(&conversation.metadata)?],
        )?;
        sessions::note(&tx, &conversation)?;
        tx.commit()?;
        self.turn();
        Ok(Some(conversation))
    }

    /// Deletes its items too. Returns the files that only this one was given, or `None` if the
    /// conversation doesn't exist.
    pub fn delete_conversation(&self, id: &str) -> Result<Option<Vec<String>>> {
        let mut db = self.db();
        let tx = db.transaction()?;
        let Some(conversation) = find(&tx, id)? else {
            return Ok(None);
        };
        let files = files::only_of(&tx, id)?;
        sessions::delete(&tx, &conversation)?;
        change(&tx, "DELETE FROM conversations WHERE id = ?1", [id])?;
        tx.commit()?;
        self.turn();
        Ok(Some(files))
    }

    /// Another number whenever a conversation came, changed or went. What's in them doesn't count.
    pub fn turns(&self) -> u64 {
        self.turns.load(Ordering::Acquire)
    }

    /// Only once a change can be seen. Whoever reads this first and then the list misses nothing.
    fn turn(&self) {
        self.turns.fetch_add(1, Ordering::Release);
    }
}

fn find(db: &Connection, id: &str) -> Result<Option<Conversation>> {
    let sql = "SELECT id, created_at, metadata FROM conversations WHERE id = ?1";
    Ok(first(db, sql, [id], read)?)
}

fn read(row: &Row) -> rusqlite::Result<Conversation> {
    let metadata = row.get_ref(2)?.as_str()?;
    let metadata = serde_json::from_str(metadata).map_err(FromSqlError::other)?;
    Ok(Conversation::stored(row.get(0)?, row.get(1)?, metadata))
}
