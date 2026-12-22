//! Which model answers, and who takes over if it can't, the same for every model and place. Each
//! turn begins at the top of the line again, and those that rest (`providers/rests.rs`) go last.

use std::collections::HashMap;

use super::{
    Personal, Wanted,
    providers::Trouble,
    settings::{Entry, MOST, Settings, rank},
    turn::Why,
};
use crate::objects::Item;

/// Our own kind of item: from here on, another model answers. That's only for clients. No model ever
/// reads it.
pub const SWITCH: &str = "starfen:model_switch";

/// The reason for a switch if someone is back. All the others say what's wrong.
const BACK: &str = "recovered";

/// Who answers in a turn, and how much they think. What the user didn't decide, the agent can change.
#[derive(Clone)]
pub struct Choice {
    pub line: Line,
    /// Each of them does as much of that as it can.
    pub effort: Option<String>,
    pub keeps_model: bool,
    pub keeps_effort: bool,
}

/// Who answers, and who comes after them.
#[derive(Clone)]
pub struct Line {
    /// What the agent calls it: the name of a line, or the ID of a model.
    pub called: String,
    /// In the order that the user wants, each with what's wrong, if that's known.
    all: Vec<(Entry, Option<Trouble>)>,
    /// Who can still be asked, by their place in there. The first one is asked now, so there's
    /// always one.
    left: Vec<usize>,
}

/// Another model answers than the last time.
#[derive(Debug, PartialEq)]
pub struct Switch {
    /// Their IDs.
    pub from: String,
    pub to: String,
    pub reason: &'static str,
}

/// Who can't answer in a conversation, and who does that instead, as far as the user knows. These
/// are IDs.
#[derive(Default)]
pub struct StandIns(HashMap<String, String>);

impl Personal {
    /// Who answers in a turn, and how much they think: what the user chose for this conversation,
    /// or else the strong line if they brought this about, and the fast one if not.
    pub fn choose(&self, why: &Why, wanted: &Wanted) -> Result<Choice, Trouble> {
        let settings = self
            .settings()
            .map_err(|error| Trouble::Over(format!("{error:#}.")))?;
        let is_alone = why.is_alone();
        let (model, effort) = match why {
            Why::Due(due) => {
                // If it planned something that needs more, the rest gets that too.
                let model = due.automations.iter().find_map(|one| one.model.clone());
                let efforts = due.automations.iter().filter_map(|one| one.effort.clone());
                (model, efforts.max_by_key(|effort| rank(effort)))
            }
            _ if is_alone => (None, None),
            _ => wanted.clone(),
        };
        // A model can be gone by now, and nobody knows every word for how much to think.
        let model = model.filter(|model| settings.has_model(model));
        let effort = effort.filter(|effort| rank(effort).is_some());
        let called = model.as_deref().unwrap_or(why.line());
        Ok(Choice {
            line: self.line_up(&settings, called, why)?,
            keeps_model: !is_alone && model.is_some(),
            keeps_effort: !is_alone && effort.is_some(),
            effort: effort.or_else(|| Some(settings.effort.clone())),
        })
    }

    /// The model that's called like this, or the ones in that line. After that, it's the usual line.
    pub fn line_up(&self, settings: &Settings, called: &str, why: &Why) -> Result<Line, Trouble> {
        let is_ready = |one: &&Entry| self.providers.is_ready(&one.provider);
        let mut all = settings.line(called, why.line());
        if !all.iter().any(|one| is_ready(&one)) {
            // Anyone else who may be used is better than nobody.
            let others = settings.models.iter().filter(is_ready);
            all.extend(others.take(MOST).cloned());
        }
        let is_ready: Vec<_> = all.iter().map(|one| is_ready(&one)).collect();
        // What the user reads says where they're from, if two have the same name.
        for one in &mut all {
            one.name = settings.label(one);
        }
        let all = all.into_iter().map(|one| {
            let trouble = self.providers.trouble(&one.provider, &one.model);
            (one, trouble)
        });
        match Line::new(called, all.collect(), |place| is_ready[place]) {
            Some(line) => Ok(line),
            None if settings.models.is_empty() => Err(Trouble::NoModel),
            None => Err(Trouble::SignedOut),
        }
    }
}

