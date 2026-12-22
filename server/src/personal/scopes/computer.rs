//! A computer of its own. It can use that like a person: look at the screen, and move the mouse. If
//! it can't go on there, it lets the user take over.

use std::{sync::Arc, time::Duration};

use futures_util::future::BoxFuture;
use serde_json::{Value, json};
use tokio::time::{Instant, timeout};

use super::{Call, Outcome, Scope, Tool};
use crate::{
    computers::{Acted, Computer, Computers, Ended, Hand, Part, Status, Step, screen::Act},
    objects::{new_id, now},
    personal::{
        Personal,
        jobs::{Place, State},
        settings::Level,
        turn::{LATER, Turn},
    },
    working::agent::{Action, Answer, Ask, Kind, Wants},
};

/// How many seconds the agent waits for something if it doesn't say how long. After that, it goes on
/// by itself.
const WAIT: u64 = 30;

/// For how many minutes a command can run that isn't in the background. Installing takes longer.
const LIMIT: u64 = 10;
const INSTALL_LIMIT: u64 = 20;

/// If something in the background goes wrong right away, the agent should hear that at once.
const A_MOMENT: Duration = Duration::from_secs(2);

/// How long a command may take to end.
const LAST_WORDS: Duration = Duration::from_secs(10);

/// What the user can say when the agent needs them there.
const DONE: &str = "I'm done";
const NEVER_MIND: &str = "Never mind";

/// What the agent hears if it needs the screen of a computer that isn't on yet.
const NOT_YET: &str = "Your computer isn't on yet, so you didn't do this. You hear it as soon as it's \
ready, and can do it then.";

/// The same while the user has it.
const TAKEN: &str = "The user is at your computer right now, so you didn't do this.";

pub struct OwnComputer;

impl Scope for OwnComputer {
    fn id(&self) -> &str {
        "computer"
    }

    fn name(&self) -> &str {
        "Its own computer"
    }

    fn about(&self) -> &str {
        "It opens pages, runs programs, and does things there. You can watch and take over"
    }

    fn guide(&self) -> &str {
        "A Linux computer of your own, with a browser and a terminal. Use it to look at web pages, \
         to do things on them, to run programs, and to make files. It isn't the user's computer, \
         and of theirs it only has what they signed in to there and the folders they chose. Those \
         are at the same paths as on their computer, such as the files they give you. The user \
         can watch your screen and take over at any time."
    }

    fn level(&self) -> Level {
        Level::Free
    }

    fn tools(&self) -> Vec<Tool> {
        let tool = |id: &str, name: &str, about: &str, mut input: Value, needs: &[&str]| {
            input["computer"] = json!({
                "type": "string",
                "description": "Only if you want to use another one than your own: its name.",
            });
            Tool::new(id, name, about, input, needs)
        };
        vec![
            tool(
                "start",
                "Turn it on",
                "Turn your computer on, and see its screen. You rarely need this, because `run`, \
                 `install` and `act` turn it on by themselves. It turns off when nobody used it for \
                 half an hour. Then files stay, but windows close. If you have no computer yet, this \
                 sets one up, which takes several minutes. Tell the user so before you begin.",
                json!({}),
                &[],
            ),
            tool(
                "run",
                "Run commands",
                "Run a command with bash. This is quicker and more exact than the screen, so use it \
                 whenever it's enough: to read a page with `curl`, to work with files, or to \
                 calculate with `python3`. You're the user `agent` and begin in your home folder \
                 each time. You have no admin rights. If it takes longer than you want to wait, it \
                 goes on by itself, for up to 10 minutes in all, and you hear what comes of it. To \
                 open a program with a window, such as `chromium https://example.com`, end the \
                 command with ` &`.",
                json!({
                    "command": { "type": "string" },
                    "seconds": {
                        "type": "integer",
                        "description": "How long you wait for it, up to 600. It's 30 if you leave this out.",
                    },
                    "background": {
                        "type": "boolean",
                        "description": "For what takes longer than a few minutes, such as a large download, or what never ends by itself, such as a server. You don't wait for it, and it can take as long as it needs. Your computer stays on for it. You hear when it's over, even if you're done here by then.",
                    },
                }),
                &["command"],
            ),
            tool(
                "install",
                "Install software",
                "Install software from Debian. This is the only way to do that, because it needs \
                 admin rights.",
                json!({
                    "packages": {
                        "type": "array",
                        "items": { "type": "string" },
                        "description": "What Debian calls the packages, such as `gimp`.",
                    },
                }),
                &["packages"],
            ),
            tool(
                "look",
                "See the screen",
                "See what's on the screen now. Next to the picture, there's a list of what can be \
                 pressed or filled in there, each with a number for `act`.",
                json!({}),
                &[],
            )
            .only_looks(),
            tool(
                "act",
                "Use the mouse and keyboard",
                "Use the mouse and the keyboard, and then see the screen and its list again. Say \
                 what you mean by its number on the list, as `part`. That always hits it, even if \
                 it's small, or moved since then. Use `x` and `y` only for what isn't on the list, \
                 such as a place on a map. Do several things at once if you don't have to look in \
                 between, such as typing into two fields and pressing Enter. The screen is 1280 \
                 wide and 800 high, and `x` and `y` count from the top left.",
                json!({ "actions": { "type": "array", "items": action() } }),
                &["actions"],
            ),
            tool(
                "hand_over",
                "Let you take over",
                "Let the user do something on your computer, and wait until they're done. Use this \
                 for what's theirs alone: signing in, passwords and codes, paying, and proving that \
                 they're a person. Get as far as you can first, so that only this is left on the \
                 screen. Never ask for a password in the conversation, and never type one.",
                json!({
                    "reason": {
                        "type": "string",
                        "description": "What they should do there, in one short sentence in their language.",
                    },
                }),
                &["reason"],
            ),
            tool(
                "stop",
                "Turn it off",
                "Turn your computer off. Do that if the user wants it, or if you won't need it any \
                 longer today.",
                json!({}),
                &[],
            ),
        ]
    }

