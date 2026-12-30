//! The other agents on this computer, which it gives work, each in a conversation of its own.
//! Who takes work, where, and how far is up to the user. See `working/given.rs`.

use std::{fmt::Write, path::PathBuf, sync::Arc, time::Duration};

use futures_util::future::BoxFuture;
use serde_json::json;
use tokio::time::{sleep, timeout};

use super::{Call, Outcome, Scope, Terms, Tool};
use crate::{
    objects::now,
    personal::{
        ID, Personal,
        jobs::{Place, State},
        settings::Level,
        turn::Turn,
    },
    working::{
        End, Given, Report, Standing, Work, Working,
        agent::{Action, Ask, Kind, Wants},
    },
};

/// How long something can wait for the user before the agent hears about it. Often they're there, and
/// answer by themselves.
const UNANSWERED: Duration = Duration::from_secs(30);

/// If something goes wrong right away, the agent should hear that at once.
const A_MOMENT: Duration = Duration::from_secs(2);

/// How long another agent may take until it goes on because of something in its background.
const A_PAUSE: Duration = Duration::from_secs(15);

/// How many letters it gets to read of what another one said, and of what that one asks for.
const SAID: usize = 6_000;
const ASKED: usize = 600;

/// How many files are worth a name, and how much of its work it sees at once, and how many folders.
const FILES: usize = 30;
const WORKS: usize = 20;
const FOLDERS: usize = 40;

pub const SCOPE: &str = "agents";
pub const GIVE: &str = "give";

pub struct WorkingAgents {
    /// Whether the user lets anyone take work from it.
    pub has_takers: bool,
}

impl Scope for WorkingAgents {
    fn id(&self) -> &str {
        SCOPE
    }

    fn name(&self) -> &str {
        "Working Agents"
    }

    fn about(&self) -> &str {
        match self.has_takers {
            true => "It gives them work, and hears when that's done or needs you",
            false => {
                "It can give them work, but first you choose who takes it, in Starfen's settings"
            }
        }
    }

    fn guide(&self) -> &str {
        "The other agents on the user's computer. They do larger work there by themselves, each in a \
         window of its own. The user can watch them, take part, and answer what they ask for."
    }

    fn level(&self) -> Level {
        Level::Ask
    }

    fn tools(&self) -> Vec<Tool> {
        if !self.has_takers {
            return Vec::new();
        }
        let work = |about: &str| json!({ "type": "string", "description": about });
        vec![
            Tool::new(
                GIVE,
                "Give them work",
                "Give one of them work. It begins at once, and you don't wait for it. You hear when \
                 it's done, or when it can't go on without the user, even if you're done here by \
                 then. It knows nothing of what you and the user said, so write down everything: \
                 what the user wants, in their own words where that matters, what it has to look out \
                 for, and how it can tell that it's done. Leave how to do it to the other one. Don't \
                 give the same work twice.",
                json!({
                    "agent": { "type": "string", "description": "Its id." },
                    "title": { "type": "string", "description": "What it's about, in a few words, in the user's language." },
                    "task": { "type": "string", "description": "All that it needs to know, in the user's language." },
                    "folder": {
                        "type": "string",
                        "description": "The folder of the user that this is about: its path, or only its name. To go on where other work from you was done, the id of that work. Leave it out for something new that needs none of their files. If more than one could be meant, ask the user first.",
                    },
                }),
                &["agent", "title", "task"],
            ),
            Tool::new(
                "say",
                "Say more to them",
                "Say more to one that has work from you, such as an answer, a correction, or what to \
                 do next. It still knows all that it did. If it's still at it, it hears you right \
                 there.",
                json!({
                    "work": work("The id of the work."),
                    "text": { "type": "string" },
                }),
                &["work", "text"],
            ),
            Tool::new(
                "places",
                "See where they can work",
                "See the user's folders where they can work, and those where work went on lately. Look \
                 there if you don't know the path of a folder that the user means.",
                json!({}),
                &[],
            )
            .only_looks(),
            Tool::new(
                "look",
                "See how far they are",
                "See how far some work is, what was said there last, and which files are different. \
                 You hear by yourself when something is done, so only look if the user wants to know, \
                 or if you need it.",
                json!({
                    "work": work("The id of the work. Leave it out to see all that you gave."),
                }),
                &[],
            )
            .only_looks(),
            Tool::new(
                "stop",
                "Stop them",
                "Stop some work. Do that if the user wants it.",
                json!({ "work": work("The id of the work.") }),
                &["work"],
            ),
        ]
    }

