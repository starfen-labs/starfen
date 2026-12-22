//! How to do certain things well, as someone wrote it down.

use futures_util::future::BoxFuture;
use serde_json::json;

use super::{Call, Outcome, Place, Scope, Tool};
use crate::{
    personal::{Personal, settings::Level, skills, turn::Turn},
    working::agent::{Action, Change, ChangeKind, Kind},
};

pub struct Skills;

impl Scope for Skills {
    fn id(&self) -> &str {
        "skills"
    }

    fn name(&self) -> &str {
        "Skills"
    }

    fn about(&self) -> &str {
        "How to do certain things well, written down once"
    }

    fn guide(&self) -> &str {
        "How to do certain things well. The list of your skills says what each of them is for. If \
         one comes with programs, you can't run those."
    }

    fn level(&self) -> Level {
        Level::Ask
    }

    fn tools(&self) -> Vec<Tool> {
        vec![
            Tool::new(
                "open",
                "Use a skill",
                "Read a skill, and then do it that way.",
                json!({
                    "name": { "type": "string" },
                    "file": {
                        "type": "string",
                        "description": "Another file of the skill, if its text sends you there.",
                    },
                }),
                &["name"],
            )
            .only_looks(),
            Tool::new(
                "write",
                "Write a skill",
                "Write down how to do something, so that you do it like that every time. Only do \
                 this if the user wants it. If the skill is already there, this takes the place of \
                 all of its text, so open it first.",
                json!({
                    "name": {
                        "type": "string",
                        "description": "One to three words with hyphens, such as `weekly-report`.",
                    },
                    "description": {
                        "type": "string",
                        "description": "What it does, and when to use it. Until you open a skill, \
                            you only see this.",
                    },
                    "text": {
                        "type": "string",
                        "description": "The steps, and what matters, in Markdown. Leave out what \
                            was only right this one time.",
                    },
                }),
                &["name", "description", "text"],
            )
            .at(Place::Together),
        ]
    }

    fn describe(&self, call: Call, agent: &Personal) -> Action {
        let name = call.text("name").unwrap_or_default();
        if call.tool != "write" {
            return Action::new(Kind::Skill, name);
        }
        let [about, text] = ["description", "text"].map(|one| call.text(one).unwrap_or_default());
        let changes = match skills::draft(&agent.files.skills(), name, about, text) {
            Ok((path, old, new)) => {
                let kind = match old.is_empty() {
                    true => ChangeKind::Create,
                    false => ChangeKind::Update,
                };
                let path = path.to_string_lossy().into_owned();
                vec![Change::new(kind, path, &old, &new)]
            }
            Err(_) => Vec::new(),
        };
        Action::edit(changes)
    }

    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome> {
        Box::pin(async move {
            let (agent, name) = (&turn.agent, call.need("name")?);
            let folder = agent.files.skills();
            if call.tool != "write" {
                return skills::open(&folder, name, call.text("file"));
            }
            let (about, text) = (call.need("description")?, call.need("text")?);
            let (path, _, new) = skills::draft(&folder, name, about, text)?;
            skills::write(&path, &new).map_err(|error| format!("That didn't work: {error}."))?;
            agent.has_changed();
            Ok("Written down. From now on, it's one of your skills.".into())
        })
    }
}
