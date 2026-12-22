//! One conversation with a running Codex.

use std::{
    collections::{HashMap, VecDeque},
    mem,
    path::PathBuf,
};

use anyhow::{Context, Result};
use serde_json::{Value, json};
use tokio::{
    sync::mpsc::{UnboundedReceiver, UnboundedSender},
    time::{Instant, sleep_until},
};

use super::{
    history, info, message,
    reader::Reader,
    server::{self, Server},
    text, tools, undo,
};
use crate::{
    objects::{Usage, new_id},
    working::{
        agent::{
            Answer, Ask, Command, File, Info, Message, Permissions, Reply, Setup, Step, Task, Wants,
        },
        agents::{process::SILENCE, split},
    },
};

/// What makes Codex ask is a sandbox that only permits looking. Without a word about it, small
/// models rather give up than ask.
const ASK_FIRST: &str = "The user wants to be asked before anything changes, and answers right \
away. That's the only reason why the sandbox is read-only, so it's no reason to give up. Change \
files with `apply_patch`, and run every command that changes something with `require_escalated`. \
Both ask the user.";

const INTERRUPTED: &str = "Codex was interrupted.";

/// Talk with a Codex until it's gone.
pub async fn talk(
    program: PathBuf,
    mut server: Server,
    setup: Setup,
    mut commands: UnboundedReceiver<Command>,
    report: UnboundedSender<Step>,
) {
    let opened = open(&mut server, &setup).await;
    let mut talk = match opened {
        Ok(opened) => Talk::new(program, server, setup, opened, report),
        Err(error) => {
            server.leave();
            return give_up(&error.to_string(), commands, &report).await;
        }
    };
    loop {
        tokio::select! {
            message = talk.server.process.hear() => match message {
                Some(message) => talk.hear(message),
                None => break,
            },
            command = commands.recv(), if !talk.server.process.is_leaving() => match command {
                Some(command) => talk.obey(command),
                None => talk.leave(),
            },
            // Tools that run side by side ask one after another. Pass on all of that together.
            () = sleep_until(talk.last_ask + SILENCE), if !talk.asks.is_empty() => {
                let asks = mem::take(&mut talk.asks);
                talk.report(Step::Ask(asks));
            }
        }
    }
    let Talk {
        server,
        report,
        is_busy,
        ..
    } = talk;
    let complaint = server.process.end().await;
    if is_busy {
        let error = format!("Codex stopped unexpectedly. {complaint}");
        let _ = report.send(Step::Failed(error.trim().into()));
    }
}

/// What it says when it opens a thread.
struct Opened {
    version: String,
    thread: Value,
    /// The newest turn.
    latest: Option<String>,
}

async fn open(server: &mut Server, setup: &Setup) -> Result<Opened> {
    let version = server.greet().await?;
    // It can go on by itself as soon as it's there. So it can only look, and asks before that too,
    // until it hears with its next turn what it may do.
    let mut params = json!({
        "cwd": setup.workspace,
        "approvalPolicy": "untrusted",
        "approvalsReviewer": "user",
        "sandbox": "read-only",
    });
    let Some(session) = &setup.session else {
        let thread = server.ask("thread/start", params).await?;
        let latest = None;
        return Ok(Opened {
            version,
            thread,
            latest,
        });
    };
    params["threadId"] = json!(session);
    params["excludeTurns"] = json!(true);
    let thread = if setup.fork {
        if let Some(message) = &setup.rewind {
            let turns = history::turns(server, session).await?;
            let turn =
                history::find(&turns, message).context("That message is no longer there.")?;
            params["beforeTurnId"] = turns[turn]["id"].clone();
        }
        let copy = server.ask("thread/fork", params).await?;
        if let Some(title) = &setup.title {
            let name = json!({ "threadId": copy["thread"]["id"], "name": title });
            server.request("thread/name/set", name);
        }
        copy
    } else {
        server.ask("thread/resume", params).await?
    };
    let newest =
        json!({ "threadId": thread["thread"]["id"], "limit": 1, "itemsView": "notLoaded" });
    let newest = server.ask("thread/turns/list", newest).await?;
    let latest = newest["data"][0]["id"].as_str().map(str::to_owned);
    Ok(Opened {
        version,
        thread,
        latest,
    })
}

