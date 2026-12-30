//! How the Personal Agent gets to know the user at once, from what the others know about them.

use std::{fs, time::Duration};

use axum::http::StatusCode;
use scenarios::scenario;
use serde_json::{Value, json};
use tokio::time::sleep;

use super::{
    openai::{OpenAi, account, is_used_up, says},
    personal::{MEMORY, head, home, messages, until},
    scopes::{key_for, with},
    server::{Server, codex_in, folder, opencode_in, read},
    sessions::user,
};

/// All that the agents here know about Mia, and that nobody else should read.
const ALL: [&str; 4] = [
    "claude-code/instructions",
    "claude-code/work",
    "claude-code/projects",
    "codex/memory",
];

/// Mia works with three agents: one knows what she told it and where she works, one learned about
/// her by itself, and one isn't set up yet.
async fn busy() -> (OpenAi, Server) {
    let s = scenario();
    let openai = OpenAi::start().await;
    let server = Server::start_with(folder(), &openai.address);
    let codex = codex_in(server.dir.path());
    fs::create_dir(codex.join("memories")).unwrap();
    fs::write(codex.join("memories/raw_memories.md"), "Raw.").unwrap();
    let summary = codex.join("memories/memory_summary.md");
    fs::write(summary, &s["owner.learned"]).unwrap();
    fs::write(opencode_in(server.dir.path()).join("opencode.db"), "[]").unwrap();

    let files = server.dir.path().join("claude");
    // A folder for temporary files would be nothing that she works on.
    let folder = env!("CARGO_MANIFEST_DIR");
    let name = folder.replace(|letter: char| !letter.is_ascii_alphanumeric(), "-");
    let project = files.join("projects").join(name);
    fs::create_dir_all(project.join("memory")).unwrap();
    let list = json!({ "projects": { folder: {} } });
    let said = user("1", &s["chat.look_at"]);
    for (file, text) in [
        (files.join(".claude.json"), list.to_string()),
        (
            files.join("CLAUDE.md"),
            s.fill("# Me\n\n{owner.told}\n\n{owner.told_secret}\n"),
        ),
        (project.join("first.jsonl"), said.to_string()),
        (project.join("memory/MEMORY.md"), s["owner.noted"].into()),
    ] {
        fs::write(file, text).unwrap();
    }
    (openai, server)
}

/// Mia gives it a model, while a client introduces her.
async fn sign_in(openai: &OpenAi, server: &Server) {
    let (_, before) = server.get("/v1/introduction?begins=true").await;
    assert_eq!(before["met"], false);
    agree(openai, server).await;
}

/// She only gives it a model.
async fn agree(openai: &OpenAi, server: &Server) {
    let (_, begun) = server
        .post("/v1/providers/chatgpt/sign-in", json!({}))
        .await;
    let back = openai.agree(begun["url"].as_str().unwrap(), account("owner.email"));
    let (status, ..) = server.file("GET", &back, &[]).await;
    assert_eq!(status, StatusCode::SEE_OTHER);
}

/// What the model finds out, as it writes that.
fn found() -> String {
    scenario().fill(
        "name: {owner.name}\nyou: {owner.does}\n\n- **work**: {owner.busy}\nways\u{ff1a} {owner.wants}\n\
         Nothing else.\nname: {owner.nickname}",
    )
}

/// Each line that comes, and what it's about.
fn lines(events: &[Value]) -> Vec<(&str, &str)> {
    let lines = events.iter().filter_map(|event| event.get("line"));
    let lines = lines.map(|line| {
        (
            line["about"].as_str().unwrap(),
            line["text"].as_str().unwrap(),
        )
    });
    lines.collect()
}

