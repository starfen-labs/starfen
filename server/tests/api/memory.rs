//! The ways in which the Personal Agent can remember: choosing one, how each works, and what
//! happens to all that it knows from another one.

use std::fs;

use axum::http::StatusCode;
use jiff::{SignedDuration, Timestamp, ToSpan};
use scenarios::scenario;
use serde_json::{Map, Value, json};
use starfen::objects::here;

use super::{
    openai::{calls, is_used_up, says},
    personal::{MEMORY, head, home, messages, notes, ready, ready_in, say, until},
    server::{Server, filled, folder, read},
};

/// Where it has everything, if it always has that in mind.
const DIRECT: &str = "memory/direct/MEMORY.md";

/// A file for a topic.
fn topic() -> &'static str {
    filled("memory/topics/{folders.project}.md")
}

/// Change something about it. What clients see then.
async fn change(server: &Server, patch: Value) -> Value {
    let (status, agent) = server.post("/v1/models/personal", patch).await;
    assert_eq!(status, StatusCode::OK, "{agent}");
    agent
}

/// The user wants it to remember in this way.
async fn choose(server: &Server, way: &str) -> Value {
    change(server, json!({ "settings": { "memory": way } })).await
}

/// All that it planned, by ID.
fn plans(agent: &Value) -> &Map<String, Value> {
    agent["automations"].as_object().unwrap()
}

/// The folders that are there for what it remembers.
fn folders(server: &Server) -> Vec<String> {
    let found = fs::read_dir(home(server).join("memory")).unwrap().flatten();
    let names = found.map(|one| one.file_name().into_string().unwrap());
    let mut names: Vec<_> = names.collect();
    names.sort();
    names
}

fn edit(input: Value) -> Value {
    calls("memory", "edit", input)
}

fn look(tool: &str, about: &str) -> Value {
    let input = match tool {
        "recall" => json!({ "query": about }),
        _ => json!({ "file": about }),
    };
    calls("memory", tool, input)
}

/// What came of its calls in a response, in their order.
fn outputs(response: &Value) -> Vec<&str> {
    let items = response["output"].as_array().unwrap().iter();
    items.filter_map(|item| item["output"].as_str()).collect()
}

#[tokio::test]
async fn the_user_chooses_how_it_remembers() {
    let server = Server::start();
    let (_, agent) = server.get("/v1/models/personal").await;
    let memory = &agent["memory"];
    assert_eq!(
        (&memory["way"], &memory["chosen"], &memory["from"]),
        (&json!("timeline"), &json!(false), &json!([])),
        "nobody chose one yet"
    );
    let ways = memory["ways"].as_array().unwrap();
    let ids: Vec<_> = ways.iter().map(|way| way["id"].as_str().unwrap()).collect();
    assert_eq!(ids, ["timeline", "topics", "direct"]);
    for way in ways {
        let part = |name: &str| way[name].as_str().unwrap();
        assert!(!part("name").is_empty() && part("about").ends_with('.'));
        let folder = home(&server).join("memory").join(part("id"));
        assert_eq!(part("folder"), folder.to_str().unwrap());
    }

    // It never wrote anything down, so there's nothing to take over, and nothing that stays behind.
    for way in ["topics", "direct", "timeline", "topics"] {
        let agent = choose(&server, way).await;
        let memory = &agent["memory"];
        assert_eq!(
            (&memory["way"], &memory["chosen"], &memory["from"]),
            (&json!(way), &json!(true), &json!([]))
        );
        assert!(plans(&agent).is_empty(), "{agent}");
        assert_eq!(folders(&server), [way]);
    }

    // Only one of those.
    let wrong = json!({ "settings": { "memory": "diary" } });
    let (status, error) = server.post("/v1/models/personal", wrong).await;
    assert_eq!(status, StatusCode::BAD_REQUEST);
    assert_eq!(
        error["error"]["message"], "'memory' is one of timeline, topics, direct.",
        "{error}"
    );

    // The user can also write it into the file.
    let path = server.dir.path().join("agents/personal/settings.json");
    let mut settings: Value = serde_json::from_str(&read(&path)).unwrap();
    assert_eq!(settings["memory"], "topics");
    settings["memory"] = json!("direct");
    fs::write(path, settings.to_string()).unwrap();
    let server = server.restart().await;
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["memory"]["way"], "direct");
    assert_eq!(folders(&server), ["direct"]);

    let agent = change(&server, json!({ "settings": { "memory": null } })).await;
    assert_eq!(
        (&agent["memory"]["way"], &agent["memory"]["chosen"]),
        (&json!("timeline"), &json!(false))
    );
}

