//! One conversation with a running OpenCode.

use std::{
    collections::{HashMap, HashSet, VecDeque},
    mem,
    path::{Path, PathBuf},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use anyhow::{Context, Result};
use serde_json::{Value, json};
use tokio::{
    sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel},
    time::{Instant, sleep, sleep_until, timeout},
};

use super::{
    info::{self, DEFAULT, Models},
    list, message,
    reader::{self, Reader},
    rules::{Rules, Verdict},
    server::{Http, Refusal, Server, WAIT},
    text, tools, undo,
};
use crate::{
    objects::{Usage, now},
    random::random_hex,
    working::{
        agent::{Answer, Command, Info, Message, Permissions, Quota, Reply, Setup, Step},
        agents::{
            process::{Process, SILENCE},
            split,
        },
    },
};

/// How long it may wait for a model that doesn't answer, or that the user used up.
const ENOUGH: Duration = Duration::from_secs(60);

/// How long it can take until a message is complete, after OpenCode said that it's idle.
const SETTLE: Duration = Duration::from_secs(3);

/// Talk with an OpenCode until it's gone.
pub async fn talk(
    program: PathBuf,
    setup: Setup,
    mut commands: UnboundedReceiver<Command>,
    report: UnboundedSender<Step>,
) {
    let (answers, mut answered) = unbounded_channel();
    let opened = open(&program, &setup).await;
    let (mut talk, mut events) = match opened {
        Ok((opened, events)) => (Talk::new(opened, setup, answers, report), events),
        Err(error) => return give_up(&error.to_string(), commands, &report).await,
    };
    loop {
        let settled = talk.idle.map(|since| since + SETTLE);
        tokio::select! {
            line = talk.process.line() => if line.is_none() {
                break;
            },
            event = events.recv() => match event {
                Some(event) => talk.read(&event),
                None => break,
            },
            Some(then) = answered.recv() => then(&mut talk),
            command = commands.recv(), if !talk.is_leaving => match command {
                Some(command) => talk.obey(command),
                None => talk.leave(),
            },
            // Tools that run side by side ask one after another. Pass on all of that together.
            () = sleep_until(talk.last_ask + SILENCE), if !talk.asks.is_empty() => talk.ask(),
            () = sleep_until(settled.unwrap_or_else(Instant::now)), if settled.is_some() => {
                talk.finish();
            }
        }
    }
    let Talk {
        process,
        report,
        is_busy,
        ..
    } = talk;
    let complaint = process.end().await;
    if is_busy {
        let error = format!("OpenCode stopped unexpectedly. {complaint}");
        let _ = report.send(Step::Failed(error.trim().into()));
    }
}

/// What it tells before anything else happens.
struct Opened {
    server: Server,
    version: String,
    folders: Value,
    agents: Value,
    models: Models,
    settings: Value,
    /// The newest messages, if it goes on with a session.
    newest: Value,
}

async fn open(program: &Path, setup: &Setup) -> Result<(Opened, UnboundedReceiver<Value>)> {
    let server = Server::start(program, &setup.workspace).await?;
    let http = &server.http;
    let look = async {
        let events = http.events().await?;
        let (health, folders, agents, mut settings, providers) = tokio::try_join!(
            http.get("/global/health"),
            http.get("/path"),
            http.get("/agent"),
            http.get("/config"),
            http.get("/config/providers"),
        )?;
        let models = Models::new(&providers, &settings, &folders);
        // There can be keys in here, and nobody needs those.
        settings["provider"] = Value::Null;
        let newest = match &setup.session {
            // If it's lost, the first message will tell.
            Some(session) => {
                let path = format!("/session/{session}/message?limit=20");
                http.get(&path).await.unwrap_or_default()
            }
            None => Value::Null,
        };
        anyhow::Ok((
            text(&health["version"]),
            folders,
            agents,
            models,
            settings,
            newest,
            events,
        ))
    };
    let found = timeout(WAIT, look).await;
    match found.context("OpenCode didn't answer.") {
        Ok(Ok((version, folders, agents, models, settings, newest, events))) => {
            let opened = Opened {
                server,
                version,
                folders,
                agents,
                models,
                settings,
                newest,
            };
            Ok((opened, events))
        }
        Ok(Err(error)) | Err(error) => {
            server.leave();
            Err(error)
        }
    }
}

