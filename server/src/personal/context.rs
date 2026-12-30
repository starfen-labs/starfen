//! What a model reads: who the agent is, what it knows, and the end of the conversation. What was
//! there once stays the same, and what's new comes last, so it stays cheap. See [`Window`].

use std::collections::HashSet;

use jiff::Timestamp;
use serde_json::{Value, json};

use super::{
    Personal, clock,
    files::{IDENTITY, SOUL, USER},
    history::WAKE,
    scopes,
    settings::Settings,
};
use crate::objects::{Item, name_of, zone};

const RULES: &str = include_str!("rules.md");

/// Results of earlier calls are cut to this many letters.
const OLD_OUTPUT: usize = 1_500;

/// Pictures and files stay in mind for this many turns.
const PICTURES: usize = 4;

/// How many pictures of a screen a model sees at least, and how many more it can become until the
/// older ones go. They go all at once, because the rest has to be read again after that.
const SCREENS: (usize, usize) = (3, 7);

/// What a model has in mind of a conversation.
#[derive(Default)]
pub struct Window {
    /// The ID of the first item in it.
    start: Option<String>,
    /// What comes before that.
    head: String,
    /// What the agent knows about how things are. It knows what it changed itself.
    known: Briefing,
    used_at: i64,
    /// How many tokens all of it was the last time.
    pub tokens: u64,
}

/// Who the agent is, and how things are right now.
#[derive(Clone, Default)]
pub struct Briefing {
    instructions: String,
    /// One part for each thing, so that only what's different has to be told again.
    situation: Vec<String>,
}

impl Window {
    /// The last part of a conversation that fits, always from the beginning of a turn. It begins at
    /// the same place for as long as possible. Then it leaves out half at once.
    pub fn fit<'a>(&mut self, items: &'a [Item], most: usize) -> &'a [Item] {
        let first = self
            .start
            .as_ref()
            .and_then(|start| items.iter().position(|item| item.id() == start));
        let kept = &items[first.unwrap_or(0)..];
        if first.is_some() && size_of(kept) <= most {
            return kept;
        }
        let is_over = size_of(items) > most;
        let begin = tail(items, if is_over { most / 2 } else { most });
        if self.start.is_some() {
            self.head.clear();
        }
        self.start = items.get(begin).map(|item| item.id().to_owned());
        &items[begin..]
    }

    /// What comes first. It stays the same while the provider still knows it (`memory` seconds) and
    /// the agent is unchanged. If only the situation changed, it also returns what to say of that.
    pub fn head(
        &mut self,
        now: Briefing,
        summary: Option<&str>,
        memory: i64,
    ) -> (String, Option<String>) {
        let time = self::now();
        let is_cold = self.head.is_empty() || self.used_at + memory < time;
        self.used_at = time;
        if is_cold || self.known.instructions != now.instructions {
            let mut parts = vec![now.instructions.clone()];
            parts.extend(now.situation.iter().cloned());
            parts.extend(summary.map(|summary| {
                format!(
                    "# What came before\n\nYou and the user said more than you see here. This is \
                     what you wrote down about that. If you need something that isn't in it, look \
                     it up instead of guessing.\n\n{summary}"
                )
            }));
            self.head = parts.join("\n\n");
            self.known = now;
            return (self.head.clone(), None);
        }
        let is_new = |part: &&String| !self.known.situation.contains(part);
        let new: Vec<_> = now.situation.iter().filter(is_new).cloned().collect();
        let news = (!new.is_empty()).then(|| {
            let intro = "This is different now. It takes the place of what you read before.";
            format!("{intro}\n\n{}", new.join("\n\n"))
        });
        (self.head.clone(), news)
    }

    /// The agent knows all of this after a turn, because it heard about it or did it itself.
    pub fn learn(&mut self, now: Briefing) {
        self.known = now;
        self.used_at = self::now();
    }
}

impl Personal {
    pub fn briefing(&self, settings: &Settings) -> Briefing {
        Briefing {
            instructions: self.instructions(settings),
            situation: self.situation(settings),
        }
    }