#[tokio::test]
async fn it_has_a_file_for_each_topic() {
    let (openai, server) = ready().await;
    choose(&server, "topics").await;
    let home = home(&server);
    let other = filled("memory/topics/{owner.nickname}.md");
    let titled = filled("# {memory.topic}\n- {memory.known}");
    openai.answers([
        vec![
            edit(json!({ "file": topic(), "new": titled })),
            edit(json!({ "file": other, "new": &scenario()["memory.likes"] })),
        ],
        vec![says(&scenario()["chat.keep_in_mind"])],
    ]);
    let response = say(&server, &scenario()["chat.like_tea"]).await;
    assert_eq!(outputs(&response), ["Written down.", "Written down."]);
    // It says what's in there, or else it's called like the file.
    assert_eq!(read(&home.join(topic())), format!("{titled}\n"));
    assert_eq!(
        read(&home.join(other)),
        filled("# {owner.nickname}\n- {memory.likes}\n")
    );

    // It sees which topics there are, but not what's in them, and opens or finds them.
    let server = server.restart().await;
    openai.answers([
        vec![
            look("read", topic()),
            look("read", "memory/topics/"),
            look("recall", &scenario()["memory.topic"]),
            look("recall", &scenario()["memory.known"]),
        ],
        vec![says(&scenario()["chat.see"])],
    ]);
    let response = say(&server, &scenario()["memory.what_happened"]).await;
    let asked = openai.asked();
    let seen = head(&asked[asked.len() - 2]);
    let line = filled("- `memory/topics/{folders.project}.md`: {memory.topic}");
    assert!(seen.contains("# Your topics") && seen.contains(line));
    assert!(!seen.contains(&scenario()["memory.known"]), "{seen}");
    let found = outputs(&response);
    assert_eq!(found[0], titled);
    let listed: Vec<_> = found[1].lines().collect();
    assert_eq!(listed.len(), 2, "{}", found[1]);
    assert!(listed.iter().all(|line| line.contains(".md`, changed ")));
    assert_eq!(
        found[2].lines().next().unwrap(),
        format!("{}: # {}", topic(), &scenario()["memory.topic"])
    );
    assert_eq!(
        found[3].lines().next().unwrap(),
        format!("{}: - {}", topic(), &scenario()["memory.known"])
    );

    // They're all right there, with names that work everywhere, and with something in them.
    let refused = [
        "memory/topics/.{folders.project}.md",
        "memory/topics/{folders.project}/{folders.project}.md",
        "memory/topics/../{folders.project}.md",
        "memory/topics/{folders.project}",
        "{folders.project}.md",
        MEMORY,
        DIRECT,
    ];
    let mut tries: Vec<_> = refused
        .map(|name| edit(json!({ "file": filled(name), "new": "- Tea" })))
        .into();
    let new = filled("memory/topics/{owner.name}.md");
    tries.push(edit(
        json!({ "file": new, "new": filled("# {memory.topic}") }),
    ));
    openai.answers([tries, vec![says(&scenario()["chat.cant"])]]);
    let response = say(&server, &scenario()["chat.try_that"]).await;
    let calls = &response["output"].as_array().unwrap()[..refused.len() + 1];
    assert!(calls.iter().all(|call| call["status"] == "failed"));
    assert_eq!(fs::read_dir(home.join("memory/topics")).unwrap().count(), 2);

    // Without anything left in it, a topic is gone.
    let forget = json!({ "file": topic(), "old": filled("- {memory.known}") });
    openai.answers([vec![edit(forget)], vec![says("Forgotten.")]]);
    let response = say(&server, "Forget that").await;
    assert!(outputs(&response)[0].ends_with("it's gone too."));
    assert!(!home.join(topic()).exists());
}

#[tokio::test]
async fn it_can_have_all_of_it_in_mind() {
    let (openai, server) = ready().await;
    choose(&server, "direct").await;
    let line = filled("- {memory.known}");
    openai.answers([
        vec![
            edit(json!({ "file": DIRECT, "new": line })),
            edit(json!({ "file": notes(0), "new": line })),
            edit(json!({ "file": topic(), "new": line })),
        ],
        vec![says(&scenario()["chat.keep_in_mind"])],
    ]);
    let response = say(&server, &scenario()["chat.like_tea"]).await;
    let states = [0, 1, 2].map(|at| response["output"][at]["status"].as_str().unwrap());
    assert_eq!(states, ["completed", "failed", "failed"], "{response:#}");
    assert!(read(&home(&server).join(DIRECT)).ends_with(&format!("\n{line}\n")));
    assert_eq!(folders(&server), ["direct"]);

    let server = server.restart().await;
    say(&server, &scenario()["chat.again"]).await;
    let asked = openai.asked().pop().unwrap();
    let seen = head(&asked);
    assert!(seen.contains(&format!("# What you learned: `{DIRECT}`\n\n")) && seen.contains(line));
}

