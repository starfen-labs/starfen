//! What each address needs from a key. An address missing here is closed to every key that may
//! not do everything. `files.rs` checks `/shared` and `/host`, where a key can be for a folder.

use axum::http::Method;

use crate::keys::scope::{Area, Level};

/// What a request takes.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Need {
    /// This much of an area.
    Scope(Area, Level),
    /// Any key: it's about that key itself.
    Own,
    /// A file in `/shared` or `/host`. The body says which, so the handler looks.
    File,
}

const fn read(area: Area) -> Need {
    Need::Scope(area, Level::Read)
}

const fn write(area: Area) -> Need {
    Need::Scope(area, Level::Write)
}

const fn manage(area: Area) -> Need {
    Need::Scope(area, Level::Manage)
}

/// The method, the address with `{}` for an ID, and what it takes. `GET` is also for `HEAD`, and
/// `*` is any method. The first line that fits counts.
pub const NEEDS: &[(&str, &str, Need)] = &[
    // To a client, every agent looks like a model. What the Personal Agent is set to is the
    // user's to decide.
    ("GET", "/v1/models", read(Area::Agents)),
    ("GET", "/v1/models/{}", read(Area::Agents)),
    ("POST", "/v1/models/{}", manage(Area::Settings)),
    ("GET", "/v1/providers", read(Area::Settings)),
    ("POST", "/v1/providers", manage(Area::Settings)),
    ("DELETE", "/v1/providers/{}", manage(Area::Settings)),
    ("PATCH", "/v1/providers/{}", manage(Area::Settings)),
    ("POST", "/v1/providers/{}/sign-in", manage(Area::Settings)),
    ("GET", "/v1/connections", read(Area::Settings)),
    ("POST", "/v1/connections", manage(Area::Settings)),
    ("DELETE", "/v1/connections/{}", manage(Area::Settings)),
    ("GET", "/v1/skills", read(Area::Settings)),
    ("POST", "/v1/skills", manage(Area::Settings)),
    ("GET", "/v1/skills/{}", read(Area::Settings)),
    ("GET", "/v1/skills/{}/content", read(Area::Settings)),
    ("POST", "/v1/skills/{}", manage(Area::Settings)),
    ("DELETE", "/v1/skills/{}", manage(Area::Settings)),
    ("GET", "/v1/machine", read(Area::Settings)),
    ("POST", "/v1/machine", manage(Area::Settings)),
    // It says where agents keep what they know of the user, and changes what the Personal one knows.
    ("GET", "/v1/introduction", read(Area::Settings)),
    ("POST", "/v1/introduction", manage(Area::Settings)),
    ("PUT", "/v1/introduction", manage(Area::Settings)),
    ("GET", "/v1/images", read(Area::Computers)),
    ("GET", "/v1/computers", read(Area::Computers)),
    ("POST", "/v1/computers", manage(Area::Computers)),
    ("GET", "/v1/computers/{}", read(Area::Computers)),
    ("POST", "/v1/computers/{}", manage(Area::Computers)),
    ("DELETE", "/v1/computers/{}", manage(Area::Computers)),
    ("POST", "/v1/computers/{}/start", write(Area::Computers)),
    ("POST", "/v1/computers/{}/stop", write(Area::Computers)),
    ("POST", "/v1/computers/{}/restore", manage(Area::Computers)),
    ("POST", "/v1/computers/{}/control", write(Area::Computers)),
    ("POST", "/v1/computers/{}/actions", write(Area::Computers)),
    ("GET", "/v1/computers/{}/picture", read(Area::Computers)),
    // Whoever has the live screen can also use it.
    ("*", "/v1/computers/{}/screen", write(Area::Computers)),
    ("POST", "/v1/responses", write(Area::Agents)),
    ("GET", "/v1/responses/{}", read(Area::Agents)),
    ("DELETE", "/v1/responses/{}", write(Area::Agents)),
    ("POST", "/v1/responses/{}/cancel", write(Area::Agents)),
    ("GET", "/v1/conversations", read(Area::Agents)),
    ("POST", "/v1/conversations", write(Area::Agents)),
    ("GET", "/v1/conversations/{}", read(Area::Agents)),
    ("POST", "/v1/conversations/{}", write(Area::Agents)),
    ("DELETE", "/v1/conversations/{}", write(Area::Agents)),
    ("GET", "/v1/conversations/{}/items", read(Area::Agents)),
    ("POST", "/v1/conversations/{}/items", write(Area::Agents)),
    ("GET", "/v1/conversations/{}/items/{}", read(Area::Agents)),
    (
        "DELETE",
        "/v1/conversations/{}/items/{}",
        write(Area::Agents),
    ),
    (
        "GET",
        "/v1/conversations/{}/items/{}/changes",
        read(Area::Agents),
    ),
    (
        "DELETE",
        "/v1/conversations/{}/items/{}/changes",
        write(Area::Agents),
    ),
    (
        "GET",
        "/v1/conversations/{}/background/{}",
        read(Area::Agents),
    ),
    (
        "POST",
        "/v1/conversations/{}/background/{}",
        write(Area::Agents),
    ),
    (
        "DELETE",
        "/v1/conversations/{}/background/{}",
        write(Area::Agents),
    ),
    ("GET", "/v1/workspaces", read(Area::Agents)),
    ("GET", "/v1/workspaces/{}", read(Area::Agents)),
    ("POST", "/v1/workspaces/{}", write(Area::Agents)),
    ("DELETE", "/v1/workspaces/{}", write(Area::Agents)),
    ("POST", "/v1/workspaces/{}/restore", write(Area::Agents)),
    // What agents do in a terminal can only be looked at, and what failed there taken away.
    ("GET", "/v1/sessions", read(Area::Agents)),
    ("GET", "/v1/sessions/{}", read(Area::Agents)),
    ("GET", "/v1/sessions/{}/items", read(Area::Agents)),
    ("GET", "/v1/sessions/{}/background/{}", read(Area::Agents)),
    (
        "DELETE",
        "/v1/sessions/{}/background/{}",
        write(Area::Agents),
    ),
    ("GET", "/v1/search", read(Area::Agents)),
    // What clients remember is about agents and the talks with them, such as how one looks.
    ("GET", "/v1/states", read(Area::Agents)),
    ("GET", "/v1/states/{}", read(Area::Agents)),
    ("PUT", "/v1/states/{}", write(Area::Agents)),
    ("POST", "/v1/states/{}", write(Area::Agents)),
    ("DELETE", "/v1/states/{}", write(Area::Agents)),
    ("GET", "/v1/files", read(Area::Uploads)),
    ("POST", "/v1/files", write(Area::Uploads)),
    ("GET", "/v1/files/{}", read(Area::Uploads)),
    ("DELETE", "/v1/files/{}", write(Area::Uploads)),
    ("GET", "/v1/files/{}/content", read(Area::Uploads)),
    ("POST", "/v1/links", Need::File),
    ("GET", "/v1/keys", read(Area::Keys)),
    ("POST", "/v1/keys", manage(Area::Keys)),
    // Every key can see what it is itself, and disconnect.
    ("GET", "/v1/keys/current", Need::Own),
    ("DELETE", "/v1/keys/current", Need::Own),
    ("GET", "/v1/keys/{}", read(Area::Keys)),
    ("DELETE", "/v1/keys/{}", manage(Area::Keys)),
    ("POST", "/v1/pairings", manage(Area::Keys)),
    ("GET", "/v1/pairings/{}", manage(Area::Keys)),
    ("DELETE", "/v1/pairings/{}", manage(Area::Keys)),
    ("POST", "/v1/pairings/{}/approve", manage(Area::Keys)),
];

