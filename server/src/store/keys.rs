use anyhow::Result;
use rusqlite::{Row, params, params_from_iter};

use super::{Store, change, first};
use crate::objects::new_id;

const COLUMNS: &str = "id, hash, name, platform, thumbprint, address, source, added_by, created_at, \
                       used_at, scopes";

/// What Starfen keeps about a key. The key itself isn't in it, only its hash.
#[derive(Clone, Debug)]
pub struct Key {
    pub id: String,
    pub hash: Vec<u8>,
    /// What the device calls itself, so it's only for showing.
    pub name: String,
    pub platform: String,
    /// Of the key pair that the device keeps to itself. A key without one is enough by itself.
    pub thumbprint: Option<String>,
    /// Where the device reaches this server.
    pub address: Option<String>,
    /// The network address it paired from, if a proxy told.
    pub source: Option<String>,
    /// The key that allowed it. Without one, the owner did, on this computer.
    pub added_by: Option<String>,
    pub created_at: i64,
    pub used_at: i64,
    /// What it may do, as `keys/scope.rs` writes that. `*` is everything.
    pub scopes: Vec<String>,
}

impl Store {
    /// `false` if there's one with this ID already.
    pub fn add_key(&self, key: &Key) -> Result<bool> {
        let sql = format!(
            "INSERT OR IGNORE INTO keys ({COLUMNS}) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, \
             ?11)"
        );
        let added = change(
            &self.db(),
            &sql,
            params![
                key.id,
                key.hash,
                key.name,
                key.platform,
                key.thumbprint,
                key.address,
                key.source,
                key.added_by,
                key.created_at,
                key.used_at,
                serde_json::to_string(&key.scopes)?,
            ],
        )?;
        Ok(added > 0)
    }

    pub fn key(&self, id: &str) -> Result<Option<Key>> {
        let sql = format!("SELECT {COLUMNS} FROM keys WHERE id = ?1");
        self.read(|db| Ok(first(db, &sql, [id], read)?))
    }

    /// All of them, the oldest first.
    pub fn keys(&self) -> Result<Vec<Key>> {
        self.read(|db| {
            let sql = format!("SELECT {COLUMNS} FROM keys ORDER BY seq");
            let mut query = db.prepare_cached(&sql)?;
            let keys = query.query_map([], read)?;
            Ok(keys.collect::<rusqlite::Result<_>>()?)
        })
    }

    pub fn use_key(&self, id: &str, at: i64) -> Result<()> {
        let sql = "UPDATE keys SET used_at = ?2 WHERE id = ?1";
        change(&self.db(), sql, params![id, at])?;
        Ok(())
    }

    /// All of them go, or none.
    pub fn delete_keys(&self, ids: &[String]) -> Result<()> {
        let marks = vec!["?"; ids.len()].join(", ");
        let sql = format!("DELETE FROM keys WHERE id IN ({marks})");
        self.db().execute(&sql, params_from_iter(ids))?;
        Ok(())
    }

    /// What this server is called by, whatever its address is. It's made up on first use.
    pub fn server_id(&self) -> Result<String> {
        let mut db = self.db();
        let tx = db.transaction()?;
        let id = first(&tx, "SELECT id FROM server", [], |row| row.get(0))?;
        let id = match id {
            Some(id) => id,
            None => {
                let id = new_id("srv");
                tx.execute("INSERT INTO server (id) VALUES (?1)", [&id])?;
                id
            }
        };
        tx.commit()?;
        Ok(id)
    }
}

fn read(row: &Row) -> rusqlite::Result<Key> {
    Ok(Key {
        id: row.get(0)?,
        hash: row.get(1)?,
        name: row.get(2)?,
        platform: row.get(3)?,
        thumbprint: row.get(4)?,
        address: row.get(5)?,
        source: row.get(6)?,
        added_by: row.get(7)?,
        created_at: row.get(8)?,
        used_at: row.get(9)?,
        // A list that can't be read allows nothing.
        scopes: serde_json::from_str(&row.get::<_, String>(10)?).unwrap_or_default(),
    })
}
