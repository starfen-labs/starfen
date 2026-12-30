use std::{
    cell::RefCell,
    ops::{ControlFlow, Range},
};

use anyhow::Result;
use flate2::{Compress, Compression, Decompress, FlushCompress, FlushDecompress, Status};
use memchr::memmem::Finder;
use rusqlite::{
    Row, Transaction, params,
    types::{FromSqlError, ValueRef},
};
use serde_json::{Value, json};

use super::{Listing, Page, Store, change, files, first, page::Table, search};
use crate::objects::Item;

/// From how many bytes on an item is packed. It hardly pays for a shorter one.
const LONG: usize = 1_000;

/// The whole of an item, packed if it's long.
const WHOLE: &str = "coalesce((SELECT body FROM packed WHERE seq = items.seq), body)";

const TABLE: Table = Table {
    name: "items",
    columns: WHOLE,
    filter: "conversation_id = ?1",
};

/// An item with its place among all of them. Those that came later have a higher one.
pub type Placed = (i64, Item);

impl Store {
    /// Add items to the end of a conversation.
    pub fn add_items(&self, conversation: &str, items: &[Item]) -> Result<()> {
        let items = kept(items);
        let mut db = self.db();
        let tx = db.transaction()?;
        insert(&tx, conversation, &items)?;
        Ok(tx.commit()?)
    }

    pub fn item(&self, conversation: &str, id: &str) -> Result<Option<Item>> {
        let sql = format!("SELECT {WHOLE} FROM items WHERE conversation_id = ?1 AND id = ?2");
        self.read(|db| Ok(first(db, &sql, [conversation, id], read)?))
    }

    pub fn has_items(&self, conversation: &str) -> Result<bool> {
        let sql = "SELECT 1 FROM items WHERE conversation_id = ?1 LIMIT 1";
        self.read(|db| Ok(first(db, sql, [conversation], |_| Ok(()))?.is_some()))
    }

    /// `None` if `page.after` isn't in this conversation.
    pub fn items(&self, conversation: &str, page: &Page) -> Result<Option<Listing<Item>>> {
        self.read(|db| TABLE.list(db, conversation, page, read))
    }

    pub fn placed(&self, conversation: &str, id: &str) -> Result<Option<Placed>> {
        let sql = format!("SELECT {WHOLE}, seq FROM items WHERE conversation_id = ?1 AND id = ?2");
        self.read(|db| Ok(first(db, &sql, [conversation, id], placed)?))
    }

    /// Go through what's at some places of a conversation, until `look` has seen enough.
    pub fn walk(
        &self,
        conversation: &str,
        places: Range<i64>,
        newest_first: bool,
        mut look: impl FnMut(Placed) -> ControlFlow<()>,
    ) -> Result<()> {
        let order = if newest_first { "DESC" } else { "ASC" };
        let sql = format!(
            "SELECT {WHOLE}, seq FROM items WHERE conversation_id = ?1 AND seq >= ?2 AND seq < ?3
             ORDER BY seq {order}"
        );
        self.read(|db| {
            let mut query = db.prepare_cached(&sql)?;
            let mut rows = query.query(params![conversation, places.start, places.end])?;
            while let Some(row) = rows.next()? {
                if look(placed(row)?).is_break() {
                    break;
                }
            }
            Ok(())
        })
    }

    /// Those of the last `most` items of a conversation that are of this kind, the oldest first. A
    /// short one that only has the word in it may be there too. Reading all of them takes far longer.
    pub fn naming(&self, conversation: &str, kind: &str, most: u32) -> Result<Vec<Item>> {
        let sql =
            "SELECT body, seq FROM items WHERE conversation_id = ?1 ORDER BY seq DESC LIMIT ?2";
        let whole = format!("SELECT {WHOLE} FROM items WHERE seq = ?1");
        let kind = Finder::new(kind);
        self.read(|db| {
            let mut query = db.prepare_cached(sql)?;
            let mut rows = query.query(params![conversation, most])?;
            let mut found = Vec::new();
            while let Some(row) = rows.next()? {
                if kind.find(row.get_ref(0)?.as_bytes()?).is_some() {
                    found.extend(first(db, &whole, [row.get::<_, i64>(1)?], read)?);
                }
            }
            found.reverse();
            Ok(found)
        })
    }