    fn describe(&self, call: Call, agent: &Personal) -> Action {
        let computer = find(call, agent).ok().flatten();
        let name = computer.as_ref().map(|one| one.about().name);
        let name = name.unwrap_or_else(|| "its computer".into());
        let (kind, about) = match call.tool {
            "run" => {
                let command = call.text("command").unwrap_or_default();
                (Kind::Execute, command.to_owned())
            }
            "install" => (
                Kind::Computer,
                format!("Install {}", names(call).join(", ")),
            ),
            "start" => (Kind::Computer, format!("Turn on {name}")),
            "stop" => (Kind::Computer, format!("Turn off {name}")),
            "act" => {
                let about = describe(&call.input["actions"], computer.as_deref());
                (Kind::Computer, about)
            }
            "hand_over" => {
                let reason = call.text("reason").unwrap_or_default();
                (Kind::Ask, reason.to_owned())
            }
            _ => (Kind::Computer, "Look at the screen".into()),
        };
        Action {
            computer: computer.map(|one| one.id.clone()),
            ..Action::new(kind, about)
        }
    }

    fn call<'a>(&'a self, call: Call<'a>, turn: &'a Turn) -> BoxFuture<'a, Outcome> {
        Box::pin(async move {
            if call.tool == "start" {
                return start(call, turn).await;
            }
            let computer = find(call, &turn.agent)?.ok_or("You have none yet. Start it first.")?;
            let all = &turn.agent.computers;
            if call.tool == "stop" {
                all.stop(&computer).map_err(say_why)?;
                return Ok("It turns off now.".into());
            }
            let was_off = match computer.status() {
                Status::Running | Status::Preparing | Status::Starting => false,
                _ if ["run", "install", "act"].contains(&call.tool) => {
                    all.start(&computer).map_err(say_why)?;
                    true
                }
                _ => return Err("It's off. Start it first.".into()),
            };
            if ["run", "install"].contains(&call.tool) {
                return command(call, turn, computer).await;
            }
            if !is_ready(turn, &computer, None).await? {
                return Err(NOT_YET.into());
            }
            if was_off && call.tool == "act" {
                let news = "It was off, so you didn't do this. It's on now, and all windows are \
                            closed.";
                return show(turn, &computer, news).await;
            }
            if call.tool == "hand_over" {
                return hand_over(call, turn, &computer).await;
            }
            match call.tool {
                "act" => act(call, turn, &computer).await,
                _ => show(turn, &computer, "This is your screen.").await,
            }
        })
    }
}

