//! The files on this computer: what clients can see of them, and what they can change.

use std::{
    fs::{self, File, Permissions},
    os::unix::fs::{PermissionsExt, symlink},
    path::Path,
    time::{Duration, UNIX_EPOCH},
};

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};
use tempfile::TempDir;

use crate::{
    scopes::key_for,
    server::{Server, filled},
};

const BROWSER: (&str, &str) = ("accept", "text/html,application/xhtml+xml,*/*;q=0.8");

/// A folder of the user. An agent works in `garden`, which has a page in it and a link that leads
/// out. Returns its address too.
async fn home(server: &Server) -> (TempDir, String) {
    let home = tempfile::tempdir().unwrap();
    let place = home.path().canonicalize().unwrap();
    fs::create_dir_all(place.join("garden/a site")).unwrap();
    fs::write(place.join("garden/a site/index.html"), "<h1>Garden</h1>").unwrap();
    fs::write(place.join(&scenario()["files.plan"]), "notes").unwrap();
    symlink(
        place.join(&scenario()["files.plan"]),
        place.join(filled("garden/{files.link}")),
    )
    .unwrap();
    let body = json!({ "metadata": { "agent": "claude-code", "workspace": place.join("garden") } });
    let (status, body) = server.post("/v1/conversations", body).await;
    assert_eq!(status, StatusCode::OK, "{body}");
    (home, format!("/host{}", place.display()))
}

/// Ask for each of these, with the key and one more header, and compare the answers.
async fn check(server: &Server, all: &[(&str, &str, (&str, &str), u16)]) {
    for (method, path, header, expected) in all {
        let (status, _, body) = server.file(method, path, &[server.auth(), *header]).await;
        assert_eq!(status, *expected, "{method} {path} {header:?}: {body}");
    }
}

/// The address of a link to a file. There's only one for each folder.
async fn link(server: &Server, file: &str) -> String {
    let file = json!({ "file": file });
    let (status, link) = server.post("/v1/links", file.clone()).await;
    assert_eq!((status, &link["object"]), (StatusCode::OK, &json!("link")));
    assert_eq!(server.post("/v1/links", file).await.1, link);
    link["url"].as_str().unwrap().into()
}

async fn set(server: &Server, patch: Value) {
    let (status, body) = server.post("/v1/machine", patch).await;
    assert_eq!(status, StatusCode::OK, "{body}");
}

const NONE: (&str, &str) = ("x-nothing", "");
const DEPTH: (&str, &str) = ("depth", "1");

#[tokio::test]
async fn files_can_be_listed_and_read() {
    let server = Server::start();
    let (_home, home) = home(&server).await;
    let garden = format!("{home}/garden/");
    let (status, _, list) = server
        .file("PROPFIND", &garden, &[server.auth(), DEPTH])
        .await;
    assert_eq!(status, StatusCode::MULTI_STATUS);
    for (name, times) in [
        ("/garden/<", 1),
        ("/garden/a%20site/<", 1),
        (filled("{files.link}<"), 1),
    ] {
        assert_eq!(list.matches(name).count(), times, "{name} in {list}");
    }

    let page = format!("{home}/garden/a%20site/index.html");
    let (status, headers, body) = server.file("GET", &page, &[server.auth()]).await;
    assert_eq!((status, body.as_str()), (StatusCode::OK, "<h1>Garden</h1>"));
    assert_eq!(headers["content-type"], "text/html; charset=utf-8");
    let range = [server.auth(), ("range", "bytes=4-9")];
    let (status, _, body) = server.file("GET", &page, &range).await;
    assert_eq!(
        (status, body.as_str()),
        (StatusCode::PARTIAL_CONTENT, "Garden")
    );
}

