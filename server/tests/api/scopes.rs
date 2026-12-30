//! What a key may do: all of it, or only what its scopes say.

use std::{fs, os::unix::fs::symlink, path::PathBuf};

use axum::http::{HeaderMap, StatusCode};
use scenarios::scenario;
use serde_json::{Value, json};
use tempfile::TempDir;

use crate::{
    keys::{Device, ask, claim, collect, pair, there},
    server::{Server, filled, id},
};

/// The owner makes a key for a script that may do this much. Returns the key and its ID.
pub async fn key_for(server: &Server, scopes: &str) -> (String, String) {
    let wanted = json!({ "name": scopes, "scopes": [scopes] });
    let (status, key) = server.owner("POST", "/v1/keys", &[], Some(wanted)).await;
    assert_eq!(status, StatusCode::OK, "{key}");
    let written: Vec<_> = scopes.split(' ').collect();
    assert_eq!(key["scopes"], json!(written));
    (key["key"].as_str().unwrap().into(), id(&key).into())
}

/// Ask with this key.
pub async fn with(
    server: &Server,
    key: &str,
    method: &str,
    path: &str,
    body: Option<Value>,
) -> (StatusCode, HeaderMap, Value) {
    let auth = format!("Bearer {key}");
    let headers = [("authorization", &*auth)];
    server.call(method, path, &headers, body).await
}

/// The same for a file, with one more header.
async fn file(
    server: &Server,
    key: &str,
    method: &str,
    path: &str,
    more: (&str, &str),
) -> (StatusCode, String) {
    let auth = format!("Bearer {key}");
    let headers = [("authorization", &*auth), more];
    let (status, _, body) = server.file(method, path, &headers).await;
    (status, body)
}

/// The same, where the answer is that the key doesn't go far enough: the scope that it takes.
async fn lacks(server: &Server, key: &str, method: &str, path: &str, more: (&str, &str)) -> String {
    let auth = format!("Bearer {key}");
    let headers = [("authorization", &*auth), more];
    let (status, headers, body) = server.file(method, path, &headers).await;
    let body = serde_json::from_str(&body).unwrap_or_default();
    takes(&(status, headers, body)).to_owned()
}

const NONE: (&str, &str) = ("x-nothing", "");
const DEPTH: (&str, &str) = ("depth", "1");