/// It couldn't open its thread. Tell that once the user wants something.
async fn give_up(
    error: &str,
    mut commands: UnboundedReceiver<Command>,
    report: &UnboundedSender<Step>,
) {
    while let Some(command) = commands.recv().await {
        if !matches!(command, Command::Say(_)) {
            continue;
        }
        let _ = report.send(if history::is_lost(error) {
            Step::Lost
        } else if error.contains("active writer") {
            Step::Failed("This conversation is open in another Codex. Close it there first.".into())
        } else {
            Step::Failed(error.into())
        });
        return;
    }
}

/// What to do with the answer to a request.
type Then = Box<dyn FnOnce(&mut Talk, Result<Value, String>) + Send>;

/// Something that Codex wants to know.
struct Request {
    id: Value,
    method: String,
    params: Value,
}

/// Something that the user said while it was working.
struct Said {
    id: String,
    input: Vec<Value>,
    state: State,
}

#[derive(Clone, Copy, PartialEq)]
enum State {
    /// It has to wait, because the turn hasn't begun, or can't hear it.
    Waits,
    Sent,
    /// The turn was over before it answered.
    Overdue,
    Accepted,
}

/// What's going on between Starfen and a running Codex.
struct Talk {
    program: PathBuf,
    server: Server,
    report: UnboundedSender<Step>,
    setup: Setup,
    info: Info,
    /// The ID of its thread.
    thread: String,
    /// The model that Codex chooses itself, and how much that should think.
    model: String,
    effort: Option<String>,
    /// All it told about its models and its skills.
    models: Value,
    skills: Value,
    reader: Reader,
    /// Follows its helpers, which have threads of their own. They may ask for something too.
    helpers: Reader,
    /// What to do with the answers to some of Starfen's requests, by their IDs.
    replies: HashMap<u64, Then>,
    /// What it wants to know, by the ID of the [`Ask`].
    open: HashMap<String, Request>,
    /// What wasn't passed on yet.
    asks: Vec<Ask>,
    last_ask: Instant,
    /// What it asked once its turn was over: whether a plan is good, or what the user chooses.
    asked: Vec<Ask>,
    /// Whether it was told to do something, and isn't done with that.
    is_busy: bool,
    is_stopping: bool,
    /// What it hasn't heard yet.
    unheard: VecDeque<Said>,
    /// The turn it's in, and the newest one.
    turn: Option<String>,
    latest: Option<String>,
    /// The commands that run in the background, after the IDs of their calls.
    background: Vec<(String, Task)>,
}

impl Talk {
    fn new(
        program: PathBuf,
        server: Server,
        setup: Setup,
        opened: Opened,
        report: UnboundedSender<Step>,
    ) -> Self {
        let mut talk = Self {
            program,
            server,
            report,
            setup,
            info: Info {
                version: opened.version,
                commands: info::commands(&Value::Null),
                ..Info::default()
            },
            thread: String::new(),
            model: String::new(),
            effort: None,
            models: Value::Null,
            skills: Value::Null,
            reader: Reader::default(),
            helpers: Reader::default(),
            replies: HashMap::new(),
            open: HashMap::new(),
            asks: Vec::new(),
            last_ask: Instant::now(),
            asked: Vec::new(),
            is_busy: false,
            is_stopping: false,
            unheard: VecDeque::new(),
            turn: None,
            latest: None,
            background: Vec::new(),
        };
        talk.enter(&opened.thread, opened.latest);
        talk.request("model/list", json!({}), |talk, models| {
            talk.models = models.unwrap_or_default();
            talk.think();
        });
        talk.look_at_skills();
        talk.look_at_servers();
        talk
    }

    /// From now on, this is its thread.
    fn enter(&mut self, opened: &Value, latest: Option<String>) {
        self.thread = text(&opened["thread"]["id"]);
        self.model = text(&opened["model"]);
        self.effort = opened["reasoningEffort"].as_str().map(str::to_owned);
        self.latest = latest;
        self.reader = Reader::default();
        self.info.context.used = 0;
        self.info.instructions = info::list(&opened["instructionSources"], |path| File {
            path: text(path),
            tokens: None,
        });
        self.think();
    }