/// Such a file can come out of an old archive. The others in its folder have nothing to do with it.
#[tokio::test]
async fn a_file_can_be_older_than_the_dates_of_http() {
    let server = Server::start();
    let (folder, home) = home(&server).await;
    let page = folder.path().join("garden/a site/index.html");
    let address = format!("{home}/garden/a%20site/index.html");
    let day = Duration::from_secs(24 * 60 * 60);
    for (changed, told) in [
        (UNIX_EPOCH - day, "Thu, 01 Jan 1970 00:00:00 GMT"),
        (UNIX_EPOCH + day, "Fri, 02 Jan 1970 00:00:00 GMT"),
    ] {
        let file = File::options().write(true).open(&page).unwrap();
        file.set_modified(changed).unwrap();
        let headers = [server.auth(), DEPTH];
        let folder = format!("{home}/garden/a%20site/");
        let (status, _, list) = server.file("PROPFIND", &folder, &headers).await;
        assert_eq!(status, StatusCode::MULTI_STATUS);
        assert!(list.contains(told), "{told} in {list}");
        let (status, _, body) = server.file("GET", &address, &[server.auth()]).await;
        assert_eq!((status, body.as_str()), (StatusCode::OK, "<h1>Garden</h1>"));
    }
}

/// Both take a key. Without it, a browser is led to the page, and that says nothing about the file.
#[tokio::test]
async fn without_a_key_there_is_only_the_page() {
    let server = Server::start();
    let (_home, home) = home(&server).await;
    for path in [&*home, "/host/", "/shared", "/shared/"] {
        for method in ["GET", "PROPFIND", "PUT", "MOVE", "DELETE", "OPTIONS"] {
            let (status, ..) = server.file(method, path, &[DEPTH]).await;
            assert_eq!(status, StatusCode::UNAUTHORIZED, "{method} {path}");
        }
    }
    let there = format!("{home}/{}", &scenario()["files.plan"]);
    for path in [
        &*there,
        "/host/nowhere",
        "/shared/Nothing",
        "/host",
        "/shared/",
    ] {
        let (status, headers, _) = server.file("GET", path, &[BROWSER]).await;
        assert_eq!(status, StatusCode::TEMPORARY_REDIRECT, "{path}");
        let leads = headers["location"].to_str().unwrap();
        assert!(leads.ends_with(path) && leads.len() > path.len(), "{leads}");
        let (status, headers, page) = server.file("GET", leads, &[BROWSER]).await;
        assert_eq!(status, StatusCode::OK, "{leads}");
        assert!(page.contains("<title>Starfen</title>"), "{leads}");
        assert_eq!(headers["cross-origin-opener-policy"], "same-origin");
    }
    // The key isn't at `localhost`, where pages of agents are.
    let apart = [BROWSER, ("host", "localhost:7827")];
    let (_, headers, _) = server.file("GET", &there, &apart).await;
    let page = headers["location"].to_str().unwrap();
    let (status, headers, _) = server.file("GET", page, &apart).await;
    assert_eq!(status, StatusCode::TEMPORARY_REDIRECT);
    assert_eq!(headers["location"], format!("http://127.0.0.1:7827{page}"));
}

#[tokio::test]
async fn files_change_only_where_agents_work() {
    let server = Server::start();
    let (dir, home) = home(&server).await;
    let garden = format!("{home}/garden");
    let at = |path: &str| format!("{garden}/{path}");
    let (old, new) = (("if-match", "\"1\""), ("if-none-match", "*"));
    let page = at("a%20site/index.html");
    let idea = &scenario()["files.new"];
    check(
        &server,
        &[
            ("PUT", &page, old, 412),
            ("PUT", &page, new, 412),
            ("DELETE", &at("a%20site"), NONE, 409),
            ("MKCOL", &at("a%20site"), NONE, 405),
            ("MKCOL", &at("notes"), NONE, 201),
            ("PUT", &at(&format!("notes/{idea}")), new, 201),
            ("PUT", &at(&format!("notes/{idea}")), NONE, 204),
            ("PUT", &at(&format!("nowhere/{idea}")), NONE, 409),
            ("DELETE", &page, NONE, 204),
            // Everywhere else, it's only for looking. That's also where this link leads.
            ("GET", &at(&scenario()["files.link"]), NONE, 200),
            ("PUT", &at(&scenario()["files.link"]), NONE, 403),
            (
                "PUT",
                &format!("{home}/{}", &scenario()["files.plan"]),
                NONE,
                403,
            ),
            (
                "PUT",
                &format!("{home}/{}", &scenario()["files.new"]),
                NONE,
                403,
            ),
            ("MKCOL", &format!("{home}/new"), NONE, 403),
            ("DELETE", &garden, NONE, 403),
            ("MOVE", &garden, ("destination", "/host/tmp/x"), 403),
            // Only the link is gone.
            ("DELETE", &at(&scenario()["files.link"]), NONE, 204),
        ],
    )
    .await;
    let notes = dir.path().join(&scenario()["files.plan"]);
    assert_eq!(fs::read_to_string(notes).unwrap(), "notes");
    for (path, may) in [(at("new"), true), (format!("{home}/new"), false)] {
        let (_, headers, _) = server.file("OPTIONS", &path, &[server.auth()]).await;
        let allowed = headers["allow"].to_str().unwrap();
        assert_eq!(allowed.contains("PUT"), may, "{path}: {allowed}");
    }
}

