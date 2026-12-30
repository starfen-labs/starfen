//! What was said and done, the way clients see it, as in the stream: calls with their results,
//! and what the agent told the user as messages.

use std::{
    collections::{BTreeMap, HashMap},
    ops::{ControlFlow, Range},
};

use anyhow::Result;
use serde_json::{Value, json};

use super::{
    Personal,
    choice::SWITCH,
    context::begins_a_turn,
    scopes::{Call, SENT},
};
use crate::{
    objects::Item,
    store::{Listing, Page},
    working::agent::{Action, Kind},
};

/// Longer results are cut for clients. All of it is only good for a model.
const MOST: usize = 4_000;

/// Our own field on what makes the agent act without a message: why it woke up. With `alone`, the
/// user wasn't there, so what it wrote then was only for itself.
pub const WAKE: &str = "wake";

/// Our own field on what the agent heard about a call that went on by itself: the ID of the call,
/// and what came of it. Without that, it was stopped.
pub const RESULT: &str = "result";

/// Our own fields on what came of a call: these parts of its action, as they were at the time.
const SEEN: [&str; 3] = ["about", "paths", "changes"];

/// What came of calls. Each of these also has its place, because the last one counts.
#[derive(Default)]
struct Results {
    /// By their `call_id`s: what they returned, and whether they failed.
    outputs: HashMap<String, (i64, Output)>,
    /// By their `call_id`s: what people saw of them when they were done, by the names in [`SEEN`].
    /// Maybe there's no way to find that out any longer, such as which button it was.
    seen: HashMap<String, (i64, Value)>,
    /// By their IDs: the same as `outputs`, but that's what the agent heard later.
    later: HashMap<String, (i64, Output)>,
}

type Output = (String, bool);

impl Personal {
    /// A page of what clients see, or `None` if what it begins after isn't there. The conversation
    /// never ends, so this reads only that part. With `until`, nothing from that item on counts.
    pub fn shown(
        &self,
        conversation: &str,
        page: &Page,
        until: Option<&str>,
    ) -> Result<Option<Listing<Item>>> {
        let placed = |id: &str| self.store.placed(conversation, id);
        let end = until.map(placed).transpose()?.flatten();
        let end = end.map_or(i64::MAX, |(place, _)| place);
        let mut places = 0..end;
        if let Some(after) = &page.after {
            let after =
                placed(after)?.filter(|(place, item)| *place < end && is_shown(item.body()));
            let Some((after, _)) = after else {
                return Ok(None);
            };
            match page.newest_first {
                true => places.end = after,
                false => places.start = after + 1,
            }
        }
        let limit = page.limit as usize;
        self.look(conversation, places, page.newest_first, limit, end)
            .map(Some)
    }

    /// One of the things that clients see.
    pub fn shown_one(&self, conversation: &str, id: &str) -> Result<Option<Item>> {
        let Some((place, _)) = self.store.placed(conversation, id)? else {
            return Ok(None);
        };
        let found = self.look(conversation, place..place + 1, false, 1, i64::MAX)?;
        Ok(found.data.into_iter().next())
    }

    /// What clients see of what's at some places, up to a limit. What came of calls can be elsewhere,
    /// up to `end`.
    fn look(
        &self,
        conversation: &str,
        places: Range<i64>,
        newest_first: bool,
        limit: usize,
        end: i64,
    ) -> Result<Listing<Item>> {
        let mut found = Vec::new();
        let mut results = Results::default();
        // Where turns begin, and whether the agent was alone in them.
        let mut turns = BTreeMap::new();
        let mut seen = places.clone();
        let store = &self.store;
        store.walk(conversation, places, newest_first, |(place, item)| {
            match newest_first {
                true => seen.start = place,
                false => seen.end = place + 1,
            }
            let item = item.into_body();
            if begins_a_turn(&item) {
                turns.insert(place, is_alone(&item));
            }
            results.learn(place, &item);
            if is_shown(&item) {
                found.push((place, item));
            }
            match found.len() > limit {
                true => ControlFlow::Break(()),
                false => ControlFlow::Continue(()),
            }
        })?;
        let has_more = found.len() > limit;
        found.truncate(limit);

        let calls = found.iter().map(|(_, item)| item);
        let calls = calls.filter(|item| item["type"] == "function_call");
        let calls = calls.flat_map(|call| [call["id"].as_str(), call["call_id"].as_str()]);
        let calls: Vec<_> = calls.flatten().collect();
        if !calls.is_empty() {
            let elsewhere = store.about_calls(conversation, &calls, seen.clone())?;
            for (place, item) in elsewhere.iter().filter(|(place, _)| *place < end) {
                results.learn(*place, item.body());
            }
        }
        // Only the beginning of a turn says whether the user was there.
        let begins = turns.first_key_value().map(|(place, _)| *place);
        let is_before = |place: i64| begins.is_none_or(|begins| place < begins);
        if found
            .iter()
            .any(|(place, item)| is_before(*place) && item["role"] == "assistant")
        {
            store.walk(conversation, 0..seen.start, true, |(place, item)| {
                if !begins_a_turn(item.body()) {
                    return ControlFlow::Continue(());
                }
                turns.insert(place, is_alone(item.body()));
                ControlFlow::Break(())
            })?;
        }
        let shown = found.into_iter().map(|(place, item)| {
            let turn = turns.range(..=place).next_back();
            Item::stored(self.show(item, turn.is_some_and(|(_, is_alone)| *is_alone), &results))
        });
        Ok(Listing {
            data: shown.collect(),
            has_more,
        })
    }