    fn describe(&self, call: Call, agent: &Personal) -> Action {
        let working = agent.working();
        if call.tool == GIVE {
            let to = call.text("agent").unwrap_or_default();
            let known = working.iter().flat_map(|working| working.agents());
            let mut known = known.filter(|about| about.id == to);
            let name = known.next().map_or(to, |about| about.name);
            let (title, task) = (call.text("title"), call.text("task"));
            let id = begun_by(call.id);
            let has_begun = agent.store.conversation(&id).is_ok_and(|one| one.is_some());
            let about = [
                title.map(|title| called(name, title)),
                task.map(str::to_owned),
            ];
            let about: Vec<_> = about.into_iter().flatten().collect();
            return Action {
                conversation: has_begun.then_some(id),
                ..Action::new(Kind::Delegate, about.join("\n\n"))
            };
        }
        let work = call.text("work").unwrap_or_default();
        let given = working.and_then(|working| working.given(ID, work).ok());
        let about = match (&given, call.text("text")) {
            (Some(given), Some(text)) => called(given.agent.name, text),
            (Some(given), None) => called(given.agent.name, &given.title),
            (None, text) => text.unwrap_or_default().to_owned(),
        };
        Action {
            conversation: given.map(|given| given.conversation),
            ..Action::new(Kind::Delegate, about)
        }
    }

    fn check(&self, call: Call, agent: &Personal) -> Result<Terms, String> {
        let working = there(agent)?;
        match call.tool {
            GIVE => {
                let id = begun_by(call.id);
                let way = working.check_work(&read(call, &id)?).map_err(why)?;
                let folder = way.folder.as_ref().map(|one| one.display().to_string());
                let folder = folder.unwrap_or("a new, empty folder".into());
                let closed = match way.is_closed {
                    true => " You didn't open that folder for them yet.",
                    false => "",
                };
                Ok(Terms {
                    reason: Some(format!("In {folder}.{closed} {}", way.mode.description)),
                    workspace: way.folder,
                    is_closed: way.is_closed,
                })
            }
            "say" => {
                let (given, text) = (find(call, &working)?, call.need("text")?);
                working.check_more(&given, text).map_err(why)?;
                let folder = given.workspace.display();
                let reason = format!("For “{}”, in {folder}.", given.title);
                Ok(Terms {
                    workspace: Some(given.workspace),
                    ..Terms::because(Some(reason))
                })
            }
            "stop" => find(call, &working).map(|_| Terms::default()),
            _ => Ok(Terms::default()),
        }
    }

    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome> {
        Box::pin(async move {
            let working = there(&turn.agent)?;
            match call.tool {
                GIVE => {
                    let id = begun_by(call.id);
                    turn.jobs.check_room()?;
                    let given = working.give(&read(call, &id)?).map_err(why)?;
                    // Now clients can open it.
                    turn.describe_again(self.id(), call);
                    let came = follow(call, turn, given, "It's at work now.").await;
                    let more = |came| format!("The id of this work is `{id}`. {came}");
                    came.map(more).map_err(more)
                }
                "say" => {
                    let given = find(call, &working)?;
                    let is_followed = turn.jobs.is_in(&given.conversation);
                    if !is_followed {
                        turn.jobs.check_room()?;
                    }
                    let text = call.need("text")?;
                    working.say_more(&given, text).map_err(why)?;
                    let words = "It hears that now.";
                    if is_followed {
                        return Ok(format!("{words} You hear what comes of it."));
                    }
                    follow(call, turn, given, words).await
                }
                "stop" => {
                    find(call, &working)?.stop().await;
                    Ok("It's stopped. What it did so far is still there.".into())
                }
                "places" => places(&working).await,
                _ if call.text("work").is_some() => look(&working, &find(call, &working)?).await,
                _ => list(&working),
            }
        })
    }
}

/// A conversation has the same number as the call that began it. So nobody has to write down which
/// one belongs to which.
fn begun_by(call: &str) -> String {
    call.replacen("fc_", "conv_", 1)
}

/// What people read: who does it, and what it is.
fn called(name: &str, what: &str) -> String {
    format!("{name}: {what}")
}

fn read<'a>(call: Call<'a>, id: &'a str) -> Result<Work<'a>, String> {
    Ok(Work {
        id,
        by: ID,
        to: call.need("agent")?,
        title: call.need("title")?,
        task: call.need("task")?,
        folder: call.text("folder"),
        is_agreed: call.is_agreed,
    })
}

fn there(agent: &Personal) -> Result<Arc<Working>, String> {
    agent.working().ok_or_else(|| "Nobody is there.".into())
}