#[tokio::test]
async fn work_without_a_folder_has_one_of_its_own() {
    let server = Server::start();
    let new = json!({ "metadata": { "agent": "claude-code" } });
    let (one, other) = (
        server.post("/v1/conversations", new.clone()).await.1,
        server.post("/v1/conversations", new).await.1,
    );
    let place = server.dir.path().canonicalize().unwrap();
    let folder = |of: &Value| place.join("workspaces").join(of["id"].as_str().unwrap());
    let nobodys = place.join("workspaces/conv_nobody");
    fs::create_dir(&nobodys).unwrap();
    // The user moved one of them, and a link leads there now.
    let moved = tempfile::tempdir().unwrap();
    let moved = moved.path().canonicalize().unwrap();
    fs::rename(folder(&other), moved.join("work")).unwrap();
    symlink(moved.join("work"), folder(&other)).unwrap();
    for (folder, status) in [
        (folder(&one), 201),
        (folder(&other), 201),
        (moved.join("work"), 204),
        (moved, 403),
        (nobodys, 403),
        (place.join("workspaces"), 403),
    ] {
        let file = scenario().fill("/{files.new}");
        let path = format!("/host{}{file}", folder.display());
        check(&server, &[("PUT", &path, NONE, status)]).await;
    }
}

#[tokio::test]
async fn the_user_shares_one_folder() {
    let server = Server::start();
    let (dir, _) = home(&server).await;
    let trip = dir.path().join("trip");
    fs::create_dir(&trip).unwrap();
    symlink(
        dir.path().join(&scenario()["files.plan"]),
        trip.join(&scenario()["files.outside"]),
    )
    .unwrap();
    check(&server, &[("PROPFIND", "/shared/", DEPTH, 404)]).await;

    set(&server, json!({ "shared": trip.join("") })).await;
    let to = |address| ("destination", address);
    check(
        &server,
        &[
            ("PUT", filled("/shared/{files.note}"), NONE, 201),
            ("GET", filled("/shared/{files.note}"), NONE, 200),
            ("MKCOL", "/shared/our%20photos", NONE, 201),
            (
                "MOVE",
                filled("/shared/{files.note}"),
                to(filled(
                    "http://mac/shared/our%20photos/{files.other_target}",
                )),
                201,
            ),
            // It's one folder, and nothing around it.
            ("GET", filled("/shared/{files.outside}"), NONE, 404),
            ("GET", filled("/shared/../{files.plan}"), NONE, 404),
            ("GET", "/shared//etc/hosts", NONE, 404),
            ("PUT", filled("/shared/../{files.new}"), NONE, 409),
            ("DELETE", "/shared/", NONE, 403),
            ("MOVE", "/shared", to("/shared/in"), 403),
        ],
    )
    .await;
    let (_, _, all) = server
        .file("PROPFIND", "/shared/", &[server.auth(), DEPTH])
        .await;
    assert!(all.contains("<D:href>/shared/</D:href>"), "{all}");
    assert!(
        all.contains("<D:href>/shared/our%20photos/</D:href>"),
        "{all}"
    );
    assert!(
        trip.join(filled("our photos/{files.other_target}"))
            .is_file()
    );
    let page = link(&server, filled("/shared/our%20photos/{files.other_target}")).await;
    // A page can use everything in the shared folder.
    assert!(
        page.ends_with(filled("/our%20photos/{files.other_target}")),
        "{page}"
    );

    for wrong in [json!("/nowhere"), json!("trip"), json!({ "a": trip })] {
        let wrong = json!({ "shared": wrong });
        let (status, _) = server.post("/v1/machine", wrong.clone()).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{wrong}");
    }
    let (_, machine) = server.get("/v1/machine").await;
    assert_eq!(machine["shared"], json!(trip), "as a whole path");
    set(&server, json!({ "shared": null })).await;
    check(
        &server,
        &[(
            "GET",
            filled("/shared/our%20photos/{files.other_target}"),
            NONE,
            404,
        )],
    )
    .await;
}

