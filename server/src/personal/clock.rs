//! When the agent wakes up: it plans that itself, within what the user set. One countdown that
//! anything waking it starts again, so there's no heartbeat, and the clock asks no model.

use cronexpr::{FallbackTimezoneOption, MakeTimestamp, ParseOptions, parse_crontab_with};
use jiff::{
    Timestamp,
    civil::{DateTime, Time},
};
use serde::{Deserialize, Serialize};

use super::settings::Settings;
use crate::{
    objects::{here, now, zone},
    random::random_hex,
};

const MINUTE: i64 = 60;

/// The automation that comes with it. What it asks for is up to its way to remember, which also
/// knows whether anything is new. Without that, it doesn't wake up for it.
pub const TIDY: &str = "tidy";

/// What it planned, and when it did something last. All times are Unix time in seconds.
#[derive(Clone, Debug, Deserialize, Serialize)]
#[serde(default)]
pub struct Plans {
    pub automations: Vec<Automation>,
    /// When it was last awake, whatever the reason.
    pub woke_at: i64,
    /// When it and the user last said something to each other.
    pub spoke_at: i64,
    /// When it was last told that this was long ago.
    pub reminded_at: i64,
    /// What it wants to tell the user, but too soon after the last time.
    pub held: Vec<String>,
}

#[derive(Clone, Debug, Deserialize, Serialize)]
pub struct Automation {
    pub id: String,
    pub title: String,
    /// What it wants to do then, in its own words. The tidy has none of its own.
    pub task: String,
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

/// Why it wakes up now.
#[derive(Clone, Debug, Default)]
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
        let tidy = Automation {
            id: TIDY.into(),
            exact: false,
            ..Automation::new(
                "Tidy up its memory".into(),
                String::new(),
                When::Cron("30 4 * * *".into()),
            )
        };
        Self {
            automations: vec![tidy],
            woke_at: now(),
            spoke_at: now(),
            reminded_at: 0,
            held: Vec::new(),
        }
    }
}

impl Automation {
    pub fn new(title: String, task: String, when: When) -> Self {
        Self {
            id: random_hex::<3>(),
            title,
            task,
            next: when.next(now()).ok().flatten(),
            when,
            model: None,
            effort: None,
            on: true,
            exact: true,
            last: None,
        }
    }

    /// The user switches it on or off. What it missed meanwhile doesn't matter any longer, unless
    /// it comes only once.
    pub fn switch(&mut self, on: bool) {
        if on && !self.on && matches!(self.when, When::Cron(_)) {
            self.next = self.when.next(now()).ok().flatten();
        }
        self.on = on;
    }
}

impl When {
    /// The first time after this, if there is one.
    pub fn next(&self, after: i64) -> Result<Option<i64>, String> {
        match self {
            Self::Cron(cron) => {
                // It's in the user's time zone, unless it names another one.
                let mut options = ParseOptions::default();
                let zone = zone();
                let cron = match zone.iana_name() {
                    Some(name) if cron.split_whitespace().count() == 5 => format!("{cron} {name}"),
                    _ => {
                        options.fallback_timezone_option = FallbackTimezoneOption::System;
                        cron.clone()
                    }
                };
                let cron = parse_crontab_with(&cron, options).map_err(|error| error.to_string())?;
                let after = MakeTimestamp::from_second(after).map_err(|error| error.to_string())?;
                let next = cron.find_next(after).map_err(|error| error.to_string())?;
                Ok(Some(next.timestamp().as_second()))
            }
            Self::At(date) => Ok(Some(time(date)?).filter(|time| *time > after)),
        }
    }

    /// In words for people.
    pub fn say(&self) -> String {
        match self {
            Self::Cron(cron) => say_cron(cron).unwrap_or_else(|| cron.clone()),
            Self::At(_) => "Once".into(),
        }
    }

    /// Every day at a time such as 03:00.
    pub fn daily(at: &str) -> Option<Self> {
        let time = time_of_day(at)?;
        Some(Self::Cron(format!(
            "{} {} * * *",
            time.minute(),
            time.hour()
        )))
    }

    /// The time of one that comes every day, such as 04:30.
    pub fn daily_at(&self) -> Option<String> {
        let Self::Cron(cron) = self else {
            return None;
        };
        let parts: Vec<_> = cron.split_whitespace().collect();
        let [minute, hour, "*", "*", "*"] = parts[..] else {
            return None;
        };
        let time = time_of_day(&format!("{hour}:{minute}"))?;
        Some(time.strftime("%H:%M").to_string())
    }
}

/// A time of day such as 03:00.
fn time_of_day(at: &str) -> Option<Time> {
    let (hour, minute) = at.trim().split_once(':')?;
    Time::new(hour.parse().ok()?, minute.parse().ok()?, 0, 0).ok()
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
        ("*", "*", weekday) => format!("Every {}", names.get(weekday.parse::<usize>().ok()?)?),
        (day, "*", "*") => format!("On day {} of the month", day.parse::<u8>().ok()?),
        _ => return None,
    };
    Some(format!("{days} at {}", times.join(" and ")))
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
            woke_at: START,
            spoke_at: START,
            reminded_at: 0,
            held: Vec::new(),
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
    fn plans_are_easy_to_read() {
        let say = |cron: &str| When::Cron(cron.into()).say();
        assert_eq!(say("0 8 * * 1-5"), "On weekdays at 8:00");
        assert_eq!(say("30 4 * * *"), "Every day at 4:30");
        assert_eq!(say("0 9 * * 1"), "Every Monday at 9:00");
        assert_eq!(say("0 9,18 * * *"), "Every day at 9:00 and 18:00");
        assert_eq!(say("*/7 * 1-3 * *"), "*/7 * 1-3 * *");
        assert_eq!(span(90), "1 hour 30 minutes");
        assert!(When::Cron("tomorrow".into()).next(START).is_err());
    }
}
