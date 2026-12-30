use anyhow::Result;
use rusqlite::{Row, params, types::FromSqlError};
use serde_json::{Value, json};

use super::{Store, change, first};
use crate::objects::Decision;

const COLUMNS: &str = "id, call, asked, answer, at";

impl Store {
    pub fn add_decision(&self, conversation: &str, decision: &Decision) -> Result<()> {
        let sql = "INSERT OR REPLACE INTO decisions (conversation_id, call, id, asked, answer, at)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6)";
        let Decision {
            id,
            call,
            asked,
            answer,
            at,
        } = decision;
        let (asked, answer) = (asked.to_string(), answer.to_string());
        let params = params![conversation, call, id, asked, answer, at];
        change(&self.db(), sql, params)?;
        Ok(())
    }

    /// What the user decided about some calls of a conversation.
    pub fn decisions(&self, conversation: &str, calls: &[&str]) -> Result<Vec<Decision>> {
        let sql = format!(
            "SELECT {COLUMNS} FROM decisions
             WHERE conversation_id = ?1 AND call IN (SELECT value FROM json_each(?2))
             ORDER BY at, id"
        );
        self.read(|db| {
            let mut query = db.prepare_cached(&sql)?;
            let found = query.query_map(params![conversation, json!(calls).to_string()], read)?;
            Ok(found.collect::<rusqlite::Result<_>>()?)
        })
    }

    /// The one with this ID, if it's about something in this conversation.
    pub fn decision(&self, conversation: &str, id: &str) -> Result<Option<Decision>> {
        let sql = format!("SELECT {COLUMNS} FROM decisions WHERE conversation_id = ?1 AND id = ?2");
        self.read(|db| Ok(first(db, &sql, [conversation, id], read)?))
    }
}

fn read(row: &Row) -> rusqlite::Result<Decision> {
    let json = |column: usize| -> rusqlite::Result<Value> {
        let text: String = row.get(column)?;
        Ok(serde_json::from_str(&text).map_err(FromSqlError::other)?)
    };
    Ok(Decision {
        id: row.get(0)?,
        call: row.get(1)?,
        asked: json(2)?,
        answer: json(3)?,
        at: row.get(4)?,
    })
}
