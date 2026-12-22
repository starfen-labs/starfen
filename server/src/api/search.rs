//! `/v1/search`: finding what was said, in all conversations that Starfen keeps itself. Working
//! Agents keep their own. OpenAI's API has no place for this.

use std::sync::Arc;

use axum::{Json, extract::State};
use serde::Deserialize;
use serde_json::{Value, json};

use super::{Result, extract::Query, paging::Paging};
use crate::{
    objects::Invalid,
    store::{Store, Words},
};

#[derive(Deserialize)]
pub struct Search {
    query: String,
}

/// The newest messages with all of these words. `text` is the part where they are.
pub async fn search(
    State(store): State<Arc<Store>>,
    Query(Search { query }): Query<Search>,
    Query(paging): Query<Paging>,
) -> Result<Json<Value>> {
    let words = Words::of(&query);
    if words.is_empty() {
        return Err(Invalid::new("query", "'query' needs a word to look for.").into());
    }
    let limit = paging.page()?.limit as usize;
    let mut found = store.search(&words, words.len(), None, limit + 1)?;
    let has_more = found.len() > limit;
    found.truncate(limit);
    let found = found.into_iter().map(|one| {
        json!({
            "id": one.id,
            "object": "search.result",
            "conversation": one.conversation,
            "title": one.title,
            "role": one.role,
            "at": one.at,
            "text": words.cut(&one.text),
        })
    });
    let found: Vec<_> = found.collect();
    Ok(Json(
        json!({ "object": "list", "data": found, "has_more": has_more }),
    ))
}
