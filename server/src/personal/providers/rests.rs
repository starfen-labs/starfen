//! Who can't answer for a while, and for how long. Only the model that said no rests, never its
//! whole place: often only one of its models is at a limit. The same for every place.

use std::{collections::HashMap, mem::discriminant};

use super::Trouble;

/// How many seconds to wait if it was busy, or couldn't be reached.
const BUSY: i64 = 60;

/// The same if there's nothing left. It's twice as long each time that it's still like that.
const USED_UP: i64 = 10 * 60;

/// After this long, it's always worth another try, whatever the place said.
const MOST: i64 = 4 * 60 * 60;

/// The ID of a place, and one of its models.
pub type Who = (String, String);

#[derive(Default)]
pub struct Rests(HashMap<Who, Rest>);

struct Rest {
    trouble: Trouble,
    /// Without this, the user has to do something first.
    until: Option<i64>,
    /// How many times in a row there was nothing left.
    times: u32,
}

impl Rest {
    fn goes_on(&self, now: i64) -> bool {
        self.until.is_none_or(|until| now < until)
    }
}

impl Rests {
    /// Why a model can't answer now, if that's known.
    pub fn of(&self, who: &Who, now: i64) -> Option<&Trouble> {
        let rest = self.0.get(who).filter(|rest| rest.goes_on(now));
        rest.map(|rest| &rest.trouble)
    }

    /// A model couldn't answer. `wait` is for how many seconds its place wants to be left alone, if
    /// it said that.
    pub fn refused(&mut self, who: &Who, trouble: &Trouble, wait: Option<i64>, now: i64) {
        let before = self.0.get(who);
        let is_same = |rest: &&Rest| discriminant(&rest.trouble) == discriminant(trouble);
        if before.filter(is_same).is_some_and(|rest| rest.goes_on(now)) {
            return; // It was asked anyway, because nobody else could answer either.
        }
        let times = before.map_or(0, |rest| rest.times);
        let (pause, times) = match trouble {
            Trouble::Passing(_) | Trouble::BrokeOff => (Some(BUSY), 0),
            Trouble::UsedUp(..) | Trouble::NoCredit(..) => {
                (Some(USED_UP << times.min(8)), times + 1)
            }
            Trouble::SignedOut | Trouble::Refused(_) => (None, 0),
            // Maybe it's only about this one request.
            _ => return,
        };
        let until = pause.map(|pause| now + wait.unwrap_or(pause).clamp(0, MOST));
        let trouble = trouble.clone();
        let rest = Rest {
            trouble,
            until,
            times,
        };
        self.0.insert(who.clone(), rest);
    }

    /// It answers.
    pub fn answered(&mut self, who: &Who) {
        self.0.remove(who);
    }

    /// The place is gone, or someone signed in there.
    pub fn forget(&mut self, place: &str) {
        self.0.retain(|(one, _), _| one != place);
    }

    /// The place knows the user again.
    pub fn let_in(&mut self, place: &str) {
        let waits_for_user = |rest: &Rest| rest.until.is_none();
        self.0
            .retain(|(one, _), rest| one != place || !waits_for_user(rest));
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn who(place: &str, model: &str) -> Who {
        (place.into(), model.into())
    }

    /// For how long it rests after this, seen from `now`.
    fn rests(rests: &Rests, who: &Who, now: i64) -> i64 {
        let times = (0..).find(|time| rests.of(who, now + time * 30).is_none());
        times.unwrap() * 30
    }

    #[test]
    fn it_rests_longer_each_time_that_nothing_is_left() {
        let limit = Trouble::UsedUp("No.".into(), None);
        let (big, mini) = (who("chatgpt", "big"), who("chatgpt", "mini"));
        let (mut all, mut now) = (Rests::default(), 1_000);
        let mut lengths = Vec::new();
        for _ in 0..7 {
            all.refused(&big, &limit, None, now);
            assert_eq!(all.of(&big, now), Some(&limit));
            lengths.push(rests(&all, &big, now) / 60);
            // Nobody else could answer, so it was asked before that was over.
            all.refused(&big, &limit, None, now + 30);
            now += rests(&all, &big, now);
        }
        assert_eq!(lengths, [10, 20, 40, 80, 160, 240, 240]);
        // The others of the same place may still have something left.
        assert_eq!(all.of(&mini, now), None);

        all.answered(&big);
        all.refused(&big, &limit, None, now);
        assert_eq!(rests(&all, &big, now), 10 * 60);
    }

    #[test]
    fn how_long_it_rests_depends_on_what_is_wrong() {
        let no = || String::from("No.");
        let rest = |trouble: Trouble, wait: Option<i64>| {
            let (mut all, one) = (Rests::default(), who("prov_1", "qwen"));
            all.refused(&one, &trouble, wait, 0);
            rests(&all, &one, 0)
        };
        assert_eq!(rest(Trouble::Passing(no()), None), 60);
        assert_eq!(rest(Trouble::BrokeOff, None), 60);
        assert_eq!(rest(Trouble::NoCredit(no(), None), None), 10 * 60);
        assert_eq!(rest(Trouble::Lasting(no()), None), 0);
        assert_eq!(rest(Trouble::TooLong(no()), None), 0);
        // The place knows better, but not for a whole day.
        assert_eq!(rest(Trouble::Passing(no()), Some(90)), 90);
        assert_eq!(rest(Trouble::Passing(no()), Some(0)), 0);
        assert_eq!(rest(Trouble::UsedUp(no(), None), Some(86_400)), 4 * 60 * 60);
    }

    #[test]
    fn a_wrong_key_waits_for_the_user() {
        let wrong = Trouble::Refused("No.".into());
        let limit = Trouble::UsedUp("No.".into(), None);
        let (one, two) = (who("prov_1", "a"), who("prov_1", "b"));
        let mut all = Rests::default();
        all.refused(&one, &wrong, Some(5), 0);
        all.refused(&two, &limit, None, 0);
        assert_eq!(all.of(&one, i64::MAX), Some(&wrong));
        all.let_in("prov_2");
        assert!(all.of(&one, 0).is_some());
        all.let_in("prov_1");
        assert!(all.of(&one, 0).is_none() && all.of(&two, 0).is_some());
        all.forget("prov_1");
        assert!(all.of(&two, 0).is_none());
    }
}