#[tokio::test]
async fn it_takes_over_what_it_knew_before() {
    let (openai, server) = ready().await;
    let old = [
        (MEMORY.to_owned(), filled("# Memory\n\n- {memory.known}\n")),
        (notes(0), filled("- 08:00 {memory.event}\n")),
    ];
    for (name, text) in &old {
        fs::write(home(&server).join(name), text).unwrap();
    }

    // Nobody can answer the first time, so it's still to come.
    openai.answers([is_used_up(600)]);
    choose(&server, "topics").await;
    until(&server, |_| openai.asked().len() == 2).await;
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["memory"]["from"], json!(["timeline"]));
    assert_eq!(plans(&agent).len(), 1);
    let plan = plans(&agent).values().next().unwrap();
    assert_eq!(
        (&plan["title"], &plan["when"], &plan["on"]),
        (&json!("Move its memory"), &json!("Once"), &json!(true))
    );

    let known = filled("# {memory.topic}\n- {memory.known}");
    openai.answers([
        vec![
            edit(json!({ "file": topic(), "new": known })),
            edit(json!({ "file": "USER.md", "new": filled("- {memory.event}") })),
        ],
        vec![says("Done.")],
    ]);
    let server = server.restart().await;
    let home = home(&server);
    until(&server, |items| {
        items.iter().any(|item| item["action"]["type"] == "wake")
    })
    .await;
    // It's nothing that the user began. It sees what it knew, and hears what to do about that.
    let asked = &openai.asked()[2];
    assert_eq!(asked["model"], &scenario()["models.fast"]);
    let learned = format!("# What you learned before: `{MEMORY}`\n\n- ");
    assert!(head(asked).contains(&learned), "{}", head(asked));
    assert!(head(asked).contains(&format!("`{}`\n\n- 08:00", notes(0))));
    let task = messages(asked).pop().unwrap();
    assert!(task.contains(plan["task"].as_str().unwrap()), "{task}");
    assert!(task.contains(MEMORY), "{task}");
    assert!(asked["tools"].to_string().contains("memory/topics/"));

    // Now it knows all of that here, and the old files stay as they were.
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["memory"]["from"], json!([]));
    assert!(plans(&agent).is_empty(), "{agent}");
    assert_eq!(read(&home.join(topic())), format!("{known}\n"));
    for (name, text) in &old {
        assert_eq!(read(&home.join(name)), *text);
    }
    say(&server, &scenario()["chat.again"]).await;
    let asked = openai.asked().pop().unwrap();
    assert!(!head(&asked).contains("What you learned before"));
    assert!(!asked.to_string().contains(&notes(0)));
}

#[tokio::test]
async fn a_move_is_a_plan_like_any_other() {
    // Without a model, nothing of this happens yet.
    let server = Server::start();
    let write = |name: &str| {
        fs::write(home(&server).join(name), filled("- {memory.known}\n")).unwrap();
    };
    let from = |agent: &Value| agent["memory"]["from"].clone();
    write(MEMORY);
    let agent = choose(&server, "topics").await;
    assert_eq!(from(&agent), json!(["timeline"]));

    // Whoever switches again before it's done loses nothing.
    write(topic());
    let agent = choose(&server, "direct").await;
    assert_eq!(from(&agent), json!(["timeline", "topics"]));
    let plan = plans(&agent).values().next().unwrap();
    let task = plan["task"].as_str().unwrap();
    assert!(plans(&agent).len() == 1 && task.contains(MEMORY) && task.contains("`memory/topics`"));
    // What's back in its place doesn't have to move.
    let agent = choose(&server, "timeline").await;
    assert_eq!(from(&agent), json!(["topics"]));
    assert_eq!(folders(&server), ["timeline", "topics"]);

    // It can wait, and it can be called off. Then everything stays where it is.
    let id = plans(&agent).keys().next().unwrap().clone();
    let later = json!({ "automations": { &id: { "at": "2099-01-01 08:00" } } });
    let agent = change(&server, later).await;
    assert_eq!(from(&agent), json!(["topics"]));
    let agent = change(&server, json!({ "automations": { &id: null } })).await;
    assert_eq!((from(&agent), plans(&agent).len()), (json!([]), 0));
    let server = server.restart().await;
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!((from(&agent), plans(&agent).len()), (json!([]), 0));
    assert!(home(&server).join(topic()).exists());

    // If there was nothing to begin with, there's no plan.
    fs::remove_file(home(&server).join(topic())).unwrap();
    choose(&server, "topics").await;
    let agent = choose(&server, "timeline").await;
    assert_eq!((from(&agent), plans(&agent).len()), (json!([]), 0));
}