/// What this request takes. `None` if the list doesn't say.
pub fn of(method: &Method, path: &str) -> Option<Need> {
    let method = match method.as_str() {
        "HEAD" => "GET",
        method => method,
    };
    let fits = |(wanted, address, _): &&(&str, &str, Need)| {
        (*wanted == "*" || *wanted == method) && is_at(address, path)
    };
    NEEDS.iter().find(fits).map(|(_, _, need)| *need)
}

/// Whether a path is this address, with any ID where the address has `{}`. Nothing in a path is
/// decoded for this, so an ID that's written in another way is still only an ID.
fn is_at(address: &str, path: &str) -> bool {
    let (mut wanted, mut parts) = (address.split('/'), path.split('/'));
    loop {
        match (wanted.next(), parts.next()) {
            (None, None) => return true,
            (Some("{}"), Some(part)) if !part.is_empty() => {}
            (Some(wanted), Some(part)) if wanted == part => {}
            _ => return false,
        }
    }
}

#[cfg(test)]
mod tests {
    use std::fs;

    use super::*;

    #[test]
    fn an_address_says_what_it_takes() {
        let need = |method: &str, path: &str| of(&method.parse().unwrap(), path);
        assert_eq!(need("GET", "/v1/models"), Some(read(Area::Agents)));
        assert_eq!(need("HEAD", "/v1/models"), Some(read(Area::Agents)));
        assert_eq!(
            need("POST", "/v1/models/personal"),
            Some(manage(Area::Settings))
        );
        assert_eq!(
            need("POST", "/v1/computers/a/start"),
            Some(write(Area::Computers))
        );
        assert_eq!(
            need("POST", "/v1/computers/a"),
            Some(manage(Area::Computers))
        );
        assert_eq!(
            need("GET", "/v1/computers/a/screen"),
            Some(write(Area::Computers))
        );
        let undo = "/v1/conversations/conv_1/items/msg_1/changes";
        assert_eq!(need("DELETE", undo), Some(write(Area::Agents)));
        assert_eq!(need("GET", undo), Some(read(Area::Agents)));

        // A key's own address is for that key. Written any other way, it's an ID like the others.
        assert_eq!(need("DELETE", "/v1/keys/current"), Some(Need::Own));
        assert_eq!(need("GET", "/v1/keys/current"), Some(Need::Own));
        assert_eq!(need("DELETE", "/v1/keys/key_a"), Some(manage(Area::Keys)));
        assert_eq!(
            need("DELETE", "/v1/keys/curren%74"),
            Some(manage(Area::Keys))
        );
        assert_eq!(need("DELETE", "/v1/keys/Current"), Some(manage(Area::Keys)));

        // What isn't in the list takes more than any such key has.
        for (method, path) in [
            ("GET", "/v1/made-up"),
            ("PUT", "/v1/models"),
            ("GET", "/v1/models/"),
            ("GET", "/v1/models/a/b"),
            ("GET", "/v1//models"),
            ("GET", "/v1/models/../keys/current"),
            ("GET", "/V1/models"),
            ("GET", "v1/models"),
            ("GET", "/v1/keys/current/"),
            ("OPTIONS", "/v1/models"),
        ] {
            assert_eq!(need(method, path), None, "{method} {path}");
        }
    }

