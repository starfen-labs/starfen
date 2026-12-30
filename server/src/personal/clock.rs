//! When the agent wakes up: it plans that itself, within what the user set. One countdown that
//! anything waking it starts again, so there's no heartbeat, and the clock asks no model.

use cronexpr::{Crontab, FallbackTimezoneOption, MakeTimestamp, ParseOptions, parse_crontab_with};
use jiff::{Timestamp, civil::DateTime};
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

use super::settings::Settings;
use crate::{
    objects::{here, now, zone},
    random::random_hex,
};

const MINUTE: i64 = 60;

/// A calendar has no room for what comes again within this time.
const CLOSEST: i64 = 5 * MINUTE;

/// What the tidy-up from before is for. How that's done is up to its way to remember.
const TIDY_UP: &str = "Tidy up your memory: go through what's new since the last time, merge \
what's there twice, and drop what's no longer true. Then look ahead, and plan any check-ins that \
are missing. The user doesn't need to hear about this.";

/// What it planned, and when it did something last. All times are Unix time in seconds.
#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(default)]
pub struct Plans {
    pub automations: Vec<Automation>,
    /// The way that it remembers in by now. If the user wants another one, that's news.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub way: Option<String>,
    /// When it was last awake, whatever the reason.
    pub woke_at: i64,
    /// When it and the user last said something to each other.
    pub spoke_at: i64,
    /// When it was last told that this was long ago.
    pub reminded_at: i64,
    /// What it wants to tell the user, but too soon after the last time.
    pub held: Vec<String>,
    /// When the user was introduced to it, if they were.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub introduced: Option<Introduced>,
}

/// The user was introduced, or said that they'd rather tell it themselves.
#[derive(Clone, Copy, Debug, Deserialize, Serialize)]
pub struct Introduced {
    pub at: i64,
    /// How many things about them it knows from that.
    pub kept: usize,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Automation {
    pub id: String,
    pub title: String,
    /// What it wants to do then, in its own words.
    pub task: String,
    /// The ways to remember that it takes over from then, if that's what it's for.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub from: Vec<String>,
    pub when: When,
    /// The model to use, and how much to think. Without them, it's as always when it wakes up.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub effort: Option<String>,
    #[serde(default = "yes")]
    pub on: bool,
    /// The user was there when it planned this, so it comes at exactly that time.
    #[serde(default)]
    pub exact: bool,
    /// When it's due.
    pub next: Option<i64>,
    #[serde(default)]
    pub last: Option<i64>,
}

#[derive(Clone, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum When {
    /// Again and again, such as `0 8 * * 1-5`.
    Cron(String),
    /// Once.
    At(String),
}

/// What the user changes about an automation. All else stays.
#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Edit {
    title: Option<String>,
    task: Option<String>,
    cron: Option<String>,
    at: Option<String>,
    on: Option<bool>,
}

/// Why it wakes up now.
#[derive(Clone, Debug, Default, Deserialize, Serialize)]
pub struct Due {
    pub automations: Vec<Automation>,
    /// Nothing else woke it for the longest time.
    pub is_quiet: bool,
    /// It and the user haven't spoken for the longest time.
    pub is_silent: bool,
}

fn yes() -> bool {
    true
}

impl Default for Plans {
    fn default() -> Self {
        Self {
            automations: Vec::new(),
            way: None,
            woke_at: now(),
            spoke_at: now(),
            reminded_at: 0,
            held: Vec::new(),
            introduced: None,
        }
    }
}

impl Automation {
    pub fn new(title: String, task: String, when: When) -> Self {
        Self {
            id: random_hex::<3>(),
            title,
            task,
            from: Vec::new(),
            next: when.next(now()).ok().flatten(),
            when,
            model: None,
            effort: None,
            on: true,
            exact: true,
            last: None,
        }
    }

    /// The user changes it. If they choose another time, it comes at exactly that one.
    fn edit(&mut self, edit: Edit) -> Result<(), String> {
        if edit.cron.is_some() || edit.at.is_some() {
            let (when, next) = When::new(edit.cron.as_deref(), edit.at.as_deref())?;
            (self.when, self.next, self.exact) = (when, Some(next), true);
        }
        for (part, new) in [(&mut self.title, edit.title), (&mut self.task, edit.task)] {
            let Some(new) = new else { continue };
            if new.trim().is_empty() {
                return Err("It needs a title, and a task that says what to do then.".into());
            }
            *part = new;
        }
        if let Some(on) = edit.on {
            self.switch(on);
        }
        Ok(())
    }