    fn hear(&mut self, mut message: Value) {
        let (id, params) = (message["id"].take(), message["params"].take());
        match message["method"].as_str() {
            Some(method) if id.is_null() => self.read(method, &params),
            Some(method) => {
                let request = Request {
                    id,
                    method: method.to_owned(),
                    params,
                };
                self.consider(request);
            }
            None => {
                let reply = id.as_u64().and_then(|id| self.replies.remove(&id));
                if let Some(reply) = reply {
                    reply(self, server::result(message));
                }
            }
        }
    }

    /// Something happened.
    fn read(&mut self, method: &str, params: &Value) {
        let thread = params["threadId"].as_str();
        if thread.is_some_and(|thread| thread != self.thread) {
            self.helpers.read(method, params);
            return;
        }
        match method {
            "turn/started" => {
                let turn = text(&params["turn"]["id"]);
                self.latest = Some(turn.clone());
                self.turn = Some(turn);
                self.is_busy = true;
                // Before its first turn, nobody could go on with it.
                self.report(Step::Session(Some(self.thread.clone())));
                self.report(Step::Began);
                if self.is_stopping {
                    self.interrupt();
                }
                for place in 0..self.unheard.len() {
                    self.steer(place);
                }
            }
            "turn/completed" => self.finish(&params["turn"]),
            "item/started" if params["item"]["type"] == "userMessage" => {
                let next = self.unheard.front();
                if next.is_some_and(|next| params["item"]["clientId"] == *next.id) {
                    self.unheard.pop_front();
                    let usage = self.reader.used();
                    self.report(Step::Heard(usage));
                }
            }
            "thread/tokenUsage/updated" => {
                let usage = &params["tokenUsage"];
                self.reader.count(usage);
                self.info.context.used = self.reader.size;
                let limit = usage["modelContextWindow"].as_u64();
                self.info.context.limit = limit.unwrap_or_default();
                self.report(Step::Info(self.info.clone()));
            }
            "thread/name/updated" => {
                if let Some(name) = params["threadName"].as_str() {
                    self.report(Step::Title(Some(name.to_owned())));
                }
            }
            "account/rateLimits/updated" => {
                self.report(Step::Limits(info::limits(&params["rateLimits"])));
            }
            "mcpServer/startupStatus/updated" if params["status"] != "starting" => {
                self.look_at_servers();
            }
            "skills/changed" => self.look_at_skills(),
            // Somebody else answered, or it no longer wants to know.
            "serverRequest/resolved" => {
                self.open.retain(|_, open| open.id != params["requestId"]);
                self.asks.retain(|ask| self.open.contains_key(&ask.id));
            }
            "item/completed" if self.is_in_background(&params["item"]["id"]) => {
                self.look_at_background(Vec::new());
            }
            _ => {
                for step in self.reader.read(method, params) {
                    self.report(step);
                }
            }
        }
    }

    /// It wants to know something.
    fn consider(&mut self, request: Request) {
        let item = request.params["itemId"].as_str().and_then(|id| {
            let known = self.reader.open(id);
            known.or_else(|| self.helpers.open(id))
        });
        let Some(ask) = tools::ask(&request.method, &request.id, &request.params, item) else {
            return match tools::cancel(&request.method) {
                Some(answer) => self.server.answer(&request.id, answer),
                None => self.server.refuse(&request.id),
            };
        };
        // It never says by itself that it asked a question.
        if ask.wants == Wants::Choice {
            self.report(Step::Call {
                id: ask.call.clone(),
                name: ask.tool.clone(),
                action: ask.action.clone(),
            });
            self.report(Step::CallReady {
                id: ask.call.clone(),
                input: ask.input.clone(),
                action: ask.action.clone(),
            });
        }
        self.open.insert(ask.id.clone(), request);
        if self.is_stopping {
            return self.answer(&ask.id, Answer::No(None));
        }
        self.asks.push(ask);
        self.last_ask = Instant::now();
    }

