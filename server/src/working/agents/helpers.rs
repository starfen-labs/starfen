//! What helpers do: other agents that an agent sent off. An agent that has them keeps them here.

use crate::working::agent::{Action, Deed, DeedStatus, Told};

/// How many steps of a helper are kept, and how many helpers. The oldest go first.
const MOST_STEPS: usize = 200;
const MOST: usize = 50;

#[derive(Default)]
pub struct Helpers {
    all: Vec<Helper>,
}

struct Helper {
    /// What its task is called.
    id: String,
    /// What its own words are marked with, if that's something else.
    mark: String,
    told: Told,
    /// The IDs of the calls of its steps, in the same order.
    calls: Vec<String>,
}

impl Helpers {
    /// One begins, with what it was asked for. One that's there already only learns what is new:
    /// its words can come before its task has a name, and then only its mark is known.
    pub fn begin(&mut self, id: &str, mark: &str, asked: Option<String>) {
        let mut all = self.all.iter_mut();
        if let Some(helper) = all.find(|helper| helper.is(id) || helper.is(mark)) {
            for (known, new) in [(&mut helper.id, id), (&mut helper.mark, mark)] {
                if !new.is_empty() {
                    *known = new.into();
                }
            }
            helper.told.asked = asked.or(helper.told.asked.take());
            return;
        }
        if self.all.len() >= MOST {
            // One whose task never got a name is the least of a loss.
            let nameless = self.all.iter().position(|helper| helper.id.is_empty());
            self.all.remove(nameless.unwrap_or(0));
        }
        self.all.push(Helper {
            id: id.into(),
            mark: mark.into(),
            told: Told {
                asked,
                ..Told::default()
            },
            calls: Vec::new(),
        });
    }

    /// Whether one is called this, by its task or by its mark.
    pub fn has(&self, name: &str) -> bool {
        self.all.iter().any(|helper| helper.is(name))
    }

    /// It calls a tool. What it changes there isn't kept: that can be much, and its agent tells it.
    pub fn does(&mut self, name: &str, call: &str, mut action: Action) {
        let Some(helper) = self.find(name) else {
            return;
        };
        action.changes.clear();
        // The same call can come again, once more is known of it.
        if let Some(place) = helper.calls.iter().position(|one| one == call) {
            helper.told.steps[place].action = action;
            return;
        }
        let status = DeedStatus::InProgress;
        helper.told.steps.push(Deed { action, status });
        helper.calls.push(call.into());
        if helper.calls.len() > MOST_STEPS {
            helper.told.steps.remove(0);
            helper.calls.remove(0);
        }
    }

    /// That call is over.
    pub fn did(&mut self, name: &str, call: &str, failed: bool) {
        let Some(helper) = self.find(name) else {
            return;
        };
        if let Some(place) = helper.calls.iter().position(|one| one == call) {
            helper.told.steps[place].status = match failed {
                true => DeedStatus::Failed,
                false => DeedStatus::Completed,
            };
        }
    }

    /// It says this now. Only its newest words are kept.
    pub fn says(&mut self, name: &str, words: &str) {
        if let Some(helper) = self.find(name).filter(|_| !words.trim().is_empty()) {
            helper.told.output = Some(words.into());
        }
    }

    /// What it did and said so far.
    pub fn told(&self, name: &str) -> Option<Told> {
        let helper = self.all.iter().find(|helper| helper.is(name));
        helper.map(|helper| helper.told.clone())
    }

    /// It's over, so none of its steps goes on. What it did and said.
    pub fn end(&mut self, name: &str) -> Option<Told> {
        let place = self.all.iter().position(|helper| helper.is(name))?;
        let mut told = self.all.remove(place).told;
        for deed in &mut told.steps {
            if deed.status == DeedStatus::InProgress {
                deed.status = DeedStatus::Completed;
            }
        }
        Some(told)
    }

    fn find(&mut self, name: &str) -> Option<&mut Helper> {
        self.all.iter_mut().find(|helper| helper.is(name))
    }
}

impl Helper {
    fn is(&self, name: &str) -> bool {
        !name.is_empty() && (self.id == name || self.mark == name)
    }
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;
    use crate::working::agent::Kind;

    #[test]
    fn a_helper_tells_its_steps_and_its_newest_words() {
        let s = scenario();
        let mut helpers = Helpers::default();
        helpers.begin("t1", "call1", Some(s["work.subtask"].to_owned()));
        assert!(helpers.has("t1") && helpers.has("call1") && !helpers.has(""));

        // Its own lines name it by its mark.
        helpers.does("call1", "c1", Action::new(Kind::Read, ""));
        helpers.does(
            "call1",
            "c1",
            Action::file(Kind::Read, s["files.sheet"].to_owned()),
        );
        helpers.says("call1", &s["work.helper_says"]);
        helpers.says("call1", " ");
        let told = helpers.told("t1").unwrap();
        assert_eq!(told.asked.as_deref(), Some(&s["work.subtask"]));
        assert_eq!(told.output.as_deref(), Some(&s["work.helper_says"]));
        assert_eq!(told.steps.len(), 1);
        assert_eq!(told.steps[0].action.about, s["files.sheet"]);
        assert_eq!(told.steps[0].status, DeedStatus::InProgress);

        helpers.did("call1", "c1", true);
        helpers.does("t1", "c2", Action::new(Kind::Search, ""));
        let told = helpers.end("t1").unwrap();
        let statuses: Vec<_> = told.steps.iter().map(|deed| deed.status).collect();
        assert_eq!(statuses, [DeedStatus::Failed, DeedStatus::Completed]);
        assert!(!helpers.has("t1") && helpers.end("t1").is_none());
    }

    #[test]
    fn only_the_newest_steps_and_helpers_are_kept() {
        let mut helpers = Helpers::default();
        helpers.begin("t1", "", None);
        for call in 0..MOST_STEPS + 5 {
            helpers.does(
                "t1",
                &call.to_string(),
                Action::new(Kind::Search, call.to_string()),
            );
        }
        let told = helpers.told("t1").unwrap();
        assert_eq!(told.steps.len(), MOST_STEPS);
        assert_eq!(told.steps[0].action.about, "5");

        for helper in 0..MOST + 1 {
            helpers.begin(&format!("h{helper}"), "", None);
        }
        assert!(!helpers.has("t1") && !helpers.has("h0") && helpers.has("h1"));
        assert_eq!(helpers.all.len(), MOST);
    }

    #[test]
    fn words_that_come_before_the_task_has_a_name_are_kept() {
        let s = scenario();
        let mut helpers = Helpers::default();
        helpers.begin("", "call1", None);
        helpers.says("call1", &s["work.helper_says"]);
        helpers.begin("t1", "call1", Some(s["work.subtask"].to_owned()));
        let told = helpers.told("t1").unwrap();
        assert_eq!(told.asked.as_deref(), Some(&s["work.subtask"]));
        assert_eq!(told.output.as_deref(), Some(&s["work.helper_says"]));
        assert_eq!(helpers.all.len(), 1);

        // One without a name goes before one with a name, even if it's newer.
        for helper in 0..MOST - 1 {
            helpers.begin("", &format!("call{}", helper + 2), None);
        }
        helpers.begin("t2", "", None);
        assert!(helpers.has("t1") && helpers.has("t2") && !helpers.has("call2"));
    }
}