impl Line {
    /// `None` if there's nobody to ask.
    fn new(
        called: &str,
        all: Vec<(Entry, Option<Trouble>)>,
        can_be_asked: impl Fn(usize) -> bool,
    ) -> Option<Self> {
        let mut left: Vec<_> = (0..all.len())
            .filter(|place| can_be_asked(*place))
            .collect();
        // If nobody else can, it's worth asking them anyway. Maybe the user did something about it.
        left.sort_by_key(|place| all[*place].1.is_some());
        (!left.is_empty()).then(|| Self {
            called: called.into(),
            all,
            left,
        })
    }

    /// Whom to ask now.
    pub fn entry(&self) -> &Entry {
        &self.all[self.left[0]].0
    }

    /// Whether that's the one that should answer, and not someone who took over.
    pub fn is_first(&self) -> bool {
        self.left[0] == 0
    }

    /// Whether nobody could take over.
    pub fn is_last(&self) -> bool {
        self.left.len() == 1
    }

    /// Whoever was asked can't answer, so it's the next one's turn. If there is none, this is what
    /// the user should know.
    pub fn pass_on(&mut self, trouble: Trouble) -> Result<(), Trouble> {
        self.all[self.left[0]].1 = Some(trouble);
        if self.is_last() {
            return Err(self.nobody());
        }
        self.left.remove(0);
        Ok(())
    }

    /// What's wrong with each of them. What the user can do about that comes at the end, one thing in
    /// each line.
    fn nobody(&self) -> Trouble {
        if let [(_, Some(trouble))] = &self.all[..] {
            return trouble.clone();
        }
        let mut kinds: Vec<(&str, Vec<&str>, &Trouble)> = Vec::new();
        let mut remedies = Vec::new();
        for (one, trouble) in &self.all {
            let Some(trouble) = trouble else { continue };
            let word = word(trouble);
            // What else can go wrong is different each time.
            let known = kinds.iter_mut().find(|(kind, ..)| *kind == word);
            match known.filter(|_| word != "error") {
                Some((_, names, _)) => names.push(&one.name),
                None => kinds.push((word, vec![&one.name], trouble)),
            }
            let remedy = trouble.remedy().map(|remedy| remedy.to_string());
            remedies.extend(remedy.filter(|remedy| !remedies.contains(remedy)));
        }
        let reasons = kinds.iter().map(|(_, names, trouble)| say(names, trouble));
        let reasons: Vec<_> = reasons.collect();
        let mut lines = vec![NOBODY.to_owned(), reasons.join(" ")];
        lines.append(&mut remedies);
        Trouble::Over(lines.join("\n"))
    }

    /// Whether someone else answers than the last time, as far as the user knows.
    pub fn switch(&self, stand_ins: &StandIns) -> Option<Switch> {
        let (own, now) = (&self.all[0].0.id, &self.entry().id);
        let last = stand_ins.instead_of(own).unwrap_or(own);
        if last == now {
            return None;
        }
        let place = |id: &str| self.all.iter().position(|(one, _)| one.id == id);
        // It's someone who comes before whoever answered the last time, so they're back.
        if now == own || place(last) > place(now) {
            return Some(Switch {
                from: last.into(),
                to: now.clone(),
                reason: BACK,
            });
        }
        // Whoever answered the last time may not be in the line any longer.
        let (from, trouble) = &self.all[place(last).unwrap_or(0)];
        Some(Switch {
            from: from.id.clone(),
            to: now.clone(),
            reason: trouble.as_ref().map_or("unavailable", word),
        })
    }
}

/// Clients look for this, because then the next message doesn't help either.
const NOBODY: &str = "Nobody can answer right now.";

/// What's wrong, for clients.
fn word(trouble: &Trouble) -> &'static str {
    match trouble {
        Trouble::UsedUp(..) => "usage_limit",
        Trouble::NoCredit(..) => "no_credits",
        Trouble::Passing(_) | Trouble::BrokeOff => "unavailable",
        Trouble::SignedOut => "signed_out",
        Trouble::Refused(_) => "wrong_key",
        _ => "error",
    }
}