    fn obey(&mut self, command: Command) {
        match command {
            Command::Say(message) => self.hear_user(message),
            Command::Answer { ask, answer } => self.answer(&ask, answer),
            // Its next turn begins with all of these.
            Command::SetPermissions(permissions) => self.setup.permissions = permissions,
            Command::SetFolders(folders) => self.setup.folders = folders,
            Command::SetModel(model) => {
                self.setup.model = model;
                self.think();
            }
            Command::SetEffort(effort) => {
                self.setup.effort = effort;
                self.think();
            }
            Command::AskQuota(reply) => {
                self.request("account/rateLimits/read", json!({}), |_, answer| {
                    if let Ok(answer) = answer {
                        let _ = reply.send(info::quota(&answer));
                    }
                });
            }
            Command::AskAside {
                question,
                before,
                reply,
            } => self.answer_aside(&question, &before, reply),
            Command::Undo {
                message,
                only_look,
                reply,
            } => {
                let (program, thread) = (self.program.clone(), self.thread.clone());
                tokio::spawn(async move {
                    let files = undo::undo(&program, &thread, &message, only_look).await;
                    let _ = reply.send(files.map_err(|error| error.to_string()));
                });
            }
            Command::StopTask(id) => self.end_task(&id),
            // It decides that itself.
            Command::LetGo(_) => {}
            Command::Stop => self.stop(),
        }
    }

    /// The user said something, or used one of the commands that Codex has in a terminal.
    fn hear_user(&mut self, message: Message) {
        match split(&message.text) {
            ("/compact", _) => self.begin("thread/compact/start", json!({})),
            ("/clear", _) => self.start_over(),
            ("/review", what) => {
                let target = match what {
                    "" => json!({ "type": "uncommittedChanges" }),
                    what => json!({ "type": "custom", "instructions": what }),
                };
                // Unlike other turns, this one can't bring them along.
                self.is_busy = true;
                let settings = self.settings();
                self.request(
                    "thread/settings/update",
                    settings,
                    move |talk, answer| match answer {
                        Ok(_) => talk.begin("review/start", json!({ "target": target })),
                        Err(error) => talk.fail(error),
                    },
                );
            }
            _ => self.say(message::write(message, &self.skills)),
        }
    }

    fn say(&mut self, input: Vec<Value>) {
        if self.is_busy {
            self.unheard.push_back(Said {
                id: new_id("msg"),
                input,
                state: State::Waits,
            });
            return self.steer(self.unheard.len() - 1);
        }
        let mut params = self.settings();
        params["input"] = json!(input);
        params["summary"] = json!("auto");
        params["additionalContext"] = match self.setup.permissions {
            Permissions::ApprovalRequired => {
                json!({ "permissions": { "kind": "application", "value": ASK_FIRST } })
            }
            _ => json!({}),
        };
        self.begin("turn/start", params);
    }

    /// Let the turn hear what the user said since it began. It takes that in between two steps, and
    /// tells when.
    fn steer(&mut self, place: usize) {
        let (Some(turn), Some(said)) = (&self.turn, self.unheard.get_mut(place)) else {
            return;
        };
        said.state = State::Sent;
        let (id, input) = (said.id.clone(), said.input.clone());
        let params = json!({ "expectedTurnId": turn, "clientUserMessageId": id, "input": input });
        let params = self.on_thread(params);
        self.request("turn/steer", params, move |talk, answer| {
            let Some(said) = talk.unheard.iter_mut().find(|said| said.id == id) else {
                return;
            };
            let answer = answer.map_or(State::Waits, |_| State::Accepted);
            if mem::replace(&mut said.state, answer) != State::Overdue {
                return;
            }
            if talk.is_stopping {
                talk.fail(INTERRUPTED.into());
            } else {
                talk.go_on(false);
            }
        });
    }

    /// It's done with one thing. Go on with what it didn't hear while it did that.
    fn go_on(&mut self, was_stopped: bool) {
        self.is_busy = false;
        if was_stopped {
            self.unheard.clear();
        }
        match self.unheard.front_mut() {
            Some(said) if said.state == State::Sent => {
                said.state = State::Overdue;
                self.is_busy = true;
            }
            Some(_) => {
                let said = self.unheard.pop_front();
                self.say(said.map(|said| said.input).unwrap_or_default());
            }
            None => {}
        }
    }