/// What the answer is when a key doesn't go far enough: the scope that it takes.
fn takes(answer: &(StatusCode, HeaderMap, Value)) -> &str {
    let (status, headers, body) = answer;
    assert_eq!(*status, StatusCode::FORBIDDEN, "{body}");
    assert_eq!(body["error"]["code"], "insufficient_scope", "{body}");
    let asks = headers["www-authenticate"].to_str().unwrap();
    let scope = asks.split(" scope=\"").nth(1).unwrap_or_default();
    let scope = scope.split('"').next().unwrap();
    let message = body["error"]["message"].as_str().unwrap();
    assert!(message.contains(&format!("'{scope}'")), "{message}");
    assert!(
        asks.starts_with(r#"DPoP error="insufficient_scope""#),
        "{asks}"
    );
    scope
}

/// The user shares a folder with `photos`, `papers` and a link from one into the other.
async fn share(server: &Server) -> (TempDir, PathBuf) {
    let home = tempfile::tempdir().unwrap();
    let shared = home.path().canonicalize().unwrap().join("Shared");
    for folder in ["photos/2026", "papers", "My Things"] {
        fs::create_dir_all(shared.join(folder)).unwrap();
    }
    fs::write(shared.join(filled("photos/{files.sea}")), "sea").unwrap();
    fs::write(shared.join(filled("photos/2026/{files.hill}")), "hill").unwrap();
    fs::write(
        shared.join(filled("photos/{files.page}")),
        filled("<img src={files.sea}>"),
    )
    .unwrap();
    fs::write(shared.join(filled("papers/{files.tax}")), "tax").unwrap();
    fs::write(shared.join(filled("My Things/{files.list}")), "list").unwrap();
    fs::write(shared.join(&scenario()["files.top"]), "top").unwrap();
    symlink(shared.join("papers"), shared.join("photos/way-out")).unwrap();
    fs::write(home.path().join(&scenario()["files.outside"]), "outside").unwrap();
    let (status, body) = server
        .post("/v1/machine", json!({ "shared": shared }))
        .await;
    assert_eq!(status, StatusCode::OK, "{body}");
    (home, shared)
}

#[tokio::test]
async fn every_key_says_what_it_may_do() {
    let server = Server::start();
    // One from before there were scopes, and one that's made without them, may do everything.
    let (_, keys) = server.get("/v1/keys").await;
    assert_eq!(keys["data"][0]["scopes"], json!(["*"]));
    let wanted = json!({ "name": "Backup" });
    let (_, made) = server.owner("POST", "/v1/keys", &[], Some(wanted)).await;
    assert_eq!(made["scopes"], json!(["*"]));

    // It's written one way, whatever was sent.
    let wanted = json!({ "name": "Files", "scopes": ["shared/:write  uploads:write", "*:manage"] });
    let (_, made) = server.owner("POST", "/v1/keys", &[], Some(wanted)).await;
    assert_eq!(made["scopes"], json!(["*"]));
    let wanted = json!({ "name": "Files", "scopes": ["shared/:write  uploads:write"] });
    let (_, made) = server.owner("POST", "/v1/keys", &[], Some(wanted)).await;
    assert_eq!(made["scopes"], json!(["shared:write", "uploads:write"]));

    // What isn't a scope makes no key.
    let (_, before) = server.get("/v1/keys").await;
    for wrong in [
        json!(["made-up:read"]),
        json!(["shared"]),
        json!([]),
        json!(["shared/../..:read"]),
        json!(["agents/personal:write"]),
    ] {
        let wanted = json!({ "name": "Wrong", "scopes": wrong });
        let (status, body) = server.owner("POST", "/v1/keys", &[], Some(wanted)).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(body["error"]["param"], "scopes", "{body}");
    }
    let (_, after) = server.get("/v1/keys").await;
    assert_eq!(before["data"], after["data"]);
}

#[tokio::test]
async fn a_key_for_files_gets_to_nothing_else() {
    let server = Server::start();
    let (_home, shared) = share(&server).await;
    let (key, id) = key_for(&server, "shared:write uploads:write").await;

    // The shared folder, to look and to change.
    let (status, body) = file(
        &server,
        &key,
        "GET",
        filled("/shared/photos/{files.sea}"),
        NONE,
    )
    .await;
    assert_eq!((status, &*body), (StatusCode::OK, "sea"));
    let (status, list) = file(&server, &key, "PROPFIND", "/shared/", DEPTH).await;
    assert_eq!(status, StatusCode::MULTI_STATUS);
    assert!(list.contains("/shared/papers/<"), "{list}");
    let (status, _) = file(&server, &key, "MKCOL", "/shared/new", NONE).await;
    assert_eq!(status, StatusCode::CREATED);
    assert!(shared.join("new").is_dir());
    let (status, _) = file(&server, &key, "DELETE", "/shared/new", NONE).await;
    assert_eq!(status, StatusCode::NO_CONTENT);

    // What the user gave agents.
    let answer = with(&server, &key, "GET", "/v1/files", None).await;
    assert_eq!(answer.0, StatusCode::OK, "{}", answer.2);

    // And a link, for a page to show what's there.
    let wanted = json!({ "file": filled("/shared/photos/{files.page}") });
    let answer = with(&server, &key, "POST", "/v1/links", Some(wanted)).await;
    assert_eq!(answer.0, StatusCode::OK, "{}", answer.2);

    // Nothing else: not the rest of this computer, no agent, no setting, no other key.
    let there = format!("/host{}", shared.join(&scenario()["files.top"]).display());
    for method in ["GET", "PROPFIND", "PUT", "DELETE", "OPTIONS"] {
        let auth = format!("Bearer {key}");
        let headers = [("authorization", &*auth), DEPTH];
        let (status, headers, body) = server.file(method, &there, &headers).await;
        let body = serde_json::from_str(&body).unwrap();
        let level = if method == "PUT" || method == "DELETE" {
            "write"
        } else {
            "read"
        };
        assert_eq!(
            takes(&(status, headers, body)),
            format!("host:{level}"),
            "{method}"
        );
    }
    let wanted = json!({ "file": there });
    let answer = with(&server, &key, "POST", "/v1/links", Some(wanted)).await;
    assert_eq!(takes(&answer), "host:read");
    for (method, path, scope) in [
        ("GET", "/v1/models", "agents:read"),
        ("GET", "/v1/models/personal", "agents:read"),
        ("GET", "/v1/conversations", "agents:read"),
        ("POST", "/v1/conversations", "agents:write"),
        ("POST", "/v1/responses", "agents:write"),
        ("GET", "/v1/search?q=tea", "agents:read"),
        ("GET", "/v1/computers", "computers:read"),
        ("GET", "/v1/machine", "settings:read"),
        ("POST", "/v1/machine", "settings:manage"),
        ("GET", "/v1/providers", "settings:read"),
        ("GET", "/v1/keys", "keys:read"),
        ("POST", "/v1/pairings", "keys:manage"),
        ("DELETE", "/v1/keys/key_000000000000", "keys:manage"),
        // What nobody listed takes everything, whether it's there or not.
        ("GET", "/v1/made-up", "*"),
        ("PUT", "/v1/models", "*"),
        ("GET", "/v1/keys/current/", "*"),
    ] {
        let answer = with(&server, &key, method, path, Some(json!({}))).await;
        assert_eq!(takes(&answer), scope, "{method} {path}");
    }

    // It can see what it is itself, and disconnect.
    let (status, _, own) = with(&server, &key, "GET", "/v1/keys/current", None).await;
    assert_eq!(status, StatusCode::OK, "{own}");
    assert_eq!(
        (own["id"].as_str(), &own["current"]),
        (Some(&*id), &json!(true))
    );
    assert_eq!(own["scopes"], json!(["shared:write", "uploads:write"]));
    assert!(own["key"].is_null(), "{own}");
    let (status, ..) = with(&server, &key, "DELETE", "/v1/keys/current", None).await;
    assert_eq!(status, StatusCode::OK);
    let (status, ..) = with(&server, &key, "GET", "/v1/keys/current", None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED);
}

#[tokio::test]
async fn a_key_that_cannot_manage_still_uses_everything() {
    let server = Server::start();
    let (_home, shared) = share(&server).await;
    let (key, _) = key_for(&server, "*:write").await;
    let (_, other) = self::key_for(&server, "shared:read").await;

    // Talking, looking, files.
    let conversation = json!({ "items": [{ "role": "user", "content": "hi" }] });
    let (status, _, made) = with(
        &server,
        &key,
        "POST",
        "/v1/conversations",
        Some(conversation),
    )
    .await;
    assert_eq!(status, StatusCode::OK, "{made}");
    for path in [
        "/v1/models",
        "/v1/conversations",
        "/v1/machine",
        "/v1/providers",
        "/v1/connections",
        "/v1/computers",
        "/v1/files",
        "/v1/keys",
    ] {
        let (status, _, body) = with(&server, &key, "GET", path, None).await;
        assert_eq!(status, StatusCode::OK, "{path}: {body}");
    }
    let (status, _) = file(&server, &key, "MKCOL", "/shared/new", NONE).await;
    assert_eq!(status, StatusCode::CREATED);
    let there = format!("/host{}", shared.join(&scenario()["files.top"]).display());
    let (status, body) = file(&server, &key, "GET", &there, NONE).await;
    assert_eq!((status, &*body), (StatusCode::OK, "top"));
    let path = format!("/v1/conversations/{}", id(&made));
    let (status, ..) = with(&server, &key, "DELETE", &path, None).await;
    assert_eq!(status, StatusCode::OK);

    // But it decides nothing about the server.
    let other = format!("/v1/keys/{other}");
    for (method, path, scope) in [
        ("POST", "/v1/machine", "settings:manage"),
        ("POST", "/v1/models/personal", "settings:manage"),
        ("POST", "/v1/providers", "settings:manage"),
        ("DELETE", "/v1/providers/openai", "settings:manage"),
        ("POST", "/v1/connections", "settings:manage"),
        ("POST", "/v1/computers", "computers:manage"),
        ("DELETE", "/v1/computers/one", "computers:manage"),
        ("POST", "/v1/computers/one/restore", "computers:manage"),
        ("POST", "/v1/computers/one", "computers:manage"),
        ("POST", "/v1/pairings", "keys:manage"),
        ("POST", "/v1/pairings/pair_1/approve", "keys:manage"),
        ("DELETE", &*other, "keys:manage"),
        ("POST", "/v1/keys", "keys:manage"),
    ] {
        let answer = with(&server, &key, method, path, Some(json!({}))).await;
        assert_eq!(takes(&answer), scope, "{method} {path}");
    }
    let (_, machine) = server.get("/v1/machine").await;
    assert_eq!(machine["shared"], json!(shared));
    let (status, _) = server.get(&other).await;
    assert_eq!(status, StatusCode::OK);
}

#[tokio::test]
async fn a_key_that_only_reads_changes_nothing() {
    let server = Server::start();
    let (_home, shared) = share(&server).await;
    let (key, _) = key_for(&server, "shared:read agents:read").await;

    let (status, body) = file(&server, &key, "GET", filled("/shared/{files.top}"), NONE).await;
    assert_eq!((status, &*body), (StatusCode::OK, "top"));
    let (status, _) = file(
        &server,
        &key,
        "OPTIONS",
        filled("/shared/{files.top}"),
        NONE,
    )
    .await;
    assert_eq!(status, StatusCode::OK);
    for (method, path) in [
        ("PUT", filled("/shared/{files.top}")),
        ("PUT", filled("/shared/{files.new}")),
        ("MKCOL", "/shared/new"),
        ("DELETE", filled("/shared/{files.top}")),
        ("MOVE", filled("/shared/{files.top}")),
        ("POST", filled("/shared/{files.top}")),
    ] {
        let auth = format!("Bearer {key}");
        let to = ("destination", filled("/shared/{files.moved}"));
        let (status, headers, body) = server
            .file(method, path, &[("authorization", &*auth), to])
            .await;
        let body = serde_json::from_str(&body).unwrap();
        assert_eq!(
            takes(&(status, headers, body)),
            "shared:write",
            "{method} {path}"
        );
    }
    assert_eq!(
        fs::read_to_string(shared.join(&scenario()["files.top"])).unwrap(),
        "top"
    );
    assert!(
        !shared.join(&scenario()["files.new"]).exists()
            && !shared.join(&scenario()["files.moved"]).exists()
    );

    let (status, ..) = with(&server, &key, "GET", "/v1/conversations", None).await;
    assert_eq!(status, StatusCode::OK);
    let answer = with(&server, &key, "POST", "/v1/conversations", Some(json!({}))).await;
    assert_eq!(takes(&answer), "agents:write");
}

#[tokio::test]
async fn a_key_for_a_folder_sees_nothing_around_it() {
    let server = Server::start();
    let (home, shared) = share(&server).await;
    let (key, _) = key_for(&server, "shared/photos:write").await;

    // What's in it, however deep.
    for (path, text) in [
        (filled("/shared/photos/{files.sea}"), "sea"),
        (filled("/shared/photos/2026/{files.hill}"), "hill"),
        // On a Mac, large and small letters are the same folder.
        #[cfg(target_os = "macos")]
        (filled("/shared/Photos/{files.sea}"), "sea"),
    ] {
        let (status, body) = file(&server, &key, "GET", path, NONE).await;
        assert_eq!((status, &*body), (StatusCode::OK, text), "{path}");
    }
    let (status, list) = file(&server, &key, "PROPFIND", "/shared/photos", DEPTH).await;
    assert_eq!(status, StatusCode::MULTI_STATUS);
    assert!(
        list.contains(filled("{files.sea}<")) && list.contains("/2026/<"),
        "{list}"
    );
    // A link that leads out of the folder shows nothing, not even that it's there.
    assert!(!list.contains("way-out"), "{list}");

    // The rest isn't there: what's next to it, what's above it, what a link leads to, and what's
    // nowhere at all. The answers are the same.
    for path in [
        filled("/shared/papers/{files.tax}"),
        "/shared/papers",
        filled("/shared/{files.top}"),
        "/shared/",
        "/shared",
        filled("/shared/photos/way-out/{files.tax}"),
        "/shared/photos/way-out",
        filled("/shared/photos/../papers/{files.tax}"),
        filled("/shared/photos/%2e%2e/papers/{files.tax}"),
        filled("/shared/photos/..%2Fpapers/{files.tax}"),
        filled("/shared/photos2/{files.sea}"),
        "/shared/nothing",
        filled("/shared/My%20Things/{files.list}"),
    ] {
        for method in ["GET", "PROPFIND"] {
            let (status, body) = file(&server, &key, method, path, DEPTH).await;
            assert_eq!(status, StatusCode::NOT_FOUND, "{method} {path}: {body}");
            assert!(
                body.contains("There is no such file here."),
                "{path}: {body}"
            );
        }
    }
    // Neither is the same folder by its path on this computer.
    let there = format!(
        "/host{}",
        shared.join(filled("photos/{files.sea}")).display()
    );
    let auth = format!("Bearer {key}");
    let (status, headers, body) = server
        .file("GET", &there, &[("authorization", &*auth)])
        .await;
    let body = serde_json::from_str(&body).unwrap();
    assert_eq!(takes(&(status, headers, body)), "host:read");

    // It changes what's in its folder, and nothing else.
    let (status, _) = file(&server, &key, "MKCOL", "/shared/photos/new", NONE).await;
    assert_eq!(status, StatusCode::CREATED);
    let to = ("destination", filled("/shared/photos/new/{files.sea}"));
    let (status, _) = file(
        &server,
        &key,
        "MOVE",
        filled("/shared/photos/{files.sea}"),
        to,
    )
    .await;
    assert_eq!(status, StatusCode::CREATED);
    assert!(shared.join(filled("photos/new/{files.sea}")).is_file());
    for (method, path, to) in [
        ("MKCOL", "/shared/new", ""),
        ("MKCOL", "/shared/papers/new", ""),
        ("DELETE", filled("/shared/{files.top}"), ""),
        ("DELETE", filled("/shared/papers/{files.tax}"), ""),
        ("DELETE", filled("/shared/photos/way-out/{files.tax}"), ""),
        ("PUT", filled("/shared/photos/way-out/{files.new}"), ""),
        ("PUT", filled("/shared/{files.top}"), ""),
        // Nothing moves out of it, and nothing into it.
        (
            "MOVE",
            filled("/shared/photos/new/{files.sea}"),
            filled("/shared/{files.sea}"),
        ),
        (
            "MOVE",
            filled("/shared/photos/new/{files.sea}"),
            filled("/shared/papers/{files.sea}"),
        ),
        (
            "MOVE",
            filled("/shared/photos/new/{files.sea}"),
            filled("/shared/photos/way-out/{files.sea}"),
        ),
        (
            "MOVE",
            filled("/shared/papers/{files.tax}"),
            filled("/shared/photos/{files.tax}"),
        ),
        ("MOVE", "/shared/photos", "/shared/pictures"),
    ] {
        let (status, body) = file(&server, &key, method, path, ("destination", to)).await;
        let refused = [
            StatusCode::NOT_FOUND,
            StatusCode::CONFLICT,
            StatusCode::FORBIDDEN,
        ];
        assert!(
            refused.contains(&status),
            "{method} {path} {to}: {status} {body}"
        );
    }
    assert!(
        shared.join(filled("photos/new/{files.sea}")).is_file()
            && shared.join(&scenario()["files.top"]).is_file()
    );
    assert_eq!(fs::read_dir(shared.join("papers")).unwrap().count(), 1);
    assert!(shared.join("photos").is_dir() && !shared.join("pictures").exists());

    // Its folder is in the shared one, and so is another name that leads to it. Those aren't the
    // key's to take away: it's for what's in the folder.
    symlink(shared.join("photos"), shared.join("pics")).unwrap();
    for path in ["/shared/pics", "/shared/photos"] {
        let scope = lacks(&server, &key, "DELETE", path, NONE).await;
        assert_eq!(scope, "shared:write", "{path}");
    }
    assert!(
        shared.join("pics").is_symlink() && shared.join(filled("photos/new/{files.sea}")).is_file()
    );
    // By that name, it's still in its folder.
    let (status, body) = file(
        &server,
        &key,
        "GET",
        filled("/shared/pics/new/{files.sea}"),
        NONE,
    )
    .await;
    assert_eq!((status, &*body), (StatusCode::OK, "sea"));
    let (status, _) = file(&server, &key, "MKCOL", "/shared/pics/more", NONE).await;
    assert_eq!(status, StatusCode::CREATED);
    assert!(shared.join("photos/more").is_dir());

    // A key that changes one folder and only looks at another says what it would take there.
    let (both, _) = key_for(&server, "shared/photos:write shared/papers:read").await;
    let (status, body) = file(
        &server,
        &both,
        "GET",
        filled("/shared/papers/{files.tax}"),
        NONE,
    )
    .await;
    assert_eq!((status, &*body), (StatusCode::OK, "tax"));
    for (method, path) in [
        ("MKCOL", "/shared/papers/new"),
        ("DELETE", filled("/shared/papers/{files.tax}")),
        ("PUT", filled("/shared/papers/{files.new}")),
    ] {
        let scope = lacks(&server, &both, method, path, NONE).await;
        assert_eq!(scope, "shared:write", "{method} {path}");
    }
    assert_eq!(fs::read_dir(shared.join("papers")).unwrap().count(), 1);
    drop(home);
}

#[tokio::test]
async fn a_link_stays_with_the_folder_it_was_made_for() {
    let server = Server::start();
    let (home, shared) = share(&server).await;
    fs::create_dir_all(shared.join("site/app")).unwrap();
    fs::write(shared.join(filled("site/app/{files.page}")), "page").unwrap();
    // Somewhere that nobody shares, and a link to it that happens to lie in the folder.
    let secrets = home.path().canonicalize().unwrap().join("secrets");
    fs::create_dir(&secrets).unwrap();
    fs::write(secrets.join(&scenario()["files.secret"]), "secret").unwrap();
    symlink(&secrets, shared.join("site/out")).unwrap();

    // This key may change a folder, and the one that it's in.
    let (key, _) = key_for(&server, "shared/site:write shared/site/app:write").await;
    let wanted = json!({ "file": filled("/shared/site/app/{files.page}") });
    let (status, _, made) = with(&server, &key, "POST", "/v1/links", Some(wanted)).await;
    assert_eq!(status, StatusCode::OK, "{made}");
    let url = made["url"].as_str().unwrap();
    let folder = url.strip_suffix(filled("/{files.page}")).unwrap();
    assert!(!folder.ends_with("/app"), "{url}");
    let load = async |path: &str| {
        let (status, _, body) = server.file("GET", &format!("{folder}/{path}"), &[]).await;
        (status, body)
    };
    assert_eq!(
        load(&scenario()["files.page"]).await,
        (StatusCode::OK, "page".into())
    );
    assert_eq!(
        load(filled("out/{files.secret}")).await.0,
        StatusCode::NOT_FOUND
    );

    // It moves the folder away, and puts the link where the folder was.
    let to = ("destination", "/shared/site/old");
    let (status, _) = file(&server, &key, "MOVE", "/shared/site/app", to).await;
    assert_eq!(status, StatusCode::CREATED);
    let to = ("destination", "/shared/site/app");
    let (status, _) = file(&server, &key, "MOVE", "/shared/site/out", to).await;
    assert_eq!(status, StatusCode::CREATED);
    assert!(shared.join("site/app").is_symlink());
    // The link in the browser was for the folder, and not for whatever has its name by now.
    for path in [&scenario()["files.secret"], &scenario()["files.page"]] {
        let (status, body) = load(path).await;
        assert_eq!(status, StatusCode::NOT_FOUND, "{path}: {body}");
    }
    // Nor is there a new one for what's behind it.
    let wanted = json!({ "file": filled("/shared/site/app/{files.secret}") });
    let (status, _, body) = with(&server, &key, "POST", "/v1/links", Some(wanted)).await;
    assert_eq!(status, StatusCode::NOT_FOUND, "{body}");

    // With the folder back in its place, it's the same folder again.
    let to = ("destination", "/shared/site/out");
    file(&server, &key, "MOVE", "/shared/site/app", to).await;
    let to = ("destination", "/shared/site/app");
    file(&server, &key, "MOVE", "/shared/site/old", to).await;
    assert_eq!(
        load(&scenario()["files.page"]).await,
        (StatusCode::OK, "page".into())
    );
    // But another folder of that name is another folder.
    fs::rename(shared.join("site/app"), shared.join("site/first")).unwrap();
    fs::create_dir(shared.join("site/app")).unwrap();
    fs::write(shared.join(filled("site/app/{files.page}")), "another").unwrap();
    assert_eq!(
        load(&scenario()["files.page"]).await.0,
        StatusCode::NOT_FOUND
    );
}

#[tokio::test]
async fn showing_a_computer_a_folder_takes_the_files_too() {
    let server = Server::start();
    // Which folders of this computer an agent's computer sees is decided about those files.
    let folders = json!({ "folders": [{ "path": "~", "writable": true }] });
    for (scopes, missing) in [
        ("computers:manage", "host:manage"),
        ("computers:manage host:write", "host:manage"),
        ("computers:manage host/Users:manage", "host:manage"),
        // One that can't manage doesn't get as far as that.
        ("*:write", "computers:manage"),
    ] {
        let (key, _) = key_for(&server, scopes).await;
        let wanted = Some(folders.clone());
        let answer = with(&server, &key, "POST", "/v1/computers/none", wanted).await;
        assert_eq!(takes(&answer), missing, "{scopes}");
    }
    // With both, it gets as far as the computer, and there's none here.
    let (key, _) = key_for(&server, "computers:manage host:manage").await;
    let (status, _, body) = with(&server, &key, "POST", "/v1/computers/none", Some(folders)).await;
    assert_eq!(status, StatusCode::NOT_FOUND, "{body}");
    // Its name and its size are about the computer alone.
    let (key, _) = key_for(&server, "computers:manage").await;
    let name = json!({ "name": "Desk" });
    let (status, _, body) = with(&server, &key, "POST", "/v1/computers/none", Some(name)).await;
    assert_eq!(status, StatusCode::NOT_FOUND, "{body}");
}

#[tokio::test]
async fn making_the_agent_its_computer_takes_its_settings_too() {
    let server = Server::start();
    // Which computer is the agent's own is one of its settings.
    let own = json!({ "agent": "personal" });
    for (scopes, missing) in [
        ("computers:manage", "settings:manage"),
        ("computers:manage settings:write", "settings:manage"),
        // One that can't make a computer doesn't get as far as that.
        ("settings:manage computers:write", "computers:manage"),
    ] {
        let (key, _) = key_for(&server, scopes).await;
        let wanted = Some(own.clone());
        let answer = with(&server, &key, "POST", "/v1/computers", wanted).await;
        assert_eq!(takes(&answer), missing, "{scopes}");
    }
    // With both, it gets as far as making one.
    let (key, _) = key_for(&server, "computers:manage settings:manage").await;
    let (status, _, body) = with(&server, &key, "POST", "/v1/computers", Some(own)).await;
    assert_eq!(status, StatusCode::OK, "{body}");
    // One for nobody is about computers alone.
    let (key, _) = key_for(&server, "computers:manage").await;
    let (status, _, body) = with(&server, &key, "POST", "/v1/computers", Some(json!({}))).await;
    assert_eq!(status, StatusCode::OK, "{body}");
}

#[tokio::test]
async fn a_link_leads_to_no_more_than_its_key_does() {
    let server = Server::start();
    let (_home, shared) = share(&server).await;
    let (key, _) = key_for(&server, "shared/photos:read").await;
    let link = async |file: &str| {
        let wanted = json!({ "file": file });
        with(&server, &key, "POST", "/v1/links", Some(wanted)).await
    };
    let load = async |path: &str| server.file("GET", path, &[]).await;

    // The folder that the key is for, and not the whole shared one around it.
    let (status, _, made) = link(filled("/shared/photos/2026/{files.hill}")).await;
    assert_eq!(status, StatusCode::OK, "{made}");
    let url = made["url"].as_str().unwrap();
    assert!(url.ends_with(filled("/2026/{files.hill}")), "{url}");
    let (status, _, body) = load(url).await;
    assert_eq!((status, &*body), (StatusCode::OK, "hill"));
    let folder = url.strip_suffix(filled("/2026/{files.hill}")).unwrap();
    let (status, _, body) = load(&format!("{folder}/{}", &scenario()["files.sea"])).await;
    assert_eq!((status, &*body), (StatusCode::OK, "sea"));
    for beyond in [
        filled("way-out/{files.tax}"),
        filled("../papers/{files.tax}"),
        filled("../{files.top}"),
        filled("%2e%2e/{files.top}"),
    ] {
        let (status, ..) = load(&format!("{folder}/{beyond}")).await;
        assert_eq!(status, StatusCode::NOT_FOUND, "{beyond}");
    }

    // For what it doesn't reach, there's no link.
    for file in [
        filled("/shared/{files.top}"),
        filled("/shared/papers/{files.tax}"),
        filled("/shared/photos/way-out/{files.tax}"),
    ] {
        let (status, _, body) = link(file).await;
        assert_eq!(status, StatusCode::NOT_FOUND, "{file}: {body}");
    }
    let there = format!(
        "/host{}",
        shared.join(filled("photos/{files.sea}")).display()
    );
    assert_eq!(takes(&link(&there).await), "host:read");

    // Someone who may see all of it gets the link to all of it, as before.
    let wanted = json!({ "file": filled("/shared/photos/2026/{files.hill}") });
    let (_, all) = server.post("/v1/links", wanted).await;
    let all = all["url"].as_str().unwrap();
    assert!(
        all.ends_with(filled("/photos/2026/{files.hill}")) && all != url,
        "{all}"
    );
}

#[tokio::test]
async fn a_folder_behind_a_link_is_no_way_to_more() {
    let server = Server::start();
    let (_home, shared) = share(&server).await;
    // The folder of this key is itself a link to another one. Whoever had a key for `photos`
    // couldn't follow it, so nobody gets there by naming it.
    let (through, _) = key_for(&server, "shared/photos/way-out:read").await;
    let (status, _) = file(
        &server,
        &through,
        "GET",
        filled("/shared/photos/way-out/{files.tax}"),
        NONE,
    )
    .await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    let (status, _) = file(
        &server,
        &through,
        "GET",
        filled("/shared/papers/{files.tax}"),
        NONE,
    )
    .await;
    assert_eq!(status, StatusCode::NOT_FOUND);

    // A folder that isn't there yet opens nothing, and nothing next to it. To make it is to
    // change the folder that it would be in, and the key isn't for that one.
    let (later, _) = key_for(&server, "shared/later:write").await;
    let scope = lacks(&server, &later, "MKCOL", "/shared/later", NONE).await;
    assert_eq!(scope, "shared:write");
    assert!(!shared.join("later").exists());
    fs::create_dir(shared.join("later")).unwrap();
    let (status, _) = file(&server, &later, "MKCOL", "/shared/later/in", NONE).await;
    assert_eq!(status, StatusCode::CREATED);

    // A name with a space in it.
    let (things, _) = key_for(&server, "shared/My%20Things:read").await;
    let (status, body) = file(
        &server,
        &things,
        "GET",
        filled("/shared/My%20Things/{files.list}"),
        NONE,
    )
    .await;
    assert_eq!((status, &*body), (StatusCode::OK, "list"));

    // A folder of this computer, by its path.
    let papers = shared.join("papers");
    let scope = format!("host{}:read", papers.display());
    let (host, _) = key_for(&server, &scope).await;
    let there = format!("/host{}/{}", papers.display(), &scenario()["files.tax"]);
    let (status, body) = file(&server, &host, "GET", &there, NONE).await;
    assert_eq!((status, &*body), (StatusCode::OK, "tax"));
    let next = format!("/host{}", shared.join(&scenario()["files.top"]).display());
    let (status, _) = file(&server, &host, "GET", &next, NONE).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    let (status, headers, body) = server
        .file(
            "GET",
            filled("/shared/papers/{files.tax}"),
            &[("authorization", &*format!("Bearer {host}"))],
        )
        .await;
    let body = serde_json::from_str(&body).unwrap();
    assert_eq!(takes(&(status, headers, body)), "shared:read");
}

#[tokio::test]
async fn nobody_lets_a_device_do_more_than_they_may() {
    let server = Server::start();
    let offer = async |by: Option<(&Device, &Value)>, scopes: Value| {
        let wanted = json!({ "address": there(), "scopes": scopes });
        match by {
            None => {
                let (status, offer) = server
                    .owner("POST", "/v1/pairings", &[], Some(wanted))
                    .await;
                (status, offer)
            }
            Some((device, key)) => {
                let key = key["key"].as_str();
                let at = ("POST", "/v1/pairings");
                let (status, _, offer) = ask(&server, device, there(), at, key, Some(wanted)).await;
                (status, offer)
            }
        }
    };

    // The owner pairs a phone that can't manage. What it will be able to do is there to see
    // before anyone allows it.
    let phone = Device::new();
    let (status, offered) = offer(None, json!(["*:write"])).await;
    assert_eq!(status, StatusCode::OK, "{offered}");
    assert_eq!(offered["scopes"], json!(["*:write"]));
    let claimed = claim(&server, &phone, there(), &offered["code"]).await;
    let path = format!("/v1/pairings/{}", id(&offered));
    let (_, asked) = server.owner("GET", &path, &[], None).await;
    assert_eq!(
        (&asked["status"], &asked["scopes"]),
        (&json!("claimed"), &json!(["*:write"]))
    );
    let (status, _) = server
        .owner("POST", &format!("{path}/approve"), &[], None)
        .await;
    assert_eq!(status, StatusCode::OK);
    let (status, phone_key) = collect(&server, &phone, there(), &claimed).await;
    assert_eq!(status, StatusCode::OK, "{phone_key}");
    assert_eq!(phone_key["scopes"], json!(["*:write"]));
    // It pairs nobody.
    let (status, body) = offer(Some((&phone, &phone_key)), json!(["shared:read"])).await;
    assert_eq!(
        (status, &body["error"]["code"]),
        (StatusCode::FORBIDDEN, &json!("insufficient_scope"))
    );

    // A device that manages keys and reads files hands on that much, and no more.
    let (status, offered) = offer(None, json!(["keys:manage shared:read"])).await;
    assert_eq!(status, StatusCode::OK, "{offered}");
    let tablet = Device::new();
    let claimed = claim(&server, &tablet, there(), &offered["code"]).await;
    let approve = format!("/v1/pairings/{}/approve", id(&offered));
    server.owner("POST", &approve, &[], None).await;
    let (_, tablet_key) = collect(&server, &tablet, there(), &claimed).await;
    assert_eq!(tablet_key["scopes"], json!(["keys:manage", "shared:read"]));
    for more in [
        json!(["*"]),
        json!(["shared:write"]),
        json!(["agents:read"]),
        json!(["*:read"]),
    ] {
        let (status, body) = offer(Some((&tablet, &tablet_key)), more.clone()).await;
        assert_eq!(status, StatusCode::FORBIDDEN, "{more}: {body}");
        assert_eq!(body["error"]["code"], "insufficient_scope");
        let message = body["error"]["message"].as_str().unwrap();
        assert!(
            message.contains("more than they may themselves"),
            "{message}"
        );
    }
    // The answer names what was asked for, the way every answer about a scope does.
    let at = ("POST", "/v1/pairings");
    let wanted = json!({ "address": there(), "scopes": ["shared:write"] });
    let key = tablet_key["key"].as_str();
    let answer = ask(&server, &tablet, there(), at, key, Some(wanted)).await;
    assert_eq!(takes(&answer), "shared:write");
    // Without saying anything, the new device gets the same as the one that asks.
    let (status, same) = offer(Some((&tablet, &tablet_key)), Value::Null).await;
    assert_eq!(status, StatusCode::OK, "{same}");
    assert_eq!(same["scopes"], json!(["keys:manage", "shared:read"]));
    let (status, less) = offer(Some((&tablet, &tablet_key)), json!(["shared/photos:read"])).await;
    assert_eq!(status, StatusCode::OK, "{less}");
    assert_eq!(less["scopes"], json!(["shared/photos:read"]));

    // Nor does it allow a device that someone else gave more to. The owner made this code, the
    // tablet saw it, and sends a device of its own.
    let (_, offered) = offer(None, json!(["*"])).await;
    let guest = Device::new();
    let claimed = claim(&server, &guest, there(), &offered["code"]).await;
    let approve = format!("/v1/pairings/{}/approve", id(&offered));
    let key = tablet_key["key"].as_str();
    let (status, _, body) = ask(&server, &tablet, there(), ("POST", &approve), key, None).await;
    assert_eq!(status, StatusCode::FORBIDDEN, "{body}");
    assert_eq!(body["error"]["code"], "insufficient_scope");
    let (status, _) = collect(&server, &guest, there(), &claimed).await;
    assert_eq!(status, StatusCode::ACCEPTED);
    // The owner still can.
    let (status, _) = server.owner("POST", &approve, &[], None).await;
    assert_eq!(status, StatusCode::OK);
    let (status, guest_key) = collect(&server, &guest, there(), &claimed).await;
    assert_eq!(
        (status, &guest_key["scopes"]),
        (StatusCode::OK, &json!(["*"]))
    );

    // A device that was paired the usual way may do everything, as before.
    let usual = pair(&server, &Device::new(), there()).await;
    assert_eq!(usual["scopes"], json!(["*"]));
}