#[tokio::test]
async fn it_shows_what_there_is_to_read_about_the_user() {
    let (_openai, server) = busy().await;
    // Whether they know each other is told at once, without a look at every program.
    let (status, short) = server.get("/v1/introduction").await;
    assert_eq!(status, StatusCode::OK, "{short}");
    let expected = json!({ "object": "introduction", "met": false, "introduced_at": null });
    assert_eq!(short, expected);
    let (status, _) = server.get("/v1/introduction?include=made-up").await;
    assert_eq!(status, StatusCode::BAD_REQUEST);

    let (_, all) = server.get("/v1/introduction?include=agents").await;
    assert_eq!(all["met"], false);
    let agents = all["agents"].as_array().unwrap();
    let state = |agent: &Value| {
        (
            agent["id"].clone(),
            agent["installed"].clone(),
            agent["signed_in"].clone(),
        )
    };
    let states: Vec<_> = agents.iter().map(state).collect();
    let is = |id: &str, signed_in: bool| (json!(id), json!(true), json!(signed_in));
    // Nobody runs a model for the last one.
    let expected = [
        is("claude-code", true),
        is("codex", true),
        is("opencode", false),
    ];
    assert_eq!(states, expected);
    assert_eq!(agents[0]["folders"], 1);
    assert_eq!(agents[2]["sign_in"], "opencode auth login");

    let sources = agents
        .iter()
        .flat_map(|agent| agent["sources"].as_array().unwrap());
    let sources: Vec<_> = sources
        .map(|one| (one["id"].as_str().unwrap(), &one["suggested"]))
        .collect();
    // What's only about a project isn't read, unless Mia wants that.
    let expected = [
        ("claude-code/instructions", &json!(true)),
        ("claude-code/projects", &json!(false)),
        ("claude-code/work", &json!(true)),
        ("codex/memory", &json!(true)),
    ];
    assert_eq!(sources, expected);
    let file = server.dir.path().join("claude/CLAUDE.md");
    assert_eq!(agents[0]["sources"][0]["files"], json!([file]));

    // She signs out, and switches one off.
    fs::write(server.dir.path().join("claude/signed-out"), "").unwrap();
    let off = json!({ "agents": { "codex": { "on": false } } });
    server.post("/v1/machine", off).await;
    let (_, all) = server.get("/v1/introduction?include=agents").await;
    assert_eq!(all["agents"][0]["signed_in"], false);
    assert_eq!(all["agents"][1]["signed_in"], Value::Null);
    assert_eq!(all["agents"][1]["sources"], json!([]));
}

#[tokio::test]
async fn it_finds_out_who_the_user_is_and_keeps_nothing_yet() {
    let s = scenario();
    let (openai, server) = busy().await;
    sign_in(&openai, &server).await;
    openai.answers([vec![says(&found())]]);
    let sources = [ALL[0], ALL[1], ALL[3], "made-up/instructions"];
    let events = server.read_about_me(&sources).await.rest().await;
    let kinds: Vec<_> = events
        .iter()
        .map(|event| event["type"].as_str().unwrap())
        .collect();
    let [reads @ .., thinking, _, _, _, _, last] = &kinds[..] else {
        panic!("{kinds:?}");
    };
    assert_eq!(
        (reads, *thinking, *last),
        (
            &["introduction.read"; 2][..],
            "introduction.thinking",
            "introduction.completed"
        )
    );
    // The rest isn't a line, and she only has one name.
    let expected = [
        ("name", &s["owner.name"]),
        ("you", &s["owner.does"]),
        ("work", &s["owner.busy"]),
        ("ways", &s["owner.wants"]),
    ];
    assert_eq!(lines(&events), expected);

    let asked = &openai.asked()[0];
    let read = messages(asked).concat();
    for part in ["owner.told", "owner.learned", "chat.look_at"] {
        assert!(read.contains(&s[part]), "{part} isn't in {read}");
    }
    let (_, secret) = s["owner.told_secret"].split_once(": ").unwrap();
    for (nth, part) in [secret, &s["owner.noted"], "Raw."].into_iter().enumerate() {
        assert!(!read.contains(part), "part {nth} is in {read}");
    }
    assert_eq!(asked["reasoning"]["effort"], "low");
    assert!(
        asked["tools"].as_array().is_none_or(Vec::is_empty),
        "{asked}"
    );

    // She didn't say yet that it's right, and it doesn't interrupt her.
    let known = read_user(&server);
    assert!(!known.contains(&s["owner.does"]), "{known}");
    sleep(Duration::from_millis(200)).await;
    assert_eq!(openai.asked().len(), 1);
    assert_eq!(server.get("/v1/introduction").await.1["met"], false);
}

fn read_user(server: &Server) -> String {
    read(&server.dir.path().join("USER.md"))
}