/// It couldn't start. Tell that once the user wants something.
async fn give_up(
    error: &str,
    mut commands: UnboundedReceiver<Command>,
    report: &UnboundedSender<Step>,
) {
    while let Some(command) = commands.recv().await {
        if matches!(command, Command::Say(_)) {
            let _ = report.send(Step::Failed(error.into()));
            return;
        }
    }
}

/// What to do once a request was answered.
type Then = Box<dyn FnOnce(&mut Talk) + Send>;

/// Something that the user said. It has an ID once it was passed on. Whatever has the same one is the
/// same to OpenCode, so it's fine to say it again.
#[derive(Clone)]
struct Said {
    id: Option<String>,
    message: Message,
}

impl From<Message> for Said {
    fn from(message: Message) -> Self {
        Self { id: None, message }
    }
}

/// What's going on between Starfen and a running OpenCode.
struct Talk {
    process: Process,
    http: Http,
    report: UnboundedSender<Step>,
    answers: UnboundedSender<Then>,
    setup: Setup,
    info: Info,
    models: Models,
    rules: Rules,
    /// The one of its own agents that does the work.
    worker: String,
    /// Where the project is.
    root: PathBuf,
    /// The ID of its session. There's none until the user says something.
    session: Option<String>,
    /// The model that the session had last, and how much that should think.
    model: Option<(String, Option<String>)>,
    reader: Reader,
    /// Which of its own agents wrote each message. That can be a helper, with a session of its own.
    authors: HashMap<String, String>,
    /// What it wants to know, by the ID of that.
    open: HashMap<String, Value>,
    /// The IDs of what wasn't passed on yet.
    asks: Vec<String>,
    last_ask: Instant,
    /// The calls that the user said yes to. One call can ask for more than one thing.
    allowed: HashSet<(String, String)>,
    /// What to say once its turn is over.
    next: Option<Message>,
    /// What the user said since its turn began, and that it hasn't heard yet.
    unheard: VecDeque<Said>,
    /// Whether some of that was still on its way when the user stopped it.
    is_late: bool,
    /// How many times it was told to do something.
    turns: usize,
    /// When its turn began, in milliseconds. That's how OpenCode counts too.
    began: u128,
    /// Whether it isn't done with that.
    is_busy: bool,
    /// Whether it has begun with that.
    is_working: bool,
    is_stopping: bool,
    is_leaving: bool,
    /// When it said that it's done, though its message wasn't complete.
    idle: Option<Instant>,
    /// Why it couldn't finish.
    error: Option<String>,
    /// Since when it can't reach its model.
    trouble: Option<Instant>,
}

impl Talk {
    fn new(
        opened: Opened,
        setup: Setup,
        answers: UnboundedSender<Then>,
        report: UnboundedSender<Step>,
    ) -> Self {
        let Opened {
            server,
            version,
            folders,
            agents,
            models,
            settings,
            newest,
        } = opened;
        let mut talk = Self {
            process: server.process,
            http: server.http,
            report,
            answers,
            session: setup.session.clone().filter(|_| !setup.fork),
            setup,
            info: Info {
                version,
                models: models.all.clone(),
                commands: info::commands(&Value::Null),
                instructions: info::instructions(&folders, &settings),
                ..Info::default()
            },
            models,
            rules: Rules::new(&agents, &settings),
            worker: info::worker(&agents),
            root: text(&folders["worktree"]).into(),
            model: None,
            reader: Reader::new(info::prefixes(&settings)),
            authors: HashMap::new(),
            open: HashMap::new(),
            asks: Vec::new(),
            last_ask: Instant::now(),
            allowed: HashSet::new(),
            next: None,
            unheard: VecDeque::new(),
            is_late: false,
            turns: 0,
            began: 0,
            is_busy: false,
            is_working: false,
            is_stopping: false,
            is_leaving: false,
            idle: None,
            error: None,
            trouble: None,
        };
        for message in list(&newest) {
            let info = &message["info"];
            talk.remember_model(info);
            let size = reader::size(&info["tokens"]);
            if size > 0 {
                talk.reader.size = size;
            }
        }
        talk.think();
        talk.look_at("/skill", |info, skills| info.skills = info::skills(skills));
        talk.look_at("/command", |info, commands| {
            info.commands = info::commands(commands);
        });
        talk.look_at_servers();
        talk
    }