/// The shared folder can go away while it's shared. The user has to hear that, to choose another.
#[tokio::test]
async fn a_shared_folder_that_is_not_there_says_why() {
    let server = Server::start();
    let dir = tempfile::tempdir().unwrap();
    let (trip, away) = (dir.path().join("trip"), dir.path().join("away"));
    let hears = async |expected: u16, words: &str| {
        let headers = [server.auth(), DEPTH];
        let (status, _, body) = server.file("PROPFIND", "/shared/", &headers).await;
        assert_eq!(status, expected, "{body}");
        assert!(body.contains(words), "{words} in {body}");
    };
    hears(404, "No folder is shared yet.").await;

    fs::create_dir(&trip).unwrap();
    set(&server, json!({ "shared": trip })).await;
    hears(207, "<D:href>/shared/</D:href>").await;
    fs::rename(&trip, &away).unwrap();
    hears(404, "The shared folder isn't there.").await;
    // To a key for one folder in it, that's as unknown as the rest.
    let (key, _) = key_for(&server, "shared/photos:read").await;
    let headers = [("authorization", &*format!("Bearer {key}")), DEPTH];
    let (_, _, body) = server.file("PROPFIND", "/shared/", &headers).await;
    assert!(body.contains("There is no such file here."), "{body}");
    fs::rename(&away, &trip).unwrap();
    hears(207, "<D:href>/shared/</D:href>").await;

    // It's there, but this computer keeps it closed.
    fs::set_permissions(&trip, Permissions::from_mode(0o000)).unwrap();
    hears(403, "This computer doesn't let Starfen do that here.").await;
    fs::set_permissions(&trip, Permissions::from_mode(0o755)).unwrap();
    let keys = server.user.path().join(".ssh");
    fs::create_dir(&keys).unwrap();
    set(&server, json!({ "shared": keys })).await;
    hears(404, "The shared folder is blocked").await;
}

#[tokio::test]
async fn nobody_gets_out_of_a_shared_folder() {
    let server = Server::start();
    let (dir, home) = home(&server).await;
    let garden = dir.path().join("garden");
    symlink("..", garden.join("up")).unwrap();
    set(&server, json!({ "shared": garden })).await;
    let page = "/shared/a%20site/index.html";
    let linked = link(&server, page).await;
    let (linked, _) = linked.split_once("/a%20site").unwrap();
    for way in [
        "..",
        "%2e%2e",
        ".%2E",
        "/..",
        "a%20site/../..",
        "a%20site%2f..%2f..",
        "%252e%252e",
        "%c0%ae%c0%ae",
        "..%5c..",
        "up",
    ] {
        let notes = format!("/shared/{way}/{}", &scenario()["files.plan"]);
        let new = format!("/shared/{way}/new");
        for (method, path, to) in [
            ("GET", &*notes, ""),
            (
                "GET",
                &format!("{linked}/{way}/{}", &scenario()["files.plan"]),
                "",
            ),
            ("PROPFIND", &notes, ""),
            ("PUT", &notes, ""),
            ("PUT", &new, ""),
            ("MKCOL", &new, ""),
            ("DELETE", &notes, ""),
            ("MOVE", &notes, "/shared/in"),
            ("MOVE", page, &new),
        ] {
            let headers = [server.auth(), ("destination", to)];
            let (status, ..) = server.file(method, path, &headers).await;
            assert!(status.is_client_error(), "{method} {path} {to}: {status}");
        }
        let (status, _) = server.post("/v1/links", json!({ "file": notes })).await;
        assert_eq!(status, StatusCode::NOT_FOUND, "{notes}");
    }
    let notes = fs::read_to_string(dir.path().join(&scenario()["files.plan"])).unwrap();
    let around = fs::read_dir(dir.path()).unwrap().count();
    assert_eq!((&*notes, around), ("notes", 2), "nothing changed out there");

    // A way out and back in would tell whether there's a folder with that name out there.
    for way in ["..", "%2e%2e", "a%20site/../.."] {
        for root in ["/shared", linked, &format!("{home}/garden")] {
            let path = format!("{root}/{way}/garden/a%20site/index.html");
            let (status, ..) = server.file("GET", &path, &[server.auth()]).await;
            assert_eq!(status, StatusCode::NOT_FOUND, "{path}");
        }
    }
}