fn find(call: Call, working: &Working) -> Result<Given, String> {
    working.given(ID, call.need("work")?).map_err(why)
}

/// From here on, the agent hears by itself what comes of some work. `begun` is what it hears right
/// now, unless something came of that already.
async fn follow(call: Call<'_>, turn: &Turn, given: Given, begun: &str) -> Outcome {
    let about = called(given.agent.name, &given.title);
    let what = (call.id, &*about);
    let job = turn.jobs.begin(what, turn.is_alone(), true, |state| {
        state.change(|job| {
            job.since = Some(now());
            job.place = Some(Place::Conversation(given.conversation.clone()));
        });
        let since = given.standing().response;
        async move {
            tokio::select! {
                biased;
                outcome = watch(&state, &given, since.as_deref()) => outcome,
                _ = state.until(|job| job.is_unwanted) => {
                    given.stop().await;
                    Err("The user stopped this.".into())
                }
            }
        }
    })?;
    if let Some(outcome) = turn.wait_for_job(&job, A_MOMENT).await {
        return outcome.map(|came| format!("It's done already. {came}"));
    }
    Ok(format!(
        "{begun} You hear when it's done, or when it needs the user, even if you're done here by \
         then. Don't wait for it, and don't do its work yourself. Tell the user in a few words who \
         is on it now."
    ))
}

/// Wait until some work is over. If it can't go on without the user, and they don't see that by
/// themselves, the agent hears that right away.
async fn watch(state: &State, given: &Given, since: Option<&str>) -> Outcome {
    let name = given.agent.name;
    loop {
        let now = given.until(|now| !now.is_busy).await;
        if !now.asks.is_empty() {
            state.change(|job| job.needs_user = true);
            let mut answered = Box::pin(given.until(|then| then.asks != now.asks));
            tokio::select! {
                _ = &mut answered => {}
                () = sleep(UNANSWERED) => {
                    let needs = needs(name, &now.asks);
                    state.change(|job| job.news.push(needs));
                    answered.await;
                }
            }
            state.change(|job| {
                job.needs_user = false;
                job.news.clear(); // If it didn't hear that yet, it no longer matters.
            });
            continue;
        }
        let report = given.report(since);
        match &report.end {
            End::Done => {}
            End::Stopped => {
                // Whoever did that knows it.
                state.change(|job| job.is_unwanted = true);
                return Err("Someone stopped it before it was done.".into());
            }
            End::Failed(error) => {
                let came = what_came(given, &report);
                return Err(format!("{name} couldn't go on: {error}\n\n{came}"));
            }
        }
        let came = what_came(given, &report);
        if now.background.is_empty() {
            return Ok(came);
        }
        let behind = now.background.iter().map(|task| &*task.description);
        let behind = behind.collect::<Vec<_>>().join(", ");
        state.change(|job| {
            job.news.push(format!(
                "{name} is done for now, but this still goes on there: {behind}. If there's more to \
                 say after that, you hear it.\n\n{came}"
            ));
        });
        let goes_on = |then: &Standing| then.is_busy || then.response != now.response;
        given
            .until(|then| goes_on(then) || then.background.is_empty())
            .await;
        if timeout(A_PAUSE, given.until(goes_on)).await.is_err() {
            state.change(|job| job.is_unwanted = true);
            return Ok("Nothing goes on there any longer.".into());
        }
    }
}

/// What another agent asks the user for.
fn needs(name: &str, asks: &[Ask]) -> String {
    let asks = asks.iter().map(|ask| {
        let about = cut(&ask.action.about, ASKED);
        match ask.wants {
            Wants::Permission { .. } => {
                let kind = json!(ask.action.kind);
                format!(
                    "- It wants to do this ({}): {about}",
                    kind.as_str().unwrap_or_default()
                )
            }
            Wants::Choice | Wants::Output => format!("- {about}"),
        }
    });
    let asks = asks.collect::<Vec<_>>().join("\n");
    format!(
        "{name} can't go on without the user, and they didn't answer yet:\n\n{asks}\n\nOnly they can \
         decide that, in the window where it works. You can't do it for them."
    )
}

/// What came of some work, in the words of whoever did it.
fn what_came(given: &Given, report: &Report) -> String {
    let name = given.agent.name;
    let mut text = match &*report.words {
        "" => format!("{name} said nothing."),
        words => format!("This is what {name} said last:\n\n{}", cut(words, SAID)),
    };
    if !report.files.is_empty() {
        let folder = format!("{}/", given.workspace.display());
        let names = report.files.iter().take(FILES);
        let names = names.map(|file| file.strip_prefix(&folder).unwrap_or(file));
        let names = names.collect::<Vec<_>>().join(", ");
        let _ = write!(
            text,
            "\n\nThese files are different now, in {folder}: {names}"
        );
        if let more @ 1.. = report.files.len().saturating_sub(FILES) {
            let _ = write!(text, ", and {more} more");
        }
    }
    text
}