    /// Something happened.
    fn read(&mut self, event: &Value) {
        let what = event["type"].as_str().unwrap_or_default();
        let about = &event["properties"];
        match what {
            "permission.asked" | "question.asked" => return self.consider(about),
            // It no longer wants to know. If the user refuses one thing, it drops the rest too.
            "permission.replied" | "question.replied" | "question.rejected" => {
                let id = text(&about["requestID"]);
                self.open.remove(&id);
                return self.asks.retain(|ask| *ask != id);
            }
            "mcp.tools.changed" => return self.look_at_servers(),
            "message.updated" if about["info"]["role"] == "assistant" => {
                let (id, agent) = (text(&about["info"]["id"]), text(&about["info"]["agent"]));
                self.authors.insert(id, agent);
            }
            _ => {}
        }
        let Some(session) = &self.session else {
            return;
        };
        if about["sessionID"] != session.as_str() {
            // That's a helper. It only matters what it does if it asks about that.
            return self.reader.follow(&about["part"]);
        }
        match what {
            "session.status" => self.change(&about["status"]),
            "session.idle" if self.is_working => {
                // It says so twice if it was stopped. Then the first time, it's still cleaning up.
                match self.reader.is_writing() {
                    true => self.idle = Some(Instant::now()),
                    false => self.finish(),
                }
            }
            "session.error" if self.is_busy && self.error.is_none() => {
                let error = &about["error"];
                let reasons = [&error["data"]["message"], &error["name"]].map(text);
                self.error = reasons.into_iter().find(|reason| !reason.is_empty());
            }
            "session.updated" => {
                let title = text(&about["info"]["title"]);
                // It begins with one that says nothing.
                if !title.is_empty() && !title.starts_with("New session - ") {
                    self.report(Step::Title(Some(title)));
                }
            }
            "message.updated" => {
                let message = &about["info"];
                let time = message["time"]["created"].as_u64().unwrap_or_default();
                if u128::from(time) < self.began {
                    return; // It copied this from another session.
                }
                if self.remember_model(message) {
                    self.think();
                }
                self.reader.begin(message);
                // It says what it's answering now, and it has read everything until there.
                let newest = message["parentID"].as_str().unwrap_or_default();
                let count = self.unheard.len();
                let has_read = |said: &Said| said.id.as_deref().is_some_and(|id| id <= newest);
                self.unheard.retain(|said| !has_read(said));
                for _ in self.unheard.len()..count {
                    let usage = self.reader.used();
                    self.report(Step::Heard(usage));
                }
                if !message["time"]["completed"].is_null() {
                    let steps = self.reader.finish(message);
                    self.pass_on(steps);
                }
            }
            "message.part.updated" => {
                let steps = self.reader.read(&about["part"]);
                self.pass_on(steps);
                match about["part"]["type"].as_str() {
                    // It got an answer, so nothing is wrong.
                    Some("step-start") => {
                        self.error = None;
                        self.trouble = None;
                    }
                    Some("step-finish") => self.think(),
                    _ => {}
                }
            }
            "message.part.delta" => {
                let (id, delta) = (text(&about["partID"]), text(&about["delta"]));
                let steps = self.reader.add(&id, &delta);
                self.pass_on(steps);
            }
            _ => {}
        }
    }