/// Also not if the user shares all that they have, or an agent works right around it.
#[tokio::test]
async fn nobody_gets_to_what_is_blocked() {
    let server = Server::start();
    let user = server.user.path().canonicalize().unwrap();
    let settings = user.join(".config");
    fs::create_dir_all(settings.join("gh/old")).unwrap();
    fs::write(settings.join(filled("gh/old/{files.secret}")), "key").unwrap();
    fs::write(settings.join("index.html"), "<h1>Settings</h1>").unwrap();
    symlink(settings.join("gh"), settings.join("way")).unwrap();
    let body = json!({ "metadata": { "agent": "claude-code", "workspace": settings } });
    let (status, body) = server.post("/v1/conversations", body).await;
    assert_eq!(status, StatusCode::OK, "{body}");
    set(&server, json!({ "shared": user })).await;

    let host = format!("/host{}", settings.display());
    let secret = &scenario()["files.secret"];
    let linked = link(&server, &format!("{host}/index.html")).await;
    let mut all = vec![
        format!("{host}/gh/old/{secret}"),
        format!("{host}/way/old/{secret}"),
        format!("/shared/.config/gh/old/{secret}"),
        linked.replace("index.html", &format!("gh/old/{secret}")),
    ];
    if cfg!(target_os = "macos") {
        // The same file has other names there.
        all.push(format!("{host}/GH/old/{secret}"));
        all.push(all[0].replace("/host/", "/host/System/Volumes/Data/"));
        assert!(Path::new(all.last().unwrap().strip_prefix("/host").unwrap()).is_file());
    }
    for path in &all {
        check(&server, &[("GET", path, NONE, 404)]).await;
    }
    let (_, _, list) = server
        .file("PROPFIND", "/shared/.config", &[server.auth(), DEPTH])
        .await;
    assert!(list.contains("/shared/.config/index.html<"), "{list}");
    assert!(!list.contains("/shared/.config/gh"), "{list}");
    assert!(!list.contains("way"), "a link to it: {list}");
    let (at, old) = (
        "/shared/.config/gh",
        format!("/shared/.config/gh/old/{secret}"),
    );
    check(
        &server,
        &[
            ("PROPFIND", at, DEPTH, 404),
            ("PUT", &format!("{at}/new"), NONE, 409),
            ("DELETE", &old, NONE, 409),
            // Somewhere else, it would no longer be blocked.
            (
                "MOVE",
                "/shared/.config",
                ("destination", "/shared/open"),
                403,
            ),
            ("GET", &format!("{host}/index.html"), NONE, 200),
            ("GET", &linked, NONE, 200),
        ],
    )
    .await;
    // No setting opens it.
    set(&server, json!({ "blocked": [] })).await;
    check(&server, &[("GET", &all[0], NONE, 404)]).await;

    // Starfen's own keys don't come out either.
    set(&server, json!({ "shared": server.dir.path() })).await;
    fs::write(server.dir.path().join("open.html"), "a code").unwrap();
    let own = server.dir.path().canonicalize().unwrap();
    fs::write(own.join("agents/personal/mcp.json"), "{}").unwrap();
    let own = own.display();
    check(
        &server,
        &[
            ("GET", &format!("/host{own}/open.html"), NONE, 404),
            ("GET", &format!("/host{own}/starfen.db"), NONE, 404),
            (
                "GET",
                &format!("/host{own}/agents/personal/mcp.json"),
                NONE,
                404,
            ),
            ("GET", "/shared/open.html", NONE, 404),
            ("PROPFIND", &format!("/host{own}"), DEPTH, 404),
            (
                "GET",
                &format!("/host{own}/agents/personal/home/SOUL.md"),
                NONE,
                200,
            ),
            ("GET", &format!("/host{own}/USER.md"), NONE, 200),
        ],
    )
    .await;
    // And its folder stays in order, also if someone shares everything around it.
    let around = server.dir.path().canonicalize().unwrap();
    let (around, name) = (around.parent().unwrap(), around.file_name().unwrap());
    set(&server, json!({ "shared": around })).await;
    let name = format!("/shared/{}", name.display());
    let away = ("destination", "/shared/away");
    check(
        &server,
        &[
            ("MOVE", &name, away, 403),
            ("MOVE", &format!("{name}/agents"), away, 403),
            ("DELETE", &format!("{name}/USER.md"), NONE, 403),
            (
                "PUT",
                &format!("{name}/agents/{}", &scenario()["files.new"]),
                NONE,
                403,
            ),
        ],
    )
    .await;
}

