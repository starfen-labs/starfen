//! Finding what was said.

use std::cmp::Reverse;

use anyhow::Result;
use rusqlite::{OptionalExtension, Row, Transaction, params};

use super::Store;
use crate::objects::now;

/// What someone looks for. Upper and lower case are the same, and a word can be a part of a longer
/// one. So this also works in languages without spaces.
pub struct Words(Vec<String>);

/// Something that was said, and where.
pub struct Found {
    /// The ID of the item.
    pub id: String,
    pub conversation: String,
    pub title: Option<String>,
    pub role: String,
    /// Unix seconds.
    pub at: i64,
    pub text: String,
}

impl Words {
    pub fn of(query: &str) -> Self {
        let words = query.split_whitespace().map(str::to_lowercase);
        Self(words.collect())
    }

    pub fn len(&self) -> usize {
        self.0.len()
    }

    pub fn is_empty(&self) -> bool {
        self.0.is_empty()
    }

    /// How many of them are in a text.
    pub fn count_in(&self, text: &str) -> usize {
        let text = text.to_lowercase();
        let found = self.0.iter().filter(|word| text.contains(word.as_str()));
        found.count()
    }

    /// The part of a long text where the first of them is.
    pub fn cut(&self, text: &str) -> String {
        const AROUND: usize = 160;
        let letters: Vec<_> = text.chars().collect();
        if letters.len() <= 2 * AROUND {
            return text.into();
        }
        let lower = text.to_lowercase();
        let places = self.0.iter().filter_map(|word| lower.find(word.as_str()));
        let place = lower[..places.min().unwrap_or_default()].chars().count();
        let begin = place.saturating_sub(AROUND).min(letters.len());
        let end = (place + AROUND).min(letters.len());
        let (before, after) = (
            if begin > 0 { "…" } else { "" },
            if end < letters.len() { "…" } else { "" },
        );
        let part: String = letters[begin..end].iter().collect();
        format!("{before}{part}{after}")
    }
}

/// What every query here reads, for [`read`].
const FOUND: &str = "SELECT texts.text, texts.at, texts.role, items.id, conversations.id,
         conversations.metadata ->> '$.title'
     FROM texts
     JOIN items USING (seq)
     JOIN conversations ON conversations.id = items.conversation_id";

impl Store {
    /// What was said that has at least `least` of these words: first what has most of them, and
    /// then the newest. With an `agent`, only what was said in conversations with that one.
    pub fn search(
        &self,
        words: &Words,
        least: usize,
        agent: Option<&str>,
        limit: usize,
    ) -> Result<Vec<Found>> {
        let db = self.db();
        // There aren't so many that reading all of them takes long.
        let mut query = db.prepare_cached(&format!(
            "{FOUND} WHERE ?1 IS NULL OR conversations.metadata ->> '$.agent' = ?1
             ORDER BY texts.seq DESC"
        ))?;
        let mut rows = query.query([agent])?;
        let mut found = Vec::new();
        let mut with_all = 0;
        while with_all < limit
            && let Some(row) = rows.next()?
        {
            let count = words.count_in(row.get_ref(0)?.as_str()?);
            if count >= least.max(1) {
                with_all += usize::from(count == words.len());
                found.push((count, read(row)?));
            }
        }
        found.sort_by_key(|(count, _)| Reverse(*count));
        found.truncate(limit);
        Ok(found.into_iter().map(|(_, one)| one).collect())
    }

    /// What was said in a conversation with an agent around a time, the oldest first. It begins a
    /// bit earlier, and most of it comes after that.
    pub fn said_around(&self, agent: &str, time: i64, most: u32) -> Result<Vec<Found>> {
        let db = self.db();
        let sql = "SELECT texts.seq, items.conversation_id FROM texts
             JOIN items USING (seq)
             JOIN conversations ON conversations.id = items.conversation_id
             WHERE conversations.metadata ->> '$.agent' = ?1 AND texts.at >= ?2
             ORDER BY texts.seq LIMIT 1";
        let first = db.query_row(sql, params![agent, time], |row| {
            Ok((row.get::<_, i64>(0)?, row.get::<_, String>(1)?))
        });
        let Some((seq, conversation)) = first.optional()? else {
            return Ok(Vec::new());
        };
        let around = format!(
            "{FOUND} WHERE items.conversation_id = ?1 AND texts.seq >= coalesce((
                 SELECT min(seq) FROM (
                     SELECT texts.seq FROM texts JOIN items USING (seq)
                     WHERE items.conversation_id = ?1 AND texts.seq < ?2
                     ORDER BY texts.seq DESC LIMIT ?3 / 4
                 )), ?2)
             ORDER BY texts.seq LIMIT ?3"
        );
        let mut query = db.prepare_cached(&around)?;
        let rows = query.query_map(params![conversation, seq, most], read)?;
        Ok(rows.collect::<rusqlite::Result<_>>()?)
    }

    /// An agent said this with an item that isn't a message.
    pub fn add_text(&self, item: &str, text: &str) -> Result<()> {
        let sql = "INSERT OR REPLACE INTO texts (seq, at, role, text)
             SELECT seq, ?2, 'assistant', ?3 FROM items WHERE id = ?1";
        self.db().execute(sql, params![item, now(), text])?;
        Ok(())
    }
}

fn read(row: &Row) -> rusqlite::Result<Found> {
    Ok(Found {
        text: row.get(0)?,
        at: row.get(1)?,
        role: row.get(2)?,
        id: row.get(3)?,
        conversation: row.get(4)?,
        title: row.get(5)?,
    })
}

/// The last item that was added says this.
pub(super) fn insert(tx: &Transaction, role: &str, text: &str) -> Result<()> {
    let sql = "INSERT INTO texts (seq, at, role, text) VALUES (?1, ?2, ?3, ?4)";
    let mut insert = tx.prepare_cached(sql)?;
    insert.execute(params![tx.last_insert_rowid(), now(), role, text])?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_long_text_is_cut_around_what_was_found() {
        let text = format!("{}apple{}", "café ".repeat(100), " naïve".repeat(100));
        let part = Words::of("apple").cut(&text);
        let letters = part.chars().count();
        assert!(part.contains("apple") && letters < 330, "{part}");
        assert_eq!(Words::of("tea").cut("Tea, please."), "Tea, please.");
    }
}
