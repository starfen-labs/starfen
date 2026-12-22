use anyhow::Result;
use rusqlite::{Connection, OptionalExtension, Row, params, types::FromSqlError};
use serde_json::Value;

use super::{Listing, Page, Store, items, page::Table};
use crate::objects::{Conversation, Item, Metadata};

const TABLE: Table = Table {
    name: "conversations",
    columns: "id, created_at, metadata",
    filter: "true", // Nothing owns a conversation, so list them all.
};

impl Store {
    /// Save a new conversation together with its first items.
    pub fn add_conversation(&self, conversation: &Conversation, items: &[Item]) -> Result<()> {
        let mut db = self.db();
        let tx = db.transaction()?;
        tx.execute(
            "INSERT INTO conversations (id, created_at, metadata) VALUES (?1, ?2, ?3)",
            params![
                conversation.id,
                conversation.created_at,
                serde_json::to_value(&conversation.metadata)?
            ],
        )?;
        items::insert(&tx, &conversation.id, items)?;
        Ok(tx.commit()?)
    }

    pub fn conversation(&self, id: &str) -> Result<Option<Conversation>> {
        find(&self.db(), id)
    }

    /// `None` if `page.after` doesn't exist.
    pub fn conversations(&self, page: &Page) -> Result<Option<Listing<Conversation>>> {
        TABLE.list(&self.db(), "", page, read)
    }

    /// Nothing else can change it at the same time. `None` if the conversation doesn't exist.
    pub fn change_metadata(
        &self,
        id: &str,
        change: impl FnOnce(&mut Metadata),
    ) -> Result<Option<Conversation>> {
        let mut db = self.db();
        let tx = db.transaction()?;
        let Some(mut conversation) = find(&tx, id)? else {
            return Ok(None);
        };
        change(&mut conversation.metadata);
        tx.execute(
            "UPDATE conversations SET metadata = ?2 WHERE id = ?1",
            params![id, serde_json::to_value(&conversation.metadata)?],
        )?;
        tx.commit()?;
        Ok(Some(conversation))
    }

    /// Deletes its items too. `false` if the conversation doesn't exist.
    pub fn delete_conversation(&self, id: &str) -> Result<bool> {
        let sql = "DELETE FROM conversations WHERE id = ?1";
        Ok(self.db().execute(sql, [id])? > 0)
    }
}

fn find(db: &Connection, id: &str) -> Result<Option<Conversation>> {
    let sql = "SELECT id, created_at, metadata FROM conversations WHERE id = ?1";
    Ok(db.query_row(sql, [id], read).optional()?)
}

fn read(row: &Row) -> rusqlite::Result<Conversation> {
    let metadata: Value = row.get(2)?;
    let metadata = serde_json::from_value(metadata).map_err(FromSqlError::other)?;
    Ok(Conversation::stored(row.get(0)?, row.get(1)?, metadata))
}