#[tokio::test]
async fn what_it_knew_before_can_be_corrected_and_forgotten() {
    // It remembered by topic, and before that in order of time.
    let dir = folder();
    let place = dir.path().join("agents/personal");
    let write = |name: &str, text: &str| {
        let path = place.join(name);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(path, text).unwrap();
    };
    write("settings.json", r#"{ "memory": "direct" }"#);
    write("automations.json", r#"{ "way": "direct" }"#);
    let old = "# Memory\n\n- Interview 12/22 14:00\n";
    write(&format!("home/{MEMORY}"), old);
    write(
        &format!("home/{}", topic()),
        filled("# {memory.topic}\n- Interview 12/22 14:00\n"),
    );
    let (openai, server) = ready_in(dir).await;
    let (_, agent) = server.get("/v1/models/personal").await;
    assert_eq!(agent["memory"]["from"], json!([]));

    openai.answers([
        vec![look("recall", "interview"), look("read", topic())],
        vec![
            edit(json!({ "file": MEMORY, "old": "12/22", "new": "12/23" })),
            edit(json!({ "file": topic(), "old": "- Interview 12/22 14:00" })),
            edit(json!({ "file": MEMORY, "new": "- Tea" })),
            edit(json!({ "file": topic(), "new": "- Tea" })),
        ],
        vec![says("Done.")],
    ]);
    let response = say(&server, &scenario()["memory.event"]).await;
    let found = outputs(&response);
    let lines: Vec<_> = found[0].lines().take(2).collect();
    assert_eq!(
        lines,
        [
            format!("{MEMORY}: - Interview 12/22 14:00"),
            format!("{}: - Interview 12/22 14:00", topic())
        ]
    );
    assert!(found[1].ends_with("- Interview 12/22 14:00"));
    let home = home(&server);
    assert_eq!(read(&home.join(MEMORY)), old.replace("12/22", "12/23"));
    assert!(!home.join(topic()).exists());

    // What's new only goes to where it remembers now.
    let states = [4, 5].map(|at| response["output"][at]["status"].as_str().unwrap());
    assert_eq!(states, ["failed", "failed"], "{response:#}");
    let heard = openai.asked().pop().unwrap().to_string();
    assert!(heard.contains("It goes into `memory/direct`"), "{heard}");
}

#[tokio::test]
async fn a_home_from_before_keeps_all_that_it_has() {
    let day = here().date().yesterday().unwrap();
    let files = [
        ("MEMORY.md".to_owned(), MEMORY),
        (format!("memory/{day}.md"), &notes(1)),
        (
            filled("memory/{agent.topic}").to_owned(),
            filled("memory/timeline/{agent.topic}"),
        ),
    ];
    let next = Timestamp::now().as_second() + 60 * 60;
    for on in [true, false] {
        let dir = folder();
        let place = dir.path().join("agents/personal");
        fs::create_dir_all(place.join("home/memory")).unwrap();
        for (old, _) in &files {
            fs::write(place.join("home").join(old), format!("- {old}\n")).unwrap();
        }
        // The one that nobody could change, or take away.
        let tidy = json!({ "id": "tidy", "title": "Tidy up its memory", "task": "", "when": { "cron": "5 3 * * *" }, "on": on, "exact": false, "next": next, "last": 1 });
        let plans_before = json!({ "automations": [tidy], "woke_at": next, "spoke_at": next });
        fs::write(place.join("automations.json"), plans_before.to_string()).unwrap();

        let server = Server::start_in(dir, "/bin/echo");
        assert_eq!(folders(&server), ["timeline"]);
        let home = home(&server);
        for (old, new) in &files {
            assert_eq!(read(&home.join(new)), format!("- {old}\n"));
            assert!(!home.join(old).exists(), "{old}");
        }
        let (_, agent) = server.get("/v1/models/personal").await;
        let (id, plan) = plans(&agent).iter().next().unwrap();
        assert!(plans(&agent).len() == 1 && id != "tidy", "{agent}");
        let parts = ["title", "cron", "on", "next", "last"].map(|part| &plan[part]);
        let expected = json!(["Tidy up its memory", "5 3 * * *", on, next, 1]);
        assert_eq!(json!(parts), expected);
        assert!(plan["task"].as_str().unwrap().starts_with("Tidy up"));

        // It's the same after a restart, and once the user takes it away, it stays away.
        let server = server.restart().await;
        let (_, again) = server.get("/v1/models/personal").await;
        assert_eq!(again["automations"], agent["automations"]);
        change(&server, json!({ "automations": { id: null } })).await;
        let server = server.restart().await;
        let (_, agent) = server.get("/v1/models/personal").await;
        assert!(plans(&agent).is_empty(), "{agent}");
    }
}

#[tokio::test]
async fn it_tidies_up_as_its_way_says() {
    let dir = folder();
    let place = dir.path().join("agents/personal");
    fs::create_dir_all(place.join("home/memory/timeline")).unwrap();
    for ago in [1, 3] {
        fs::write(
            place.join("home").join(notes(ago)),
            format!("- Tea {ago}\n"),
        )
        .unwrap();
    }
    // The last time was four days ago, because the computer was off.
    let last = here().checked_sub(4.days()).unwrap();
    let tidy = json!({ "id": "tidy", "title": "Tidy up its memory", "task": "", "when": { "cron": "30 4 * * *" }, "on": true, "next": last.timestamp().as_second() + 100 * 86_400, "last": last.timestamp().as_second() });
    let plans_before = json!({ "automations": [tidy], "spoke_at": here().timestamp().as_second() });
    fs::write(place.join("automations.json"), plans_before.to_string()).unwrap();
    let (openai, server) = ready_in(dir).await;
    let home = home(&server);

    openai.answers([
        vec![look("read", "memory/timeline"), look("read", &notes(3))],
        vec![
            edit(json!({ "file": "USER.md", "new": filled("- {memory.likes}") })),
            edit(json!({ "file": MEMORY, "new": "- Buy more tea" })),
        ],
        vec![says("Done.")],
    ]);
    let (_, agent) = server.get("/v1/models/personal").await;
    let id = plans(&agent).keys().next().unwrap();
    let soon = Timestamp::now() + SignedDuration::from_secs(1);
    let now = json!({ "automations": { id: { "at": soon.to_string() } } });
    change(&server, now).await;
    until(&server, |items| {
        items.iter().any(|item| item["action"]["type"] == "wake")
    })
    .await;

    let asked = openai.asked();
    let (first, second) = (&asked[1], &asked[2]);
    assert_eq!(first["model"], &scenario()["models.fast"]);
    assert!(head(first).contains(&format!("`{}`\n\n- Tea 1", notes(1))));
    let task = messages(first).pop().unwrap();
    let since = format!("The last time was {}", last.strftime("%a %Y-%m-%d"));
    assert!(
        task.contains("Tidy up your memory") && task.contains(&since),
        "{task}"
    );
    // How that's done here is the same whoever asks for it.
    let tools = first["tools"].to_string();
    assert!(tools.contains("To tidy up, go through your notes since the last time."));
    let listed = second["input"].to_string();
    assert!(listed.contains(&format!("- `{}`, changed ", notes(3))));
    assert!(read(&server.dir.path().join("USER.md")).ends_with(filled("\n- {memory.likes}\n")));
    assert!(read(&home.join(MEMORY)).ends_with("\n- Buy more tea\n"));
}

#[tokio::test]
async fn only_someone_new_offers_to_tidy_up_every_night() {
    let (openai, server) = ready().await;
    let offer = "offer one more thing: to tidy up your memory every night";
    assert!(head(&openai.asked()[0]).contains(offer));

    let name = json!({ "file": "IDENTITY.md", "new": filled("- Name: {agent.name}") });
    openai.answers([vec![edit(name)], vec![says(&scenario()["chat.nice"])]]);
    say(&server, "Hello").await;
    let server = server.restart().await;
    say(&server, &scenario()["chat.again"]).await;
    let asked = openai.asked().pop().unwrap();
    assert!(head(&asked).contains(filled("- Name: {agent.name}")));
    assert!(!asked.to_string().contains(offer));
}