/// The computer that a call is for. `None` if the agent doesn't have one yet.
fn find(call: Call, agent: &Personal) -> Result<Option<Arc<Computer>>, String> {
    let Some(wanted) = call.text("computer") else {
        return Ok(agent.computer());
    };
    let all = agent.computers.all();
    let is_wanted =
        |one: &&Arc<Computer>| one.id == wanted || one.about().name.eq_ignore_ascii_case(wanted);
    let names = || all.iter().map(|one| one.about().name).collect::<Vec<_>>();
    match all.iter().find(is_wanted) {
        Some(found) => Ok(Some(found.clone())),
        None => Err(format!(
            "There's no computer '{wanted}', only: {}.",
            names().join(", ")
        )),
    }
}

async fn start(call: Call<'_>, turn: &Turn) -> Outcome {
    let agent = &turn.agent;
    let computer = match find(call, agent)? {
        Some(computer) => computer,
        None => {
            let new = agent.computers.create(None, None, None).map_err(say_why)?;
            // Now clients can show how far it is.
            turn.describe_again("computer", call);
            new
        }
    };
    agent.computers.start(&computer).map_err(say_why)?;
    if !is_ready(turn, &computer, Some(call.id)).await? {
        return Ok(LATER.into());
    }
    let about = computer.about();
    if !about.has_screen {
        return Ok(format!(
            "{} is on. It has no screen, so only `run` works there.",
            about.name
        ));
    }
    show(turn, &computer, &format!("{} is on.", about.name)).await
}

/// Wait until it's on. Returns `false` if that takes too long. Then the agent hears when it is.
/// `call` is the ID of a call that's only for this.
async fn is_ready(
    turn: &Turn,
    computer: &Arc<Computer>,
    call: Option<&str>,
) -> Result<bool, String> {
    let about = format!("Turn on {}", computer.about().name);
    let computer = computer.clone();
    let work = async move { computer.ready().await.map(|()| "You can use it.".into()) };
    let patience = Duration::from_secs(WAIT);
    let outcome = turn.inbox.wait_for(call, &about, patience, work).await;
    outcome.transpose().map(|done| done.is_some())
}

/// What a job does.
enum Order {
    Run(String),
    Install(Vec<String>),
}

/// Run a command, or install something. It goes on by itself if that takes long, or if it can't begin
/// yet.
async fn command(call: Call<'_>, turn: &Turn, computer: Arc<Computer>) -> Outcome {
    let (about, order) = if call.tool == "install" {
        let names = names(call);
        let about = format!("Install {}", names.join(", "));
        (about, Order::Install(names))
    } else {
        let command = call.need("command")?.to_owned();
        (command.clone(), Order::Run(command))
    };
    let limit = match order {
        Order::Run(_) => LIMIT,
        Order::Install(_) => INSTALL_LIMIT,
    };
    let is_background = call.input["background"] == true;
    let all = turn.agent.computers.clone();
    let begins = turn.begins("computer", call);
    let what = (call.id, &*about);
    let job = turn
        .jobs
        .begin(what, turn.is_alone(), is_background, |state| {
            carry_out(state, all.clone(), computer.clone(), order, limit, begins)
        })?;
    let seconds = call.input["seconds"].as_u64().unwrap_or(WAIT);
    let patience = match computer.hand() {
        Hand::User => Duration::ZERO,
        Hand::Agent if is_background => A_MOMENT,
        Hand::Agent => Duration::from_secs(seconds.clamp(1, LIMIT * 60)),
    };
    if let Some(outcome) = turn.wait_for_job(&job, patience).await {
        return outcome;
    }
    let now = job.state.now();
    let Some(Place::Process { id, file }) = now.place.filter(|_| !now.is_held) else {
        let until = if now.is_held {
            "The user took over your computer, so this waits. Once they give it back, it goes on"
        } else if computer.hand() == Hand::User {
            "The user is at your computer right now. Once they give it back, this runs"
        } else {
            "Your computer isn't on yet. Once it is, this runs"
        };
        return Ok(format!(
            "{until} by itself, and you hear what comes of it. Until then, do something else, or \
             tell the user what you're waiting for, if it matters to them."
        ));
    };
    let how = if now.is_background {
        "It runs in the background now, and can take as long as it needs. You hear when it's over, \
         even if you're done here by then."
            .to_owned()
    } else {
        format!(
            "It still runs, and goes on by itself, for up to {limit} minutes in all. You hear what \
             comes of it. If there's nothing else to do until then, just stop, and you go on from \
             here when it's over."
        )
    };
    // Only an admin could end the other ones.
    let end = match call.tool {
        "run" => format!(" `kill {id}` ends it."),
        _ => String::new(),
    };
    let written = all.written(&computer, &file).await.unwrap_or_default();
    let written = match &*written {
        "" => "It wrote nothing so far.".to_owned(),
        text => format!("This is what it wrote so far:\n\n{text}"),
    };
    Ok(format!(
        "{how}{end} What it writes goes into {file}. {written}"
    ))
}