    /// The user switches it on or off. What it missed meanwhile doesn't matter any longer, unless
    /// it comes only once.
    fn switch(&mut self, on: bool) {
        if on && !self.on && matches!(self.when, When::Cron(_)) {
            self.next = self.when.next(now()).ok().flatten();
        }
        self.on = on;
    }
}

impl When {
    /// From how the agent and clients say it, with the time it comes first.
    pub fn new(cron: Option<&str>, date: Option<&str>) -> Result<(Self, i64), String> {
        let when = match (cron, date) {
            (Some(cron), None) => Self::Cron(cron.into()),
            (None, Some(date)) => Self::At(date.into()),
            _ => return Err("Say when: with `cron` or with `at`.".into()),
        };
        let over = || format!("That time is over. It's {} now.", at(now()));
        let next = when.next(now())?.ok_or_else(over)?;
        Ok((when, next))
    }

    /// The first time after this, if there is one.
    pub fn next(&self, after: i64) -> Result<Option<i64>, String> {
        match self {
            Self::Cron(cron) => next_of(&read_cron(cron)?, after).map(Some),
            Self::At(date) => Ok(Some(time(date)?).filter(|time| *time > after)),
        }
    }

    /// All the times from here, and until before that, earliest first.
    pub fn times(&self, from: i64, to: i64) -> Vec<i64> {
        let mut times = Vec::new();
        match self {
            Self::Cron(cron) => {
                let Ok(cron) = read_cron(cron) else {
                    return times;
                };
                let mut after = from - 1;
                while let Ok(time) = next_of(&cron, after)
                    && time < to
                {
                    times.push(time);
                    after = time + CLOSEST - MINUTE;
                }
            }
            Self::At(date) => {
                let time = time(date).ok();
                times.extend(time.filter(|time| (from..to).contains(time)));
            }
        }
        times
    }

    /// In words for people.
    pub fn say(&self) -> String {
        match self {
            Self::Cron(cron) => say_cron(cron).unwrap_or_else(|| cron.clone()),
            Self::At(_) => "Once".into(),
        }
    }

    /// The same as cron writes it, if it comes again and again.
    pub fn cron(&self) -> Option<&str> {
        match self {
            Self::Cron(cron) => Some(cron),
            Self::At(_) => None,
        }
    }
}

/// What cron writes, in the user's time zone, unless it names another one.
fn read_cron(cron: &str) -> Result<Crontab, String> {
    let mut options = ParseOptions::default();
    let zone = zone();
    let cron = match zone.iana_name() {
        Some(name) if cron.split_whitespace().count() == 5 => format!("{cron} {name}"),
        _ => {
            options.fallback_timezone_option = FallbackTimezoneOption::System;
            cron.to_owned()
        }
    };
    parse_crontab_with(&cron, options).map_err(|error| error.to_string())
}

fn next_of(cron: &Crontab, after: i64) -> Result<i64, String> {
    let after = MakeTimestamp::from_second(after).map_err(|error| error.to_string())?;
    let next = cron.find_next(after).map_err(|error| error.to_string())?;
    Ok(next.timestamp().as_second())
}

/// The usual ones, such as `0 8 * * 1-5`.
fn say_cron(cron: &str) -> Option<String> {
    let parts: Vec<_> = cron.split_whitespace().collect();
    let [minute, hour, day, month, weekday] = parts[..] else {
        return None;
    };
    let minute: u8 = minute.parse().ok()?;
    if hour == "*" && day == "*" && month == "*" && weekday == "*" {
        return Some(format!("Every hour, at :{minute:02}"));
    }
    let hours: Option<Vec<u8>> = hour.split(',').map(|hour| hour.parse().ok()).collect();
    let times: Vec<_> = hours?
        .iter()
        .map(|hour| format!("{hour}:{minute:02}"))
        .collect();
    let names = [
        "Sunday",
        "Monday",
        "Tuesday",
        "Wednesday",
        "Thursday",
        "Friday",
        "Saturday",
        "Sunday",
    ];
    let days = match (day, month, weekday) {
        ("*", "*", "*") => "Every day".into(),
        ("*", "*", "1-5") => "On weekdays".into(),
        ("*", "*", "0,6" | "6,0" | "6,7") => "On weekends".into(),
        ("*", "*", weekdays) => {
            let days = weekdays.split(',').map(|day| day.parse().ok());
            let days: Option<Vec<usize>> = days.collect();
            let days: Option<Vec<_>> = days?.iter().map(|day| names.get(*day).copied()).collect();
            format!("Every {}", listed(&days?))
        }
        (day, "*", "*") => format!("On day {} of the month", day.parse::<u8>().ok()?),
        _ => return None,
    };
    Some(format!("{days} at {}", times.join(" and ")))
}