    /// What rarely changes.
    fn instructions(&self, settings: &Settings) -> String {
        let files = &self.files;
        let zone = name_of(&zone());
        let mut parts = vec![RULES.trim().to_owned(), format!("All times are in {zone}.")];
        let own = [
            ("Who you are", SOUL),
            ("What you're called", IDENTITY),
            ("What you know about the user", USER),
        ];
        // After that, what its way to remember always has in mind. As long as it doesn't have all
        // from the one before, that's there too.
        let before = self.before();
        let before = before.iter().flat_map(|way| way.head());
        let before = before.map(|(_, name)| ("What you learned before", *name));
        let head = self.way().head().iter().copied().chain(before);
        for (title, name) in own.into_iter().chain(head) {
            let text = files.read(name);
            parts.push(format!("# {title}: `{name}`\n\n{}", without_title(&text)));
        }
        if settings.has("models") && !settings.models.is_empty() {
            // Who can't answer right now isn't said here. This has to stay the same for long.
            let lines = [
                (
                    Settings::STRONG,
                    "For talking, and for hard questions that matter.",
                ),
                (Settings::FAST, "For what you do on your own."),
            ];
            let lines = lines.map(|(line, what)| {
                let first = settings.line(line, line).into_iter().next();
                let first = first.map(|one| format!(" It's `{}`.", settings.handle(&one)));
                format!("- `{line}`: {what}{}", first.unwrap_or_default())
            });
            // What each of them is good at, its provider says.
            let models = settings.models.iter().map(|one| {
                let about = Some(&*one.about).filter(|about| !about.is_empty());
                let (id, about) = (settings.handle(one), about.unwrap_or(&one.name));
                format!("- `{id}`: {about}")
            });
            let models: Vec<_> = lines.into_iter().chain(models).collect();
            parts.push(format!(
                "# Your models\n\n{}\n\nThe user doesn't choose between them. You do, and you \
                 don't talk about it. What you begin with is right for most things. Before you help \
                 with something hard that matters to the user, such as a decision or a plan, switch \
                 to `{}`, with the effort `{}`. For a lot of simple work, a light one is enough, if \
                 there's one here.",
                models.join("\n"),
                Settings::STRONG,
                settings.within("max"),
            ));
        }
        parts.join("\n\n")
    }

    /// What can be different each time.
    fn situation(&self, settings: &Settings) -> Vec<String> {
        let mut parts = Vec::new();
        if self.files.name().is_none() {
            let introduced = self.plans().unwrap_or_default().introduced;
            let begin = match introduced.is_some_and(|one| one.kept > 0) {
                true => include_str!("acquainted.md"),
                false => include_str!("newcomer.md"),
            };
            let then = include_str!("tidying.md");
            parts.push(format!("{}\n\n{}", begin.trim(), then.trim()));
        }
        let skills = self.skills(settings);
        let skills = skills.iter().filter(|skill| skill.for_agent);
        let skills: Vec<_> = skills
            .map(|skill| format!("- `{}`: {}", skill.name, skill.about))
            .collect();
        if settings.has("skills") {
            // It also has to hear that the last one is gone.
            let text = match skills.is_empty() {
                true => "There are none yet.".into(),
                false => format!(
                    "Before you do something that one of them is for, open it, and do it that \
                     way.\n\n{}",
                    skills.join("\n")
                ),
            };
            parts.push(format!("# Your skills\n\n{text}"));
        }
        let plans = self.plans().unwrap_or_default();
        let mut plans: Vec<_> = plans
            .automations
            .iter()
            .map(|one| {
                let state = match (one.on, one.next) {
                    (false, _) => ", switched off by the user".to_owned(),
                    (true, Some(next)) => format!(", next at {}", clock::at(next)),
                    (true, None) => String::new(),
                };
                format!("- `{}` {}: {}{state}", one.id, one.title, one.when.say())
            })
            .collect();
        if plans.is_empty() {
            plans.push("There are none yet.".into());
        }
        parts.push(format!("# Your plans\n\n{}", plans.join("\n")));
        parts.extend(scopes::others(self, settings));
        for way in [self.way()].into_iter().chain(self.before()) {
            parts.extend(way.recent(&self.files));
        }
        parts
    }
}

/// Each file has a title of its own, and it's made for people.
pub fn without_title(text: &str) -> &str {
    let text = text.trim();
    match text.starts_with("# ") {
        true => text.split_once('\n').map_or("", |(_, rest)| rest.trim()),
        false => text,
    }
}