    /// Begin a turn. It then tells by itself what happens.
    fn begin(&mut self, method: &str, params: Value) {
        self.is_busy = true;
        let params = self.on_thread(params);
        self.request(method, params, |talk, answer| {
            if let Err(error) = answer {
                talk.fail(error);
            }
        });
    }

    fn fail(&mut self, error: String) {
        let was_stopped = mem::take(&mut self.is_stopping);
        self.server.process.calm_down();
        self.report(Step::Failed(error));
        self.go_on(was_stopped);
    }

    /// The turn is over.
    fn finish(&mut self, turn: &Value) {
        let (usage, open) = self.reader.end();
        let asks = mem::take(&mut self.reader.asks);
        let was_stopped = mem::take(&mut self.is_stopping);
        self.turn = None;
        self.server.process.calm_down();
        // Stopping it doesn't stop its commands, so those have to go too.
        let was_interrupted = turn["status"] == "interrupted";
        for id in open.iter().filter(|_| !was_interrupted) {
            self.report(Step::CallDone {
                id: id.clone(),
                output: "It goes on in the background.".into(),
                failed: false,
            });
        }
        self.look_at_background(if was_interrupted { open } else { Vec::new() });
        // Older versions don't tell that they heard something.
        while self
            .unheard
            .pop_front_if(|said| said.state == State::Accepted)
            .is_some()
        {
            self.report(Step::Heard(Usage::default()));
        }
        match turn["status"].as_str() {
            Some("completed") if !asks.is_empty() && !was_stopped && self.unheard.is_empty() => {
                self.asked.clone_from(&asks);
                self.report(Step::Ask(asks));
            }
            Some("completed") => self.report(Step::Finished(usage)),
            Some("interrupted") => self.report(Step::Failed(INTERRUPTED.into())),
            _ => {
                let error = &turn["error"];
                let parts = [text(&error["message"]), text(&error["additionalDetails"])];
                self.report(Step::Failed(parts.join(" ").trim().into()));
            }
        }
        self.go_on(was_stopped);
    }

    fn answer(&mut self, ask: &str, answer: Answer) {
        if let Some(at) = self.asked.iter().position(|asked| asked.id == ask) {
            let asked = self.asked.remove(at);
            return match asked.wants {
                Wants::Permission { .. } => self.decide(asked.call, answer),
                Wants::Choice => self.choose(asked, answer),
            };
        }
        let Some(request) = self.open.remove(ask) else {
            return;
        };
        // It has to know this before it goes on.
        if let Answer::No(Some(words)) = &answer {
            self.hear_user(Message {
                text: words.clone(),
                attachments: Vec::new(),
            });
        }
        let result = tools::answer(&request.method, &request.params, &answer);
        self.server.answer(&request.id, result);
        if request.method == tools::QUESTION {
            self.report(tools::chosen(text(&request.params["itemId"]), &answer));
        }
        // Not everything it asks for is a part of a turn.
        if !self.is_busy && self.open.is_empty() {
            self.report(Step::Finished(Usage::default()));
        }
    }

    /// The user chose an answer that Codex didn't wait for, so it hears that as a message.
    fn choose(&mut self, ask: Ask, answer: Answer) {
        self.report(tools::chosen(ask.call.clone(), &answer));
        let text = match answer {
            Answer::Chose(answers) => message::choose(&ask, &answers),
            Answer::No(Some(words)) => words,
            Answer::Unseen => message::IN_WORDS.into(),
            _ if self.is_busy || !self.asked.is_empty() => return,
            _ => return self.report(Step::Finished(Usage::default())),
        };
        let attachments = Vec::new();
        self.hear_user(Message { text, attachments });
    }

    /// The user said whether a plan is good.
    fn decide(&mut self, plan: String, answer: Answer) {
        let permissions = match answer {
            Answer::Yes => Permissions::ApprovalRequired,
            Answer::Always => Permissions::AutoAcceptEdits,
            Answer::No(Some(text)) => {
                let attachments = Vec::new();
                return self.hear_user(Message { text, attachments });
            }
            _ => return self.report(Step::Finished(Usage::default())),
        };
        self.setup.permissions = permissions;
        self.report(Step::Permissions(permissions));
        self.report(Step::CallDone {
            id: plan,
            output: "The user said yes.".into(),
            failed: false,
        });
        self.hear_user(Message {
            text: message::GO.into(),
            attachments: Vec::new(),
        });
    }