    fn change(&mut self, status: &Value) {
        match status["type"].as_str() {
            Some("busy") => {
                self.idle = None;
                if mem::replace(&mut self.is_working, true) {
                    return;
                }
                if !mem::replace(&mut self.is_busy, true) && self.is_late {
                    self.is_stopping = true;
                } else {
                    self.report(Step::Session(self.session.clone()));
                    self.report(Step::Began);
                }
                if self.is_stopping {
                    self.interrupt();
                }
                self.steer();
            }
            Some("retry") => {
                // It would wait for as long as it takes. That can be until tomorrow.
                let next = status["next"].as_i64().unwrap_or_default() / 1000 - now();
                let wait = Duration::from_secs(next.try_into().unwrap_or_default());
                let since = *self.trouble.get_or_insert_with(Instant::now);
                if Instant::now() + wait > since + ENOUGH && !self.is_stopping {
                    let parts = [&status["message"], &status["action"]["link"]].map(text);
                    self.error = Some(parts.join(" ").trim().to_owned());
                    self.interrupt();
                }
            }
            _ => {}
        }
    }

    /// Its turn is over.
    fn finish(&mut self) {
        let (last, usage) = self.reader.end();
        self.pass_on(last.into_iter().collect());
        self.authors.clear();
        self.allowed.clear();
        self.idle = None;
        self.trouble = None;
        self.is_busy = false;
        self.is_working = false;
        self.process.calm_down();
        if self.is_leaving {
            self.process.send_away();
        }
        let was_stopped = mem::take(&mut self.is_stopping);
        let error = self.error.take();
        match (error, self.next.take()) {
            _ if was_stopped => {
                self.is_late = self.unheard.drain(..).any(|said| said.id.is_some());
                self.report(Step::Failed("OpenCode was interrupted.".into()));
            }
            (_, Some(next)) => return self.hear_user(next.into()),
            (Some(error), None) => self.report(Step::Failed(error)),
            (None, None) => self.report(Step::Finished(usage)),
        }
        // Even if that's there already, it may have stopped before it read that.
        if let Some(next) = self.unheard.pop_front() {
            self.hear_user(next);
        }
    }

    /// It wants to know something.
    fn consider(&mut self, request: &Value) {
        let call = reader::asked(request);
        // It tells more about what it wants to do now.
        let mut details = request["metadata"].clone();
        let is_plan = self
            .reader
            .find(request)
            .is_some_and(|call| call.tool == tools::PLAN);
        if is_plan {
            details = json!({ "plan": tools::plan(request, &self.root) });
        }
        let steps = self.reader.learn(request, &details);
        self.pass_on(steps);
        if self.is_stopping {
            return;
        }
        let id = text(&request["id"]);
        if request["questions"].is_null() {
            let agent = self.authors.get(&call.0).map(String::as_str);
            let folders = [&self.setup.workspace].into_iter();
            let folders = folders.chain(&self.setup.folders).map(PathBuf::as_path);
            let verdict = self.rules.judge(
                request,
                agent.unwrap_or_default(),
                self.setup.permissions,
                &folders.collect::<Vec<_>>(),
            );
            match verdict {
                Verdict::No(why) => return self.refuse(&id, Some(why.into())),
                Verdict::Yes => return self.permit(&id),
                Verdict::Ask if self.allowed.contains(&call) => return self.permit(&id),
                Verdict::Ask => {}
            }
        }
        self.open.insert(id.clone(), request.clone());
        self.asks.push(id);
        self.last_ask = Instant::now();
    }

    /// Pass on what it wants to know.
    fn ask(&mut self) {
        let ids = mem::take(&mut self.asks);
        let requests = ids.iter().filter_map(|id| self.open.get(id));
        let asks = requests.map(|request| {
            let call = self.reader.find(request);
            tools::ask(request, call, &self.reader.servers)
        });
        self.report(Step::Ask(asks.collect()));
    }