/// Something for the agent that isn't from the user.
pub fn note(text: &str) -> Value {
    json!({ "type": "message", "role": "developer", "content": [{ "type": "input_text", "text": text }] })
}

/// Where the last part of a conversation begins that fits in here. It always begins with a turn. If
/// not even the last turn fits, this is the end.
pub fn tail(items: &[Item], mut room: usize) -> usize {
    let mut begin = items.len();
    for (place, item) in items.iter().enumerate().rev() {
        let Some(left) = room.checked_sub(size(item.body())) else {
            break;
        };
        room = left;
        if begins_a_turn(item.body()) {
            begin = place;
        }
    }
    begin
}

pub fn size_of(items: &[Item]) -> usize {
    items.iter().map(|item| size(item.body())).sum()
}

/// About how many letters a model has to read for this, once the turn is over.
pub fn size(item: &Value) -> usize {
    let letters = |value: &Value| value.as_str().map_or(0, |text| text.chars().count());
    match item["type"].as_str() {
        Some("message") => {
            let parts = item["content"].as_array().into_iter().flatten();
            let parts = parts.map(|part| match part["type"].as_str() {
                Some("input_image") => 2_000,
                // Our own: how much there was to read when it came.
                Some("input_file") if part["letters"].is_u64() => {
                    usize::try_from(part["letters"].as_u64().unwrap_or_default())
                        .unwrap_or(usize::MAX)
                }
                Some("input_file") if part["plain_text"].is_null() => {
                    in_pdf(letters(&part["file_data"]))
                }
                _ => letters(&part["text"]) + letters(&part["plain_text"]),
            });
            parts.sum::<usize>() + 40
        }
        Some("function_call") => letters(&item["arguments"]) + 60,
        Some("function_call_output") => letters(&item["output"]).min(OLD_OUTPUT) + 20,
        _ => 0,
    }
}

/// About how many letters a model reads in a PDF. Nobody here knows how much is in it, but a large
/// one has more. `data` is how long it is in base64.
pub fn in_pdf(data: usize) -> usize {
    (data / 10).clamp(4_000, 60_000)
}

/// Reads a file that the user gave, for a model: all of it, or only where it is.
pub type ReadIn<'a> = &'a dyn Fn(&Value, bool) -> Vec<Value>;

/// Whether something is said to the agent here, by the user or by what woke it up.
pub fn begins_a_turn(item: &Value) -> bool {
    item["role"] == "user" || item[WAKE].is_object()
}

/// What was said and done, as in a [`Request`](super::providers::Request), with `now` the turn
/// still on. Results get `results` letters in all, and beyond that the older ones are cut.
pub fn input(
    before: &[Item],
    now: &[Value],
    mut results: usize,
    model: &str,
    read_in: ReadIn,
) -> Vec<Value> {
    let turns = before
        .iter()
        .filter(|item| begins_a_turn(item.body()))
        .count();
    let mut turn = 0;
    let mut input = Vec::new();
    for item in before.iter().map(Item::body) {
        turn += usize::from(begins_a_turn(item));
        input.extend(for_model(item, None, turn + PICTURES > turns, read_in));
    }
    let mut turn: Vec<_> = now.to_vec();
    let mut screens: Vec<_> = turn
        .iter_mut()
        .filter(|item| item["pictures"].is_array())
        .collect();
    let old = screens.len().saturating_sub(SCREENS.0) / SCREENS.1 * SCREENS.1;
    let (old, new) = screens.split_at_mut(old);
    for item in old {
        item["pictures"] = json!(1);
    }
    // What can be pressed on a screen goes with its picture.
    for item in new {
        if let (Some(output), Some(list)) = (item["output"].as_str(), item["list"].as_str()) {
            item["output"] = json!(format!("{output}\n\n{list}"));
        }
    }
    for item in turn.iter_mut().rev() {
        let Some(output) = item["output"].as_str() else {
            continue;
        };
        match results.checked_sub(output.chars().count()) {
            Some(left) => results = left,
            None => (results, item["output"]) = (0, json!(cut(output))),
        }
    }
    let turn = turn.iter();
    input.extend(turn.filter_map(|item| for_model(item, Some(model), true, read_in)));
    complete(input)
}

