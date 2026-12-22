//! Reading a long list a page at a time.

use anyhow::Result;
use rusqlite::{Connection, OptionalExtension, Row, params};

/// Which part of a list to read.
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
    pub fn of<T>(&self, mut all: Vec<T>, id: impl Fn(&T) -> &str) -> Option<Listing<T>> {
        if self.newest_first {
            all.reverse();
        }
        if let Some(after) = &self.after {
            let place = all.iter().position(|entry| id(entry) == after)?;
            all.drain(..=place);
        }
        let limit = self.limit as usize;
        let has_more = all.len() > limit;
        all.truncate(limit);
        Some(Listing {
            data: all,
            has_more,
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
            after = db
                .query_row(&find, [owner, id], |row| row.get(0))
                .optional()?;
            if after.is_none() {
                return Ok(None);
            }
        }
        let (past, direction) = if page.newest_first {
            ("<", "DESC")
        } else {
            (">", "ASC")
        };
        let mut query = db.prepare_cached(&format!(
            "SELECT {columns} FROM {name} WHERE {filter} AND (?2 IS NULL OR seq {past} ?2)
             ORDER BY seq {direction} LIMIT ?3"
        ))?;
        // Ask for one entry too many, to learn whether more follow.
        let rows = query.query_map(params![owner, after, page.limit + 1], read)?;
        let mut data = rows.collect::<rusqlite::Result<Vec<_>>>()?;
        let limit = page.limit as usize;
        let has_more = data.len() > limit;
        data.truncate(limit);
        Ok(Some(Listing { data, has_more }))
    }
}