/// A few names, one after the other: `Monday, Wednesday, and Friday`.
fn listed(names: &[&str]) -> String {
    match names {
        [] => String::new(),
        [one] => (*one).into(),
        [one, other] => format!("{one} and {other}"),
        [rest @ .., last] => format!("{}, and {last}", rest.join(", ")),
    }
}

/// How long some minutes are.
pub fn span(minutes: i64) -> String {
    let say = |count: i64, unit: &str| match count {
        1 => format!("1 {unit}"),
        _ => format!("{count} {unit}s"),
    };
    match minutes {
        ..60 => say(minutes, "minute"),
        _ if minutes % (24 * 60) == 0 => say(minutes / (24 * 60), "day"),
        _ if minutes % 60 == 0 => say(minutes / 60, "hour"),
        _ => format!(
            "{} {}",
            say(minutes / 60, "hour"),
            say(minutes % 60, "minute")
        ),
    }
}

/// A time here, for the agent and for people.
pub fn at(time: i64) -> String {
    let there = Timestamp::from_second(time).map(|time| time.to_zoned_datetime(zone()));
    there
        .unwrap_or_else(|_| here())
        .strftime("%a %Y-%m-%d %H:%M")
        .to_string()
}

/// The time that a date stands for, also one from [`at`].
pub fn time(date: &str) -> Result<i64, String> {
    let date = date.trim_start_matches(|letter: char| !letter.is_ascii_digit());
    let date = date.trim_end();
    let time = date.parse::<Timestamp>().or_else(|_| {
        let there = date.parse::<DateTime>()?;
        Ok::<_, jiff::Error>(there.to_zoned_datetime(zone())?.timestamp())
    });
    time.map(Timestamp::as_second)
        .map_err(|_| format!("'{date}' isn't a date like 2026-12-31 08:00"))
}

impl Plans {
    /// The tidy-up came with the agent once, and nobody could change it. Now it's like the others.
    pub fn free_tidy(&mut self) {
        for one in self.automations.iter_mut().filter(|one| one.id == "tidy") {
            (one.id, one.task) = (random_hex::<3>(), TIDY_UP.into());
        }
    }

    /// With what the user changes, by ID, as in RFC 7396. `null` takes one away.
    pub fn patch(&self, changes: Map<String, Value>) -> Result<Self, String> {
        let mut new = self.clone();
        for (id, change) in changes {
            if change.is_null() {
                new.automations.retain(|one| one.id != id);
                continue;
            }
            let edit = serde_json::from_value(change).map_err(|error| error.to_string())?;
            // It may be over by now, or the agent called it off.
            if let Some(one) = new.automations.iter_mut().find(|one| one.id == id) {
                one.edit(edit)?;
            }
        }
        Ok(new)
    }

    /// Why it should wake up now, if it should.
    pub fn due(&self, settings: &Settings, now: i64) -> Option<Due> {
        let is_past = |time: Option<i64>| time.is_some_and(|time| time <= now);
        let automations = self.active(settings).filter(|one| is_past(one.next));
        let due = Due {
            automations: automations.cloned().collect(),
            is_quiet: is_past(self.quiet_at(settings)),
            is_silent: is_past(self.silent_at(settings)),
        };
        let is_exact = due
            .automations
            .iter()
            .any(|one| one.exact && matches!(one.when, When::At(_)));
        let has_rested = now >= self.rested_at(settings);
        let has_reason = due.is_quiet || due.is_silent || !due.automations.is_empty();
        (is_exact || has_rested && has_reason).then_some(due)
    }