/// What the agent should know about the others before it does anything: who takes work from it, and
/// where. `can_give` is whether it may give them any.
pub fn others(agent: &Personal, can_give: bool) -> Option<String> {
    let working = agent.working()?;
    let title = "# The Working Agents\n\nThese are other agents on the user's own computer. They do \
                 larger work there by themselves, such as writing code.";
    if !can_give {
        return Some(format!(
            "{title} The user doesn't let you give them work for now. If they want you to, tell \
             them that they can choose who takes work from you in Starfen's settings."
        ));
    }
    let takers = working.takers().into_iter();
    let takers = takers.map(|(about, _)| format!("- `{}`: {}.", about.id, about.name));
    let takers: Vec<_> = takers.collect();
    let folders = working.machine().folders;
    let place = match folders.is_empty() {
        true => String::new(),
        false => format!(
            "They can work in these folders of the user, and in all that's inside:\n\n{}\n\n",
            lines(&folders)
        ),
    };
    Some(format!(
        "{title} The user lets you give work to these:\n\n{}\n\n{place}Say in which folder work goes \
         on if it's about something that the user has already. In any other folder than one that \
         they opened for this, they decide about it each time. Without a folder, it begins in a new, \
         empty one that goes away after a while.\n\nWhat's about the user's own files or projects is \
         for them, because you can't get to those. Small things that need none of that are quicker \
         if you do them yourself.",
        takers.join("\n")
    ))
}

fn lines(folders: &[PathBuf]) -> String {
    let folders = folders.iter().map(|one| format!("- {}", one.display()));
    folders.collect::<Vec<_>>().join("\n")
}

/// Where the others can work.
async fn places(working: &Working) -> Outcome {
    let closed = working.closed_folders(FOLDERS).await.map_err(why)?;
    let said = [
        (
            "The user opened these for them, with all that's inside:",
            working.machine().folders,
        ),
        (
            "Work went on here lately. The user decides each time whether it does again:",
            closed,
        ),
    ];
    let said = said.iter().filter(|(_, folders)| !folders.is_empty());
    let said = said.map(|(words, folders)| format!("{words}\n\n{}", lines(folders)));
    let said: Vec<_> = said.collect();
    Ok(match &said[..] {
        [] => "No work went on in any folder of the user yet. Ask them for the path.".into(),
        said => said.join("\n\n"),
    })
}

/// How far some work is.
async fn look(working: &Working, given: &Given) -> Outcome {
    let now = given.standing();
    let name = given.agent.name;
    if !now.asks.is_empty() {
        return Ok(needs(name, &now.asks));
    }
    let mut report = given.report(None);
    if report.words.is_empty() {
        // That was too long ago for Starfen. The other one still remembers it.
        report.words = working.last_words(given).await.map_err(why)?;
    }
    let how = match &report.end {
        _ if now.is_busy => "It's still at it.".to_owned(),
        End::Done => "It isn't at work there now.".to_owned(),
        End::Stopped => "It was stopped.".to_owned(),
        End::Failed(error) => format!("It couldn't go on: {error}"),
    };
    Ok(format!("{how} {}", what_came(given, &report)))
}

/// All the work that it gave.
fn list(working: &Working) -> Outcome {
    let all = working.all_given(ID).map_err(why)?;
    let all = all.iter().take(WORKS).map(|given| {
        let now = given.standing();
        let how = match now.asks.is_empty() {
            false => "waits for the user",
            true if now.is_busy => "at work",
            true => "not at work now",
        };
        let what = called(given.agent.name, &given.title);
        format!(
            "- `{}`: {what}, in {}: {how}",
            given.conversation,
            given.workspace.display()
        )
    });
    let all: Vec<_> = all.collect();
    Ok(match &all[..] {
        [] => "You gave no work yet.".into(),
        all => all.join("\n"),
    })
}

fn cut(text: &str, most: usize) -> String {
    match text.char_indices().nth(most) {
        Some((end, _)) => format!("{}…", &text[..end]),
        None => text.to_owned(),
    }
}

fn why(error: anyhow::Error) -> String {
    let error = format!("{error:#}");
    let end = if error.ends_with('.') { "" } else { "." };
    format!("{error}{end}")
}