    fn obey(&mut self, command: Command) {
        match command {
            Command::Say(message) if self.is_busy => {
                self.unheard.push_back(message.into());
                self.steer();
            }
            Command::Say(message) => self.hear_user(message.into()),
            Command::Answer { ask, answer } => self.answer(&ask, answer),
            // These count as soon as it asks for something, or with the next message.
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
                let (http, session) = (self.http.clone(), self.session.clone());
                tokio::spawn(async move {
                    let path = format!("/session/{}", session.unwrap_or_default());
                    let session = http.get(&path).await.unwrap_or_default();
                    let cost = session["cost"].as_f64().unwrap_or_default();
                    let _ = reply.send(Quota {
                        cost,
                        ..Quota::default()
                    });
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
                let (http, session) = (self.http.clone(), self.session.clone());
                tokio::spawn(async move {
                    let session = session.unwrap_or_default();
                    let files = undo::undo(&http, &session, &message, only_look).await;
                    let _ = reply.send(files.map_err(|error| error.to_string()));
                });
            }
            // It does nothing in the background.
            Command::StopTask(_) | Command::LetGo(_) => {}
            Command::Stop => self.stop(),
        }
    }

    /// The user said something, or used a command.
    fn hear_user(&mut self, said: Said) {
        self.turns += 1;
        self.is_late = false;
        if !mem::replace(&mut self.is_busy, true) {
            let time = SystemTime::now().duration_since(UNIX_EPOCH);
            self.began = time.unwrap_or_default().as_millis();
        }
        self.error = None;
        match split(&said.message.text) {
            ("/clear" | "/new", _) => {
                self.session = None;
                self.setup.session = None;
                self.is_busy = false;
                self.reader.size = 0;
                self.think();
                self.report(Step::Session(None));
                self.report(Step::Title(None));
                self.report(Step::Finished(Usage::default()));
            }
            ("/compact" | "/summarize", _) if !self.has_session() => {
                self.fail("There's nothing to sum up yet.".into());
            }
            ("/compact" | "/summarize", _) => self.enter(|talk, session| {
                let (model, _) = talk.mind();
                talk.begin(session, "summarize", apart(&model));
            }),
            _ => self.enter(|talk, session| talk.say(session, said)),
        }
    }

    /// Whether there's a session to go on with.
    fn has_session(&self) -> bool {
        self.session.is_some() || self.setup.session.is_some()
    }

    /// Do something in its session, after making that if it isn't there yet.
    fn enter(&self, then: impl FnOnce(&mut Self, String) + Send + 'static) {
        let (http, setup) = (self.http.clone(), self.setup.clone());
        let session = self.session.clone();
        let enter = async move {
            match session {
                Some(session) => Ok(session),
                None => make_session(&http, &setup).await,
            }
        };
        self.later(enter, |talk, entered| match entered {
            Ok(session) => {
                talk.session = Some(session.clone());
                match talk.is_stopping {
                    true => talk.finish(),
                    false => then(talk, session),
                }
            }
            Err(refusal) => talk.give_back(refusal),
        });
    }

    /// Say something, or use a command that OpenCode has.
    fn say(&mut self, session: String, said: Said) {
        let Some(name) = split(&said.message.text).0.strip_prefix('/') else {
            return self.prompt(session, said);
        };
        let (http, name) = (self.http.clone(), name.to_owned());
        let look = async move {
            let commands = http.get("/command").await.unwrap_or_default();
            list(&commands).any(|command| command["name"] == *name)
        };
        self.later(look, |talk, is_command| match is_command {
            _ if talk.is_stopping => talk.finish(),
            true => talk.use_command(session, said.message),
            false => talk.prompt(session, said),
        });
    }

    fn use_command(&mut self, session: String, message: Message) {
        let (model, _) = self.mind();
        let mut body = self.manner();
        if !model.is_empty() {
            body["model"] = json!(model);
        }
        let (name, words) = split(&message.text);
        body["command"] = json!(name.trim_start_matches('/'));
        body["arguments"] = json!(words);
        body["parts"] = json!(message::files(message.attachments));
        self.begin(session, "command", body);
    }

    fn prompt(&mut self, session: String, said: Said) {
        let body = self.words(said);
        self.begin(session, "prompt_async", body);
    }

    /// Pass on what the user said since its turn began. It takes that in between two steps. If the
    /// turn hasn't begun yet, this happens once it has.
    fn steer(&mut self) {
        let Some(session) = self.session.clone().filter(|_| self.is_working) else {
            return;
        };
        let Some(next) = self.unheard.iter_mut().find(|said| said.id.is_none()) else {
            return;
        };
        next.id = Some(message_id());
        let said = next.clone();
        let (id, http) = (said.id.clone(), self.http.clone());
        let path = format!("/session/{session}/prompt_async");
        let body = self.words(said);
        let passed_on = async move { http.post(&path, body).await };
        self.later(passed_on, move |talk, answer| {
            if answer.is_ok() {
                return talk.steer();
            }
            // Try again once the turn is over.
            if let Some(said) = talk.unheard.iter_mut().find(|said| said.id == id) {
                said.id = None;
            }
        });
    }

    /// What the user said, and how to go about that.
    fn words(&self, said: Said) -> Value {
        let (model, _) = self.mind();
        let mut body = self.manner();
        // Without one, it says itself what's missing.
        if !model.is_empty() {
            body["model"] = apart(&model);
        }
        let mut parts = message::write(said.message);
        if let Some(id) = said.id {
            for (n, part) in parts.iter_mut().enumerate() {
                part["id"] = json!(format!("prt_{}{n:02}{}", &id[4..16], &id[18..]));
            }
            body["messageID"] = json!(id);
        }
        body["parts"] = json!(parts);
        if !self.setup.folders.is_empty() {
            let folders = self.setup.folders.iter().map(|folder| folder.display());
            let folders = folders.map(|folder| format!("\n- {folder}"));
            let folders = folders.collect::<String>();
            body["system"] = json!(format!("The user also lets you use these:{folders}"));
        }
        body
    }

    /// How it should go about what the user wants.
    fn manner(&self) -> Value {
        let (_, effort) = self.mind();
        let agent = match self.setup.permissions {
            Permissions::Plan => "plan",
            _ => &self.worker,
        };
        let mut manner = json!({ "agent": agent });
        if effort != DEFAULT && !effort.is_empty() {
            manner["variant"] = json!(effort);
        }
        manner
    }

    /// Begin a turn. It then tells by itself what happens.
    fn begin(&mut self, session: String, what: &str, body: Value) {
        let (http, turn) = (self.http.clone(), self.turns);
        let path = format!("/session/{session}/{what}");
        let begun = async move {
            let answer = http.post(&path, body).await;
            if answer.is_err() {
                // It tells more about that in an event, so let that come first.
                sleep(SILENCE).await;
            }
            answer
        };
        self.later(begun, move |talk, answer| {
            // Some of these are only answered once the turn is over.
            let is_this = talk.turns == turn && talk.is_busy && !talk.is_working;
            if let Err(refusal) = answer
                && is_this
            {
                talk.give_back(refusal);
            }
        });
    }

    /// It didn't even begin.
    fn give_back(&mut self, refusal: Refusal) {
        if refusal.is_lost() {
            self.is_busy = false;
            return self.report(Step::Lost);
        }
        let error = self.error.take().unwrap_or(refusal.0);
        self.fail(error);
    }

    fn fail(&mut self, error: String) {
        self.error = Some(error);
        self.finish();
    }

    /// The user answered.
    fn answer(&mut self, ask: &str, answer: Answer) {
        let Some(request) = self.open.remove(ask) else {
            return;
        };
        if !request["questions"].is_null() {
            return self.choose(&request, answer);
        }
        match answer {
            Answer::Yes => {}
            Answer::Always if self.may_edit(&request) => {
                self.change_permissions(Permissions::AutoAcceptEdits);
            }
            Answer::Always => self.rules.allow(&request),
            Answer::No(words) => return self.refuse(ask, words),
            Answer::Chose(_) | Answer::Unseen => return self.refuse(ask, None),
        }
        self.allowed.insert(reader::asked(&request));
        self.permit(ask);
    }

    /// Whether always allowing this means that it can edit all files.
    fn may_edit(&self, request: &Value) -> bool {
        let asks_first = self.setup.permissions == Permissions::ApprovalRequired;
        asks_first && request["permission"] == "edit"
    }

    /// The user chose between answers, or said whether a plan is good.
    fn choose(&mut self, request: &Value, answer: Answer) {
        let id = text(&request["id"]);
        let call = self.reader.find(request);
        let is_plan = call.is_some_and(|call| call.tool == tools::PLAN);
        let questions = || list(&request["questions"]);
        let answers: Vec<Vec<String>> = match answer {
            Answer::Yes | Answer::Always if is_plan => {
                self.change_permissions(match answer {
                    Answer::Always => Permissions::AutoAcceptEdits,
                    _ => Permissions::ApprovalRequired,
                });
                vec![vec!["Yes".into()]]
            }
            Answer::No(words) if is_plan => {
                // It would stop at any other answer too, so it hears the words after that.
                self.next = words.map(|text| Message {
                    text,
                    attachments: Vec::new(),
                });
                Vec::new()
            }
            Answer::Chose(answers) => {
                let answers = questions().map(|question| &answers[text(&question["question"])]);
                answers.map(|one| vec![text(one)]).collect()
            }
            Answer::Unseen => questions()
                .map(|_| vec![message::IN_WORDS.into()])
                .collect(),
            // That's one more way to answer.
            Answer::No(Some(words)) => {
                let rest = questions().skip(1).map(|_| Vec::new());
                [vec![words]].into_iter().chain(rest).collect()
            }
            _ => Vec::new(),
        };
        if answers.is_empty() {
            self.tell(format!("/question/{id}/reject"), Value::Null);
        } else {
            let answers = json!({ "answers": answers });
            self.tell(format!("/question/{id}/reply"), answers);
        }
    }

    fn change_permissions(&mut self, permissions: Permissions) {
        self.setup.permissions = permissions;
        self.report(Step::Permissions(permissions));
    }

    /// Let it do something. It would remember "always" for all of its sessions, so it never hears
    /// that word. Starfen remembers that instead.
    fn permit(&self, request: &str) {
        let path = format!("/permission/{request}/reply");
        self.tell(path, json!({ "reply": "once" }));
    }

    /// Don't let it do something. Without any words, its turn is over.
    fn refuse(&self, request: &str, words: Option<String>) {
        let mut answer = json!({ "reply": "reject" });
        if let Some(words) = words {
            answer["message"] = json!(words);
        }
        self.tell(format!("/permission/{request}/reply"), answer);
    }

    fn answer_aside(
        &self,
        question: &str,
        before: &[(String, String)],
        reply: Reply<Result<String, String>>,
    ) {
        let Some(session) = self.session.clone() else {
            let error = "There's nothing to ask about yet. Say something first.";
            let _ = reply.send(Err(error.into()));
            return;
        };
        let mut prompt = String::from(
            "This is a question on the side. Answer it right away, from what you already know.",
        );
        for (question, answer) in before {
            prompt += &format!("\n\nEarlier question: {question}\nYour answer: {answer}");
        }
        prompt += &format!("\n\nThe question: {question}");
        let body = json!({
            "model": apart(&self.mind().0),
            "tools": { "*": false },
            "parts": [{ "type": "text", "text": prompt }],
        });
        // It can't do this in its session without remembering it, so it does it in a copy.
        let http = self.http.clone();
        tokio::spawn(async move {
            let answer = async {
                let copy = http.copy(&session, None).await?;
                let answer = http.post(&format!("/session/{copy}/message"), body).await;
                http.delete(&copy).await?;
                answer
            };
            let answer = answer.await.map_err(|refusal| refusal.0);
            let _ = reply.send(answer.and_then(|answer| {
                let texts = list(&answer["parts"]).filter(|part| part["type"] == "text");
                let answer_text = texts.map(|part| text(&part["text"])).collect::<String>();
                match answer["info"]["error"]["data"]["message"].as_str() {
                    Some(error) => Err(error.to_owned()),
                    None if answer_text.trim().is_empty() => Err("It had nothing to say.".into()),
                    None => Ok(answer_text),
                }
            }));
        });
    }

    fn stop(&mut self) {
        self.open.clear();
        self.asks.clear();
        self.next = None;
        if self.is_busy {
            self.is_stopping = true;
            self.interrupt();
            self.process.hurry();
        } else {
            self.report(Step::Stopped);
        }
    }

    /// If its turn hasn't begun yet, this happens once it has.
    fn interrupt(&self) {
        if let Some(session) = &self.session
            && self.is_working
        {
            self.tell(format!("/session/{session}/abort"), Value::Null);
        }
    }

    /// What it runs would go on without it, so it has to stop first.
    fn leave(&mut self) {
        self.is_leaving = true;
        self.stop();
        if !self.is_busy {
            self.process.send_away();
        }
    }

    /// Keep in mind which model the session uses. Returns whether that's another one than before.
    fn remember_model(&mut self, message: &Value) -> bool {
        let model = &message["model"];
        if message["role"] != "user" || model.is_null() {
            return false;
        }
        let id = format!("{}/{}", text(&model["providerID"]), text(&model["modelID"]));
        let model = Some((id, model["variant"].as_str().map(str::to_owned)));
        mem::replace(&mut self.model, model.clone()) != model
    }

    /// The model it uses now, and how much that thinks.
    fn mind(&self) -> (String, String) {
        let (last, effort) = match &self.model {
            Some((model, effort)) => (model, effort.as_deref()),
            None => (&self.models.default, None),
        };
        let model = self.setup.model.as_ref().unwrap_or(last);
        let wants = self.setup.effort.as_deref();
        let effort = wants.or(effort.filter(|_| model == last));
        (model.clone(), self.models.effort(model, effort))
    }

    /// Tell which model it uses now, and what that has in mind.
    fn think(&mut self) {
        let (model, effort) = self.mind();
        let known = self.models.find(&model);
        self.info.context.used = self.reader.size;
        self.info.context.limit = self.models.limit(&model);
        self.info.model = known.map_or(model, |known| known.name.clone());
        self.info.effort = effort;
        self.report(Step::Info(self.info.clone()));
    }

    fn look_at_servers(&self) {
        self.look_at("/mcp", |info, servers| {
            info.mcp_servers = info::servers(servers);
        });
    }

    /// Look something up, and tell about it.
    fn look_at(&self, path: &'static str, learn: impl FnOnce(&mut Info, &Value) + Send + 'static) {
        let http = self.http.clone();
        self.later(async move { http.get(path).await }, |talk, answer| {
            if let Ok(answer) = answer {
                learn(&mut talk.info, &answer);
                talk.report(Step::Info(talk.info.clone()));
            }
        });
    }

    /// Tell it something. If that doesn't matter anymore, nobody has to know.
    fn tell(&self, path: String, body: Value) {
        let http = self.http.clone();
        tokio::spawn(async move { http.post(&path, body).await });
    }

    /// Do something that can take a while, and then this with what came out of it.
    fn later<T: Send + 'static>(
        &self,
        work: impl Future<Output = T> + Send + 'static,
        then: impl FnOnce(&mut Self, T) + Send + 'static,
    ) {
        let answers = self.answers.clone();
        tokio::spawn(async move {
            let found = work.await;
            let _ = answers.send(Box::new(move |talk| then(talk, found)));
        });
    }

