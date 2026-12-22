use anyhow::Result;
use rusqlite::{OptionalExtension, Row, Transaction, params};

use super::{Listing, Page, Store, page::Table, search};
use crate::objects::Item;

const TABLE: Table = Table {
    name: "items",
    columns: "body",
    filter: "conversation_id = ?1",
};

impl Store {
    /// Add items to the end of a conversation.
    pub fn add_items(&self, conversation: &str, items: &[Item]) -> Result<()> {
        let mut db = self.db();
        let tx = db.transaction()?;
        insert(&tx, conversation, items)?;
        Ok(tx.commit()?)
    }

    pub fn item(&self, conversation: &str, id: &str) -> Result<Option<Item>> {
        let sql = "SELECT body FROM items WHERE conversation_id = ?1 AND id = ?2";
        let params = [conversation, id];
        Ok(self.db().query_row(sql, params, read).optional()?)
    }

    pub fn has_items(&self, conversation: &str) -> Result<bool> {
        let sql = "SELECT EXISTS (SELECT 1 FROM items WHERE conversation_id = ?1)";
        Ok(self.db().query_row(sql, [conversation], |row| row.get(0))?)
    }

    /// `None` if `page.after` isn't in this conversation.
    pub fn items(&self, conversation: &str, page: &Page) -> Result<Option<Listing<Item>>> {
        TABLE.list(&self.db(), conversation, page, read)
    }

    /// `false` if the item isn't in this conversation.
    pub fn delete_item(&self, conversation: &str, id: &str) -> Result<bool> {
        let sql = "DELETE FROM items WHERE conversation_id = ?1 AND id = ?2";
        Ok(self.db().execute(sql, [conversation, id])? > 0)
    }
}

pub(super) fn insert(tx: &Transaction, conversation: &str, items: &[Item]) -> Result<()> {
    let sql = "INSERT INTO items (id, conversation_id, body) VALUES (?1, ?2, ?3)";
    let mut insert = tx.prepare_cached(sql)?;
    for item in items {
        insert.execute(params![item.id(), conversation, item.body()])?;
        if let Some((role, text)) = item.said() {
            search::insert(tx, role, &text)?;
        }
    }
    Ok(())
}

fn read(row: &Row) -> rusqlite::Result<Item> {
    Ok(Item::stored(row.get(0)?))
}