/// What's wrong with these, for people.
fn say(names: &[&str], trouble: &Trouble) -> String {
    let is_one = names.len() == 1;
    let names = match names {
        [others @ .., last] if !is_one => format!("{} and {last}", others.join(", ")),
        _ => names.concat(),
    };
    let choose = |one: &'static str, more: &'static str| if is_one { one } else { more };
    match word(trouble) {
        "usage_limit" => format!("{names} reached {} limit.", choose("its", "their")),
        "no_credits" => format!("{names} {} no credits left.", choose("has", "have")),
        "unavailable" => format!("{names} {} available right now.", choose("isn't", "aren't")),
        "signed_out" => format!("{names} {} you to sign in again.", choose("needs", "need")),
        "wrong_key" => format!("The key for {names} no longer works."),
        _ => format!("{names} couldn't answer: {trouble}"),
    }
}

impl StandIns {
    /// After all the switches in a conversation.
    pub fn after(items: &[Item]) -> Self {
        let mut all = Self::default();
        for item in items.iter().filter(|item| item.kind() == SWITCH) {
            let text = |name: &str| item.body()[name].as_str().unwrap_or_default();
            all.add(text("from"), text("to"), text("reason"));
        }
        all
    }

    /// From here on, `to` answers, also for everyone that `from` was there for.
    pub fn add(&mut self, from: &str, to: &str, reason: &str) {
        for now in self.0.values_mut().filter(|now| *now == from) {
            *now = to.into();
        }
        if reason != BACK {
            self.0.insert(from.into(), to.into());
        }
        self.0.remove(to);
    }

    fn instead_of(&self, own: &str) -> Option<&str> {
        self.0.get(own).map(String::as_str)
    }
}

#[cfg(test)]
mod tests {
    use super::{super::providers::Remedy, *};

    const USAGE: Remedy = Remedy {
        what: "Manage usage",
        url: "https://example.com/usage",
    };

    fn limit() -> Trouble {
        Trouble::UsedUp("No.".into(), Some(USAGE))
    }

    /// A line with these. Those with a trouble rest.
    fn line(all: &[(&str, Option<Trouble>)]) -> Line {
        let all = all.iter().map(|(id, trouble)| {
            let entry = Entry {
                id: (*id).into(),
                name: id.to_uppercase(),
                about: String::new(),
                provider: "chatgpt".into(),
                model: (*id).into(),
            };
            (entry, trouble.clone())
        });
        let all: Vec<_> = all.collect();
        let is_there = all.iter().map(|(_, it)| *it != Some(Trouble::SignedOut));
        let is_there: Vec<_> = is_there.collect();
        Line::new("strong", all, |place| is_there[place]).unwrap()
    }

    /// Who answers in the end, and what the user hears about that. `No` can't answer.
    fn ask(line: &mut Line, stand_ins: &mut StandIns, no: &[&str]) -> Option<String> {
        while no.contains(&&*line.entry().id) {
            line.pass_on(limit()).unwrap();
        }
        let Switch { from, to, reason } = line.switch(stand_ins)?;
        stand_ins.add(&from, &to, reason);
        Some(format!("{from} > {to}: {reason}"))
    }

