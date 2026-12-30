//! Finding what was said.

use std::str;

use anyhow::Result;
use memchr::memmem::Finder;
use rusqlite::{Connection, Row, Transaction, params};

use super::{Store, change, first};
use crate::objects::now;

/// What someone looks for. Upper and lower case are the same, and a word can be a part of a longer
/// one. So this also works in languages without spaces.
pub struct Words {
    all: Vec<String>,
    finders: Vec<Finder<'static>>,
    /// Whether they're found by only making the ASCII letters of a text small. That's much faster.
    are_simple: bool,
    /// Whether they have any of those.
    have_ascii: bool,
    /// Not in a text with one of these.
    odd: Vec<Finder<'static>>,
}

/// The only other letters that become ASCII ones when they're made small: a degree of Kelvin, and
/// a Turkish I.
const ODD: [(char, &str); 2] = [('k', "\u{212a}"), ('i', "\u{130}")];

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
        let all: Vec<_> = query.split_whitespace().map(str::to_lowercase).collect();
        let finders = all.iter().map(|word| Finder::new(word).into_owned());
        let has = |small: char| all.iter().any(|word| word.contains(small));
        let is_ascii = |letter: char| letter.is_ascii_alphabetic();
        let odd = ODD.iter().filter(|(small, _)| has(*small));
        Self {
            finders: finders.collect(),
            are_simple: all.iter().all(|word| word.chars().all(is_simple)),
            have_ascii: all.iter().any(|word| word.contains(is_ascii)),
            odd: odd.map(|(_, odd)| Finder::new(*odd)).collect(),
            all,
        }
    }

    pub fn len(&self) -> usize {
        self.all.len()
    }

    pub fn is_empty(&self) -> bool {
        self.all.is_empty()
    }

    /// How many of them are in a text.
    pub fn count_in(&self, text: &str) -> usize {
        self.count(text.as_bytes(), &mut Vec::new())
    }

    /// The same for one text after the other. `room` is for the text in small letters.
    fn count(&self, text: &[u8], room: &mut Vec<u8>) -> usize {
        let count = |text: &[u8]| {
            let found = self.finders.iter().filter(|word| word.find(text).is_some());
            found.count()
        };
        if self.are_simple && !self.have_ascii {
            return count(text);
        }
        if !self.are_simple || self.odd.iter().any(|odd| odd.find(text).is_some()) {
            return count(String::from_utf8_lossy(text).to_lowercase().as_bytes());
        }
        room.clear();
        room.extend_from_slice(text);
        room.make_ascii_lowercase();
        count(room)
    }

    /// The part of a long text where the first of them is.
    pub fn cut(&self, text: &str) -> String {
        const AROUND: usize = 160;
        let letters: Vec<_> = text.chars().collect();
        if letters.len() <= 2 * AROUND {
            return text.into();
        }
        let lower = text.to_lowercase();
        let places = self.all.iter().filter_map(|word| lower.find(word.as_str()));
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

/// Whether a letter in small letters can only come from itself, or is an ASCII one.
fn is_simple(letter: char) -> bool {
    // A Turkish I becomes two: an i, and this dot above it.
    let is_dot = letter == '\u{307}';
    let is_same = || letter.to_uppercase().eq([letter]) && letter.to_lowercase().eq([letter]);
    letter.is_ascii() || !is_dot && is_same()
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
        // There aren't so many that reading all of them takes long. Where something was said only
        // matters for what's found.
        self.read(|db| {
            let mut texts = db.prepare_cached("SELECT seq, text FROM texts ORDER BY seq DESC")?;
            let mut texts = texts.query([])?;
            let mut found = Vec::new();
            // What has only some of the words, by how many.
            let mut others = vec![Vec::new(); words.len()];
            let mut room = Vec::new();
            while found.len() < limit
                && let Some(row) = texts.next()?
            {
                let count = words.count(row.get_ref(1)?.as_bytes()?, &mut room);
                if count < least.max(1) {
                    continue;
                }
                let seq = row.get(0)?;
                match others.get_mut(count) {
                    Some(others) => others.push(seq),
                    None => found.extend(said(db, seq, agent)?),
                }
            }
            for seq in others.into_iter().rev().flatten() {
                if found.len() >= limit {
                    break;
                }
                found.extend(said(db, seq, agent)?);
            }
            Ok(found)
        })
    }

    /// What was said in a conversation with an agent around a time, the oldest first. It begins a
    /// bit earlier, and most of it comes after that.
    pub fn said_around(&self, agent: &str, time: i64, most: u32) -> Result<Vec<Found>> {
        let begins = "SELECT texts.seq, items.conversation_id FROM texts
             JOIN items USING (seq)
             JOIN conversations ON conversations.id = items.conversation_id
             WHERE conversations.metadata ->> '$.agent' = ?1 AND texts.at >= ?2
             ORDER BY texts.seq LIMIT 1";
        let around = format!(
            "{FOUND} WHERE items.conversation_id = ?1 AND texts.seq >= coalesce((
                 SELECT min(seq) FROM (
                     SELECT texts.seq FROM texts JOIN items USING (seq)
                     WHERE items.conversation_id = ?1 AND texts.seq < ?2
                     ORDER BY texts.seq DESC LIMIT ?3 / 4
                 )), ?2)
             ORDER BY texts.seq LIMIT ?3"
        );
        self.read(|db| {
            let begins = first(db, begins, params![agent, time], |row| {
                Ok((row.get::<_, i64>(0)?, row.get::<_, String>(1)?))
            });
            let Some((seq, conversation)) = begins? else {
                return Ok(Vec::new());
            };
            let mut query = db.prepare_cached(&around)?;
            let rows = query.query_map(params![conversation, seq, most], read)?;
            Ok(rows.collect::<rusqlite::Result<_>>()?)
        })
    }

    /// An agent said this with an item that isn't a message.
    pub fn add_text(&self, item: &str, text: &str) -> Result<()> {
        let sql = "INSERT OR REPLACE INTO texts (seq, at, role, text)
             SELECT seq, ?2, 'assistant', ?3 FROM items WHERE id = ?1";
        change(&self.db(), sql, params![item, now(), text])?;
        Ok(())
    }
}

