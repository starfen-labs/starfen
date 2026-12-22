//! Counts wrong tries, so that nobody can go on guessing. A key or a code is far too long to be
//! guessed anyway. This is for what nobody thought of.

use std::collections::HashMap;

/// For how many seconds wrong tries are counted together.
const SPAN: i64 = 60;
/// How many of them one place may make in that time, and all places together. A place is a
/// network address, as far as a proxy tells it. Everything on this computer is one place.
const EACH: u32 = 10;
const ALL: u32 = 100;
/// How many places to remember at most.
const PLACES: usize = 4096;

#[derive(Default)]
pub struct Guard {
    places: HashMap<String, Tries>,
    all: Tries,
}

#[derive(Clone, Copy, Default)]
struct Tries {
    since: i64,
    wrong: u32,
}

impl Tries {
    /// How many seconds are left to wait, if these were too many.
    fn wait(&self, most: u32, now: i64) -> Option<i64> {
        let left = self.since + SPAN - now;
        (self.wrong >= most && left > 0).then_some(left)
    }

    fn count(&mut self, now: i64) {
        if now >= self.since + SPAN {
            *self = Self {
                since: now,
                wrong: 0,
            };
        }
        self.wrong += 1;
    }
}

impl Guard {
    /// How many seconds this place has to wait before it's heard again, if it was wrong too often.
    pub fn wait(&self, place: &str, now: i64) -> Option<i64> {
        let here = self
            .places
            .get(place)
            .and_then(|tries| tries.wait(EACH, now));
        here.or_else(|| self.all.wait(ALL, now))
    }

    /// Count a wrong try.
    pub fn wrong(&mut self, place: &str, now: i64) {
        if self.places.len() >= PLACES {
            self.places.retain(|_, tries| now < tries.since + SPAN);
        }
        // Someone who makes up places gets nowhere: all of them together have a limit too.
        if self.places.len() < PLACES || self.places.contains_key(place) {
            self.places.entry(place.to_owned()).or_default().count(now);
        }
        self.all.count(now);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_place_that_is_wrong_too_often_has_to_wait() {
        let mut guard = Guard::default();
        for _ in 0..EACH - 1 {
            guard.wrong("100.64.0.7", 1000);
        }
        assert_eq!(guard.wait("100.64.0.7", 1010), None);
        guard.wrong("100.64.0.7", 1010);
        assert_eq!(guard.wait("100.64.0.7", 1010), Some(50));
        assert_eq!(guard.wait("100.64.0.7", 1059), Some(1));
        // Others are still heard, and so is this one after a while.
        assert_eq!(guard.wait("100.64.0.8", 1010), None);
        assert_eq!(guard.wait("100.64.0.7", 1060), None);
        guard.wrong("100.64.0.7", 1060);
        assert_eq!(guard.wait("100.64.0.7", 1061), None);
    }

    #[test]
    fn making_up_places_does_not_help() {
        let mut guard = Guard::default();
        for place in 0..ALL {
            assert_eq!(guard.wait("somewhere new", 1000), None);
            guard.wrong(&place.to_string(), 1000);
        }
        assert_eq!(guard.wait("somewhere new", 1030), Some(30));
        assert_eq!(guard.wait("somewhere new", 1060), None);

        // It doesn't remember without end.
        for place in 0..PLACES * 2 {
            guard.wrong(&place.to_string(), 2000);
        }
        assert!(guard.places.len() <= PLACES);
        guard.wrong("later", 2100);
        assert!(guard.places.len() <= 2);
    }
}
