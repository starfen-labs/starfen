//! Where the user is in time, for every time people see: what the Personal Agent hears and says,
//! its plans, and when computers are copied. This computer's own, unless the user chose another.

use std::sync::{PoisonError, RwLock};

use jiff::{Timestamp, ZonedDateTime, tz::TimeZone};

use super::Invalid;

/// What the user chose. `None` follows this computer, also when that changes.
static CHOSEN: RwLock<Option<TimeZone>> = RwLock::new(None);

/// The time zone that times are in.
pub fn zone() -> TimeZone {
    let chosen = CHOSEN.read().unwrap_or_else(PoisonError::into_inner);
    chosen.clone().unwrap_or_else(TimeZone::system)
}

/// From now on, times are in this one. `None` follows this computer.
pub fn choose_zone(zone: Option<TimeZone>) {
    *CHOSEN.write().unwrap_or_else(PoisonError::into_inner) = zone;
}

/// The time zone with this name, such as `Asia/Taipei`.
pub fn zone_called(name: &str) -> Result<TimeZone, Invalid> {
    let wrong = || {
        Invalid::new(
            "time_zone",
            format!("There's no time zone '{name}'. It's a name such as Asia/Taipei or UTC."),
        )
    };
    let zone = jiff::tz::db().get(name.trim()).map_err(|_| wrong())?;
    zone.iana_name().ok_or_else(wrong)?;
    Ok(zone)
}

/// The name of this computer's own time zone.
pub fn host_zone() -> String {
    let zone = TimeZone::system();
    zone.iana_name().unwrap_or("UTC").to_owned()
}

/// The name of a time zone, for a model or a person.
pub fn name_of(zone: &TimeZone) -> String {
    zone.iana_name()
        .unwrap_or("the user's time zone")
        .to_owned()
}

/// Now, where the user is.
pub fn here() -> ZonedDateTime {
    Timestamp::now().to_zoned_datetime(zone())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_time_zone_is_known_by_its_name() {
        assert_eq!(
            zone_called(" Asia/Tokyo ").unwrap().iana_name(),
            Some("Asia/Tokyo")
        );
        let why = zone_called("Taipei").unwrap_err();
        assert_eq!(why.param, "time_zone");
        assert!(why.message.contains("Asia/Taipei"), "{}", why.message);
        assert!(!host_zone().is_empty());
    }
}
