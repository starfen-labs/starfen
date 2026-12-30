//! `/v1/files`: what the user gives agents, in a folder for each day.

use std::{fs, path::PathBuf};

use scenarios::scenario;
use serde_json::{Value, json};

use crate::server::{Server, id, request};

/// The smallest picture there is, in base64.
const PICTURE: &str = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==";

fn path(file: &Value) -> PathBuf {
    PathBuf::from(file["path"].as_str().unwrap())
}

#[tokio::test]
async fn files_keep_their_names_and_nothing_is_overwritten() {
    let server = Server::start();
    let s = scenario();
    let (sheet, renamed) = (&s["files.sheet"], &s["files.renamed"]);
    let (status, first) = server.upload(sheet, b"one", Some("user_data")).await;
    assert_eq!(status, 200, "{first}");
    assert!(id(&first).starts_with("file-"), "{first}");
    assert_eq!(
        (&first["object"], &first["bytes"]),
        (&"file".into(), &3.into())
    );
    let day = path(&first).parent().unwrap().to_owned();
    assert_eq!(day.parent().unwrap(), server.dir.path().join("files"));

    // The same name on the same day gets a number. Only the name counts, not where it was.
    let (_, second) = server
        .upload(&format!("../{sheet}"), b"two", Some("user_data"))
        .await;
    let (stem, ending) = sheet.rsplit_once('.').unwrap();
    assert_eq!(second["filename"], format!("{stem} 2.{ending}"));
    assert_eq!(fs::read_to_string(path(&first)).unwrap(), "one");
    let address = format!("/v1/files/{}/content", id(&second));
    let (_, _, body) = server.file("GET", &address, &[server.auth()]).await;
    assert_eq!(body, "two");

    // Someone renamed it. It's found by what it is.
    fs::rename(path(&second), day.join(renamed)).unwrap();
    let (_, found) = server.get(&format!("/v1/files/{}", id(&second))).await;
    assert_eq!(found["filename"], *renamed);
    let (_, list) = server.get("/v1/files").await;
    let names: Vec<_> = list["data"]
        .as_array()
        .unwrap()
        .iter()
        .map(|file| &file["filename"])
        .collect();
    assert_eq!(names, [renamed, sheet]);

    // A program saved it anew, so it's another file to the system, at the same place.
    let saving = day.join(format!(".{sheet}.saving"));
    fs::write(&saving, "three!").unwrap();
    fs::rename(&saving, path(&first)).unwrap();
    let (_, saved) = server.get(&format!("/v1/files/{}", id(&first))).await;
    assert_eq!(
        (&saved["filename"], &saved["bytes"]),
        (&sheet.into(), &6.into())
    );

    let (status, gone) = server.delete(&format!("/v1/files/{}", id(&first))).await;
    assert_eq!((status.as_u16(), &gone["deleted"]), (200, &true.into()));
    assert!(!path(&first).exists());
    let (status, _) = server.get(&format!("/v1/files/{}", id(&first))).await;
    assert_eq!(status, 404);

    // Deleted in the Finder and given again, it's another one, even with the same name.
    fs::remove_file(day.join(renamed)).unwrap();
    let (_, again) = server.upload(renamed, b"four", Some("user_data")).await;
    assert_eq!(path(&again), day.join(renamed));
    let (status, _) = server.get(&format!("/v1/files/{}", id(&second))).await;
    assert_eq!(status, 404);

    let (status, error) = server.upload(&s["files.plan"], b"hi", None).await;
    assert_eq!(
        (status.as_u16(), &error["error"]["param"]),
        (400, &"purpose".into())
    );
}

/// A client that shows all of them doesn't have to come back for each hundred.
#[tokio::test]
async fn the_same_file_once_more_is_still_a_file_of_its_own() {
    let server = Server::start();
    let s = scenario();
    let (sheet, long) = (&s["files.sheet"], s["chat.answer"].repeat(1_000));
    let mut all = Vec::new();
    for data in [long.clone(), long.clone(), long.to_uppercase()] {
        let (_, file) = server
            .upload(sheet, data.as_bytes(), Some("user_data"))
            .await;
        assert_eq!(file["bytes"], data.len());
        assert_eq!(fs::read_to_string(path(&file)).unwrap(), data);
        all.push(path(&file));
    }
    // An agent changes one of them.
    fs::write(&all[1], "changed").unwrap();
    assert_eq!(fs::read_to_string(&all[0]).unwrap(), long);
    let coming = server.dir.path().join("files/.incoming");
    assert_eq!(fs::read_dir(coming).unwrap().count(), 0);
}

#[tokio::test]
async fn a_page_has_up_to_a_thousand_files() {
    let server = Server::start();
    let name = &scenario()["files.sheet"];
    for _ in 0..3 {
        server.upload(name, b"1", Some("user_data")).await;
    }
    let (status, list) = server.get("/v1/files?limit=1000").await;
    assert_eq!(status, 200, "{list}");
    assert_eq!(list["data"].as_array().unwrap().len(), 3);
    let (status, _) = server.get("/v1/files?limit=1001").await;
    assert_eq!(status, 400);
}

#[tokio::test]
async fn agents_hear_which_file_it_is_and_where() {
    let server = Server::start();
    let (_, given) = server
        .upload(
            &scenario()["files.sheet"],
            b"PK not really",
            Some("user_data"),
        )
        .await;
    let message = |parts: Value| json!([{ "role": "user", "content": parts }]);
    let parts = json!([
        { "type": "input_file", "file_id": id(&given) },
        { "type": "input_image", "image_url": format!("data:image/png;base64,{PICTURE}") },
        { "type": "input_text", "text": "say hello" },
    ]);
    let response = server.ask(message(parts), json!({})).await;
    let heard = server.heard(&response["conversation"]);
    let tag = format!(
        "<attachment id=\\\"{}\\\" name=\\\"{}\\\" path=\\\"{}\\\" />",
        id(&given),
        &scenario()["files.sheet"],
        path(&given).display()
    );
    assert!(heard.contains(&tag), "{heard}");

    // A picture that came as data is kept like any other, and named after the time.
    let (_, list) = server.get("/v1/files").await;
    let picture = &list["data"][0];
    let name = picture["filename"].as_str().unwrap();
    assert!(
        name.starts_with("Picture ") && name.ends_with(".png"),
        "{list}"
    );
    assert!(heard.contains(&format!("name=\\\"{name}\\\"")), "{heard}");
    assert!(heard.contains("\"type\":\"image\""), "{heard}");

    // A spreadsheet isn't a picture, and a file that isn't there can't come with a message.
    for (part, error) in [
        (
            json!({ "type": "input_image", "file_id": id(&given) }),
            "as a picture",
        ),
        (
            json!({ "type": "input_file", "file_id": "file-gone" }),
            "no file 'file-gone'",
        ),
    ] {
        let (status, body) = server
            .post("/v1/responses", request(message(json!([part])), json!({})))
            .await;
        assert_eq!(status, 400, "{body}");
        assert!(
            body["error"]["message"].as_str().unwrap().contains(error),
            "{body}"
        );
    }
}