    fn pass_on(&self, steps: Vec<Step>) {
        for step in steps {
            self.report(step);
        }
    }

    fn report(&self, step: Step) {
        let _ = self.report.send(step);
    }
}

/// Make a new session, or a copy of the one before. Returns its ID.
async fn make_session(http: &Http, setup: &Setup) -> Result<String, Refusal> {
    let Some(session) = &setup.session else {
        let session = http.post("/session", json!({})).await?;
        return Ok(text(&session["id"]));
    };
    let copy = http.copy(session, setup.rewind.as_deref()).await?;
    if let Some(title) = &setup.title {
        http.rename(&copy, title).await?;
    }
    Ok(copy)
}

/// An ID for what the user says, the way OpenCode makes them. They begin with the time, and it goes by
/// that to know what came first.
fn message_id() -> String {
    let time = SystemTime::now().duration_since(UNIX_EPOCH);
    let time = time.unwrap_or_default();
    let time = time.as_millis() << 12 | u128::from(time.subsec_micros() % 1000);
    format!("msg_{:012x}{}", time & 0xffff_ffff_ffff, random_hex::<7>())
}

/// The two parts of a model's ID.
fn apart(model: &str) -> Value {
    let (provider, model) = model.split_once('/').unwrap_or_default();
    json!({ "providerID": provider, "modelID": model })
}
