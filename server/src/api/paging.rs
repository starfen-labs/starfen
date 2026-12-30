//! Lists, a page at a time, the same way for every object.

use axum::Json;
use serde::{Deserialize, Serialize};
use serde_json::Value;

use super::Result;
use crate::{
    objects::{ClientState, Invalid, Item},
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
    /// OpenAI's defaults: 20 entries, newest first, and never more than 100.
    pub fn page(self) -> Result<Page> {
        self.up_to(100)
    }

    /// The same, but a list with short entries can have more of them on a page. To a client that's
    /// far away, each page takes as long as the way there and back.
    pub fn up_to(self, most: u32) -> Result<Page> {
        let limit = self.limit.unwrap_or(20);
        if !(1..=most).contains(&limit) {
            let message = format!("'limit' must be between 1 and {most}.");
            return Err(Invalid::new("limit", message).into());
        }
        Ok(Page {
            limit,
            after: self.after,
            newest_first: self.order != Some(Order::Asc),
        })
    }
}

/// What a list can have in it.
pub trait Entry: Serialize {
    fn id(&self) -> &str;
}

impl Entry for Value {
    fn id(&self) -> &str {
        self["id"].as_str().unwrap_or_default()
    }
}

impl Entry for Item {
    fn id(&self) -> &str {
        self.id()
    }
}

impl Entry for ClientState {
    fn id(&self) -> &str {
        &self.id
    }
}

/// The way OpenAI writes one down.
#[derive(Serialize)]
pub struct List<T> {
    object: &'static str,
    first_id: Option<String>,
    last_id: Option<String>,
    has_more: bool,
    /// Another one whenever anything in the whole list changed, on whichever page.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub version: Option<String>,
    data: Vec<T>,
}

/// `None` means the client asked for entries after one that isn't there.
pub fn list<T: Entry>(found: Option<Listing<T>>) -> Result<Json<List<T>>> {
    let Listing { data, has_more } =
        found.ok_or_else(|| Invalid::new("after", "'after' isn't in this list."))?;
    // What an agent wrote down can be without one.
    let id = |entry: Option<&T>| {
        let id = entry.map(Entry::id).filter(|id| !id.is_empty());
        id.map(str::to_owned)
    };
    Ok(Json(List {
        object: "list",
        first_id: id(data.first()),
        last_id: id(data.last()),
        has_more,
        version: None,
        data,
    }))
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn a_page_tells_where_it_begins_and_ends() {
        let page = |data: Vec<Value>| {
            let found = Listing {
                data,
                has_more: false,
            };
            let Ok(Json(list)) = list(Some(found)) else {
                panic!("it is there");
            };
            json!(list)
        };
        let [first, last, neither] = ["msg_1", "msg_2", ""].map(|id| json!({ "id": id }));
        let all = page(vec![first.clone(), last.clone()]);
        assert_eq!(
            (&all["first_id"], &all["last_id"]),
            (&first["id"], &last["id"])
        );
        for without in [json!({ "id": null }), json!({}), neither] {
            let all = page(vec![first.clone(), without]);
            assert_eq!(
                (&all["first_id"], &all["last_id"]),
                (&first["id"], &Value::Null)
            );
        }
        let none = page(Vec::new());
        assert_eq!(
            (&none["first_id"], &none["last_id"]),
            (&Value::Null, &Value::Null)
        );
    }
}