    /// An item that clients see, the way they see it.
    fn show(&self, item: Value, is_alone: bool, results: &Results) -> Value {
        match (item["type"].as_str(), item["role"].as_str()) {
            (Some("message"), Some("user")) => item,
            (Some("message"), Some("assistant")) => match is_alone && item["told"] != true {
                true => thought(&item["id"], &item["content"][0]["text"]),
                false => item,
            },
            (Some("message"), _) => {
                let about = item[WAKE]["about"].as_str().unwrap_or_default();
                let action = json!(Action::new(Kind::Wake, about));
                let done = (String::new(), false);
                let mut woke = call(&item["id"], "wake", "{}", action, Some(&done));
                woke["at"] = item["at"].clone();
                woke
            }
            (Some("reasoning"), _) => thought(&item["id"], &item["summary"][0]["text"]),
            (Some("function_call"), _) => {
                let [id, call_id] = ["id", "call_id"].map(|name| words(&item[name]));
                let later = results.later.get(id).or(results.outputs.get(call_id));
                let seen = results.seen.get(call_id).map(|(_, seen)| seen);
                self.shown_call(&item, later.map(|(_, output)| output), seen)
            }
            _ => item,
        }
    }

    /// `seen` is what people saw of it when it was done.
    fn shown_call(&self, item: &Value, output: Option<&Output>, seen: Option<&Value>) -> Value {
        let [id, scope, tool, arguments] =
            ["id", "namespace", "name", "arguments"].map(|name| words(&item[name]));
        let input: Value = serde_json::from_str(arguments).unwrap_or_default();
        let was_sent = output.is_some_and(|(output, _)| output == SENT);
        if scope == "contact" && tool == "tell" && was_sent {
            return message(&item["id"], words(&input["text"]));
        }
        let input = &input;
        let mut action = json!(self.describe(scope, Call::new(id, tool, input)));
        for name in SEEN {
            let part = seen.map_or(&Value::Null, |seen| &seen[name]);
            if !part.is_null() {
                action[name] = part.clone();
            }
        }
        call(&item["id"], tool, arguments, action, output)
    }
}

impl Results {
    /// What an item says about a call, if it does.
    fn learn(&mut self, place: i64, item: &Value) {
        let read = |of: &Value| (words(&of["output"]).to_owned(), of["failed"] == true);
        if item["type"] == "function_call_output" {
            let call = words(&item["call_id"]);
            let part = |name: &str| (name.to_owned(), item[name].clone());
            keep_last(&mut self.seen, call, place, || {
                SEEN.map(part).into_iter().collect()
            });
            // The others only tell the agent why there's nothing yet.
            if item["status"] == "completed" {
                keep_last(&mut self.outputs, call, place, || read(item));
            }
        }
        let result = &item[RESULT];
        if result["output"].is_string() {
            keep_last(&mut self.later, words(&result["id"]), place, || {
                read(result)
            });
        }
    }
}

fn keep_last<T>(
    known: &mut HashMap<String, (i64, T)>,
    id: &str,
    place: i64,
    read: impl FnOnce() -> T,
) {
    if known.get(id).is_none_or(|(last, _)| *last < place) {
        known.insert(id.into(), (place, read()));
    }
}

