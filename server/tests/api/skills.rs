//! `/v1/skills`, the way OpenAI's SDKs use it. What the agent does with them is in `personal.rs`.

use std::{fs, path::Path};

use axum::{
    body::Body,
    http::{Method, StatusCode},
};
use http_body_util::BodyExt;
use scenarios::scenario;
use serde_json::{Value, json};

use super::server::Server;

const SKILLS: &str = "/v1/skills";

impl Server {
    /// Give a skill as a form. The name of a file is its path in the skill's folder.
    async fn add_skill(&self, files: &[(&str, &[u8])]) -> (StatusCode, Value) {
        let files: Vec<_> = files
            .iter()
            .map(|(name, data)| ("files[]", Some(*name), *data))
            .collect();
        self.form(SKILLS, &files).await
    }

    /// All of a skill's files in a zip.
    async fn zip(&self, skill: &str) -> Vec<u8> {
        let path = format!("{SKILLS}/{skill}/content");
        let response = self
            .answer(Method::GET, &path, Some(&self.key), Body::empty())
            .await;
        assert_eq!(response.status(), StatusCode::OK);
        assert_eq!(response.headers()["content-type"], "application/zip");
        response
            .into_body()
            .collect()
            .await
            .unwrap()
            .to_bytes()
            .into()
    }
}

#[tokio::test]
async fn a_client_adds_a_skill_and_gets_it_back() {
    let server = Server::start();
    let s = scenario();
    let folder = server.dir.path().join("agents/personal/skills");
    let text = s.fill("---\ndescription: {skill.use}\n---\n\n{skill.first}\n");
    let (name, more) = (&s["skill.name"], s.fill("{skill.name}/lists/{skill.more}"));
    let main = format!("{name}/SKILL.md");
    let files = [
        (&*main, text.as_bytes()),
        (&*more, b"Green."),
        (".DS_Store", b""),
    ];
    let (status, skill) = server.add_skill(&files).await;
    assert_eq!(status, StatusCode::OK, "{skill}");
    assert_eq!(
        (&skill["object"], &skill["id"]),
        (&json!("skill"), &json!(name))
    );
    assert_eq!(
        (&skill["name"], &skill["written_by"]),
        (&json!(name), &json!("user"))
    );
    assert_eq!(
        (&skill["description"], &skill["text"]),
        (&json!(&s["skill.use"]), &json!(&s["skill.first"]))
    );
    assert_eq!(skill["files"], json!([s.fill("lists/{skill.more}")]));
    assert!(skill["created_at"].is_i64(), "{skill}");
    let path = Path::new(skill["path"].as_str().unwrap());
    assert_eq!(path, folder.join(name));
    assert_eq!(fs::read_to_string(path.join("SKILL.md")).unwrap(), text);
    // Nothing is left of how it got there.
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 1);

    // It takes no other one's place, but it can come back from a zip.
    let (status, error) = server.add_skill(&files).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{error}");
    let zip = server.zip(name).await;
    let put_away = json!({ "put_away": true });
    let path = format!("{SKILLS}/{name}");
    let (_, away) = server.post(&path, put_away.clone()).await;
    assert_eq!(server.zip(away["id"].as_str().unwrap()).await, zip);
    let packed = [("files", Some(&s["files.packed"]), &*zip)];
    let (status, again) = server.form(SKILLS, &packed).await;
    assert_eq!(status, StatusCode::OK, "{again}");
    assert_eq!(
        (&again["id"], &again["text"], &again["files"]),
        (&skill["id"], &skill["text"], &skill["files"])
    );

    // Without a folder, it's called what it says itself.
    let text = s.fill("---\nname: report\ndescription: {skill.report}\n---\n");
    let (_, report) = server.add_skill(&[("SKILL.md", text.as_bytes())]).await;
    assert_eq!(report["id"], "report", "{report}");

    // The list is OpenAI's, a page at a time. What was put away is on its own.
    let list = async |query: &str| server.get(&format!("{SKILLS}{query}")).await.1;
    let ids = |list: &Value| -> Vec<Value> {
        list["data"]
            .as_array()
            .unwrap()
            .iter()
            .map(|one| one["id"].clone())
            .collect()
    };
    let all = list("?order=asc").await;
    assert_eq!(
        (&all["object"], &all["has_more"]),
        (&json!("list"), &json!(false))
    );
    assert_eq!(ids(&all).len(), 2);
    let first = list("?order=asc&limit=1").await;
    assert_eq!(
        (ids(&first), &first["has_more"]),
        (ids(&all)[..1].to_vec(), &json!(true))
    );
    let next = list(&format!(
        "?order=asc&after={}",
        first["last_id"].as_str().unwrap()
    ))
    .await;
    assert_eq!(ids(&next), ids(&all)[1..]);
    assert_eq!(ids(&list("?put_away=true").await), [away["id"].clone()]);
}

#[tokio::test]
async fn what_isnt_a_skill_isnt_added() {
    let server = Server::start();
    let s = scenario();
    let text = s.fill("---\ndescription: {skill.use}\n---\n");
    let text = text.as_bytes();
    let secret = s.fill("tea/../../{files.secret}");
    let note = s.fill("tea/{files.note}");
    for files in [
        &[][..],
        &[(&*note, text)],
        &[("SKILL.md", text)],
        &[("tea/SKILL.md", text), (&*secret, b"")],
        &[("tea/SKILL.md", b"\xff\xfe")],
        &[(&s["files.packed"], text)],
        &[(".tea/SKILL.md", text)],
    ] {
        let (status, error) = server.add_skill(files).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{files:?} {error}");
        assert_eq!(error["error"]["param"], "files", "{files:?} {error}");
    }
    let folder = server.dir.path().join("agents/personal/skills");
    assert_eq!(fs::read_dir(&folder).unwrap().count(), 0);
    assert!(
        !server
            .dir
            .path()
            .join("agents/personal")
            .join(&s["files.secret"])
            .exists()
    );
    let (status, _) = server.get("/v1/skills/tea/content").await;
    assert_eq!(status, StatusCode::NOT_FOUND);
}