    /// When it wakes up next, if nothing happens until then, and what for.
    pub fn next(&self, settings: &Settings) -> Option<(i64, String)> {
        let rested = self.rested_at(settings);
        let planned = self.active(settings).filter_map(|one| {
            Some((
                one.next?.max(if one.exact { 0 } else { rested }),
                one.title.clone(),
            ))
        });
        let quiet = self
            .quiet_at(settings)
            .map(|time| (time, "A look around".to_owned()));
        let silent = self.silent_at(settings);
        let silent = silent.map(|time| (time.max(rested), "A word to you".to_owned()));
        planned
            .chain(quiet)
            .chain(silent)
            .min_by_key(|(time, _)| *time)
    }

    /// When each automation comes in this time, by their IDs. One that's switched off doesn't.
    pub fn times(&self, settings: &Settings, from: i64, to: i64) -> Vec<(String, Vec<i64>)> {
        let plans = settings.has("automation");
        let times = |one: &Automation| match plans && one.on {
            true => one.when.times(from, to),
            false => Vec::new(),
        };
        let all = self.automations.iter();
        all.map(|one| (one.id.clone(), times(one))).collect()
    }

    /// How many seconds until there's something to check.
    pub fn wait(&self, settings: &Settings, now: i64) -> i64 {
        let held = (!self.held.is_empty()).then(|| self.speaks_at(settings));
        let next = self.next(settings).map(|(time, _)| time);
        // A computer that was asleep doesn't notice how late it is, so look at least this often.
        held.into_iter()
            .chain(next)
            .map(|time| time - now)
            .min()
            .unwrap_or(30)
            .clamp(1, 30)
    }

    /// From when on it can speak up by itself again.
    pub fn speaks_at(&self, settings: &Settings) -> i64 {
        self.spoke_at + settings.contact.min * MINUTE
    }

    /// It was awake for this. What's done is done, and the countdown starts again.
    pub fn done(&mut self, due: &Due, now: i64) {
        self.woke_at = now;
        if due.is_silent {
            self.reminded_at = now;
        }
        for done in &due.automations {
            let Some(one) = self.automations.iter_mut().find(|one| one.id == done.id) else {
                continue;
            };
            one.last = Some(now);
            if one.next == done.next {
                one.next = one.when.next(now).ok().flatten();
            }
        }
        // What comes only once is over.
        self.automations
            .retain(|one| !(matches!(one.when, When::At(_)) && one.next.is_none()));
    }

    /// Those that are switched on.
    fn active(&self, settings: &Settings) -> impl Iterator<Item = &Automation> {
        let plans = settings.has("automation");
        self.automations.iter().filter(move |one| plans && one.on)
    }

    fn rested_at(&self, settings: &Settings) -> i64 {
        self.woke_at + settings.wake.min * MINUTE
    }

    fn quiet_at(&self, settings: &Settings) -> Option<i64> {
        let looks = settings.looks_around && settings.has("automation");
        looks.then(|| self.woke_at + settings.wake.max * MINUTE)
    }