#[tokio::test]
async fn once_the_user_agrees_it_greets_someone_that_it_knows() {
    let s = scenario();
    let (openai, server) = busy().await;
    sign_in(&openai, &server).await;
    openai.answers([vec![says(&s["chat.nice"])]]);
    let lines = [
        ("name", &s["owner.name"]),
        ("you", &s["owner.does"]),
        ("work", &s["owner.corrected"]),
        ("ways", " "),
    ];
    let (status, met) = server.introduce(&lines).await;
    assert_eq!(status, StatusCode::OK, "{met}");
    assert_eq!(met["met"], true);
    assert!(met["introduced_at"].is_i64());
    until(&server, |items| items.len() == 1).await;
    let calls = async || server.get("/v1/models/personal").await.1["calls"].clone();
    assert_eq!(calls().await, s["owner.name"]);

    let known = read_user(&server);
    let expected = s.fill("- Name: {owner.name}\n- {owner.does}\n");
    assert!(known.ends_with(&expected), "{known}");
    let work = read(&home(&server).join(MEMORY));
    assert!(work.ends_with(&s.fill("- {owner.corrected}\n")), "{work}");
    let asked = &openai.asked()[0];
    for part in ["owner.does", "owner.corrected"] {
        assert!(head(asked).contains(&s[part]), "{part} isn't in {asked}");
    }
    let expected_begin = "you know something about the user already";
    assert!(head(asked).contains(expected_begin), "{asked}");

    // Later, she lets it look again. What it knows stays out, and isn't written down twice.
    openai.answers([vec![says(&found())]]);
    server.read_about_me(&ALL[..1]).await.rest().await;
    let asked = openai.asked().pop().unwrap();
    assert!(head(&asked).contains(&expected), "{asked}");
    let again = [
        ("name", &s["owner.nickname"]),
        ("you", &s["owner.does"]),
        ("ways", &s["owner.wants"]),
    ];
    server.introduce(&again).await;
    let known = read_user(&server);
    assert_eq!(known.matches(&s["owner.does"]).count(), 1, "{known}");
    assert!(
        known.contains(&s.fill("- Name: {owner.nickname}\n")),
        "{known}"
    );
    assert!(
        !known.contains(&s.fill("- Name: {owner.name}\n")),
        "{known}"
    );
    assert!(known.contains(&s["owner.wants"]), "{known}");
    assert_eq!(calls().await, s["owner.nickname"]);
}

#[tokio::test]
async fn whoever_skips_that_is_greeted_like_a_stranger() {
    let (openai, server) = busy().await;
    sign_in(&openai, &server).await;
    openai.answers([vec![says(&scenario()["chat.greeting"])]]);
    let before = read_user(&server);
    let (_, met) = server.introduce(&[]).await;
    assert_eq!(met["met"], true);
    until(&server, |items| items.len() == 1).await;
    assert_eq!(read_user(&server), before);
    let asked = &openai.asked()[0];
    assert!(head(asked).contains("you hardly know the user"), "{asked}");
}

#[tokio::test]
async fn a_key_that_can_not_introduce_anyone_holds_up_nothing() {
    let (openai, server) = busy().await;
    // What a device gets that can use everything, and manage nothing.
    let (key, _) = key_for(&server, "*:write").await;
    let met = async || {
        let (status, _, seen) = with(&server, &key, "GET", "/v1/introduction", None).await;
        (status, seen["met"] == true)
    };
    assert_eq!(met().await, (StatusCode::OK, false));
    let begins = "/v1/introduction?begins=true";
    let (status, _, _) = with(&server, &key, "GET", begins, None).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    openai.answers([vec![says(&scenario()["chat.greeting"])]]);
    agree(&openai, &server).await;
    until(&server, |items| items.len() == 1).await;
    // It said hello, so they know each other now.
    assert_eq!(met().await, (StatusCode::OK, true));
}

#[tokio::test]
async fn it_says_what_went_wrong() {
    let s = scenario();
    let (openai, server) = busy().await;
    let failed = async |sources: &[&str]| {
        let mut events = server.read_about_me(sources).await;
        let failed = events.until("introduction.failed").await;
        failed["error"]["message"].as_str().unwrap().to_owned()
    };
    // Without a model, there's nobody to ask.
    assert_eq!(
        failed(&ALL[..1]).await,
        "It has no model to think with yet. Give it one first."
    );
    // With nothing to read, nobody is asked.
    let events = server.read_about_me(&[]).await.rest().await;
    assert_eq!(events, [json!({ "type": "introduction.completed" })]);

    sign_in(&openai, &server).await;
    openai.answers([is_used_up(60), is_used_up(60), is_used_up(60)]);
    let why = failed(&ALL[..1]).await;
    assert!(why.contains("limit"), "{why}");

    let long = "x".repeat(301);
    let many = [("you", &s["owner.does"]); 41];
    for lines in [&[("you", &*long)][..], &many, &[("made-up", "x")]] {
        let (status, _) = server.introduce(lines).await;
        assert_eq!(status, StatusCode::BAD_REQUEST);
    }
    assert_eq!(server.get("/v1/introduction").await.1["met"], false);
}