    /// What refers to calls, by their IDs or their `call_id`s. That can be much later. It leaves out
    /// the places that someone has seen already.
    pub fn about_calls(
        &self,
        conversation: &str,
        calls: &[&str],
        seen: Range<i64>,
    ) -> Result<Vec<Placed>> {
        // Because of the plus, SQLite begins with the calls, and not with the whole conversation.
        let sql = format!(
            "SELECT {WHOLE}, seq FROM items
             WHERE coalesce(body ->> '$.result.id', body ->> '$.call_id')
                 IN (SELECT value FROM json_each(?2))
             AND +conversation_id = ?1 AND NOT (seq >= ?3 AND seq < ?4)"
        );
        self.read(|db| {
            let mut query = db.prepare_cached(&sql)?;
            let params = params![conversation, json!(calls), seen.start, seen.end];
            let found = query.query_map(params, placed)?;
            Ok(found.collect::<rusqlite::Result<_>>()?)
        })
    }

    /// Delete an item and everything after it, if it's in this conversation.
    pub fn delete_from(&self, conversation: &str, id: &str) -> Result<()> {
        let sql = "DELETE FROM items WHERE conversation_id = ?1 AND seq >=
                 (SELECT seq FROM items WHERE conversation_id = ?1 AND id = ?2)";
        change(&self.db(), sql, [conversation, id])?;
        Ok(())
    }

    /// `false` if the item isn't in this conversation.
    pub fn delete_item(&self, conversation: &str, id: &str) -> Result<bool> {
        let sql = "DELETE FROM items WHERE conversation_id = ?1 AND id = ?2";
        Ok(change(&self.db(), sql, [conversation, id])? > 0)
    }
}

/// An item the way it's kept. If it's long, `body` only has what queries look for.
pub(super) struct Kept<'a> {
    item: &'a Item,
    body: String,
    packed: Option<Vec<u8>>,
}

/// Get items ready to be kept. That takes a moment for long ones, so it's done before anything waits
/// for it.
pub(super) fn kept(items: &[Item]) -> Vec<Kept<'_>> {
    let kept = items.iter().map(|item| {
        let body = item.body().to_string();
        let packed = Some(&body).filter(|body| body.len() >= LONG);
        let packed = packed.and_then(|body| pack(body.as_bytes()));
        // Pictures, and what models think, are packed already. They'd only take longer to read.
        let packed = packed.filter(|packed| packed.len() < body.len() / 3 * 2);
        let body = if packed.is_some() { about(item) } else { body };
        Kept { item, body, packed }
    });
    kept.collect()
}

/// What queries look for in an item.
fn about(item: &Item) -> String {
    let body = item.body();
    let result = json!({ "id": body["result"]["id"] });
    json!({ "type": item.kind(), "call_id": body["call_id"], "result": result }).to_string()
}

pub(super) fn insert(tx: &Transaction, conversation: &str, items: &[Kept]) -> Result<()> {
    let sql = "INSERT INTO items (id, conversation_id, body) VALUES (?1, ?2, ?3)";
    let mut insert = tx.prepare_cached(sql)?;
    let mut whole = tx.prepare_cached("INSERT INTO packed (seq, body) VALUES (?1, ?2)")?;
    for Kept { item, body, packed } in items {
        let seq = insert.insert(params![item.id(), conversation, body])?;
        if let Some(packed) = packed {
            whole.execute(params![seq, packed])?;
        }
        if let Some((role, text)) = item.said() {
            search::insert(tx, seq, role, &text)?;
        }
        let parts = item.body()["content"].as_array().into_iter().flatten();
        for file in parts.filter_map(|part| part["file_id"].as_str()) {
            files::attach(tx, conversation, file)?;
        }
    }
    Ok(())
}

thread_local! {
    /// Making these takes longer than to pack or to open most items.
    static PACKER: RefCell<Compress> = RefCell::new(Compress::new(Compression::default(), false));
    static OPENER: RefCell<Decompress> = RefCell::new(Decompress::new(false));
}

/// How long it is, in four bytes, and then all of it, deflated.
fn pack(body: &[u8]) -> Option<Vec<u8>> {
    let mut packed = u32::try_from(body.len()).ok()?.to_le_bytes().to_vec();
    // One that needs more room than this isn't worth it anyway.
    packed.reserve(body.len());
    let done = PACKER.with_borrow_mut(|packer| {
        packer.reset();
        packer.compress_vec(body, &mut packed, FlushCompress::Finish)
    });
    (done.ok()? == Status::StreamEnd).then_some(packed)
}

fn open(packed: &[u8]) -> Option<Vec<u8>> {
    let (length, packed) = packed.split_first_chunk()?;
    let mut body = Vec::with_capacity(u32::from_le_bytes(*length) as usize);
    let done = OPENER.with_borrow_mut(|opener| {
        opener.reset(false);
        opener.decompress_vec(packed, &mut body, FlushDecompress::Finish)
    });
    (done.ok()? == Status::StreamEnd).then_some(body)
}