/// Every call needs a result, and every result a call. After a turn was stopped, some are missing.
fn complete(input: Vec<Value>) -> Vec<Value> {
    let ids = |kind: &str| -> HashSet<String> {
        let items = input.iter().filter(|item| item["type"] == kind);
        items
            .filter_map(|item| item["call_id"].as_str().map(str::to_owned))
            .collect()
    };
    let (calls, outputs) = (ids("function_call"), ids("function_call_output"));
    let has = |ids: &HashSet<String>, item: &Value| {
        ids.contains(item["call_id"].as_str().unwrap_or_default())
    };
    let mut complete = Vec::with_capacity(input.len());
    for item in input {
        let missing = (item["type"] == "function_call" && !has(&outputs, &item)).then(|| {
            json!({ "type": "function_call_output", "call_id": item["call_id"], "output": "This was stopped." })
        });
        if item["type"] != "function_call_output" || has(&calls, &item) {
            complete.push(item);
        }
        complete.extend(missing);
    }
    complete
}

/// One item, with only what a model may know about it. `reader` is the model of a turn that isn't
/// over yet.
fn for_model(
    item: &Value,
    reader: Option<&str>,
    with_pictures: bool,
    read_in: ReadIn,
) -> Option<Value> {
    Some(match item["type"].as_str()? {
        "message" if item["role"] == "assistant" => {
            let text = &item["content"][0]["text"];
            let mut said = json!({ "type": "message", "role": "assistant", "content": [{ "type": "output_text", "text": text }] });
            if item["phase"].is_string() {
                said["phase"] = item["phase"].clone();
            }
            said
        }
        "message" => {
            let mut parts: Vec<_> = item["content"]
                .as_array()?
                .iter()
                .flat_map(|part| readable(part, with_pictures, read_in))
                .collect();
            if let Some(time) = item["at"].as_i64() {
                parts.insert(
                    0,
                    json!({ "type": "input_text", "text": format!("[{}]", clock::at(time)) }),
                );
            }
            let role = match item["role"] == "user" {
                true => "user",
                false => "developer",
            };
            json!({ "type": "message", "role": role, "content": parts })
        }
        "function_call" => {
            let (scope, tool) = (item["namespace"].as_str()?, item["name"].as_str()?);
            json!({ "type": "function_call", "call_id": item["call_id"], "name": tool, "arguments": item["arguments"], "namespace": scope })
        }
        "function_call_output" => {
            let output = item["output"].as_str().unwrap_or_default();
            let mut output = match reader {
                Some(_) => output.to_owned(),
                None => cut(output),
            };
            if item["pictures"].is_number() {
                output.push_str("\n(There was a picture, but it's gone from your mind.)");
            }
            let mut result = json!({ "type": "function_call_output", "call_id": item["call_id"], "output": output });
            if item["pictures"].is_array() {
                result["pictures"] = item["pictures"].clone();
            }
            result
        }
        // Only the model that wrote these can read them, and only until it's done.
        "reasoning" if reader == item["by"].as_str() && !item["sealed"].is_null() => {
            json!({ "type": "reasoning", "sealed": item["sealed"] })
        }
        _ => return None,
    })
}

fn cut(output: &str) -> String {
    match output.char_indices().nth(OLD_OUTPUT) {
        Some((end, _)) => format!("{}… (cut. Ask again if you need the rest.)", &output[..end]),
        None => output.to_owned(),
    }
}

/// A part of a message. Text files become text, and old pictures only a note that there was one.
/// Files that the user gave are read now.
fn readable(part: &Value, with_pictures: bool, read_in: ReadIn) -> Vec<Value> {
    let name = part["filename"].as_str().unwrap_or("a picture");
    if part["type"] == "input_text" {
        return vec![json!({ "type": "input_text", "text": part["text"] })];
    }
    if part["file_id"].is_string() {
        return read_in(part, with_pictures);
    }
    if !with_pictures {
        return vec![json!({ "type": "input_text", "text": format!("({name} was here)") })];
    }
    vec![match part["plain_text"].as_str() {
        Some(text) => {
            json!({ "type": "input_text", "text": format!("The file {name}:\n\n{text}") })
        }
        None => part.clone(),
    }]
}

