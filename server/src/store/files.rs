use anyhow::Result;
use rusqlite::{OptionalExtension, Row, params};

use super::{Listing, Page, Store, page::Table};

const TABLE: Table = Table {
    name: "files",
    columns: "id, path, bytes, created_at, purpose, device, inode",
    filter: "true", // They're the user's, so list them all.
};

/// What Starfen knows about a file that the user gave. The file itself is in a folder.
#[derive(Clone, Debug)]
pub struct Upload {
    pub id: String,
    /// Where it is in that folder.
    pub path: String,
    pub bytes: u64,
    pub created_at: i64,
    pub purpose: String,
    /// What the file is, whatever it's called.
    pub device: u64,
    pub inode: u64,
}

impl Store {
    pub fn add_upload(&self, upload: &Upload) -> Result<()> {
        self.db().execute(
            "INSERT INTO files (id, path, bytes, created_at, purpose, device, inode)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![
                upload.id,
                upload.path,
                upload.bytes.cast_signed(),
                upload.created_at,
                upload.purpose,
                upload.device.cast_signed(),
                upload.inode.cast_signed(),
            ],
        )?;
        Ok(())
    }

    pub fn upload(&self, id: &str) -> Result<Option<Upload>> {
        let sql = format!("SELECT {} FROM files WHERE id = ?1", TABLE.columns);
        Ok(self.db().query_row(&sql, [id], read).optional()?)
    }

    /// `None` if `page.after` doesn't exist.
    pub fn uploads(&self, page: &Page) -> Result<Option<Listing<Upload>>> {
        TABLE.list(&self.db(), "", page, read)
    }

    /// Someone moved or renamed it, or saved it anew, which makes it another file to the system.
    pub fn move_upload(&self, id: &str, path: &str, device: u64, inode: u64) -> Result<()> {
        let sql = "UPDATE files SET path = ?2, device = ?3, inode = ?4 WHERE id = ?1";
        let (device, inode) = (device.cast_signed(), inode.cast_signed());
        self.db().execute(sql, params![id, path, device, inode])?;
        Ok(())
    }

    /// Which one this file is, if the user gave it.
    pub fn upload_of(&self, device: u64, inode: u64) -> Result<Option<String>> {
        let sql = "SELECT id FROM files WHERE device = ?1 AND inode = ?2";
        let (device, inode) = (device.cast_signed(), inode.cast_signed());
        let id = self.db().query_row(sql, [device, inode], |row| row.get(0));
        Ok(id.optional()?)
    }

    /// `false` if it wasn't there.
    pub fn delete_upload(&self, id: &str) -> Result<bool> {
        Ok(self.db().execute("DELETE FROM files WHERE id = ?1", [id])? > 0)
    }
}

fn read(row: &Row) -> rusqlite::Result<Upload> {
    Ok(Upload {
        id: row.get(0)?,
        path: row.get(1)?,
        bytes: row.get::<_, i64>(2)?.cast_unsigned(),
        created_at: row.get(3)?,
        purpose: row.get(4)?,
        device: row.get::<_, i64>(5)?.cast_unsigned(),
        inode: row.get::<_, i64>(6)?.cast_unsigned(),
    })
}