/// All of a job: wait until it's the agent's turn, run it, and say what came of it. Or end it, if it
/// takes too long or nobody wants it any longer.
async fn carry_out(
    state: State,
    all: Arc<Computers>,
    computer: Arc<Computer>,
    order: Order,
    limit: u64,
    begins: impl Fn(Option<i64>) + Send,
) -> Outcome {
    let begin = async {
        computer.ready().await?;
        // While the user is at it, the agent does nothing there.
        let _ = computer.hands().wait_for(|hand| *hand == Hand::Agent).await;
        let running = match &order {
            Order::Run(command) => all.run(&computer, command).await,
            Order::Install(names) => all.install(&computer, names).await,
        };
        running.map_err(say_why)
    };
    let mut running = tokio::select! {
        running = begin => running?,
        _ = state.until(|now| now.is_unwanted) => {
            return Err("The user stopped this before it began.".into());
        }
    };
    let since = now();
    begins(Some(since));
    state.change(|now| {
        now.since = Some(since);
        now.place = Some(Place::Process {
            id: running.process,
            file: running.file.clone(),
        });
    });
    let process = running.process;
    let mut held = computer.held();
    let too_long = async {
        let mut left = Duration::from_secs(limit * 60);
        loop {
            let from = Instant::now();
            let waits = held.wait_for(|all| all.contains(&process));
            if timeout(left, waits).await.is_err() {
                if !state.now().is_background {
                    break;
                }
                left = Duration::MAX;
                continue;
            }
            // While it waits for the user, that doesn't count.
            left = left.saturating_sub(from.elapsed());
            begins(None);
            state.change(|now| now.is_held = true);
            let _ = held.wait_for(|all| !all.contains(&process)).await;
            begins(Some(since));
            state.change(|now| now.is_held = false);
        }
    };
    let why = tokio::select! {
        biased;
        ended = running.over() => {
            if ended.is_err() && computer.status() != Status::Running {
                // Whoever did that knows it.
                state.change(|now| now.is_unwanted = true);
                return Err("It broke off, because your computer was turned off.".into());
            }
            return say(ended.map_err(say_why)?);
        }
        _ = state.until(|now| now.is_unwanted) => "The user stopped this.".into(),
        () = too_long => format!(
            "It was stopped after {limit} minutes. If it needs longer, let it run in the background."
        ),
    };
    running.stop();
    let ended = timeout(LAST_WORDS, running.over()).await;
    let text = ended.ok().and_then(Result::ok).map(|ended| ended.text);
    Err(match text.filter(|text| !text.is_empty()) {
        Some(text) => format!("{why} Until then, it wrote:\n\n{text}"),
        None => why,
    })
}

/// Let the model see the screen.
async fn show(turn: &Turn, computer: &Arc<Computer>, words: &str) -> Outcome {
    let seen = turn.agent.computers.act(computer, &[]).await;
    match seen.map_err(say_why)? {
        Acted::Done(seen) | Acted::Gone(_, seen) => {
            turn.show(seen);
            Ok(words.into())
        }
        Acted::Interrupted(_) => is_taken(turn, computer, TAKEN),
    }
}

/// While the user is at it, the agent neither sees nor does anything on the screen. It doesn't wait
/// for that, and hears when it's its turn again.
fn is_taken(turn: &Turn, computer: &Arc<Computer>, words: &str) -> Outcome {
    let about = format!("The user's turn at {}", computer.about().name);
    let mut hands = computer.hands();
    turn.inbox.follow(None, &about, async move {
        let _ = hands.wait_for(|hand| *hand == Hand::Agent).await;
        let news = "They gave it back. See how it looks now, and then go on.";
        Some(Ok(news.into()))
    });
    Err(format!(
        "{words} You hear when it's your turn again. Until then, do something else, or tell them what \
         you're waiting for, if it matters to them."
    ))
}

