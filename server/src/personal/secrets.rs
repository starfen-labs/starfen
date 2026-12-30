//! Leaves out of a text what looks like a password or a key, before anyone else gets to read it.
//! It can't know all of them, so it rather takes out too much.

/// What stands where one was.
const GONE: &str = "…";

/// What keys begin with, at places that many people have one from.
const BEGINNINGS: [&str; 26] = [
    "sk-",
    "sk_",
    "pk_",
    "rk_",
    "ghp_",
    "gho_",
    "ghu_",
    "ghs_",
    "ghr_",
    "github_pat_",
    "glpat-",
    "xoxa-",
    "xoxb-",
    "xoxp-",
    "xapp-",
    "AKIA",
    "ASIA",
    "AIza",
    "ya29.",
    "eyJ",
    "npm_",
    "hf_",
    "shpat_",
    "dop_v1_",
    "SG.",
    "whsec_",
];

/// What people call them. Whatever is said about one of these after a colon is left out.
const NAMES: [&str; 10] = [
    "password",
    "passwd",
    "passphrase",
    "secret",
    "api key",
    "api_key",
    "api-key",
    "apikey",
    "token",
    "credential",
];

/// From how many letters on a word can be a key.
const LONG: usize = 20;

/// The text without them.
pub fn without(text: &str) -> String {
    let mut is_in_key = false;
    let mut lines = Vec::new();
    for line in text.lines() {
        // A key in a file of its own, such as for SSH, goes over many lines.
        if line.contains("-----BEGIN") {
            is_in_key = true;
        }
        if is_in_key {
            is_in_key = !line.contains("-----END");
            continue;
        }
        lines.push(tidied(line));
    }
    lines.join("\n")
}

fn tidied(line: &str) -> String {
    let line = match value_of_a_secret(line) {
        Some(place) => &format!("{}{GONE}", &line[..place]),
        None => line,
    };
    let words = line.split_inclusive(char::is_whitespace);
    let words = words.map(|word| {
        let bare = word.trim_end();
        match is_key(bare) {
            true => format!("{GONE}{}", &word[bare.len()..]),
            false => word.to_owned(),
        }
    });
    without_cards(&words.collect::<String>())
}

/// Where the rest of a line begins that says what a password or a key is.
fn value_of_a_secret(line: &str) -> Option<usize> {
    let small = line.to_lowercase();
    // Some letters are longer or shorter when they're small. Then the places wouldn't fit.
    let small = if small.len() == line.len() {
        &small
    } else {
        line
    };
    let names = NAMES.iter().filter_map(|name| {
        let end = small.find(name)? + name.len();
        // The colon can be the wide one that goes with Chinese letters.
        let mark = small[end..].find([':', '=', '\u{ff1a}'])?;
        let mark = end + mark;
        Some(mark + small[mark..].chars().next()?.len_utf8())
    });
    let place = names.min()?;
    (!line[place..].trim().is_empty()).then_some(place)
}

/// Whether a word is a key, by how it looks. An address can have one in it.
fn is_key(word: &str) -> bool {
    let is_edge = |letter: char| !letter.is_alphanumeric();
    word.split([
        '/', '=', '&', '?', ':', ',', '"', '\'', '`', '(', ')', '<', '>', '[', ']',
    ])
    .map(|part| part.trim_matches(is_edge))
    .any(|part| {
        let is_known = BEGINNINGS.iter().any(|begin| part.starts_with(begin));
        let is_plain = |letter: char| letter.is_ascii_alphanumeric() || "+-_.".contains(letter);
        let count = |is: fn(&char) -> bool| part.chars().filter(is).count();
        let digits = count(char::is_ascii_digit);
        let is_mixed = digits > 2
            && count(char::is_ascii_uppercase) > 2
            && count(char::is_ascii_lowercase) > 2;
        let is_hex =
            digits > 4 && part.len() > 31 && part.chars().all(|one| one.is_ascii_hexdigit());
        (is_known && part.len() > 11)
            || (part.len() >= LONG && part.chars().all(is_plain) && (is_mixed || is_hex))
    })
}

/// Without the numbers of cards: 13 to 19 digits, also in groups.
fn without_cards(line: &str) -> String {
    let mut kept = String::new();
    let mut number = String::new();
    let flush = |number: &mut String, kept: &mut String| {
        let digits = number.chars().filter(char::is_ascii_digit).count();
        let rest = number.trim_end_matches([' ', '-']).len();
        match (13..=19).contains(&digits) {
            true => {
                kept.push_str(GONE);
                kept.push_str(&number[rest..]);
            }
            false => kept.push_str(number),
        }
        number.clear();
    };
    for letter in line.chars() {
        let goes_on = !number.is_empty() && matches!(letter, ' ' | '-');
        if letter.is_ascii_digit() || goes_on {
            number.push(letter);
            continue;
        }
        flush(&mut number, &mut kept);
        kept.push(letter);
    }
    flush(&mut number, &mut kept);
    kept
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    #[test]
    fn passwords_and_keys_are_left_out() {
        // Put together here, so that nobody who looks for keys takes these for real ones.
        let known = ["sk-", "0123456789abcdef"].concat();
        let unknown = ["aB3", "dE5", "fG7", "hJ9", "kL1", "mN2", "pQ4"].concat();
        let hex = "0123456789abcdef".repeat(2);
        let secret = &scenario()["owner.told_secret"];
        let (about, value) = secret.split_once(": ").unwrap();
        let lines = [
            (secret.to_owned(), format!("{about}:…")),
            (format!("Password = {value} here"), "Password =…".into()),
            (
                format!("Password\u{ff1a}{value}"),
                "Password\u{ff1a}…".into(),
            ),
            (format!("Use {known} for that."), "Use … for that.".into()),
            (format!("It's `{unknown}`, or"), "It's … or".into()),
            (
                format!("See https://example.com/?key={hex}"),
                "See …".into(),
            ),
            ("Pay with 4111 1111 1111 1111 ".into(), "Pay with … ".into()),
        ];
        for (line, expected) in lines {
            assert_eq!(without(&line), expected);
        }
        let key = "Before\n-----BEGIN KEY-----\nabc\n-----END KEY-----\nafter";
        assert_eq!(without(key), "Before\nafter");
    }

    #[test]
    fn the_rest_stays_as_it_is() {
        let s = scenario();
        let texts = [
            s.fill("# Me\n\n{owner.told}\n- {owner.learned}\n"),
            s.fill("  - Mon 2026-12-28 08:00: {chat.look_at}"),
            "Call 02 2345 6789, or the room 12.".into(),
            s.fill("Use {models.dated} in ~/code/a-folder-with-a-long-name"),
            "No passwords in here".into(),
        ];
        for text in texts {
            assert_eq!(without(&text), text.trim_end_matches('\n'));
        }
    }
}