fn is_shown(item: &Value) -> bool {
    match item["type"].as_str() {
        Some("message") => {
            let is_said = item["role"] == "user" || item["role"] == "assistant";
            is_said || item[WAKE]["about"].is_string()
        }
        Some("reasoning" | "function_call" | "compaction" | SWITCH) => true,
        _ => false,
    }
}

/// Whether the user isn't there in the turn that an item begins.
fn is_alone(item: &Value) -> bool {
    item["role"] != "user" && item[WAKE]["alone"] == true
}

/// What the agent said, as OpenAI writes it.
pub fn message(id: &Value, text: &str) -> Value {
    json!({
        "id": id,
        "type": "message",
        "status": "completed",
        "role": "assistant",
        "content": [{ "type": "output_text", "text": text, "annotations": [], "logprobs": [] }],
    })
}

fn thought(id: &Value, text: &Value) -> Value {
    let summary = text
        .as_str()
        .map(|text| json!({ "type": "summary_text", "text": text }));
    let summary: Vec<_> = summary.into_iter().collect();
    json!({ "id": id, "type": "reasoning", "status": "completed", "summary": summary })
}

fn call(
    id: &Value,
    name: &str,
    arguments: &str,
    action: Value,
    output: Option<&(String, bool)>,
) -> Value {
    let (status, output, error) = match output {
        Some((output, false)) => ("completed", json!(cut(output)), Value::Null),
        Some((reason, true)) => {
            let content = json!([{ "type": "text", "text": cut(reason) }]);
            let error = json!({ "type": "mcp_tool_execution_error", "content": content });
            ("failed", Value::Null, error)
        }
        None => ("incomplete", Value::Null, Value::Null),
    };
    json!({
        "id": id,
        "type": "mcp_call",
        "status": status,
        "server_label": super::ID,
        "name": name,
        "action": action,
        "arguments": arguments,
        "output": output,
        "error": error,
        "approval_request_id": null,
    })
}

pub fn cut(output: &str) -> String {
    match output.char_indices().nth(MOST) {
        Some((end, _)) => format!("{}\n…", &output[..end]),
        None => output.to_owned(),
    }
}