/// One of the texts, and where that was. `None` if it wasn't with this agent.
fn said(db: &Connection, seq: i64, agent: Option<&str>) -> rusqlite::Result<Option<Found>> {
    let one = format!(
        "{FOUND} WHERE texts.seq = ?1
             AND (?2 IS NULL OR conversations.metadata ->> '$.agent' = ?2)"
    );
    first(db, &one, params![seq, agent], read)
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

/// The item at this place says this.
pub(super) fn insert(tx: &Transaction, seq: i64, role: &str, text: &str) -> Result<()> {
    let sql = "INSERT INTO texts (seq, at, role, text) VALUES (?1, ?2, ?3, ?4)";
    let mut insert = tx.prepare_cached(sql)?;
    insert.execute(params![seq, now(), role, text])?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;
    use crate::objects::{Conversation, Item, Metadata};

    #[test]
    fn a_word_is_found_in_any_letters_as_if_all_of_them_were_small() {
        // Everything that becomes something else is known, so the fast way never misses any.
        let all = (0..=u32::from(char::MAX)).filter_map(char::from_u32);
        for letter in all.filter(|letter| !letter.is_ascii()) {
            for small in letter.to_lowercase().filter(|small| *small != letter) {
                let is_known = ODD.contains(&(small, &*letter.to_string()));
                assert!(!is_simple(small) || is_known, "{letter}");
            }
        }
        let texts = [
            "KELVIN \u{212a} \u{130}stanbul i\u{307}",
            "ΟΔΟΣ Σ ΣΑΣ",
            "Straße ÉTÉ Été",
            // Wide ones: two letters of Chinese, a comma, and an "A" of that width.
            "CAFÉ \u{4e8c}\u{4e00}\u{ff0c}\u{ff21}",
            "k i s é \u{4e00}",
        ];
        let words = [
            "k",
            "i",
            "\u{307}",
            "i\u{307}s",
            "ς",
            "σ",
            "ΣΑΣ",
            "é",
            "ß",
            "\u{4e00}",
            "\u{ff0c}a",
            "\u{ff41}",
            "café",
        ];
        for text in texts {
            for word in words {
                let is_there = text.to_lowercase().contains(&word.to_lowercase());
                let found = Words::of(word).count_in(text);
                assert_eq!(found, usize::from(is_there), "{word} in {text}");
            }
        }
    }

    #[test]
    fn what_has_most_of_the_words_comes_first_and_then_the_newest() {
        let dir = tempfile::tempdir().unwrap();
        let store = Store::open(&dir.path().join("starfen.db")).unwrap();
        let talk = |agent: Option<&str>, texts: &[&str]| {
            let mut metadata = Metadata::default();
            metadata.set("agent", agent);
            let texts = texts
                .iter()
                .map(|text| json!({ "role": "user", "content": text }));
            let items = Item::check_all("items", texts.collect()).unwrap();
            store
                .add_conversation(&Conversation::new(metadata), &items)
                .unwrap();
        };
        talk(Some("a"), &["one", "One two", "two three", "ONE two three"]);
        talk(None, &["three two", "none", "one"]);
        let search = |query: &str, least: usize, agent: Option<&str>, limit: usize| {
            let found = store.search(&Words::of(query), least, agent, limit);
            let texts = found.unwrap().into_iter().map(|one| one.text);
            texts.collect::<Vec<_>>()
        };
        let all = [
            "ONE two three",
            "three two",
            "two three",
            "One two",
            "one",
            "none",
            "one",
        ];
        assert_eq!(search("one two three", 1, None, 9), all);
        assert_eq!(search("one two three", 1, None, 2), all[..2]);
        assert_eq!(search("one two three", 2, None, 9), all[..4]);
        assert_eq!(search("one two three", 3, None, 9), all[..1]);
        assert_eq!(
            search("two three", 1, Some("a"), 9),
            [all[0], all[2], all[3]]
        );
        assert_eq!(search("one", 1, None, 3), ["one", "none", "ONE two three"]);
        assert!(search("", 1, None, 9).is_empty() && search("four", 1, None, 9).is_empty());
    }

    #[test]
    fn a_long_text_is_cut_around_what_was_found() {
        let text = format!("{}apple{}", "café ".repeat(100), " naïve".repeat(100));
        let part = Words::of("apple").cut(&text);
        let letters = part.chars().count();
        assert!(part.contains("apple") && letters < 330, "{part}");
        assert_eq!(Words::of("tea").cut("Tea, please."), "Tea, please.");
    }
}