fn read(row: &Row) -> rusqlite::Result<Item> {
    let body: Value = match row.get_ref(0)? {
        ValueRef::Blob(packed) => {
            let body = open(packed).ok_or(FromSqlError::InvalidType)?;
            serde_json::from_slice(&body).map_err(FromSqlError::other)?
        }
        _ => row.get(0)?,
    };
    Ok(Item::stored(body))
}

fn placed(row: &Row) -> rusqlite::Result<Placed> {
    Ok((row.get(1)?, read(row)?))
}

#[cfg(test)]
mod tests {
    use base64::{Engine, prelude::BASE64_STANDARD};
    use scenarios::scenario;

    use super::*;
    use crate::objects::{Conversation, Metadata};

    fn store() -> (tempfile::TempDir, Store, String) {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(&dir.path().join("starfen.db")).unwrap();
        let conversation = Conversation::new(Metadata::default());
        store.add_conversation(&conversation, &[]).unwrap();
        (dir, store, conversation.id)
    }

    fn packed(store: &Store) -> i64 {
        let count = "SELECT count(*) FROM packed";
        let count = store.read(|db| Ok(first(db, count, [], |row| row.get(0))?));
        count.unwrap().unwrap()
    }

    #[test]
    fn a_long_item_takes_less_room_and_comes_back_as_it_was() {
        let (_dir, store, conversation) = store();
        let answer = &scenario()["chat.answer"];
        let call = |id: &str, output: &str| json!({ "id": id, "type": "mcp_call", "call_id": format!("call_{id}"), "output": output, "error": null });
        let heard = json!({ "id": "c", "type": "starfen:agent_result", "text": answer.repeat(100), "result": { "id": "resp_1" } });
        let all = [call("a", answer), call("b", &answer.repeat(100)), heard];
        let items: Vec<_> = all.iter().cloned().map(Item::stored).collect();
        store.add_items(&conversation, &items).unwrap();
        assert_eq!(packed(&store), 2);
        let kept: i64 = store
            .read(|db| {
                Ok(db.query_row("SELECT sum(length(body)) FROM packed", [], |row| row.get(0))?)
            })
            .unwrap();
        assert!(kept < answer.len() as i64 * 20, "{kept}");

        // However it's read, each letter is there, and each field in its place.
        let same = |found: Vec<Item>, expected: &[Value]| {
            let found: Vec<_> = found
                .into_iter()
                .map(|item| item.into_body().to_string())
                .collect();
            let expected: Vec<_> = expected.iter().map(Value::to_string).collect();
            assert_eq!(found, expected);
        };
        let page = Page {
            limit: 9,
            after: None,
            newest_first: false,
        };
        same(
            store.items(&conversation, &page).unwrap().unwrap().data,
            &all,
        );
        same(
            store
                .item(&conversation, "b")
                .unwrap()
                .into_iter()
                .collect(),
            &all[1..2],
        );
        let (place, item) = store.placed(&conversation, "b").unwrap().unwrap();
        same(vec![item], &all[1..2]);
        let mut walked = Vec::new();
        let look = |(_, item)| {
            walked.push(item);
            ControlFlow::Continue(())
        };
        store
            .walk(&conversation, place..i64::MAX, false, look)
            .unwrap();
        same(walked, &all[1..]);
        same(
            store
                .naming(&conversation, "starfen:agent_result", 9)
                .unwrap(),
            &all[2..],
        );
        let about = store
            .about_calls(&conversation, &["call_b", "resp_1"], 0..0)
            .unwrap();
        same(about.into_iter().map(|(_, item)| item).collect(), &all[1..]);

        // It goes with its item.
        store.delete_from(&conversation, "b").unwrap();
        assert_eq!(packed(&store), 0);
    }

    #[test]
    fn a_picture_stays_as_it_is() {
        let (_dir, store, conversation) = store();
        let mut picture = vec![0; 100_000];
        getrandom::fill(&mut picture).unwrap();
        let picture = BASE64_STANDARD.encode(picture);
        let item = json!({ "id": "a", "type": "message", "picture": picture });
        let items = [Item::stored(item.clone())];
        store.add_items(&conversation, &items).unwrap();
        assert_eq!(packed(&store), 0);
        let kept = store.item(&conversation, "a").unwrap().unwrap();
        assert_eq!(kept.into_body(), item);
    }
}