#[tokio::test]
async fn a_file_can_get_another_name() {
    let server = Server::start();
    let (dir, home) = home(&server).await;
    let garden = dir.path().join("garden");
    let s = scenario();
    let [first, second, third] = s.list("files.several") else {
        panic!("three files")
    };
    for name in [first, second, third] {
        fs::write(garden.join(name), name).unwrap();
    }
    fs::create_dir(garden.join("empty")).unwrap();
    let at = |path: &str| format!("{home}/garden/{path}");
    // The same name, with a capital letter.
    let big = format!("{}{}", second[..1].to_uppercase(), &second[1..]);
    let target = &s["files.target"];
    let places = [
        at(target),
        at("a%20site"),
        format!("{home}/{}", &s["files.outside"]),
        at(&format!("no/{target}")),
        at(&big),
    ];
    let [one, full, out, nowhere, two] = places.each_ref().map(|to| ("destination", to.as_str()));
    check(
        &server,
        &[
            ("MOVE", &at(first), one, 201),
            ("MOVE", &at(first), one, 404),
            ("MOVE", &at(third), one, 204),
            ("MOVE", &at("empty"), full, 409),
            ("MOVE", &at(target), full, 409),
            ("MOVE", &at(target), out, 403),
            ("MOVE", &at(target), nowhere, 409),
            ("MOVE", &at(target), ("destination", "/v1/models"), 400),
            ("MOVE", &at(target), NONE, 400),
            ("MOVE", &at(second), two, 201),
        ],
    )
    .await;
    assert_eq!(fs::read_to_string(garden.join(target)).unwrap(), *third);
    let names = fs::read_dir(&garden).unwrap().flatten();
    assert!(names.into_iter().any(|one| one.file_name() == *big));
    let safe = [server.auth(), one, ("overwrite", "F")];
    let (status, ..) = server.file("MOVE", &at(&big), &safe).await;
    assert_eq!(status, StatusCode::PRECONDITION_FAILED);
}

/// A link opens a folder for whoever has it, and no key is asked. So when a key is taken away, what
/// it could load that way ends too.
#[tokio::test]
async fn links_end_when_a_key_is_taken_away() {
    let server = Server::start();
    let (_home, home) = home(&server).await;
    let file = format!("{home}/garden/a%20site/index.html");
    let page = link(&server, &file).await;
    let here = ("host", "127.0.0.1:7827");
    assert_eq!(server.file("GET", &page, &[here]).await.0, StatusCode::OK);

    // Links belong to no key, so they all end with any key that goes.
    let other = json!({ "name": "Other" });
    let (_, other) = server.owner("POST", "/v1/keys", &[], Some(other)).await;
    let other = format!("/v1/keys/{}", other["id"].as_str().unwrap());
    assert_eq!(server.delete(&other).await.0, StatusCode::OK);
    let (status, ..) = server.file("GET", &page, &[here]).await;
    assert_eq!(status, StatusCode::NOT_FOUND);
    // Whoever is still let in asks again, and gets another one.
    let again = link(&server, &file).await;
    assert_ne!(again, page);
    assert_eq!(server.file("GET", &again, &[here]).await.0, StatusCode::OK);
    // Taking away what isn't there changes nothing.
    assert_eq!(server.delete(&other).await.0, StatusCode::NOT_FOUND);
    assert_eq!(server.file("GET", &again, &[here]).await.0, StatusCode::OK);
}

