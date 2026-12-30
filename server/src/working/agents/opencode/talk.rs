//! One conversation with OpenCode.

use std::{
    collections::{HashMap, HashSet, VecDeque},
    mem,
    path::{Path, PathBuf},
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use anyhow::{Context, Result};
use futures_util::future::BoxFuture;
use serde_json::{Value, json};
use tokio::{
    sync::mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel},
    time::{Instant, sleep, sleep_until, timeout},
};

use super::{
    info::{self, DEFAULT, Models},
    message,
    reader::{self, Place, Reader},
    rules::{Rules, Verdict},
    server::{Host, Http, Refusal, Server, WAIT},
    session::{Session, Wants},
    text, tools, undo,
};
use crate::{
    objects::{Usage, now},
    random::random_hex,
    working::{
        agent::{
            Answer, Command, Info, Message, Permissions, Quota, Reply, Setup, Step, Task, TaskKind,
            Told, undecided,
        },
        agents::{
            helpers::Helpers,
            process::{PATIENCE, SILENCE},
            split,
        },
    },
};

/// How long it may wait for a model that doesn't answer, or that the user used up.
const ENOUGH: Duration = Duration::from_secs(60);

/// How many of the newest messages to look at for what it has in mind.
const NEWEST: usize = 20;

const INTERRUPTED: &str = "OpenCode was interrupted.";

/// Talk with OpenCode until nobody needs that anymore.
pub async fn talk(
    host: Host,
    setup: Setup,
    mut commands: UnboundedReceiver<Command>,
    report: UnboundedSender<Step>,
) {
    let (mut opened, mut events) = match open(&host, &setup).await {
        Ok(opened) => opened,
        Err(error) => return give_up(&error.to_string(), commands, &report).await,
    };
    let (answers, mut answered) = unbounded_channel();
    // What it's told gets there in the same order, so each of these waits for the one before.
    let (errands, mut next) = unbounded_channel::<BoxFuture<'static, ()>>();
    let runner = tokio::spawn(async move {
        while let Some(errand) = next.recv().await {
            errand.await;
        }
    });
    let newest = mem::take(&mut opened.newest);
    let mut talk = Talk::new(opened, setup, answers, errands, report);
    talk.look_around(&newest);
    let mut is_gone = false;
    while talk.is_busy || !talk.is_leaving {
        let late = talk.deadline;
        let mut wants = None;
        tokio::select! {
            event = events.recv(), if !is_gone => match event {
                Some(event) => talk.read(&event),
                None => is_gone = true,
            },
            Some(then) = answered.recv() => then(&mut talk),
            command = commands.recv(), if !talk.is_leaving => wants = Some(command),
            // Tools that run side by side ask one after another. Pass on all of that together.
            () = sleep_until(talk.last_ask + SILENCE), if !talk.asks.is_empty() => talk.ask(),
            () = sleep_until(late.unwrap_or_else(Instant::now)), if late.is_some() => {
                talk.stop_waiting();
            }
        }
        // If there's nothing to do, this can wait. The user may have wanted the server to end.
        if is_gone && (wants.is_some() || talk.is_needed()) {
            let may_start = !matches!(wants, Some(None));
            match rejoin(&host, &talk.setup.workspace, may_start).await {
                Ok((http, more)) => {
                    events = more;
                    is_gone = false;
                    talk.start_over(http);
                }
                Err(error) => {
                    talk.is_busy |= matches!(wants, Some(Some(Command::Say(_))));
                    talk.fail(format!("OpenCode stopped unexpectedly. {error}"));
                    break;
                }
            }
        }
        match wants {
            Some(Some(command)) => talk.obey(command),
            Some(None) => talk.leave(),
            None => {}
        }
    }
    talk.part();
    // Without this, there won't be any more, and Starfen waits until there's nothing more to report.
    let Talk {
        errands,
        report: _report,
        ..
    } = talk;
    drop(errands);
    let _ = timeout(2 * PATIENCE, runner).await;
}

/// What it tells before anything else happens.
struct Opened {
    server: Server,
    agents: Value,
    settings: Value,
    models: Models,
    /// The newest messages first, if it goes on with a session.
    newest: Vec<Value>,
}

async fn open(host: &Host, setup: &Setup) -> Result<(Opened, UnboundedReceiver<Value>)> {
    let server = host.join().await?;
    let (http, folder) = (&server.http, &setup.workspace);
    let look = async {
        let events = http.events().await?;
        http.settle(folder).await;
        let newest = async {
            Ok(match &setup.session {
                // If it's lost, the first message will tell.
                Some(session) => {
                    let newest = http.newest(session, NEWEST).await;
                    newest.map(|(newest, _)| newest).unwrap_or_default()
                }
                None => Vec::new(),
            })
        };
        let (agents, settings, models, newest) = tokio::try_join!(
            http.look("/api/agent", folder),
            http.look("/api/config", folder),
            Models::ask(http, folder, &host.state),
            newest,
        )?;
        anyhow::Ok((agents, settings, models, newest, events))
    };
    let found = timeout(WAIT, look).await;
    let (agents, settings, models, newest, events) = found.context("OpenCode didn't answer.")??;
    let opened = Opened {
        server,
        agents,
        settings,
        models,
        newest,
    };
    Ok((opened, events))
}

