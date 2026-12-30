use anyhow::Result;
use rusqlite::{Connection, Row, params, types::FromSqlError};
use serde_json::Value;

use super::{Listing, Page, Store, change, first, page::Table};
use crate::objects::{Changed, ClientState, now};

const TABLE: Table = Table {
    name: "states",
    columns: "id, NULL, version, updated_at", // What's in them is asked for one by one.
    filter: "true",
};

impl Store {
    pub fn state(&self, id: &str) -> Result<Option<ClientState>> {
        self.read(|db| find(db, id))
    }

    /// `None` if `page.after` doesn't exist.
    pub fn states(&self, page: &Page) -> Result<Option<Listing<ClientState>>> {
        self.read(|db| TABLE.list(db, "", page, read))
    }

    /// Writes what `edit` makes of the value that's there, or of null without one. `known` is the
    /// version that a client has read. If it's another one by now, nothing changes.
    pub fn change_state(
        &self,
        id: &str,
        known: Option<i64>,
        edit: impl FnOnce(Value) -> Result<Value>,
    ) -> Result<ClientState> {
        ClientState::check(id)?;
        let mut db = self.db();
        let tx = db.transaction()?;
        let old = find(&tx, id)?;
        let version = old.as_ref().map_or(0, |old| old.version);
        if known.is_some_and(|known| known != version) {
            return Err(Changed(version).into());
        }
        let value = old.as_ref().and_then(|old| old.value.clone());
        let new = edit(value.clone().unwrap_or_default())?;
        // What says the same again is no change, so two clients can't go on telling each other.
        if let Some(old) = old
            && value.as_ref() == Some(&new)
        {
            return Ok(old);
        }
        let (version, at) = (version + 1, now());
        change(
            &tx,
            "INSERT INTO states (id, value, version, updated_at) VALUES (?1, ?2, ?3, ?4)
             ON CONFLICT (id) DO UPDATE SET value = ?2, version = ?3, updated_at = ?4",
            params![id, ClientState::text(&new)?, version, at],
        )?;
        tx.commit()?;
        Ok(ClientState::stored(id.into(), Some(new), version, at))
    }

    /// `false` if it wasn't there.
    pub fn delete_state(&self, id: &str) -> Result<bool> {
        let sql = "DELETE FROM states WHERE id = ?1";
        Ok(change(&self.db(), sql, [id])? > 0)
    }
}

fn find(db: &Connection, id: &str) -> Result<Option<ClientState>> {
    let sql = "SELECT id, value, version, updated_at FROM states WHERE id = ?1";
    Ok(first(db, sql, [id], read)?)
}

fn read(row: &Row) -> rusqlite::Result<ClientState> {
    let value: Option<String> = row.get(1)?;
    let value = value.map(|text| serde_json::from_str(&text));
    let value = value.transpose().map_err(FromSqlError::other)?;
    let (version, updated_at) = (row.get(2)?, row.get(3)?);
    Ok(ClientState::stored(row.get(0)?, value, version, updated_at))
}