    /// Reading the source is enough to check this: `mod.rs` lists every address.
    #[test]
    fn every_address_that_takes_a_key_says_what_it_takes() {
        let source = concat!(env!("CARGO_MANIFEST_DIR"), "/src/api/mod.rs");
        let source = fs::read_to_string(source).unwrap();
        // Those come before the layer that looks for the key.
        let (with_key, _) = source.split_once("auth::check").unwrap();
        let (_, with_key) = with_key.split_once("Router::new()").unwrap();
        let routes: Vec<_> = with_key.split(".route(").skip(1).collect();
        assert!(routes.len() > 30, "{}", routes.len());
        for route in routes {
            let address = route.split('"').nth(1).unwrap();
            // An ID has a name there, and none here.
            let parts = address.split('/').map(|part| match part.starts_with('{') {
                true => "{}",
                false => part,
            });
            let address = parts.collect::<Vec<_>>().join("/");
            // A method stands by itself, or after a dot. The name of a handler never does.
            let methods = ["get(", "post(", "delete(", "patch(", "put(", "any("];
            let stands = |method: &&&str| {
                let mut found = route.match_indices(**method);
                found.any(|(at, _)| {
                    [" ", ".", "\n"]
                        .iter()
                        .any(|one| route[..at].ends_with(one))
                })
            };
            let used: Vec<_> = methods.iter().filter(stands).collect();
            assert!(!used.is_empty(), "{address}");
            for method in used {
                let method = method.trim_end_matches('(').to_uppercase();
                let method = if method == "ANY" { "*" } else { &method };
                let is_said = NEEDS
                    .iter()
                    .any(|(wanted, known, _)| *wanted == method && *known == address);
                assert!(is_said, "{method} {address} doesn't say what it takes");
            }
        }
        // And nothing is in the list that isn't an address.
        for (method, address, _) in NEEDS {
            let is_own = address.ends_with("/current");
            let named = address.replace("{}", "{");
            let is_there = named.split('{').all(|part| source.contains(part));
            assert!(is_own || is_there, "{method} {address} isn't an address");
        }
    }
}