/// Pages that an agent wrote run in the user's browser, where the app and its key are too.
#[tokio::test]
async fn a_page_stays_apart_from_the_app() {
    let server = Server::start();
    let (_home, home) = home(&server).await;
    let page = link(&server, &format!("{home}/garden/a%20site/index.html")).await;
    let (folder, _) = page.split_once("/a%20site/index.html").unwrap();
    // This one is outside of the folder where the agent works, so it isn't in the same place.
    let other = link(&server, &format!("{home}/{}", &scenario()["files.plan"])).await;
    assert!(!other.starts_with(folder), "{other}");
    let nowhere = json!({ "file": format!("{home}/{}", &scenario()["files.missing"]) });
    assert_eq!(
        server.post("/v1/links", nowhere).await.0,
        StatusCode::NOT_FOUND
    );

    // It opens this folder for everyone who has it, and nothing else.
    let here = ("host", "127.0.0.1:7827");
    let (_, headers, body) = server.file("GET", &page, &[here]).await;
    assert_eq!(body, "<h1>Garden</h1>");
    let policy = headers["content-security-policy"].to_str().unwrap();
    assert!(policy.starts_with("sandbox"), "{policy}");
    assert!(!policy.contains("allow-same-origin"), "{policy}");
    let other = format!("/links/{}/index.html", "0".repeat(32));
    for path in [
        &*other,
        &format!("{folder}/../{}", &scenario()["files.plan"]),
        &format!("{folder}/%2e%2e/{}", &scenario()["files.plan"]),
        &format!("{folder}/{}", &scenario()["files.link"]),
    ] {
        let (status, ..) = server.file("GET", path, &[here]).await;
        assert_eq!(status, StatusCode::NOT_FOUND, "{path}");
    }
    for method in ["PUT", "DELETE", "MOVE", "PROPFIND"] {
        let (status, ..) = server.file(method, &page, &[server.auth(), DEPTH]).await;
        assert_eq!(status, StatusCode::METHOD_NOT_ALLOWED, "{method}");
    }

    // At `localhost`, a page has an origin of its own: it can show files, but not read them with
    // `fetch`, as a JSON module, or in any other way.
    let apart = ("host", "localhost:7827");
    for purpose in [
        "document", "iframe", "image", "style", "script", "font", "video", "worker",
    ] {
        let shown = [apart, ("sec-fetch-dest", purpose)];
        let (status, headers, _) = server.file("GET", &page, &shown).await;
        assert_eq!(status, StatusCode::OK, "{purpose}");
        assert!(!headers.contains_key("content-security-policy"));
    }
    for purpose in [
        "empty",
        "json",
        "serviceworker",
        "xslt",
        "report",
        "",
        "something-new",
    ] {
        let read = [apart, ("sec-fetch-dest", purpose)];
        let (status, ..) = server.file("GET", &page, &read).await;
        assert_eq!(status, StatusCode::FORBIDDEN, "{purpose}");
    }
    let (status, ..) = server.file("GET", &page, &[apart]).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    // Elsewhere it's in a sandbox, so it doesn't matter what a file is loaded for.
    let read = [here, ("sec-fetch-dest", "empty")];
    let (status, headers, _) = server.file("GET", &page, &read).await;
    assert_eq!(status, StatusCode::OK);
    assert!(headers.contains_key("content-security-policy"));
    let (status, headers, _) = server.file("GET", "/", &[apart]).await;
    assert_eq!(status, StatusCode::TEMPORARY_REDIRECT);
    assert_eq!(headers["location"], "http://127.0.0.1:7827/");
}
