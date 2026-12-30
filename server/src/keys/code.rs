//! How keys and codes are written. Their letters are those of Crockford's base32: no I, L, O or U,
//! so nothing in them looks like something else.

use sha2::{Digest, Sha256};

const LETTERS: &[u8; 32] = b"0123456789abcdefghjkmnpqrstvwxyz";

/// What every key begins with, so that people and programs can tell what they found.
pub const KEY: &str = "sfk_";

/// How many letters name a key, and how many are its secret: 260 bits.
const NAME: usize = 12;
const SECRET: usize = 52;

/// How many letters a pairing code has: 80 bits.
const CODE: usize = 16;

/// Each letter holds 5 bits.
pub fn random(letters: usize) -> String {
    let mut bytes = vec![0; letters];
    getrandom::fill(&mut bytes).expect("the system provides random numbers");
    let letter = |byte: &u8| char::from(LETTERS[usize::from(byte & 31)]);
    bytes.iter().map(letter).collect()
}

/// A new key, and the ID that the server knows it by. The ID is in the key, so whoever finds one
/// can tell which to remove.
pub fn new_key() -> (String, String) {
    let (name, secret) = (random(NAME), random(SECRET));
    (format!("key_{name}"), format!("{KEY}{name}_{secret}"))
}

/// The ID of a key and its secret, if it's written like one.
pub fn read_key(key: &str) -> Option<(String, &str)> {
    let (name, secret) = key.strip_prefix(KEY)?.split_once('_')?;
    let is_made_of = |text: &str, letters| {
        text.len() == letters && text.bytes().all(|letter| LETTERS.contains(&letter))
    };
    let is_one = is_made_of(name, NAME) && is_made_of(secret, SECRET);
    is_one.then(|| (format!("key_{name}"), secret))
}

/// The one token that all clients shared before there was pairing: `sf-` and 64 hex digits.
pub fn is_from_before(key: &str) -> bool {
    let digits = key.strip_prefix("sf-").unwrap_or_default();
    digits.len() == 64 && digits.bytes().all(|digit| digit.is_ascii_hexdigit())
}

/// All that the server keeps of a secret.
pub fn hash(secret: &str) -> [u8; 32] {
    Sha256::digest(secret).into()
}

/// A new pairing code.
pub fn new_code() -> String {
    random(CODE)
}

/// A code the way people read it, such as `K7QF-3MXA-9TBD-W2HP`.
pub fn show_code(code: &str) -> String {
    let code = code.to_ascii_uppercase();
    let groups: Vec<_> = code
        .as_bytes()
        .chunks(4)
        .map(String::from_utf8_lossy)
        .collect();
    groups.join("-")
}

/// What someone typed or scanned. Large and small letters are the same, hyphens and spaces don't
/// count, and O, I and L are the digits that they look like.
pub fn read_code(typed: &str) -> Option<String> {
    let letters = typed.chars().filter(|letter| !matches!(letter, '-' | ' '));
    let code: String = letters
        .map(|letter| match letter.to_ascii_lowercase() {
            'o' => '0',
            'i' | 'l' => '1',
            letter => letter,
        })
        .collect();
    let is_one = code.len() == CODE && code.bytes().all(|letter| LETTERS.contains(&letter));
    is_one.then_some(code)
}

/// Four digits that both sides show, so that a person can tell it's the same device.
pub fn new_check() -> String {
    loop {
        let mut bytes = [0; 2];
        getrandom::fill(&mut bytes).expect("the system provides random numbers");
        // Leave out the numbers at the end, or the first few thousand would come up more often.
        let number = u16::from_be_bytes(bytes);
        if number < 60_000 {
            return format!("{:04}", number % 10_000);
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_key_names_itself_and_nothing_else_reads_as_one() {
        let (id, key) = new_key();
        assert_eq!(key.len(), 4 + 12 + 1 + 52);
        let (read, secret) = read_key(&key).unwrap();
        assert_eq!(read, id);
        assert_eq!(secret.len(), 52);
        assert_ne!(new_key().1, key);

        let (name, secret) = (&key[4..16], &key[17..]);
        for (nth, wrong) in [
            "",
            "sfk_",
            &key[..key.len() - 1],
            &format!("{key}0"),
            &format!("sfk-{name}_{secret}"),
            &format!("sfk_{name}{secret}"),
            &format!("sfk_{name}_{}", secret.replacen(|_: char| true, "L", 1)),
            &format!(
                "sfk_{}_{secret}",
                name.to_uppercase()
                    .replace(|l: char| l.is_ascii_digit(), "A")
            ),
            &format!("sf-{}", "a".repeat(64)),
        ]
        .into_iter()
        .enumerate()
        {
            assert!(read_key(wrong).is_none(), "wrong key {nth}");
        }
        assert!(is_from_before(&format!("sf-{}", "0f".repeat(32))));
        assert!(!is_from_before(&key));
        assert!(!is_from_before("sf-test"));
    }

    #[test]
    fn a_code_is_read_the_way_people_type_it() {
        let code = new_code();
        assert_eq!(code.len(), 16);
        let shown = show_code(&code);
        assert_eq!(shown.len(), 19);
        assert_eq!(read_code(&shown).as_deref(), Some(&*code));
        assert_eq!(read_code(&shown.to_lowercase()).as_deref(), Some(&*code));
        assert_eq!(read_code(&shown.replace('-', " ")).as_deref(), Some(&*code));

        let read = read_code("OIL0-o1l1-2345-6789");
        assert_eq!(read.as_deref(), Some("0110011123456789"));
        for wrong in [
            "",
            "K7QF-3MXA-9TBD",
            "K7QF-3MXA-9TBD-W2HPX",
            "K7QF-3MXA-9TBD-W2U!",
        ] {
            assert!(read_code(wrong).is_none(), "{wrong}");
        }
    }

    #[test]
    fn the_check_is_four_digits() {
        for _ in 0..100 {
            let check = new_check();
            assert!(check.len() == 4 && check.bytes().all(|digit| digit.is_ascii_digit()));
        }
    }
}
