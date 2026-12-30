//! Reading a long list a page at a time.

use anyhow::Result;
use rusqlite::{Connection, Row, params};

use super::first;

/// Which part of a list to read.
#[derive(Clone)]
pub struct Page {
    pub limit: u32,
    /// Start after the entry with this ID.
    pub after: Option<String>,
    pub newest_first: bool,
}

pub struct Listing<T> {
    pub data: Vec<T>,
    pub has_more: bool,
}

impl Page {
    /// This part of a list that isn't in the database. `all` is sorted from old to new. `None` if
    /// `after` isn't in it.
    pub fn of<T: Clone>(&self, all: &[T], id: impl Fn(&T) -> &str) -> Option<Listing<T>> {
        let is_after = |entry: &T| self.after.as_deref() == Some(id(entry));
        let limit = self.limit as usize;
        if self.newest_first {
            let end = match self.after {
                Some(_) => all.iter().rposition(is_after)?,
                None => all.len(),
            };
            let start = end.saturating_sub(limit);
            return Some(Listing {
                data: all[start..end].iter().rev().cloned().collect(),
                has_more: start > 0,
            });
        }
        let start = match self.after {
            Some(_) => all.iter().position(is_after)? + 1,
            None => 0,
        };
        let end = all.len().min(start + limit);
        Some(Listing {
            data: all[start..end].to_vec(),
            has_more: end < all.len(),
        })
    }
}

/// A table to list, in the order its rows were added.
pub(super) struct Table {
    pub name: &'static str,
    pub columns: &'static str,
    /// SQL that picks the rows to include. `?1` is the `owner` given to [`Table::list`].
    pub filter: &'static str,
}

impl Table {
    /// `None` if `page.after` isn't in the list.
    pub fn list<T>(
        &self,
        db: &Connection,
        owner: &str,
        page: &Page,
        read: impl Fn(&Row) -> rusqlite::Result<T>,
    ) -> Result<Option<Listing<T>>> {
        let Self {
            name,
            columns,
            filter,
        } = self;
        let mut after = None::<i64>;
        if let Some(id) = &page.after {
            let find = format!("SELECT seq FROM {name} WHERE {filter} AND id = ?2");
            after = first(db, &find, [owner, id], |row| row.get(0))?;
            if after.is_none() {
                return Ok(None);
            }
        }
        let (past, direction, start) = if page.newest_first {
            ("<", "DESC", i64::MAX)
        } else {
            (">", "ASC", 0)
        };
        // SQLite goes right to that place, however far back it is.
        let mut query = db.prepare_cached(&format!(
            "SELECT {columns} FROM {name} WHERE {filter} AND seq {past} ?2
             ORDER BY seq {direction} LIMIT ?3"
        ))?;
        // Ask for one entry too many, to learn whether more follow.
        let from = after.unwrap_or(start);
        let rows = query.query_map(params![owner, from, page.limit + 1], read)?;
        let mut data = rows.collect::<rusqlite::Result<Vec<_>>>()?;
        let limit = page.limit as usize;
        let has_more = data.len() > limit;
        data.truncate(limit);
        Ok(Some(Listing { data, has_more }))
    }
}
