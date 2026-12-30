//! How to do certain things well, as someone wrote it down.

use futures_util::future::BoxFuture;
use serde_json::json;

use super::{Call, Outcome, Place, Scope, Terms, Tool};
use crate::{
    personal::{
        Personal,
        settings::Level,
        skills::{self, Edit},
        turn::Turn,
    },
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
                 this if the user wants it. If the skill is already there, open it first: `text` \
                 takes the place of all of its text, or only of `old`. Without `text`, `old` is \
                 removed.",
                json!({
                    "name": {
                        "type": "string",
                        "description": "One to three words with hyphens, such as `weekly-report`.",
                    },
                    "description": {
                        "type": "string",
                        "description": "What it does, and when to use it. Until you open a skill, \
                            you only see this. A new one needs it. Without it, it stays as it is.",
                    },
                    "old": {
                        "type": "string",
                        "description": "To change only a part: the exact text that's there now, \
                            and only once.",
                    },
                    "text": {
                        "type": "string",
                        "description": "The steps, and what matters, in Markdown. Leave out what \
                            was only right this one time.",
                    },
                }),
                &["name"],
            )
            .at(Place::Together),
            Tool::new(
                "remove",
                "Put a skill away",
                "Take a skill off your list. Only do this if the user wants it. They can bring it \
                 back in your settings.",
                json!({ "name": { "type": "string" } }),
                &["name"],
            )
            .at(Place::Together),
        ]
    }

    fn describe(&self, call: Call, agent: &Personal) -> Action {
        let name = call.text("name").unwrap_or_default();
        match call.tool {
            "write" => {}
            "remove" => return Action::new(Kind::Skill, format!("{name} (put away)")),
            _ => return Action::new(Kind::Skill, name),
        }
        let changes = match skills::draft(&agent.files.skills(), name, &edit(call)) {
            Ok((path, old, new)) => {
                let kind = match old.is_empty() {
                    true => ChangeKind::Create,
                    false => ChangeKind::Update,
                };
                let path = path.to_string_lossy().into_owned();
                let [old, new] = differing(&old, &new);
                vec![Change::new(kind, path, &old, &new)]
            }
            Err(_) => Vec::new(),
        };
        Action::edit(changes)
    }

    fn check(&self, call: Call, agent: &Personal) -> Result<Terms, String> {
        let (name, folder) = (call.need("name")?, agent.files.skills());
        match call.tool {
            "write" => drop(skills::draft(&folder, name, &edit(call))?),
            "remove" => {
                skills::find(&folder, name)?;
                return Ok(Terms::because(agent.needs_skill(name)));
            }
            _ => {}
        }
        Ok(Terms::default())
    }

    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome> {
        Box::pin(async move {
            let (agent, name) = (&turn.agent, call.need("name")?);
            let failed = |error| format!("That didn't work: {error:#}.");
            match call.tool {
                "write" => Ok(
                    match agent.write_skill(name, &edit(call)).map_err(failed)? {
                        true => "Written down. From now on, it's one of your skills.",
                        false => "Written down.",
                    }
                    .into(),
                ),
                "remove" => {
                    let needs = agent.needs_skill(name).unwrap_or_default();
                    let id = agent.put_skill_away(name).map_err(failed)?;
                    id.ok_or("There's no such skill.")?;
                    let done = format!("Put away. It's no longer one of your skills. {needs}");
                    Ok(done.trim_end().into())
                }
                _ => agent.use_skill(name, call.text("file")),
            }
        })
    }
}

/// Two texts without the lines at their beginnings and ends that are the same.
fn differing(old: &str, new: &str) -> [String; 2] {
    let [old, new] = [old, new].map(|text| text.split_inclusive('\n').collect::<Vec<_>>());
    let same = old.iter().zip(&new).take_while(|(old, new)| old == new);
    let same = same.count();
    let (old, new) = (&old[same..], &new[same..]);
    let ends = old.iter().rev().zip(new.iter().rev());
    let same = ends.take_while(|(old, new)| old == new).count();
    [old, new].map(|lines| lines[..lines.len() - same].concat())
}

/// What a call would change.
fn edit(call: Call<'_>) -> Edit<'_> {
    Edit {
        about: call.text("description"),
        old: call.text("old"),
        text: call.text("text"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn it_shows_only_what_differs() {
        let check = |old: &str, new: &str, expected: [&str; 2]| {
            assert_eq!(differing(old, new), expected, "{old:?} {new:?}");
        };
        check("", "a\nb\n", ["", "a\nb\n"]);
        check("a\nb\nc\n", "a\nd\nc\n", ["b\n", "d\n"]);
        check("a\nb\nc\n", "a\nc\n", ["b\n", ""]);
        check("a\na\n", "a\na\na\n", ["", "a\n"]);
        check("a\nb\n", "a\nb\n", ["", ""]);
        check("a\nb", "a\nb\n", ["b", "b\n"]);
    }
}
