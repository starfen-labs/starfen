//! When a conversation gets long, the agent notes what will matter and sums up the older part:
//! once room runs out, or a while after the user left, while the provider still knows it.

use serde_json::{Value, json};

use super::context::{now, size_of, tail};
use crate::objects::Item;

/// If the user doesn't come back, it sums up this many seconds before the provider forgets what it
/// read. The same time after that, it's too late.
const MARGIN: i64 = 5 * 60;

/// This many letters at the end stay as they are.
const KEPT: usize = 20_000;

/// After the user left, it's only worth it for more letters than this.
const WORTH: usize = 30_000;

/// Our own field on a summary: the ID of the first item that still counts, or `null`. Without this
/// field, it's not a summary but a fresh start, and nothing before it counts.
const KEEPS: &str = "keeps_from";

/// Why it sums up now.
#[derive(Clone, Copy, PartialEq)]
pub enum Reason {
    /// The user wants that.
    Asked,
    /// Three quarters of the room are used up.
    Nearly,
    /// What's new has this many letters, and doesn't fit any longer.
    Over(usize),
    /// The user left.
    Left,
}

/// Where to cut a conversation.
#[derive(Debug, PartialEq)]
pub struct Cut {
    /// The ID of the first item that stays as it is.
    pub keeps: Option<String>,
    /// How much of all that was said stays, from 0 to 1.
    pub share: f64,
}

/// Where to cut, if that's worth it. `room` is how many letters fit.
pub fn cut(items: &[Item], room: usize, reason: Reason) -> Option<Cut> {
    let all = size_of(items);
    let kept = KEPT.min(room / 4);
    // If the user asks for it, they want it short.
    let begin = tail(
        items,
        if reason == Reason::Asked {
            kept / 5
        } else {
            kept
        },
    );
    let old = size_of(&items[..begin]);
    let is_worth_it = match reason {
        Reason::Asked => true,
        Reason::Nearly => all >= room / 4 * 3,
        Reason::Over(new) => all + new > room,
        Reason::Left => old >= WORTH.min(room / 4),
    };
    (is_worth_it && old > 0).then(|| Cut {
        keeps: items.get(begin).map(|item| item.id().to_owned()),
        share: (all - old) as f64 / all as f64,
    })
}

/// When to sum up if the user leaves now, and from when on it's too late. `memory` is for how many
/// seconds the provider still knows what it read.
pub fn after(now: i64, memory: i64) -> (i64, i64) {
    (now + memory - MARGIN, now + memory + MARGIN)
}

/// Goes back through a conversation from its last item, for as far as [`latest`] has to know it.
#[derive(Default)]
pub struct Back {
    /// The last summary keeps everything from this item on.
    first: Option<String>,
}

impl Back {
    /// Whether anything from before this item still counts.
    pub fn goes_on(&mut self, item: &Item) -> bool {
        match &self.first {
            Some(first) => item.id() != first,
            None if item.kind() == "compaction" => {
                self.first = item.body()[KEEPS].as_str().map(str::to_owned);
                self.first.is_some()
            }
            None => true,
        }
    }
}

/// The last summary in a conversation, and everything that still counts.
pub fn latest(items: &[Item]) -> (Option<&str>, &[Item]) {
    let Some(place) = items.iter().rposition(|item| item.kind() == "compaction") else {
        return (None, items);
    };
    let item = items[place].body();
    let Some(first) = item.get(KEEPS) else {
        return (None, &items[place + 1..]);
    };
    let first = items[..place]
        .iter()
        .position(|one| Some(one.id()) == first.as_str());
    let summary = item["summary"][0]["text"].as_str();
    (summary, &items[first.unwrap_or(place + 1)..])
}

/// What the agent has to do. `remember` is what its way to remember says about that, if it may
/// write something down now. `wish` is what the user said about it.
pub fn task(remember: Option<&str>, wish: &str) -> String {
    let mut text = String::from(
        "Your conversation got long. Except for the last few messages, you won't see it any \
         longer. The user doesn't wait for anything now, so don't answer them.\n\n",
    );
    if let Some(remember) = remember {
        text.push_str(remember);
        text.push(' ');
    }
    text.push_str(
        "Then write a summary for yourself, so that you can go on as if you had seen all of it:\n\n\
         - What it was about, and what the user wants.\n\
         - What's done, and what came of it. Keep names, numbers, dates, and addresses exactly.\n\
         - What's still open, what you promised, and what comes next.\n\n\
         If there's already a summary of what came before, take over what still matters. Leave out \
         what's settled and what's already in your notes. Be brief: a few short paragraphs or \
         lists, in the language of the user. They can read it too. Write nothing but the summary.",
    );
    if !wish.is_empty() {
        text.push_str("\n\nThe user said about this: ");
        text.push_str(wish);
    }
    text
}

