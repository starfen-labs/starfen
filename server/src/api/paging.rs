//! Lists, a page at a time, the same way for every object.

use axum::Json;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::Result;
use crate::{
    objects::Invalid,
    store::{Listing, Page},
};

/// The options every list accepts.
#[derive(Deserialize)]
pub struct Paging {
    limit: Option<u32>,
    after: Option<String>,
    order: Option<Order>,
}

#[derive(Deserialize, PartialEq)]
#[serde(rename_all = "lowercase")]
enum Order {
    Asc,
    Desc,
}

impl Paging {
    /// OpenAI's defaults: 20 entries, newest first.
    pub fn page(self) -> Result<Page> {
        let limit = self.limit.unwrap_or(20);
        if !(1..=100).contains(&limit) {
            return Err(Invalid::new("limit", "'limit' must be between 1 and 100.").into());
        }
        Ok(Page {
            limit,
            after: self.after,
            newest_first: self.order != Some(Order::Asc),
        })
    }
}

/// `None` means the client asked for entries after one that isn't there.
pub fn list<T: Serialize>(found: Option<Listing<T>>) -> Result<Json<Value>> {
    let Listing { data, has_more } =
        found.ok_or_else(|| Invalid::new("after", "'after' isn't in this list."))?;
    let data: Vec<Value> = data.into_iter().map(|entry| json!(entry)).collect();
    let id = |entry: Option<&Value>| entry.map(|entry| entry["id"].clone());
    Ok(Json(json!({
        "object": "list",
        "first_id": id(data.first()),
        "last_id": id(data.last()),
        "has_more": has_more,
        "data": data,
    })))
}
