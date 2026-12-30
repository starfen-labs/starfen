use anyhow::Result;
use rusqlite::{Connection, Row, params};

use super::{Listing, Page, Store, change, first, page::Table};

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
    /// What the file is, whatever it's called. `inode` is 0 once a newer file has that number.
    pub device: u64,
    pub inode: u64,
}

impl Store {
    /// A file that was just made. If an older one still has its number, that one is gone: Linux
    /// gives the number of a deleted file to the next one. It has none now, so it isn't this one.
    pub fn add_upload(&self, upload: &Upload) -> Result<()> {
        let mut db = self.db();
        let tx = db.transaction()?;
        let (device, inode) = (upload.device.cast_signed(), upload.inode.cast_signed());
        let sql = "UPDATE files SET inode = 0 WHERE device = ?1 AND inode = ?2";
        change(&tx, sql, [device, inode])?;
        change(
            &tx,
            "INSERT INTO files (id, path, bytes, created_at, purpose, device, inode)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
            params![
                upload.id,
                upload.path,
                upload.bytes.cast_signed(),
                upload.created_at,
                upload.purpose,
                device,
                inode,
            ],
        )?;
        let sql = "INSERT INTO attached (file_id) VALUES (?1)";
        change(&tx, sql, [&upload.id])?;
        Ok(tx.commit()?)
    }

    pub fn upload(&self, id: &str) -> Result<Option<Upload>> {
        let sql = format!("SELECT {} FROM files WHERE id = ?1", TABLE.columns);
        self.read(|db| Ok(first(db, &sql, [id], read)?))
    }

    /// `None` if `page.after` doesn't exist.
    pub fn uploads(&self, page: &Page) -> Result<Option<Listing<Upload>>> {
        self.read(|db| TABLE.list(db, "", page, read))
    }

    /// Where files with this many bytes are. The last few that the user gave are enough.
    pub fn uploads_of(&self, bytes: u64) -> Result<Vec<String>> {
        let sql = "SELECT path FROM files WHERE bytes = ?1 ORDER BY seq DESC LIMIT 4";
        self.read(|db| {
            let mut query = db.prepare_cached(sql)?;
            let found = query.query_map([bytes.cast_signed()], |row| row.get(0))?;
            Ok(found.collect::<rusqlite::Result<_>>()?)
        })
    }

    /// Someone moved or renamed it, or saved it anew, which makes it another file to the system.
    pub fn move_upload(&self, id: &str, path: &str, device: u64, inode: u64) -> Result<()> {
        let sql = "UPDATE files SET path = ?2, device = ?3, inode = ?4 WHERE id = ?1";
        let (device, inode) = (device.cast_signed(), inode.cast_signed());
        change(&self.db(), sql, params![id, path, device, inode])?;
        Ok(())
    }

    /// Which one this file is, if the user gave it.
    pub fn upload_of(&self, device: u64, inode: u64) -> Result<Option<String>> {
        let sql = "SELECT id FROM files WHERE device = ?1 AND inode = ?2";
        let (device, inode) = (device.cast_signed(), inode.cast_signed());
        self.read(|db| Ok(first(db, sql, [device, inode], |row| row.get(0))?))
    }

    /// `false` if it wasn't there.
    pub fn delete_upload(&self, id: &str) -> Result<bool> {
        Ok(change(&self.db(), "DELETE FROM files WHERE id = ?1", [id])? > 0)
    }

    /// Note that a conversation was given a file, so that it can go with that.
    pub fn attach(&self, conversation: &str, file: &str) -> Result<()> {
        attach(&self.db(), conversation, file)
    }
}

/// Note that a conversation was given a file, and so was any other with the same session now. If
/// there's no such file, nothing happens.
pub(super) fn attach(db: &Connection, conversation: &str, file: &str) -> Result<()> {
    let sql = "INSERT OR IGNORE INTO attached (file_id, conversation_id)
         SELECT files.id, one.id FROM files, conversations AS own, conversations AS one
         WHERE files.id = ?2 AND own.id = ?1 AND (one.id = own.id
             OR one.metadata ->> '$.session' = own.metadata ->> '$.session')";
    change(db, sql, [conversation, file])?;
    Ok(())
}

/// The files of which it's known that only this conversation was given them.
pub(super) fn only_of(db: &Connection, conversation: &str) -> Result<Vec<String>> {
    let sql = "SELECT file_id FROM attached AS own WHERE conversation_id = ?1
         AND EXISTS (SELECT 1 FROM attached
             WHERE file_id = own.file_id AND conversation_id IS NULL)
         AND NOT EXISTS (SELECT 1 FROM attached
             WHERE file_id = own.file_id AND conversation_id <> ?1)";
    let mut query = db.prepare_cached(sql)?;
    let found = query.query_map([conversation], |row| row.get(0))?;
    Ok(found.collect::<rusqlite::Result<_>>()?)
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