    fn silent_at(&self, settings: &Settings) -> Option<i64> {
        let last = self.spoke_at.max(self.reminded_at);
        let may_speak = settings.has("automation") && settings.has("contact");
        may_speak.then(|| last + settings.contact.max * MINUTE)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const HOUR: i64 = 60 * MINUTE;
    const START: i64 = 1_800_000_000;

    fn plans(next: &[i64]) -> Plans {
        let new = |next: &i64| Automation {
            next: Some(*next),
            exact: false,
            ..Automation::new(
                "Look".into(),
                "Look.".into(),
                When::Cron("0 8 * * *".into()),
            )
        };
        Plans {
            automations: next.iter().map(new).collect(),
            way: None,
            woke_at: START,
            spoke_at: START,
            reminded_at: 0,
            held: Vec::new(),
            introduced: None,
        }
    }

    fn settings() -> Settings {
        let mut settings = Settings::default();
        settings.wake.max = 12 * 60;
        settings
    }

    #[test]
    fn it_only_looks_around_if_nothing_else_woke_it() {
        let mut plans = plans(&[START + 6 * HOUR]);
        assert!(plans.due(&settings(), START + 6 * HOUR - 1).is_none());

        let due = plans.due(&settings(), START + 6 * HOUR).unwrap();
        assert!(due.automations.len() == 1 && !due.is_quiet);
        plans.done(&due, START + 6 * HOUR);
        plans.automations.clear();

        // The countdown began again, so it isn't due twelve hours after the start.
        assert!(plans.due(&settings(), START + 12 * HOUR).is_none());
        assert!(plans.due(&settings(), START + 18 * HOUR).unwrap().is_quiet);
    }

    #[test]
    fn things_close_together_wake_it_only_once() {
        let mut plans = plans(&[
            START + HOUR,
            START + HOUR + 5 * MINUTE,
            START + HOUR + 9 * MINUTE,
        ]);
        let first = plans.due(&settings(), START + HOUR).unwrap();
        assert_eq!(first.automations.len(), 1);
        plans.done(&first, START + HOUR);
        plans.automations[0].next = Some(START + 30 * HOUR);

        assert!(plans.due(&settings(), START + HOUR + 9 * MINUTE).is_none());
        let rest = plans.due(&settings(), START + HOUR + 10 * MINUTE).unwrap();
        assert_eq!(rest.automations.len(), 2);
    }

    #[test]
    fn what_the_user_asked_for_comes_on_time_and_only_once() {
        let mut plans = plans(&[]);
        let at = When::At(
            Timestamp::from_second(START + 5 * MINUTE)
                .unwrap()
                .to_string(),
        );
        let next = at.next(START).unwrap();
        assert_eq!(next, Some(START + 5 * MINUTE));
        plans.automations.push(Automation {
            next,
            ..Automation::new("Call".into(), "Remind.".into(), at)
        });

        let due = plans.due(&settings(), START + 5 * MINUTE).unwrap();
        plans.done(&due, START + 5 * MINUTE);
        assert!(plans.automations.is_empty());
    }

    #[test]
    fn it_is_reminded_of_a_long_silence_only_once() {
        let mut plans = plans(&[]);
        plans.woke_at = START + 23 * HOUR;
        let due = plans.due(&settings(), START + 24 * HOUR).unwrap();
        assert!(due.is_silent && !due.is_quiet);
        plans.done(&due, START + 24 * HOUR);
        assert!(plans.due(&settings(), START + 25 * HOUR).is_none());
    }

    #[test]
    fn a_calendar_knows_every_time() {
        let day = 24 * HOUR;
        // This starts on a Friday at 8:00 in the morning, and the last moment doesn't count.
        let times = |cron: &str, days: i64| {
            let when = When::Cron(format!("{cron} UTC"));
            when.times(START, START + days * day)
        };
        assert_eq!(times("0 8 * * *", 2), [START, START + day]);
        assert_eq!(times("0 8 * * 1-5", 4), [START, START + 3 * day]);
        assert_eq!(times("30 9 1 * *", 31), [START + 17 * day + 90 * MINUTE]);
        assert_eq!(times("*/10 * * * *", 1).len(), 144);
        assert_eq!(
            times("* * * * *", 1).len(),
            288,
            "what's closer is left out"
        );
        assert!(times("tomorrow", 1).is_empty());

        let once = When::At("2027-01-16T08:00:00Z".into());
        assert_eq!(once.times(START, START + 2 * day), [START + day]);
        assert!(once.times(START, START + day).is_empty());

        let mut plans = plans(&[START]);
        plans.automations[0].when = once;
        let id = plans.automations[0].id.clone();
        let all = plans.times(&settings(), START, START + 2 * day);
        assert_eq!(all, [(id.clone(), vec![START + day])]);
        plans.automations[0].on = false;
        let none = plans.times(&settings(), START, START + 2 * day);
        assert_eq!(none, [(id, vec![])], "it's switched off");
    }

    #[test]
    fn plans_are_easy_to_read() {
        let say = |cron: &str| When::Cron(cron.into()).say();
        assert_eq!(say("0 8 * * 1-5"), "On weekdays at 8:00");
        assert_eq!(say("30 4 * * *"), "Every day at 4:30");
        assert_eq!(say("0 9 * * 1"), "Every Monday at 9:00");
        assert_eq!(say("0 9 * * 2,4"), "Every Tuesday and Thursday at 9:00");
        assert_eq!(
            say("0 9 * * 1,3,5"),
            "Every Monday, Wednesday, and Friday at 9:00"
        );
        assert_eq!(say("0 9 * * 1,9"), "0 9 * * 1,9");
        assert_eq!(say("0 9,18 * * *"), "Every day at 9:00 and 18:00");
        assert_eq!(say("*/7 * 1-3 * *"), "*/7 * 1-3 * *");
        assert_eq!(span(90), "1 hour 30 minutes");
        assert!(When::Cron("tomorrow".into()).next(START).is_err());
    }
}