/// What stands in the conversation from now on. `tokens` is how much it had in mind before, and
/// how much it has now.
pub fn item(id: &str, summary: &str, keeps: Option<&str>, tokens: (u64, u64)) -> Value {
    let mut item = fresh_start(id, tokens.0);
    item["summary"][0]["text"] = json!(summary);
    item["tokens"]["after"] = json!(tokens.1);
    item[KEEPS] = json!(keeps);
    item
}

/// The same for when the user wants to begin afresh.
pub fn fresh_start(id: &str, before: u64) -> Value {
    let text = "A fresh start. What it wrote down stays, and you can still find the rest.";
    json!({
        "id": id,
        "type": "compaction",
        "status": "completed",
        "encrypted_content": "",
        "summary": [{ "type": "summary_text", "text": text }],
        "tokens": { "before": before, "after": 0 },
        "at": now(),
    })
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    fn said(id: &str, letters: usize) -> Item {
        let content = json!([{ "type": "input_text", "text": "a".repeat(letters) }]);
        Item::stored(json!({ "id": id, "type": "message", "role": "user", "content": content }))
    }

    #[test]
    fn a_summary_takes_the_place_of_what_came_before() {
        let found = |items: &[Item]| {
            let (summary, rest) = latest(items);
            let ids = rest.iter().map(|item| item.id().to_owned());
            (summary.map(str::to_owned), ids.collect::<Vec<_>>())
        };
        let expect = |summary: Option<&str>, ids: &[&str]| {
            let ids = ids.iter().map(|id| (*id).to_owned());
            (summary.map(str::to_owned), ids.collect::<Vec<_>>())
        };
        let mut items = vec![said("a", 10), said("b", 10), said("c", 10)];
        assert_eq!(found(&items), expect(None, &["a", "b", "c"]));

        let s = scenario();
        let (summary, later) = (&s["chat.summary"], &s["chat.other_summary"]);
        items.push(Item::stored(item("cmp_1", summary, Some("c"), (9, 3))));
        items.push(said("d", 10));
        assert_eq!(found(&items), expect(Some(summary), &["c", "cmp_1", "d"]));

        items.push(Item::stored(item("cmp_2", later, None, (9, 3))));
        assert_eq!(found(&items), expect(Some(later), &[]));

        // After a fresh start, not even the summary counts.
        items.push(Item::stored(fresh_start("cmp_3", 9)));
        items.push(said("e", 10));
        assert_eq!(found(&items), expect(None, &["e"]));
    }

    #[test]
    fn what_came_before_all_that_counts_need_not_be_read() {
        let mut seed = 7_u32;
        let mut pick = |most: usize| {
            seed = seed.wrapping_mul(1_664_525).wrapping_add(1_013_904_223);
            (seed >> 16) as usize % most
        };
        let mut unread = 0;
        for _ in 0..200 {
            let mut items: Vec<Item> = Vec::new();
            for n in 0..pick(30) {
                let (id, before) = (format!("{n}"), pick(n + 2));
                let one = match pick(6) {
                    0 => Item::stored(fresh_start(&id, 9)),
                    // Mostly it keeps something that is there, and else nothing or what is gone.
                    1 => Item::stored(item(&id, &id, Some(&format!("{before}")), (9, 3))),
                    2 => Item::stored(item(&id, &id, None, (9, 3))),
                    _ => said(&id, 10),
                };
                items.push(one);
            }
            let (mut read, mut back) = (Vec::new(), Back::default());
            for item in items.iter().rev() {
                read.push(item.clone());
                if !back.goes_on(item) {
                    break;
                }
            }
            read.reverse();
            let found = |items: &[Item]| {
                let (summary, rest) = latest(items);
                let ids: Vec<_> = rest.iter().map(|item| item.id().to_owned()).collect();
                (summary.map(str::to_owned), ids)
            };
            assert_eq!(found(&read), found(&items));
            unread += items.len() - read.len();
        }
        assert!(unread > 1_000, "{unread}");
    }

    #[test]
    fn it_only_sums_up_if_that_is_worth_it() {
        let items: Vec<_> = (0..5).map(|n| said(&format!("{n}"), 10_000 - 40)).collect();
        let keeps = |room, reason| cut(&items, room, reason).map(|cut| (cut.keeps, cut.share));
        let at = |id: &str, share| Some((Some(id.to_owned()), share));

        assert_eq!(keeps(80_000, Reason::Nearly), None);
        assert_eq!(keeps(60_000, Reason::Nearly), at("4", 0.2));
        assert_eq!(keeps(80_000, Reason::Over(30_000)), None);
        assert_eq!(keeps(80_000, Reason::Over(30_001)), at("3", 0.4));
        assert_eq!(keeps(200_000, Reason::Left), at("3", 0.4));
        assert_eq!(cut(&items[..4], 200_000, Reason::Left), None);

        // The last message doesn't fit into what's kept then.
        assert_eq!(keeps(200_000, Reason::Asked), Some((None, 0.0)));
        assert_eq!(cut(&[said("a", 10)], 200_000, Reason::Asked), None);
    }
}