fn words(value: &Value) -> &str {
    value.as_str().unwrap_or_default()
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use super::*;
    use crate::{
        computers::{self, Computers},
        objects::{Conversation, Metadata, new_id},
        personal::providers::Sources,
        store::Store,
        working::agent::Agent,
    };

    /// A conversation in which everything happens that can, in an order that `pick` chooses.
    fn made_up(mut pick: impl FnMut(usize) -> usize) -> Vec<Item> {
        let mut items = Vec::new();
        let mut open = Vec::new();
        for turn in 0..40 {
            let said = |role: &str| json!({ "type": "message", "role": role, "content": [{ "text": format!("{turn}") }] });
            let mut began = said(["user", "developer"][pick(2)]);
            if began["role"] != "user" {
                began[WAKE] = json!({ "alone": pick(3) > 0 });
                if pick(3) > 0 {
                    began[WAKE]["about"] = json!(format!("{turn}"));
                }
            }
            items.push(began);
            for round in 0..pick(4) {
                if pick(2) == 0 {
                    items.push(json!({ "type": "reasoning", "summary": [{ "text": "?" }] }));
                }
                if pick(3) == 0 {
                    let mut words = said("assistant");
                    words["told"] = json!(pick(3) == 0);
                    items.push(words);
                }
                let calls =
                    (0..pick(4)).map(|call| (new_id("fc"), format!("{turn}-{round}-{call}")));
                let calls: Vec<_> = calls.collect();
                for (id, call_id) in &calls {
                    let (scope, tool) =
                        [("contact", "tell"), ("memory", "recall"), ("gone", "it")][pick(3)];
                    items.push(
                        json!({ "id": id, "type": "function_call", "call_id": call_id,
                        "namespace": scope, "name": tool, "arguments": "{\"text\": \"!\"}" }),
                    );
                }
                if pick(6) == 0 {
                    items.push(said("user")); // They don't wait until it's done.
                }
                for (id, call_id) in calls {
                    let status = ["completed", "completed", "in_progress", "incomplete"][pick(4)];
                    let words = [SENT, "1", "2"][pick(3)];
                    let mut output = json!({ "type": "function_call_output", "status": status,
                        "call_id": call_id, "output": words, "failed": pick(4) == 0 });
                    if pick(2) == 0 {
                        output["about"] = json!(format!("about {turn}"));
                        output["changes"] = json!([turn]);
                    }
                    (0..[1, 1, 1, 1, 0, 2][pick(6)]).for_each(|_| items.push(output.clone()));
                    if status == "in_progress" || pick(9) == 0 {
                        open.push(id);
                    }
                }
            }
            if !open.is_empty() && pick(3) == 0 {
                let id = open.swap_remove(pick(open.len()));
                let mut news = said("developer");
                news[RESULT] = match pick(3) {
                    0 => json!({ "id": id }), // It was stopped.
                    failed => json!({ "id": id, "output": "later", "failed": failed == 1 }),
                };
                items.push(news);
            }
            if pick(8) == 0 {
                let kind = ["compaction", SWITCH][pick(2)];
                items.push(json!({ "type": kind }));
            }
        }
        let with_id = items.into_iter().map(|mut item| {
            if item["id"].is_null() {
                item["id"] = json!(new_id("item"));
            }
            Item::stored(item)
        });
        with_id.collect()
    }

    #[tokio::test]
    async fn a_page_is_the_same_as_if_all_of_the_conversation_was_read() {
        let dir = tempfile::tempdir().unwrap();
        let store = Arc::new(Store::open(&dir.path().join("starfen.db")).unwrap());
        let sources = computers::Sources {
            limactl: Some(dir.path().join("limactl")),
            debian: "http://127.0.0.1:9".into(),
        };
        let computers = Computers::open(dir.path(), sources).unwrap();
        let sources = Sources::default(); // It has no key, so it asks nobody.
        let agent = Personal::open(dir.path(), store.clone(), computers, sources).unwrap();
        let mut seed = 7_u32;
        let mut pick = |most: usize| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 16) as usize % most
        };
        // Calls have the same `call_id`s in all of them.
        let all = [(); 3].map(|()| (Conversation::new(Metadata::default()), made_up(&mut pick)));
        for (conversation, _) in &all {
            store.add_conversation(conversation, &[]).unwrap();
        }
        let most = all.iter().map(|(_, items)| items.len()).max().unwrap();
        for part in (0..most).step_by(5) {
            for (conversation, items) in &all {
                let items = &items[part.min(items.len())..items.len().min(part + 5)];
                store.add_items(&conversation.id, items).unwrap();
            }
        }

        let bodies = |items: &[Item]| {
            items
                .iter()
                .map(|one| one.body().clone())
                .collect::<Vec<_>>()
        };
        for (conversation, items) in &all {
            let whole = |items: &[Item]| {
                let mut results = Results::default();
                for (place, item) in (0..).zip(items) {
                    results.learn(place, item.body());
                }
                let mut alone = false;
                let shown = items.iter().map(Item::body).filter_map(|item| {
                    if begins_a_turn(item) {
                        alone = is_alone(item);
                    }
                    let is_shown = is_shown(item);
                    is_shown.then(|| Item::stored(agent.show(item.clone(), alone, &results)))
                });
                shown.collect::<Vec<_>>()
            };
            let shown = whole(items);
            assert!(shown.len() > 100 && shown.len() < items.len());
            let places = items.iter().map(|item| Some(item.id().to_owned()));
            let places = places.chain([None, Some("item_0".into())]);
            for (after, limit) in
                places.flat_map(|after| [1, 7, 40].map(|limit| (after.clone(), limit)))
            {
                for newest_first in [true, false] {
                    let page = Page {
                        limit,
                        after: after.clone(),
                        newest_first,
                    };
                    let found = agent.shown(&conversation.id, &page, None).unwrap();
                    let found = found.map(|found| (bodies(&found.data), found.has_more));
                    let right = page.of(&shown, Item::id);
                    let right = right.map(|right| (bodies(&right.data), right.has_more));
                    assert_eq!(found, right, "{limit} after {after:?}, {newest_first}");
                }
            }
            for (place, item) in items.iter().enumerate() {
                let one = agent.shown_one(&conversation.id, item.id()).unwrap();
                let right = shown.iter().find(|one| one.id() == item.id());
                assert_eq!(one.map(Item::into_body).as_ref(), right.map(Item::body));
                if place % 9 == 0 {
                    let until = Some(item.id().to_owned());
                    let before = agent.history(conversation.id.clone(), until).await.unwrap();
                    assert_eq!(bodies(&before), bodies(&whole(&items[..place])));
                }
            }
        }
    }
}