/// The time now, for something that's written down as it happens.
pub fn now() -> i64 {
    Timestamp::now().as_second()
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    fn said(id: usize, text: &str) -> Item {
        let content = json!([{ "type": "input_text", "text": text }]);
        Item::stored(
            json!({ "id": format!("msg_{id}"), "type": "message", "role": "user", "content": content }),
        )
    }

    #[test]
    fn a_long_conversation_begins_at_the_same_place_until_it_is_full() {
        let mut items: Vec<_> = (0..10).map(|id| said(id, &"a".repeat(400))).collect();
        let size = size(items[0].body());
        let mut window = Window::default();
        assert_eq!(window.fit(&items, 10 * size).len(), 10);

        items.push(said(10, &"a".repeat(400)));
        assert_eq!(window.fit(&items, 10 * size).len(), 5);
        let first = window.fit(&items, 10 * size)[0].id().to_owned();

        items.push(said(11, "b"));
        assert_eq!(window.fit(&items, 10 * size)[0].id(), first);
    }

    #[test]
    fn what_comes_first_stays_as_long_as_someone_remembers_it() {
        let s = scenario();
        let (kind, brief, plans) = (&s["agent.soul"], &s["agent.other_soul"], &s["now.plans"]);
        let (before, during, after) = (&s["now.before"], &s["now.during"], &s["now.after"]);
        let now = |instructions: &str, situation: &str| Briefing {
            instructions: instructions.into(),
            situation: vec![plans.into(), situation.into()],
        };
        let mut window = Window::default();
        let summary = &s["chat.summary"];
        let (first, news) = window.head(now(kind, before), Some(summary), 60);
        assert!(first.starts_with(&format!("{kind}\n\n{plans}\n\n{before}")));
        assert!(first.ends_with(summary));
        assert_eq!(news, None);

        // What the agent did itself is no news. What happened without it comes at the end.
        window.learn(now(kind, during));
        let (head, news) = window.head(now(kind, during), None, 60);
        assert_eq!((&head, news), (&first, None));
        let (head, news) = window.head(now(kind, after), None, 60);
        let news = news.unwrap();
        assert!(head == first && news.ends_with(after) && !news.contains(plans));

        // The user changed something about the agent, or it's too long ago.
        let (head, news) = window.head(now(brief, after), None, 60);
        assert!(head.starts_with(brief) && head.ends_with(after) && news.is_none());
        window.used_at -= 2 * 60;
        let (head, news) = window.head(now(brief, before), None, 60);
        assert!(head.ends_with(before) && news.is_none());
    }

    #[test]
    fn each_call_has_a_result_and_a_thought_is_only_for_who_had_it() {
        let call = json!({ "id": "fc_1", "type": "function_call", "call_id": "call_1", "namespace": "memory", "name": "recall", "arguments": "{}" });
        let lost = json!({ "type": "function_call_output", "call_id": "call_0", "output": "?" });
        let thought = json!({ "type": "reasoning", "by": "a", "sealed": "x" });
        let now = [lost, call, thought];

        let own = input(&[], &now, 100, "a", &|_, _| Vec::new());
        assert_eq!(own.len(), 3, "{own:?}");
        assert_eq!(
            own[0],
            json!({ "type": "function_call", "call_id": "call_1", "name": "recall", "arguments": "{}", "namespace": "memory" })
        );
        assert_eq!(own[1]["output"], "This was stopped.");
        assert_eq!(own[2]["sealed"], "x");
        assert_eq!(input(&[], &now, 100, "b", &|_, _| Vec::new()), own[..2]);
    }

    #[test]
    fn many_results_in_one_turn_make_room_for_the_newest() {
        let call = |id: usize| {
            let call_id = format!("call_{id}");
            [
                json!({ "type": "function_call", "call_id": call_id, "namespace": "memory", "name": "recall", "arguments": "{}" }),
                json!({ "type": "function_call_output", "call_id": call_id, "output": "a".repeat(5_000) }),
            ]
        };
        let now: Vec<_> = (0..4).flat_map(call).collect();
        let input = input(&[], &now, 12_000, "a", &|_, _| Vec::new());
        let sizes = input.iter().filter_map(|item| item["output"].as_str());
        let sizes: Vec<_> = sizes.map(|output| output.chars().count() / 1_000).collect();
        assert_eq!(sizes, [1, 1, 5, 5]);
    }
}