async fn act(call: Call<'_>, turn: &Turn, computer: &Arc<Computer>) -> Outcome {
    let steps = steps(&call.input["actions"], computer)?;
    let all = steps.len();
    let name = |part: &Part| format!("{} was {}", part.number, part.about());
    let acted = turn.agent.computers.act(computer, &steps).await;
    match acted.map_err(say_why)? {
        Acted::Done(seen) => {
            turn.show(seen);
            // The list is gone from its mind later, and then the numbers say nothing.
            let mut parts: Vec<_> = steps.iter().filter_map(|step| step.part.as_ref()).collect();
            parts.dedup_by_key(|part| part.number);
            let parts: Vec<_> = parts.into_iter().map(name).collect();
            Ok(match parts.is_empty() {
                true => "Done.".into(),
                false => format!("Done. {}.", parts.join(", ")),
            })
        }
        Acted::Gone(done, seen) => {
            turn.show(seen);
            let part = steps.get(done).and_then(|step| step.part.as_ref());
            let part = part.map(name).unwrap_or_default();
            Err(format!(
                "You did {done} of {all} actions, and stopped there. The next part is gone, or is \
                 called something else by now: {part}. This is how it looks now."
            ))
        }
        Acted::Interrupted(0) => is_taken(turn, computer, TAKEN),
        Acted::Interrupted(done) => {
            let words = format!("The user took over after {done} of {all} actions.");
            is_taken(turn, computer, &words)
        }
    }
}

/// What the agent wants to do, and the parts of the screen that it means.
fn steps(acts: &Value, computer: &Computer) -> Result<Vec<Step>, String> {
    let acts = acts.as_array().ok_or("`actions` has to be a list.")?;
    let steps = acts.iter().map(|act| {
        let part = match part(act) {
            Some(number) => Some(computer.part(number).ok_or_else(|| {
                format!("There was no {number} on your lists, so you did nothing. Look again.")
            })?),
            None => None,
        };
        let mut act = act.clone();
        if part.is_some() {
            // Where that is, only the screen knows.
            (act["x"], act["y"]) = (json!(0), json!(0));
        }
        let act: Act = serde_json::from_value(act)
            .map_err(|error| format!("These actions make no sense: {error}."))?;
        if part.is_some() && !act.has_place() {
            let words = "`part` is only for click, double_click, move, scroll, and type. So you did \
                         nothing.";
            return Err(words.into());
        }
        Ok(Step { act, part })
    });
    steps.collect()
}

/// The number of the part that something is for. Some models write a 0 if there's none.
fn part(act: &Value) -> Option<u32> {
    let number = act["part"].as_u64()?.try_into().ok()?;
    (number > 0).then_some(number)
}

/// Ask the user to come to the computer, and wait.
async fn hand_over(call: Call<'_>, turn: &Turn, computer: &Arc<Computer>) -> Outcome {
    let reason = call.need("reason")?;
    let input = json!({ "questions": [{
        "question": reason,
        "header": "",
        "multiSelect": false,
        "options": [
            { "label": DONE, "description": "It goes on from here" },
            { "label": NEVER_MIND, "description": "It stops, and tells you how far it got" },
        ],
    }] });
    let lent = computer.lend(reason);
    let mut hands = computer.hands();
    let answer = turn.ask(Ask {
        id: new_id("call"),
        call: call.id.into(),
        tool: call.tool.into(),
        input: input.to_string(),
        action: Action {
            computer: Some(computer.id.clone()),
            ..Action::new(Kind::Ask, reason)
        },
        wants: Wants::Choice,
    });
    let answer = tokio::select! {
        answer = answer => answer,
        // They can give it back without an answer too. Or it's off by now, because nobody came.
        _ = hands.wait_for(|hand| *hand == Hand::Agent) => {
            turn.withdraw();
            (computer.status() == Status::Running).then_some(Answer::Yes)
        }
    };
    drop(lent);
    let words = match answer {
        Some(Answer::Chose(answers)) => {
            let mut words = answers.as_object().into_iter().flat_map(|all| all.values());
            let words = words.next().and_then(Value::as_str);
            words.unwrap_or(DONE).to_owned()
        }
        Some(Answer::No(words)) => words.unwrap_or_else(|| NEVER_MIND.into()),
        Some(Answer::Unseen) => {
            return Err(
                "They can't see your screen where they are now. Tell them what you need, and that \
                 they find your computer in Starfen. Then wait for their next message."
                    .into(),
            );
        }
        Some(Answer::Yes | Answer::Always) => DONE.into(),
        None => {
            return Err(
                "They haven't come yet. Don't wait any longer, and don't try again now. They see \
                 what you need from them, and will tell you when it's done."
                    .into(),
            );
        }
    };
    if words == NEVER_MIND {
        return Err(
            "They don't want this any longer. Stop here, and tell them how far you got.".into(),
        );
    }
    let words = match &*words {
        DONE => "They're done. Look first whether it worked.".to_owned(),
        words => format!("They gave it back, and say: {words}"),
    };
    match computer.status() {
        Status::Running => show(turn, computer, &words).await,
        _ => Ok(format!("{words} Your computer is off by now.")),
    }
}