/// Its server ended, such as for a newer one. Go on with that.
async fn rejoin(
    host: &Host,
    folder: &Path,
    may_start: bool,
) -> Result<(Http, UnboundedReceiver<Value>)> {
    // Whoever ended it usually starts another. Two at once would be in each other's way.
    sleep(SILENCE).await;
    let server = match may_start {
        true => host.join().await?,
        false => host.find().await?.context("There's no other.")?,
    };
    let events = server.http.events().await?;
    server.http.settle(folder).await;
    Ok((server.http, events))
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

/// Something that the user said. It has an ID once it was passed on.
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

/// What its turn is about.
#[derive(Default)]
struct Turn {
    /// The ID of the message. OpenCode itself gives one to a command.
    id: Option<String>,
    /// What the user typed, if that was a command.
    typed: Option<String>,
    /// Whether it has begun with it.
    is_heard: bool,
}

/// Something that it does in the background.
struct Job {
    id: String,
    task: Task,
    /// The command, if it is one.
    shell: Option<String>,
}

/// What's going on between Starfen and OpenCode.
struct Talk {
    http: Http,
    /// How many servers it had. What it asked one before that doesn't matter anymore.
    servers: u32,
    report: UnboundedSender<Step>,
    answers: UnboundedSender<Then>,
    errands: UnboundedSender<BoxFuture<'static, ()>>,
    setup: Setup,
    info: Info,
    models: Models,
    rules: Rules,
    /// The one of its own agents that does the work.
    worker: String,
    /// There's none until the user says something.
    session: Option<Session>,
    /// What the user called it before it was there.
    title: Option<String>,
    /// The model that the session had last, and how much that should think.
    model: Option<(String, Option<String>)>,
    reader: Reader,
    /// The one of its own agents that works in the session right now.
    agent: String,
    /// The sessions of its helpers, each with the one of its own agents that works there.
    helpers: HashMap<String, String>,
    /// What those did and said, by their tasks. What happens there names their sessions.
    followed: Helpers,
    jobs: Vec<Job>,
    /// The calls that began something, by the ID of that.
    begun: HashMap<String, Place>,
    /// What it wants to know, by the ID of that.
    open: HashMap<String, Value>,
    /// The IDs of what wasn't passed on yet.
    asks: Vec<String>,
    last_ask: Instant,
    /// The calls that the user said yes to. One call can ask for more than one thing.
    allowed: HashSet<Place>,
    /// `None` if it does something by itself.
    turn: Option<Turn>,
    /// What the user said last, until it's known that it got there.
    said: Option<Said>,
    /// What the user said since its turn began, and that it hasn't heard yet.
    unheard: VecDeque<Said>,
    /// Whether it isn't done with its turn.
    is_busy: bool,
    /// Whether it's at it right now.
    is_working: bool,
    is_stopping: bool,
    is_leaving: bool,
    /// Whether its session is about to hear what the user chose since.
    is_settling: bool,
    /// Whether it had to stop because the user said no.
    was_refused: bool,
    /// When to stop waiting for what comes next.
    deadline: Option<Instant>,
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
        errands: UnboundedSender<BoxFuture<'static, ()>>,
        report: UnboundedSender<Step>,
    ) -> Self {
        let Opened {
            server,
            agents,
            settings,
            models,
            ..
        } = opened;
        let worker = info::worker(&agents);
        Self {
            http: server.http,
            servers: 1,
            report,
            answers,
            errands,
            info: Info {
                version: server.version,
                models: models.all.clone(),
                commands: info::commands(&Value::Null),
                ..Info::default()
            },
            models,
            rules: Rules::new(&agents, &settings),
            agent: worker.clone(),
            worker,
            session: None,
            title: None,
            model: None,
            reader: Reader::new(&setup.workspace),
            setup,
            helpers: HashMap::new(),
            followed: Helpers::default(),
            jobs: Vec::new(),
            begun: HashMap::new(),
            open: HashMap::new(),
            asks: Vec::new(),
            last_ask: Instant::now(),
            allowed: HashSet::new(),
            turn: None,
            said: None,
            unheard: VecDeque::new(),
            is_busy: false,
            is_working: false,
            is_stopping: false,
            is_leaving: false,
            is_settling: false,
            was_refused: false,
            deadline: None,
            error: None,
            trouble: None,
        }
    }

    /// Whether something would be lost without its server.
    fn is_needed(&self) -> bool {
        self.is_busy || !self.jobs.is_empty() || !self.open.is_empty()
    }

    /// Tell what there is, and what it has in mind.
    fn look_around(&mut self, newest: &[Value]) {
        let answers = || newest.iter().filter(|one| one["type"] == "assistant");
        if let Some(last) = answers().next() {
            self.remember_model(&last["model"]);
        }
        let mut sizes = answers().map(|one| reader::size(&one["tokens"]));
        self.reader.size = sizes.find(|size| *size > 0).unwrap_or_default();
        self.think();
        self.look_at_skills();
        self.look_at_commands();
        self.look_at_servers();
        if let Some(session) = self.setup.session.clone().filter(|_| !self.setup.fork) {
            self.look_at_context(&session);
        }
    }

    /// Something happened.
    fn read(&mut self, event: &Value) {
        let what = event["type"].as_str().unwrap_or_default();
        let about = &event["data"];
        match what {
            "mcp.status.changed" => return self.look_at_servers(),
            "skill.updated" => return self.look_at_skills(),
            "command.updated" => return self.look_at_commands(),
            "experimental.job.updated" => return self.hear_job(&about["info"]),
            _ => {}
        }
        // There are others who use the same server.
        let session = match what {
            "form.created" => &about["form"]["sessionID"],
            "session.created" => &about["parentID"],
            _ => &about["sessionID"],
        };
        let (id, is_own) = (text(session), self.is_own(session));
        if !is_own && !self.helpers.contains_key(&id) {
            return;
        }
        match what {
            "session.created" => {
                let (helper, agent) = (text(&about["sessionID"]), text(&about["agent"]));
                self.helpers.insert(helper, agent);
            }
            "permission.asked" => self.consider(about),
            "form.created" => self.wait_for(&about["form"]),
            // It no longer wants to know. If the user refuses one thing, it drops the rest too. They
            // can also answer in a terminal.
            "permission.replied" => self.forget(&text(&about["requestID"])),
            "form.replied" | "form.cancelled" => self.forget(&text(&about["id"])),
            _ if is_own => self.hear(what, about),
            _ => {
                if what == "session.step.started" {
                    self.helpers.insert(id.clone(), text(&about["agent"]));
                }
                self.follow(&id, what, about);
            }
        }
    }

    /// Something happened in the session of a helper. That's for who looks at it, and if it asks.
    fn follow(&mut self, helper: &str, what: &str, about: &Value) {
        let steps = self.reader.follow(what, about);
        let says = (what == "session.text.ended").then(|| text(&about["text"]));
        if (says.is_some() || !steps.is_empty()) && !self.followed.has(helper) {
            self.followed.begin("", helper, None);
        }
        if let Some(words) = says {
            self.followed.says(helper, &words);
        }
        for step in steps {
            match step {
                Step::Call { id, action, .. } | Step::CallReady { id, action, .. } => {
                    self.followed.does(helper, &id, action);
                }
                Step::CallDone { id, failed, .. } => self.followed.did(helper, &id, failed),
                _ => {}
            }
        }
    }

    fn is_own(&self, session: &Value) -> bool {
        let own = self.session.as_ref();
        own.is_some_and(|own| *session == own.id)
    }

    /// Something happened in its own session.
    fn hear(&mut self, what: &str, about: &Value) {
        match what {
            "session.execution.started" => self.begin(),
            "session.execution.succeeded" => self.end(what, Value::Null),
            "session.execution.failed" | "session.execution.interrupted" => {
                self.end(what, about["error"]["message"].clone());
            }
            "session.inbox.enqueued" => self.learn_id(about),
            "session.inbox.delivered" => self.hear_that_it_heard(&text(&about["inboxID"])),
            "session.renamed" => self.report(Step::Title(about["title"].as_str().map(Into::into))),
            "session.instructions.updated" => {
                let session = text(&about["sessionID"]);
                self.look_at_context(&session);
            }
            "session.step.started" => {
                // It got an answer, so nothing is wrong.
                self.trouble = None;
                self.agent = text(&about["agent"]);
                if self.remember_model(&about["model"]) {
                    self.think();
                }
            }
            "session.retry.scheduled" => {
                // It would wait for as long as it takes. That can be until tomorrow.
                let next = about["at"].as_i64().unwrap_or_default() / 1000 - now();
                let wait = Duration::from_secs(next.try_into().unwrap_or_default());
                let since = *self.trouble.get_or_insert_with(Instant::now);
                if Instant::now() + wait > since + ENOUGH && !self.is_stopping {
                    self.error = Some(text(&about["error"]["message"]));
                    self.interrupt();
                }
            }
            "session.tool.progress" => {
                let place = (text(&about["assistantMessageID"]), text(&about["id"]));
                let begun = ["shellID", "sessionID"].map(|name| about["metadata"][name].as_str());
                for id in begun.into_iter().flatten() {
                    self.begun.insert(id.to_owned(), place.clone());
                }
                // A call that sends a helper off, or says more to one, has what it asks of that.
                if let Some(helper) = about["metadata"]["sessionID"].as_str() {
                    let call = self.reader.find(&place);
                    let asked = call.and_then(|call| call.input["prompt"].as_str());
                    self.followed.begin("", helper, asked.map(str::to_owned));
                }
                self.pass_on_read(what, about);
            }
            _ => {
                self.pass_on_read(what, about);
                match what {
                    "session.step.ended" => self.think(),
                    "session.compaction.started" => {
                        if let Some(turn) = &mut self.turn {
                            turn.is_heard = true;
                        }
                    }
                    "session.compaction.ended" => self.think(),
                    // Only the user wants to know why.
                    "session.compaction.failed" if about["reason"] == "manual" => {
                        self.error = Some(text(&about["error"]["message"]));
                    }
                    _ => {}
                }
            }
        }
    }

    fn pass_on_read(&mut self, what: &str, about: &Value) {
        let steps = self.reader.read(what, about);
        self.pass_on(steps);
    }

    /// It's at work.
    fn begin(&mut self) {
        self.is_working = true;
        self.deadline = None;
        let is_asked = mem::replace(&mut self.is_busy, true);
        let session = self.session.as_ref().map(|session| session.id.clone());
        self.report(Step::Session(session));
        self.report(match is_asked {
            true => Step::Began,
            // Something in the background is done, or the user said something in a terminal.
            false => Step::Woke,
        });
        if self.is_stopping {
            return self.stop();
        }
        self.steer();
    }

    /// It stopped working.
    fn end(&mut self, how: &str, error: Value) {
        self.is_working = false;
        if !self.is_busy {
            return;
        }
        if let Value::String(error) = error {
            self.error.get_or_insert(error);
        }
        let is_done = how == "session.execution.succeeded";
        let is_heard = self.turn.as_ref().is_none_or(|turn| turn.is_heard);
        if is_done && !is_heard && !self.is_stopping && self.error.is_none() {
            // That was something else, and it only begins with this now.
            self.deadline = Some(Instant::now() + WAIT);
            return;
        }
        if how == "session.execution.interrupted" && !self.was_refused {
            self.error.get_or_insert_with(|| INTERRUPTED.into());
        }
        if !is_done {
            // It won't go on with what it hasn't heard yet, so it hears that anew.
            self.call_off();
        }
        self.finish();
    }

    /// Its turn is over.
    fn finish(&mut self) {
        let (last, usage) = self.reader.end();
        self.pass_on(last.into_iter().collect());
        self.allowed.clear();
        self.deadline = None;
        self.trouble = None;
        self.turn = None;
        self.said = None;
        self.is_busy = false;
        self.is_working = false;
        self.was_refused = false;
        let error = self.error.take();
        if mem::take(&mut self.is_stopping) {
            self.unheard.clear();
            return self.report(Step::Failed(INTERRUPTED.into()));
        }
        self.report(match error {
            Some(error) => Step::Failed(error),
            None => Step::Finished(usage),
        });
        let Some(next) = self.unheard.pop_front() else {
            return;
        };
        if next.id.is_none() {
            return self.hear_user(next);
        }
        // It has that already, and begins with it by itself.
        self.is_busy = true;
        self.deadline = Some(Instant::now() + WAIT);
        self.turn = Some(Turn {
            id: next.id,
            ..Turn::default()
        });
    }

    /// What should have come by now didn't.
    fn stop_waiting(&mut self) {
        self.deadline = None;
        let has_id = self.turn.as_ref().is_some_and(|turn| turn.id.is_some());
        // Some commands don't lead to anything that it says.
        if !self.is_stopping && has_id {
            self.error = Some("OpenCode didn't begin with that. Try it again.".into());
            self.call_off();
        }
        self.finish();
    }

    /// Something was put on its list.
    fn learn_id(&mut self, about: &Value) {
        let is_own_work = about["item"]["type"] == "synthetic";
        let Some(turn) = self.turn.as_mut().filter(|turn| turn.id.is_none()) else {
            return;
        };
        if is_own_work {
            return;
        }
        let id = text(&about["inboxID"]);
        turn.id = Some(id.clone());
        self.deadline = Some(Instant::now() + WAIT);
        // It only remembers what the command stands for.
        if let (Some(typed), Some(session)) = (turn.typed.take(), &mut self.session) {
            let note = session.note(&id, &typed);
            let (http, session) = (self.http.clone(), session.id.clone());
            self.tell(async move { http.change(&session, note).await });
        }
    }

    /// It takes what the user says in between two steps.
    fn hear_that_it_heard(&mut self, id: &str) {
        if let Some(turn) = &mut self.turn
            && turn.id.as_deref() == Some(id)
        {
            turn.is_heard = true;
            // It was at it already, such as in a terminal.
            if !self.is_working {
                self.begin();
            }
            return;
        }
        let count = self.unheard.len();
        self.unheard.retain(|said| said.id.as_deref() != Some(id));
        if self.unheard.len() < count {
            let usage = self.reader.used();
            self.report(Step::Heard(usage));
            self.turn = Some(Turn {
                id: Some(id.to_owned()),
                is_heard: true,
                ..Turn::default()
            });
        }
    }

    /// It does something in the background, or did.
    fn hear_job(&mut self, info: &Value) {
        let session = &info["sessionID"];
        if !self.is_own(session) && !self.helpers.contains_key(&text(session)) {
            return;
        }
        let id = text(&info["id"]);
        let before = self.jobs.len();
        let ended = self.jobs.extract_if(.., |job| job.id == id).last();
        let status = info["status"].as_str().unwrap_or_default();
        if status == "running" {
            let begun = ["shellID", "childSessionID"].map(|name| info[name].as_str());
            let mut begun = begun.into_iter().flatten();
            let call = begun.find_map(|id| self.begun.get(id)).map(reader::id);
            let about = ["description", "title"].map(|name| info[name].as_str());
            let about = about.into_iter().flatten().find(|about| !about.is_empty());
            let shell = info["shellID"].as_str().map(str::to_owned);
            // A job is a command in a shell, or a helper in a session of its own.
            let kind = match info["childSessionID"].as_str() {
                _ if shell.is_some() => Some(TaskKind::Command),
                Some(_) => Some(TaskKind::Agent),
                None => None,
            };
            let task = Task {
                kind,
                started_at: info["time"]["started"].as_i64().map(|time| time / 1000),
                ..Task::new(
                    call.unwrap_or_else(|| id.clone()),
                    about.unwrap_or_default().to_owned(),
                )
            };
            if let Some(helper) = info["childSessionID"].as_str().filter(|_| shell.is_none()) {
                self.watch(helper, &task, &text(&info["agent"]));
            }
            self.jobs.push(Job { id, task, shell });
        } else if self.jobs.len() == before {
            return;
        }
        let failed = status == "error";
        match ended.filter(|_| status != "running") {
            Some(job) if job.task.kind == Some(TaskKind::Agent) => {
                // What it did and said is for who still looks at it.
                let told = self.followed.end(&job.task.id).unwrap_or_default();
                let (task, output) = (job.task, told.output.clone());
                match status {
                    "completed" => self.report(Step::Ended { task, told }),
                    "error" => self.report(Step::Broke { task, output }),
                    _ => {}
                }
            }
            Some(job) if failed || status == "completed" => self.look_at_end(job, failed),
            _ => {}
        }
        let tasks = self.jobs.iter().map(|job| job.task.clone());
        self.report(Step::Background(tasks.collect()));
    }

    /// A helper has a task now. From here on, what happens in its session is followed for sure.
    fn watch(&mut self, helper: &str, task: &Task, agent: &str) {
        let known = self.followed.told(helper).and_then(|told| told.asked);
        // Without the call that sent it off, what it's called is all that's known of what it does.
        let asked = match known {
            Some(_) => None,
            None => Some(task.description.clone()).filter(|asked| !asked.is_empty()),
        };
        self.followed.begin(&task.id, helper, asked);
        let agents = self.helpers.entry(helper.to_owned());
        agents.or_insert_with(|| agent.to_owned());
    }

    /// A job is over. How a command ended is only known of the command.
    fn look_at_end(&self, job: Job, failed: bool) {
        let (http, folder) = (self.http.clone(), self.setup.workspace.clone());
        let ends = async move {
            let Some(shell) = &job.shell else {
                return failed.then_some((job.task, None));
            };
            let about = http.look(&format!("/api/shell/{shell}"), &folder).await;
            let exit = about.unwrap_or_default()["exit"].as_f64();
            if !failed && exit.is_none_or(|exit| exit == 0.) {
                return None;
            }
            Some((job.task, http.output(shell, &folder).await))
        };
        self.meanwhile(ends, |talk, broke| {
            if let Some((task, output)) = broke {
                talk.report(Step::Broke { task, output });
            }
        });
    }

    /// It wants to know whether it may do something.
    fn consider(&mut self, request: &Value) {
        let place = reader::asked(request);
        // It tells more about what it wants to do now, such as how that changes a file.
        if !request["metadata"]["files"].is_null() {
            let steps = self.reader.learn(&place, &request["metadata"]);
            if self.is_own(&request["sessionID"]) {
                self.pass_on(steps);
            }
        }
        if self.is_stopping {
            return;
        }
        let agent = self.helpers.get(&text(&request["sessionID"]));
        let folders = [&self.setup.workspace].into_iter();
        let folders = folders.chain(&self.setup.folders).map(PathBuf::as_path);
        let verdict = self.rules.judge(
            request,
            agent.unwrap_or(&self.agent),
            self.setup.permissions,
            &folders.collect::<Vec<_>>(),
        );
        match verdict {
            Verdict::No(why) => self.refuse(request, Some(why.into())),
            Verdict::Yes => self.permit(request),
            Verdict::Ask if self.allowed.contains(&place) => self.permit(request),
            Verdict::Ask => self.wait_for(request),
        }
    }

    /// Only the user knows that.
    fn wait_for(&mut self, request: &Value) {
        if self.is_stopping {
            return;
        }
        let id = text(&request["id"]);
        self.open.insert(id.clone(), request.clone());
        self.asks.push(id);
        self.last_ask = Instant::now();
    }

    /// Pass on what it wants to know.
    fn ask(&mut self) {
        let ids = mem::take(&mut self.asks);
        let requests = ids.iter().filter_map(|id| self.open.get(id));
        let asks = requests.map(|request| {
            let call = self.reader.find(&reader::asked(request));
            match is_form(request) {
                true => tools::choice(request, call),
                false => tools::ask(request, call, &self.reader.servers, &self.setup.workspace),
            }
        });
        self.report(Step::Ask(asks.collect()));
    }

    /// It goes on without an answer to that.
    fn forget(&mut self, id: &str) {
        let was_open = self.open.remove(id).is_some();
        let count = self.asks.len();
        self.asks.retain(|ask| ask != id);
        let is_shown = was_open && self.asks.len() == count;
        if is_shown && self.open.is_empty() {
            self.report(Step::Withdrawn);
            self.rest();
        }
    }

    /// There's nothing to wait for if only a helper wanted to know something.
    fn rest(&self) {
        if !self.is_busy && self.open.is_empty() {
            self.report(Step::Finished(Usage::default()));
        }
    }

    fn obey(&mut self, command: Command) {
        match command {
            Command::Say(message) if self.is_busy => {
                self.unheard.push_back(message.into());
                self.steer();
            }
            Command::Say(message) => self.hear_user(message.into()),
            Command::Answer { ask, answer } => {
                self.answer(&ask, answer);
                self.rest();
            }
            // These count as soon as it asks for something, or calls a model again.
            Command::SetPermissions(permissions) => {
                self.setup.permissions = permissions;
                self.settle();
            }
            Command::SetFolders(folders) => {
                self.setup.folders = folders;
                self.settle();
            }
            Command::SetModel(model) => {
                self.setup.model = model;
                self.think();
                self.settle();
            }
            Command::SetEffort(effort) => {
                self.setup.effort = effort;
                self.think();
                self.settle();
            }
            Command::SetTitle(title) => match self.id() {
                Some(session) => {
                    let http = self.http.clone();
                    let title = json!({ "title": title });
                    self.tell(async move { http.change(&session, title).await });
                }
                None => self.title = Some(title),
            },
            Command::AskQuota(reply) => {
                let (http, session) = (self.http.clone(), self.id());
                tokio::spawn(async move {
                    let path = format!("/api/session/{}", session.unwrap_or_default());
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
                let (http, session) = (self.http.clone(), self.id());
                tokio::spawn(async move {
                    let session = session.unwrap_or_default();
                    let files = undo::undo(&http, &session, &message, only_look).await;
                    let _ = reply.send(files.map_err(|error| error.to_string()));
                });
            }
            Command::StopTask(task) => {
                let jobs = self.jobs.iter().filter(|job| job.task.id == task);
                for id in jobs.map(|job| job.id.clone()).collect::<Vec<_>>() {
                    self.cancel(&id);
                }
            }
            Command::AskOutput { task, reply } => {
                let mut jobs = self.jobs.iter().filter(|job| job.task.id == task);
                if let Some(told) = self.followed.told(&task) {
                    let _ = reply.send(told);
                } else if let Some(shell) = jobs.find_map(|job| job.shell.clone()) {
                    let (http, folder) = (self.http.clone(), self.setup.workspace.clone());
                    tokio::spawn(async move {
                        if let Some(output) = http.output(&shell, &folder).await {
                            let _ = reply.send(Told::wrote(output));
                        }
                    });
                }
            }
            // It has the tools it came with, and what takes long goes to the background by itself.
            Command::LetGo(_) | Command::Offer(_) => {}
            Command::Stop => self.stop(),
        }
    }

    /// The session that it's in, or goes on with once the user says something.
    fn id(&self) -> Option<String> {
        let before = self.setup.session.clone().filter(|_| !self.setup.fork);
        self.session.as_ref().map(|one| one.id.clone()).or(before)
    }

    /// The user said something, or used a command.
    fn hear_user(&mut self, said: Said) {
        self.is_busy = true;
        self.error = None;
        self.turn = Some(Turn::default());
        self.said = Some(said.clone());
        match split(&said.message.text) {
            ("/clear" | "/new", _) => {
                self.part();
                self.setup.session = None;
                self.setup.title = None;
                self.title = None;
                self.is_busy = false;
                self.turn = None;
                self.reader.size = 0;
                self.info.instructions.clear();
                self.think();
                self.report(Step::Session(None));
                self.report(Step::Title(None));
                self.report(Step::Finished(Usage::default()));
            }
            ("/compact" | "/summarize", _) if self.id().is_none() && !self.setup.fork => {
                self.fail("There's nothing to sum up yet.".into());
            }
            ("/compact" | "/summarize", _) => self.enter(|talk, session| {
                let http = talk.http.clone();
                let path = format!("/api/session/{session}/compact");
                let begun = async move { http.post(&path, json!({})).await };
                talk.in_order(begun, |talk, answer| match answer {
                    Ok(answer) => {
                        let turn = talk.turn.as_mut().filter(|turn| turn.id.is_none());
                        if let Some(turn) = turn {
                            turn.id = Some(text(&answer["id"]));
                        }
                        talk.wait_for_beginning();
                    }
                    Err(refusal) => talk.give_back(refusal),
                });
            }),
            _ => self.enter(|talk, session| talk.say(session, said.message)),
        }
    }

    /// How its session has to be for what the user chose.
    fn wants(&self) -> Wants {
        let (model, effort) = self.mind();
        let has_effort = effort != DEFAULT && !effort.is_empty();
        Wants {
            agent: match self.setup.permissions {
                Permissions::Plan => "plan".into(),
                _ => self.worker.clone(),
            },
            // Without one, it says itself what's missing.
            model: (!model.is_empty()).then(|| apart(&model, has_effort.then_some(&*effort))),
            folders: self.setup.folders.clone(),
            asks: self.rules.asks(),
        }
    }

    /// The user chose something else. Its session has that from its next call to a model on, in
    /// the middle of a turn too. One that isn't there yet gets it when it's made.
    fn settle(&mut self) {
        // One look is enough for all that changed until then.
        if mem::replace(&mut self.is_settling, true) {
            return;
        }
        // What's under way comes first, so that this finds the session as that leaves it.
        self.in_order(async {}, |talk, ()| {
            talk.is_settling = false;
            let Some(session) = talk.session.clone() else {
                return;
            };
            let (http, wants) = (talk.http.clone(), talk.wants());
            let prepare = async move { session.prepare(&http, wants).await };
            talk.in_order(prepare, |talk, prepared| {
                // What it refuses, it refuses again with the next message, and says so then.
                if let (Ok(new), Some(session)) = (prepared, &mut talk.session) {
                    talk.agent.clone_from(&new.agent);
                    session.follow(new);
                }
            });
        });
    }

    /// Do something in its session, after making that if it isn't there yet.
    fn enter(&mut self, then: impl FnOnce(&mut Self, String) + Send + 'static) {
        let wants = self.wants();
        let (http, setup) = (self.http.clone(), self.setup.clone());
        let (session, title) = (self.session.clone(), self.title.take());
        let enter = async move {
            match session {
                Some(session) => session.prepare(&http, wants).await,
                None => Session::arrive(&http, &setup, title, wants).await,
            }
        };
        self.in_order(enter, |talk, entered| match entered {
            Ok(session) => {
                let id = session.id.clone();
                talk.agent.clone_from(&session.agent);
                // It can have another one by now, from a terminal.
                if let Some(title) = session.title.clone().filter(|_| talk.session.is_none()) {
                    talk.report(Step::Title(Some(title)));
                }
                talk.session = Some(session);
                match talk.is_stopping {
                    true => talk.finish(),
                    false => then(talk, id),
                }
            }
            Err(refusal) => talk.give_back(refusal),
        });
    }

    /// Say something, or use a command that OpenCode has.
    fn say(&mut self, session: String, message: Message) {
        let Some(name) = split(&message.text).0.strip_prefix('/') else {
            return self.prompt(session, message);
        };
        let (command, typed) = message::command(name, message.clone());
        self.turn = Some(Turn {
            typed: Some(typed),
            ..Turn::default()
        });
        let http = self.http.clone();
        let path = format!("/api/session/{session}/command");
        let used = async move { http.post(&path, command).await };
        self.in_order(used, |talk, answer| match answer {
            Ok(_) => {
                talk.said = None;
                let has_begun = talk.is_working || talk.deadline.is_some();
                if talk.is_busy && !talk.is_stopping && !has_begun {
                    talk.deadline = Some(Instant::now() + SILENCE);
                }
            }
            Err(refusal) if refusal.is_no_command() && !talk.is_stopping => {
                talk.prompt(session, message);
            }
            Err(refusal) => talk.give_back(refusal),
        });
    }

    fn prompt(&mut self, session: String, message: Message) {
        let id = message_id();
        self.turn = Some(Turn {
            id: Some(id.clone()),
            ..Turn::default()
        });
        self.pass_on_words(&session, &id, message, |talk, refusal| match refusal {
            None => talk.wait_for_beginning(),
            Some(refusal) => talk.give_back(refusal),
        });
    }

    /// Pass on what the user said since its turn began. It takes that in between two steps. If the
    /// turn hasn't begun yet, this happens once it has.
    fn steer(&mut self) {
        let Some(session) = self.id().filter(|_| self.is_working) else {
            return;
        };
        let new = self.unheard.iter_mut().filter(|said| said.id.is_none());
        let new = new.map(|said| {
            let id = message_id();
            said.id = Some(id.clone());
            (id, said.message.clone())
        });
        for (id, message) in new.collect::<Vec<_>>() {
            let said = id.clone();
            self.pass_on_words(&session, &id, message, move |talk, refusal| {
                // Try again once the turn is over.
                let mut unheard = talk.unheard.iter_mut();
                let said = unheard.find(|one| one.id.as_deref() == Some(&said));
                if let (Some(said), Some(_)) = (said, refusal) {
                    said.id = None;
                }
            });
        }
    }

    fn pass_on_words(
        &self,
        session: &str,
        id: &str,
        message: Message,
        then: impl FnOnce(&mut Self, Option<Refusal>) + Send + 'static,
    ) {
        let mut words = message::prompt(message);
        words["id"] = json!(id);
        let http = self.http.clone();
        let path = format!("/api/session/{session}/prompt");
        let passed_on = async move { http.post(&path, words).await };
        self.in_order(passed_on, |talk, answer| then(talk, answer.err()));
    }

    /// It has that on its list.
    fn wait_for_beginning(&mut self) {
        self.said = None;
        let is_heard = self.turn.as_ref().is_none_or(|turn| turn.is_heard);
        if self.is_busy && !self.is_working && !is_heard && !self.is_stopping {
            self.deadline = Some(Instant::now() + WAIT);
        }
    }

    /// It didn't even begin.
    fn give_back(&mut self, refusal: Refusal) {
        if refusal.is_silence && !self.is_stopping && self.said.is_some() {
            // If its server just ended, the next one hears that anew.
            self.error = Some(refusal.message);
            self.deadline = Some(Instant::now() + PATIENCE);
            return;
        }
        if refusal.is_lost() {
            self.is_busy = false;
            self.turn = None;
            return self.report(Step::Lost);
        }
        self.fail(refusal.message);
    }

    fn fail(&mut self, error: String) {
        if self.is_busy {
            self.error = Some(error);
            self.finish();
        }
    }

    /// The user answered.
    fn answer(&mut self, ask: &str, answer: Answer) {
        let Some(request) = self.open.remove(ask) else {
            return;
        };
        if is_form(&request) {
            return self.choose(&request, answer);
        }
        match answer {
            Answer::Yes => {}
            Answer::Always if self.may_edit(&request) => {
                self.setup.permissions = Permissions::AutoAcceptEdits;
                self.report(Step::Permissions(Permissions::AutoAcceptEdits));
            }
            Answer::Always => self.rules.allow(&request),
            Answer::No(words) => return self.refuse(&request, words),
            Answer::Undecided(words) => {
                return self.refuse(&request, Some(undecided(words.as_deref())));
            }
            Answer::Changed { .. } | Answer::Chose(_) | Answer::Unseen | Answer::Output(_) => {
                return self.refuse(&request, None);
            }
        }
        // They saw the whole call, unless that's a program, which can do anything.
        let place = reader::asked(&request);
        let call = self.reader.find(&place);
        if call.is_some_and(|call| !call.is_program()) {
            self.allowed.insert(place);
        }
        self.permit(&request);
    }

    /// Whether always allowing this means that it can edit all files.
    fn may_edit(&self, request: &Value) -> bool {
        let asks_first = self.setup.permissions == Permissions::ApprovalRequired;
        asks_first && request["action"] == "edit"
    }

    /// The user chose between answers.
    fn choose(&mut self, form: &Value, answer: Answer) {
        let answer = match answer {
            Answer::Chose(answers) => tools::chosen(form, &answers),
            Answer::Unseen => tools::in_words(form, message::IN_WORDS, usize::MAX),
            // That's one more way to answer.
            Answer::No(Some(words)) => tools::in_words(form, &words, 1),
            _ => {
                self.was_refused = true;
                let (http, path) = (self.http.clone(), path(form, "form"));
                return self.tell(async move { http.delete(&path).await });
            }
        };
        let (http, path) = (self.http.clone(), path(form, "form") + "/reply");
        let answer = json!({ "answer": answer });
        self.tell(async move { http.post(&path, answer).await });
    }

    /// Let it do something. It would remember "always" for all of its sessions, so it never hears
    /// that word. Starfen remembers that instead.
    fn permit(&self, request: &Value) {
        self.decide(request, json!({ "decision": "once" }));
    }

    /// Don't let it do something. Without any words, its turn is over.
    fn refuse(&mut self, request: &Value, words: Option<String>) {
        let mut answer = json!({ "decision": "reject" });
        match words {
            Some(words) => answer["message"] = json!(words),
            None if self.is_own(&request["sessionID"]) => self.was_refused = true,
            None => {}
        }
        self.decide(request, answer);
    }

    fn decide(&self, request: &Value, decision: Value) {
        let (http, path) = (self.http.clone(), path(request, "permission") + "/reply");
        self.tell(async move { http.post(&path, decision).await });
    }

    fn answer_aside(
        &self,
        question: &str,
        before: &[(String, String)],
        reply: Reply<Result<String, String>>,
    ) {
        let Some(session) = self.id() else {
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
        let http = self.http.clone();
        tokio::spawn(async move {
            let path = format!("/api/session/{session}/generate");
            let answer = http.post(&path, json!({ "prompt": prompt })).await;
            let _ = reply.send(match answer {
                Ok(answer) => match text(&answer["text"]) {
                    empty if empty.trim().is_empty() => Err("It had nothing to say.".into()),
                    answer => Ok(answer),
                },
                Err(refusal) => Err(refusal.message),
            });
        });
    }

    fn stop(&mut self) {
        self.open.clear();
        self.asks.clear();
        if !self.is_busy {
            return self.report(Step::Stopped);
        }
        self.is_stopping = true;
        self.deadline = Some(Instant::now() + PATIENCE);
        self.call_off();
        self.interrupt();
    }

    fn interrupt(&self) {
        // If its session is still being made, this ends as soon as that's there.
        let Some(session) = &self.session else {
            return;
        };
        let http = self.http.clone();
        let path = format!("/api/session/{}/interrupt", session.id);
        let interrupted = async move { http.post(&path, json!({})).await };
        self.in_order(interrupted, |talk, answer| {
            let was_at_it = answer.is_ok_and(|answer| answer["interrupted"] == true);
            if talk.is_stopping && !talk.is_working && !was_at_it {
                talk.finish();
            }
        });
    }

    /// What it hasn't heard yet would stay on its list until the next time.
    fn call_off(&mut self) {
        let Some(session) = self.session.as_ref().map(|session| session.id.clone()) else {
            return;
        };
        let turn = self.turn.as_ref().filter(|turn| !turn.is_heard);
        let turn = turn.and_then(|turn| turn.id.clone());
        let unheard = self.unheard.iter_mut().filter_map(|said| said.id.take());
        for id in turn.into_iter().chain(unheard).collect::<Vec<_>>() {
            let http = self.http.clone();
            let path = format!("/api/session/{session}/inbox/{id}");
            self.tell(async move { http.delete(&path).await });
        }
    }

    /// What it runs would go on without anybody, so it has to stop first.
    fn leave(&mut self) {
        self.is_leaving = true;
        self.stop();
    }

    /// Leave its session the way it was. Whatever is still in the background there ends.
    fn part(&mut self) {
        let Some(session) = self.session.take() else {
            return;
        };
        self.helpers.clear();
        self.followed = Helpers::default();
        self.begun.clear();
        let jobs = mem::take(&mut self.jobs);
        for job in &jobs {
            self.cancel(&job.id);
        }
        if !jobs.is_empty() {
            self.report(Step::Background(Vec::new()));
            // It would go on by itself to say something about that.
            let http = self.http.clone();
            let path = format!("/api/session/{}/interrupt", session.id);
            self.tell(async move {
                sleep(SILENCE).await;
                http.post(&path, json!({})).await
            });
        }
        let http = self.http.clone();
        self.tell(async move { session.leave(&http).await });
    }

    fn cancel(&self, job: &str) {
        let http = self.http.clone();
        let path = format!("/api/experimental/job/{job}/cancel");
        self.tell(async move { http.post(&path, json!({})).await });
    }

    /// There's a new server. It goes on by itself with what the one before wasn't done with.
    fn start_over(&mut self, http: Http) {
        self.http = http;
        self.servers += 1;
        // What the user chose last may not have reached the one before.
        self.is_settling = false;
        self.settle();
        self.look_at_skills();
        self.look_at_commands();
        self.look_at_servers();
        self.asks.clear();
        if !mem::take(&mut self.open).is_empty() {
            self.report(Step::Withdrawn);
            self.rest();
        }
        if !mem::take(&mut self.jobs).is_empty() {
            self.report(Step::Background(Vec::new()));
        }
        self.followed = Helpers::default();
        self.is_working = false;
        if self.is_stopping {
            self.finish();
        } else if self.is_busy {
            self.deadline = Some(Instant::now() + WAIT);
            if let Some(said) = self.said.take() {
                self.hear_user(said);
            }
        }
    }

    /// Keep in mind which model the session uses. Returns whether that's another one than before.
    fn remember_model(&mut self, model: &Value) -> bool {
        if model.is_null() {
            return false;
        }
        let effort = model["variant"].as_str().map(str::to_owned);
        let model = Some((info::id(model), effort));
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

    fn look_at_skills(&self) {
        self.look_at("/api/skill", |talk, skills| {
            talk.info.skills = info::skills(skills);
        });
    }

    fn look_at_commands(&self) {
        self.look_at("/api/command", |talk, commands| {
            talk.info.commands = info::commands(commands);
        });
    }

    fn look_at_servers(&self) {
        self.look_at("/api/mcp", |talk, servers| {
            talk.reader.servers = info::prefixes(servers);
            talk.info.mcp_servers = info::servers(servers);
        });
    }

    /// Look something up, and tell about it.
    fn look_at(&self, path: &'static str, learn: impl FnOnce(&mut Self, &Value) + Send + 'static) {
        let (http, folder) = (self.http.clone(), self.setup.workspace.clone());
        let look = async move { http.look(path, &folder).await };
        self.meanwhile(look, |talk, answer| talk.learn(answer, learn));
    }

    /// Which files with instructions a session has in mind.
    fn look_at_context(&self, session: &str) {
        let http = self.http.clone();
        let path = format!("/api/experimental/session/{session}/context/usage");
        self.meanwhile(async move { http.get(&path).await }, |talk, answer| {
            talk.learn(answer, |talk, usage| {
                talk.info.instructions = info::instructions(usage);
            });
        });
    }

    fn learn(
        &mut self,
        answer: Result<Value, Refusal>,
        learn: impl FnOnce(&mut Self, &Value) + Send + 'static,
    ) {
        if let Ok(answer) = answer {
            let before = self.info.clone();
            learn(self, &answer);
            if self.info != before {
                self.report(Step::Info(self.info.clone()));
            }
        }
    }

    /// Tell it something. If that doesn't matter anymore, nobody has to know.
    fn tell(&self, work: impl Future<Output = Result<Value, Refusal>> + Send + 'static) {
        self.in_order(work, |_, _| {});
    }

    /// Do something once all before that is done, and then this with what came out of it.
    fn in_order<T: Send + 'static>(
        &self,
        work: impl Future<Output = T> + Send + 'static,
        then: impl FnOnce(&mut Self, T) + Send + 'static,
    ) {
        let _ = self.errands.send(Box::pin(self.with(work, then)));
    }

    /// The same for something that nothing else has to wait for.
    fn meanwhile<T: Send + 'static>(
        &self,
        work: impl Future<Output = T> + Send + 'static,
        then: impl FnOnce(&mut Self, T) + Send + 'static,
    ) {
        tokio::spawn(self.with(work, then));
    }

    fn with<T: Send + 'static>(
        &self,
        work: impl Future<Output = T> + Send + 'static,
        then: impl FnOnce(&mut Self, T) + Send + 'static,
    ) -> impl Future<Output = ()> + Send + 'static {
        let (answers, server) = (self.answers.clone(), self.servers);
        async move {
            let found = work.await;
            let _ = answers.send(Box::new(move |talk| {
                if talk.servers == server {
                    then(talk, found);
                }
            }));
        }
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

/// Whether it asks a question. Everything else is about what it may do.
fn is_form(request: &Value) -> bool {
    request["fields"].is_array()
}

/// Where to answer something that it asks.
fn path(request: &Value, kind: &str) -> String {
    let (session, id) = (text(&request["sessionID"]), text(&request["id"]));
    format!("/api/session/{session}/{kind}/{id}")
}

/// An ID for what the user says, the way OpenCode makes them. They begin with the time.
fn message_id() -> String {
    let time = SystemTime::now().duration_since(UNIX_EPOCH);
    let time = time.unwrap_or_default();
    let time = time.as_millis() << 12 | u128::from(time.subsec_micros() % 1000);
    format!("msg_{:012x}{}", time & 0xffff_ffff_ffff, random_hex::<7>())
}

/// A model, the way OpenCode writes that.
fn apart(model: &str, effort: Option<&str>) -> Value {
    let (provider, id) = model.split_once('/').unwrap_or_default();
    let mut model = json!({ "providerID": provider, "id": id });
    if let Some(effort) = effort {
        model["variant"] = json!(effort);
    }
    model
}