    fn answer_aside(
        &mut self,
        question: &str,
        before: &[(String, String)],
        reply: Reply<Result<String, String>>,
    ) {
        let Some(latest) = &self.latest else {
            let error = "There's nothing to ask about yet. Say something first.";
            let _ = reply.send(Err(error.into()));
            return;
        };
        let mut prompt = String::from(
            "This is a question on the side. Answer it right away, from what you already know, \
             and don't use any tools. Then forget about it, and go on with what you were doing.",
        );
        for (question, answer) in before {
            prompt += &format!("\n\nEarlier question: {question}\nYour answer: {answer}");
        }
        prompt += &format!("\n\nThe question: {question}");
        let params = self.on_thread(json!({
            "expectedTurnId": latest,
            "allowInProgressTurn": true,
            "prompt": prompt,
        }));
        self.request("thread/sample", params, |_, answer| {
            let _ = reply.send(answer.and_then(|answer| match answer["text"].as_str() {
                Some(text) => Ok(text.to_owned()),
                None => Err("It would have to use a tool for that.".into()),
            }));
        });
    }

    /// Forget everything that was said.
    fn start_over(&mut self) {
        self.is_busy = true;
        let params = json!({
            "cwd": self.setup.workspace,
            "approvalPolicy": "untrusted",
            "approvalsReviewer": "user",
            "sandbox": "read-only",
        });
        self.request("thread/start", params, |talk, opened| match opened {
            Ok(opened) => {
                talk.server.process.calm_down();
                talk.enter(&opened, None);
                talk.report(Step::Session(None));
                talk.report(Step::Title(None));
                talk.report(Step::Finished(Usage::default()));
                let was_stopped = mem::take(&mut talk.is_stopping);
                talk.go_on(was_stopped);
            }
            Err(error) => talk.fail(error),
        });
    }

    fn stop(&mut self) {
        self.asks.clear();
        self.is_stopping = self.is_busy;
        let asks: Vec<_> = self.open.keys().cloned().collect();
        for ask in asks {
            self.answer(&ask, Answer::No(None));
        }
        self.asked.clear();
        if self.is_busy {
            self.interrupt();
            self.server.process.hurry();
        } else {
            self.report(Step::Stopped);
        }
    }

    /// If its turn hasn't begun yet, this happens once it has.
    fn interrupt(&mut self) {
        if let Some(turn) = &self.turn {
            let params = self.on_thread(json!({ "turnId": turn }));
            self.server.request("turn/interrupt", params);
        }
    }

    fn leave(&mut self) {
        self.stop();
        self.server.process.send_away();
    }

    fn is_in_background(&self, item: &Value) -> bool {
        self.background
            .iter()
            .any(|(call, _)| item == call.as_str())
    }

    /// See which of its commands still run. Those of the calls in `stop` should not.
    fn look_at_background(&mut self, stop: Vec<String>) {
        let params = self.on_thread(json!({}));
        self.request(
            "thread/backgroundTerminals/list",
            params,
            move |talk, answer| {
                let mut running = info::list(&answer.unwrap_or_default()["data"], |one| {
                    let command = tools::script(&text(&one["command"]));
                    let task = Task::new(text(&one["processId"]), command);
                    (text(&one["itemId"]), task)
                });
                for (_, task) in running.extract_if(.., |(call, _)| stop.contains(call)) {
                    talk.end_task(&task.id);
                }
                if running != talk.background {
                    let tasks = running.iter().map(|(_, task)| task.clone()).collect();
                    talk.background = running;
                    talk.report(Step::Background(tasks));
                }
            },
        );
    }

    fn end_task(&mut self, id: &str) {
        let params = self.on_thread(json!({ "processId": id }));
        self.server
            .request("thread/backgroundTerminals/terminate", params);
    }