    #[test]
    fn it_only_says_something_if_someone_else_answers() {
        let mut stand_ins = StandIns::default();
        let mut say = |all: &[(&str, bool)], no: &[&str]| {
            let all = all.iter().map(|(id, rests)| (*id, rests.then(limit)));
            let all: Vec<_> = all.collect();
            ask(&mut line(&all), &mut stand_ins, no)
        };
        let is = |text: &str| Some(text.to_owned());
        let all = |a, b, c| [("a", a), ("b", b), ("c", c)];
        // What's on the page that the user agreed to.
        assert_eq!(say(&all(false, false, false), &[]), None);
        assert_eq!(
            say(&all(false, false, false), &["a"]),
            is("a > b: usage_limit")
        );
        assert_eq!(say(&all(true, false, false), &[]), None);
        assert_eq!(
            say(&all(true, false, false), &["b"]),
            is("b > c: usage_limit")
        );
        assert_eq!(say(&all(false, true, false), &["a"]), None);
        assert_eq!(say(&all(false, true, false), &[]), is("c > a: recovered"));
        assert_eq!(say(&all(false, false, false), &[]), None);

        // Someone in the middle is back first.
        assert_eq!(
            say(&all(false, false, false), &["a", "b"]),
            is("a > c: usage_limit")
        );
        assert_eq!(say(&all(true, false, false), &[]), is("c > b: recovered"));
        // The user took that one out of the line.
        assert_eq!(
            say(&[("a", true), ("c", false)], &[]),
            is("a > c: usage_limit")
        );
        // They chose someone else for now, and later that one can't answer either.
        assert_eq!(say(&[("d", false), ("a", true), ("c", false)], &[]), None);
        assert_eq!(
            say(&[("d", true), ("a", true), ("c", false)], &[]),
            is("d > c: usage_limit")
        );
        assert_eq!(say(&all(true, true, false), &[]), None);
        assert_eq!(say(&all(false, false, false), &[]), is("c > a: recovered"));
        assert_eq!(
            say(&[("d", false), ("a", false)], &[]),
            is("a > d: recovered")
        );

        // First `a` is there for `e`, and then the user wants it the other way round. Someone who
        // takes over isn't the same as someone who's back.
        let e = |e, a| [("e", e), ("a", a)];
        assert_eq!(say(&e(false, false), &["e"]), is("e > a: usage_limit"));
        let a = |a, e| [("a", a), ("e", e)];
        assert_eq!(say(&a(false, false), &["a"]), is("a > e: usage_limit"));
        assert_eq!(say(&a(false, false), &[]), is("e > a: recovered"));
        assert_eq!(say(&e(false, false), &[]), None);
    }

    #[test]
    fn it_knows_that_after_a_restart_too() {
        let item = |from: &str, to: &str, reason: &str| {
            let item =
                serde_json::json!({ "type": SWITCH, "from": from, "to": to, "reason": reason });
            Item::stored(item)
        };
        let items = [
            item("a", "b", "usage_limit"),
            item("d", "b", "error"),
            item("b", "c", "error"),
        ];
        let stand_ins = StandIns::after(&items);
        let all = ["a", "b", "c", "d"].map(|one| stand_ins.instead_of(one));
        assert_eq!(all, [Some("c"), Some("c"), None, Some("c")]);

        let items = [&items[..], &[item("c", "a", BACK)]].concat();
        let stand_ins = StandIns::after(&items);
        let all = ["a", "b", "c", "d"].map(|one| stand_ins.instead_of(one));
        assert_eq!(all, [None, Some("a"), None, Some("a")]);
    }

    #[test]
    fn those_that_rest_come_last() {
        let mut line = line(&[
            ("a", Some(limit())),
            ("b", Some(Trouble::SignedOut)),
            ("c", None),
        ]);
        assert_eq!(line.entry().id, "c");
        assert!(!line.is_first() && !line.is_last());
        // Nobody else can, so it's worth a try.
        line.pass_on(Trouble::Passing("Busy.".into())).unwrap();
        assert!(line.is_first() && line.is_last());
        let nobody = line.pass_on(limit()).unwrap_err();
        let text = "Nobody can answer right now.\nA reached its limit. B needs you to sign in \
                    again. C isn't available right now.\nManage usage: https://example.com/usage";
        assert_eq!(nobody, Trouble::Over(text.into()));
    }

    #[test]
    fn those_with_the_same_trouble_are_named_together() {
        let credits = Trouble::NoCredit("No.".into(), None);
        let mut three = line(&[("a", None), ("b", Some(limit())), ("c", Some(credits))]);
        three.pass_on(limit()).unwrap();
        three.pass_on(limit()).unwrap();
        let text = three.pass_on(Trouble::Lasting("What?".into())).unwrap_err();
        let expected = "Nobody can answer right now.\nA and B reached their limit. C couldn't \
                        answer: What?\nManage usage: https://example.com/usage";
        assert_eq!(text, Trouble::Over(expected.into()));

        // If there's only one, what its place says is enough.
        let alone = line(&[("a", None)]).pass_on(limit());
        assert_eq!(alone, Err(limit()));
    }
}