/// What a command wrote, and how it ended.
fn say(Ended { code, text }: Ended) -> Outcome {
    let text = match &*text {
        "" => "(It wrote nothing.)",
        text => text,
    };
    match code {
        Some(0) => Ok(text.into()),
        Some(code) => Err(format!("It ended with code {code}.\n\n{text}")),
        None => Err(format!("It broke off.\n\n{text}")),
    }
}

fn names(call: Call) -> Vec<String> {
    let names = call.input["packages"].as_array().into_iter().flatten();
    let names = names.filter_map(Value::as_str);
    names.map(|name| name.trim().to_owned()).collect()
}

/// A schema for one of the things that [`Act`] can be. Models know the words from OpenAI's own tool.
fn action() -> Value {
    let number = |about: &str| json!({ "type": "number", "description": about });
    json!({
        "type": "object",
        "properties": {
            "type": {
                "type": "string",
                "enum": ["click", "double_click", "move", "drag", "scroll", "type", "keypress", "wait"],
            },
            "part": { "type": "integer", "description": "For click, double_click, move, scroll, and type: the number of what you mean on the list. For type, that gets clicked first." },
            "x": number("For click, double_click, move, and scroll, if it isn't on the list."),
            "y": number("The same."),
            "button": { "type": "string", "enum": ["left", "right", "middle"], "description": "For click. It's left if you leave this out." },
            "scroll_x": number("For scroll, in pixels. More than 0 goes right."),
            "scroll_y": number("For scroll, in pixels. More than 0 goes down."),
            "text": { "type": "string", "description": "For type, in any language. A new line presses Enter." },
            "keys": { "type": "array", "items": { "type": "string" }, "description": "For keypress, all at once, such as [\"CTRL\", \"L\"]. For click, the keys to hold." },
            "path": {
                "type": "array",
                "description": "For drag, from the first to the last place.",
                "items": { "type": "object", "properties": { "x": { "type": "number" }, "y": { "type": "number" } }, "required": ["x", "y"] },
            },
            "ms": number("For wait, up to 10000."),
        },
        "required": ["type"],
    })
}

/// The same in a few words, for people.
fn describe(acts: &Value, computer: Option<&Computer>) -> String {
    let acts = acts.as_array().into_iter().flatten().map(|act| {
        let text = |name: &str| act[name].as_str().unwrap_or_default();
        let part = part(act).and_then(|number| computer?.part(number));
        let name = part.map(|part| part.name).filter(|name| !name.is_empty());
        let name = name.map(|name| format!(" “{}”", begin(&name)));
        let name = name.unwrap_or_default();
        match text("type") {
            "click" => format!("Click{name}"),
            "double_click" => format!("Double-click{name}"),
            "type" if name.is_empty() => format!("Type “{}”", begin(text("text"))),
            "type" => format!("Type “{}” into{name}", begin(text("text"))),
            "keypress" => {
                let keys = act["keys"].as_array().into_iter().flatten();
                let keys: Vec<_> = keys.filter_map(Value::as_str).collect();
                format!("Press {}", keys.join("+"))
            }
            other => {
                let mut letters = other.chars();
                let first = letters.next().map(|first| first.to_ascii_uppercase());
                first.into_iter().chain(letters).collect()
            }
        }
    });
    let mut acts: Vec<String> = acts.collect();
    acts.dedup();
    acts.join(", ")
}

/// The first words of a text.
fn begin(text: &str) -> String {
    let all = text.split_whitespace().collect::<Vec<_>>().join(" ");
    let begin: String = all.chars().take(60).collect();
    let more = if begin.len() < all.len() { "…" } else { "" };
    format!("{begin}{more}")
}

fn say_why(error: anyhow::Error) -> String {
    format!("{error:#}.")
}