    fn look_at_servers(&mut self) {
        let params = self.on_thread(json!({ "detail": "toolsAndAuthOnly" }));
        self.request("mcpServerStatus/list", params, |talk, answer| {
            if let Ok(answer) = answer {
                talk.info.mcp_servers = info::servers(&answer);
                talk.report(Step::Info(talk.info.clone()));
            }
        });
    }

    fn look_at_skills(&mut self) {
        let params = json!({ "cwds": [self.setup.workspace] });
        self.request("skills/list", params, |talk, answer| {
            if let Ok(answer) = answer {
                talk.skills = info::skills(answer);
                talk.info.skills = info::known_skills(&talk.skills);
                talk.info.commands = info::commands(&talk.skills);
                talk.report(Step::Info(talk.info.clone()));
            }
        });
    }

    /// Tell which model it uses now, and how much that thinks.
    fn think(&mut self) {
        let (model, effort) = self.mind();
        self.info.models = info::models(&self.models, &self.model);
        let known = self.info.models.iter().find(|known| known.id == model);
        self.info.model = known.map_or(model, |known| known.name.clone());
        self.info.effort = effort.unwrap_or_default();
        self.report(Step::Info(self.info.clone()));
    }

    /// The model it uses now, and how much that thinks.
    fn mind(&self) -> (String, Option<String>) {
        let model = self.setup.model.as_ref().unwrap_or(&self.model).clone();
        let effort = self.setup.effort.as_ref().or(self.effort.as_ref()).cloned();
        let known = self.info.models.iter().find(|known| known.id == model);
        match (known, effort) {
            (Some(known), Some(effort)) if known.efforts.contains(&effort) => (model, Some(effort)),
            (Some(_), _) => {
                let effort = info::effort(&self.models, &model);
                (model, effort)
            }
            (None, effort) => (model, effort),
        }
    }

    /// What a turn may do, and how. In a sandbox that can only look, it asks before anything else.
    fn settings(&self) -> Value {
        let (model, effort) = self.mind();
        let only_look = || json!({ "type": "readOnly", "networkAccess": false });
        let in_folders = || {
            json!({
                "type": "workspaceWrite",
                "writableRoots": self.setup.folders,
                "networkAccess": false,
                "excludeTmpdirEnvVar": false,
                "excludeSlashTmp": false,
            })
        };
        let (policy, reviewer, sandbox) = match self.setup.permissions {
            Permissions::Plan | Permissions::ApprovalRequired => {
                (json!("on-request"), "user", only_look())
            }
            Permissions::AutoAcceptEdits => (json!("on-request"), "user", in_folders()),
            Permissions::Auto => (json!("on-request"), "auto_review", in_folders()),
            Permissions::FullAccess => {
                // With `never`, it would also refuse what a browser or an app asks the user.
                let policy = json!({ "granular": {
                    "mcp_elicitations": true,
                    "request_permissions": false,
                    "rules": false,
                    "sandbox_approval": false,
                    "skill_approval": false,
                } });
                (policy, "user", json!({ "type": "dangerFullAccess" }))
            }
        };
        let mode = match self.setup.permissions {
            Permissions::Plan => "plan",
            _ => "default",
        };
        let folders = [&self.setup.workspace]
            .into_iter()
            .chain(&self.setup.folders);
        self.on_thread(json!({
            "model": model,
            "effort": effort,
            "approvalPolicy": policy,
            "approvalsReviewer": reviewer,
            "sandboxPolicy": sandbox,
            "runtimeWorkspaceRoots": folders.collect::<Vec<_>>(),
            "collaborationMode": {
                "mode": mode,
                "settings": {
                    "model": model,
                    "reasoning_effort": effort,
                    "developer_instructions": null,
                },
            },
        }))
    }

    fn on_thread(&self, mut params: Value) -> Value {
        params["threadId"] = json!(self.thread);
        params
    }

    /// Ask something, and do this with the answer.
    fn request(
        &mut self,
        method: &str,
        params: Value,
        then: impl FnOnce(&mut Self, Result<Value, String>) + Send + 'static,
    ) {
        let id = self.server.request(method, params);
        self.replies.insert(id, Box::new(then));
    }

    fn report(&self, step: Step) {
        let _ = self.report.send(step);
    }
}
