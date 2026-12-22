//! One conversation with a Working Agent. The agent keeps running between messages, as it would
//! in a terminal, and what it does becomes responses.

use std::{
    collections::{HashMap, VecDeque},
    mem,
    path::Path,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::Duration,
};

use anyhow::Result;
use serde::Serialize;
use serde_json::{Value, json};
use tokio::{
    sync::{
        mpsc::{UnboundedReceiver, UnboundedSender},
        oneshot, watch,
    },
    time::timeout,
};
use tracing::error;

use super::{
    agent::{
        About, Agent, Answer, Ask, Command, Info, Quota, Reply, Setup, Step, Task, TaskStatus,
        Wants,
    },
    live::{Live, Responses},
    request::{Input, Request},
    writer::Writer,
};
use crate::{
    objects::{Invalid, Metadata, Response, Status, Usage, new_id},
    store::Store,
};

/// How long an agent may have nothing to do before it's put to sleep. The next message wakes it
/// up, and it remembers everything.
const REST: Duration = Duration::from_secs(30 * 60);

/// How long a client may have to wait for what an agent has to find out first.
const PATIENCE: Duration = Duration::from_secs(20);

pub struct Session {
    pub conversation: String,
    agent: Arc<dyn Agent>,
    store: Arc<Store>,
    responses: Responses,
    state: Mutex<State>,
    /// Changes whenever the agent did something.
    changed: watch::Sender<()>,
}

#[derive(Default)]
struct State {
    /// The running agent. Without one, it's asleep.
    run: Option<Run>,
    /// How many times it was started.
    runs: u64,
    /// What it told about itself last.
    info: Info,
    quota: Quota,
    /// What it does in the background.
    background: Vec<Task>,
    /// The response that's being made.
    writer: Option<Writer>,
    /// What the user said since then, and the agent hasn't heard yet. Each has a response of its
    /// own. `None` if that has already begun.
    next: VecDeque<Option<Writer>>,
    /// It asked for permission, and can't go on without an answer.
    waiting: Option<Waiting>,
    /// It was told to stop, and hasn't yet.
    is_stopping: bool,
    /// Nobody asked for the response that's being made.
    is_alone: bool,
    /// The user wants something, and it hasn't heard that yet. What it does until then isn't for
    /// them.
    is_yielding: bool,
    /// The calls that weren't done then. If it only hears the user and goes on, so do they.
    left: Vec<Value>,
    /// The ID of the newest response.
    latest: Option<String>,
    /// The same for the newest one that a client asked for.
    latest_asked: Option<String>,
    /// Whether the client can let the user choose between answers.
    can_choose: bool,
}

struct Run {
    number: u64,
    setup: Setup,
    /// `None` once it was told to leave.
    commands: Option<UnboundedSender<Command>>,
}

struct Waiting {
    asks: Vec<Ask>,
    /// The calls that weren't done when it asked. The next response goes on with them.
    calls: Vec<Value>,
    /// What else it did since then. This belongs in the next response too.
    later: Vec<Step>,
}

/// How far an agent is, for someone who follows that and isn't a client.
#[derive(Clone, Debug, PartialEq)]
pub struct Standing {
    /// It's working on something.
    pub is_busy: bool,
    /// It can't go on before the user answers these.
    pub asks: Vec<Ask>,
    /// What it does in the background.
    pub background: Vec<Task>,
    /// The ID of the newest response.
    pub response: Option<String>,
}

/// What clients can see of a session.
#[derive(Serialize)]
struct View<'a> {
    name: &'a str,
    status: &'a str,
    /// The newest response.
    response: &'a Option<String>,
    background: &'a [Task],
    #[serde(flatten)]
    info: Option<&'a Info>,
    #[serde(skip_serializing_if = "Option::is_none")]
    quota: Option<&'a Quota>,
}

impl Session {
    pub fn new(
        conversation: &str,
        agent: Arc<dyn Agent>,
        store: Arc<Store>,
        responses: Responses,
    ) -> Arc<Self> {
        Arc::new(Self {
            conversation: conversation.into(),
            agent,
            store,
            responses,
            state: Mutex::default(),
            changed: watch::Sender::new(()),
        })
    }

    /// Whether a file has instructions that the agent always keeps in mind.
    pub fn follows(&self, file: &Path) -> bool {
        let state = self.lock();
        let mut instructions = state.info.instructions.iter();
        instructions.any(|one| Path::new(&one.path) == file)
    }

    /// `with_info` adds everything the agent told about itself.
    pub fn view(&self, with_info: bool) -> Value {
        let state = self.lock();
        let status = if state.writer.is_some() || state.is_stopping {
            "working"
        } else if state.waiting.is_some() {
            "waiting"
        } else if state.commands().is_some() {
            "idle"
        } else {
            "asleep"
        };
        json!(View {
            name: self.agent.about().id,
            status,
            response: &state.latest,
            background: &state.background,
            info: with_info.then_some(&state.info),
            quota: with_info.then_some(&state.quota),
        })
    }

    pub fn about(&self) -> &'static About {
        self.agent.about()
    }

    pub fn standing(&self) -> Standing {
        let state = self.lock();
        let asks = state.waiting.as_ref().map(|waiting| waiting.asks.clone());
        Standing {
            is_busy: state.writer.is_some() || state.is_stopping,
            asks: asks.unwrap_or_default(),
            background: state.background.clone(),
            response: state.latest.clone(),
        }
    }

    /// Wait until this is how far it is.
    pub async fn until_it_stands(&self, is_so: impl Fn(&Standing) -> bool) -> Standing {
        let mut changed = self.changed.subscribe();
        loop {
            let standing = self.standing();
            if is_so(&standing) {
                return standing;
            }
            let _ = changed.changed().await;
        }
    }

    /// Have the agent running, so that it's ready for a message.
    pub fn wake(self: &Arc<Self>, setup: Setup) -> Result<()> {
        self.run(&mut self.lock(), setup)
    }

    /// Ask the agent how much of the user's plan is used up, and keep the answer for the view.
    pub async fn ask_quota(self: &Arc<Self>, setup: Setup) -> Result<()> {
        let answer = self.ask(setup, Command::AskQuota)?;
        if let Ok(Ok(quota)) = timeout(PATIENCE, answer).await {
            self.lock().quota = quota;
        }
        Ok(())
    }

    /// The files that the agent changed since a message. Unless it's `only_look`, it also puts them
    /// back.
    pub async fn undo(
        self: &Arc<Self>,
        setup: Setup,
        message: &str,
        only_look: bool,
    ) -> Result<Vec<String>> {
        if !only_look {
            self.check_is_idle()?;
        }
        let message = message.to_owned();
        let answer = self.ask(setup, |reply| Command::Undo {
            message,
            only_look,
            reply,
        })?;
        let silence = || Err(format!("{} didn't answer.", self.agent.about().name));
        let files = timeout(PATIENCE, answer).await;
        let files = files.ok().and_then(Result::ok).unwrap_or_else(silence);
        Ok(files.map_err(|error| Invalid::new("item", error))?)
    }

    /// Answer a question on the side. The agent may be working on something else, and the
    /// conversation doesn't remember this, so it's never the newest response.
    pub fn ask_aside(
        self: &Arc<Self>,
        setup: Setup,
        question: String,
        before: Vec<(String, String)>,
    ) -> Result<Arc<Live>> {
        let answer = self.ask(setup, |reply| Command::AskAside {
            question,
            before,
            reply,
        })?;
        let (id, about) = (new_id("resp"), self.agent.about());
        let live = Live::new(&id, &self.conversation);
        let response = Response::new(&id, about.id, &self.conversation);
        let mut writer = Writer::new(response, live.clone());
        writer.publish();
        self.responses.add(live.clone());
        tokio::spawn(async move {
            let answer = answer.await;
            match answer.unwrap_or_else(|_| Err(format!("{} is gone.", about.name))) {
                Ok(delta) => {
                    let id = new_id("msg");
                    writer.write(Step::Text { id, delta });
                    writer.end(Status::Completed);
                }
                Err(error) => {
                    writer.response.error = Some(error);
                    writer.end(Status::Failed);
                }
            }
            writer.publish();
        });
        Ok(live)
    }

    /// Have the agent running, and ask it something.
    fn ask<T>(
        self: &Arc<Self>,
        setup: Setup,
        question: impl FnOnce(Reply<T>) -> Command,
    ) -> Result<oneshot::Receiver<T>> {
        let (reply, answer) = oneshot::channel();
        let mut state = self.lock();
        self.run(&mut state, setup)?;
        state.tell(question(reply));
        Ok(answer)
    }

    /// Stop one thing that the agent does, in the background or not. `false` if it doesn't do that,
    /// or if it can only stop everything.
    pub fn stop_task(&self, id: &str) -> bool {
        let state = self.lock();
        let is_there = state.is_in_background(id) || state.can_let_go(id);
        if is_there {
            state.tell(Command::StopTask(id.into()));
        }
        is_there
    }

    /// Let a call go on in the background, so that the agent doesn't wait for it any longer. `false`
    /// if that's not possible.
    pub fn let_go(&self, id: &str) -> bool {
        let state = self.lock();
        let is_waited_for = state.can_let_go(id);
        if is_waited_for {
            state.tell(Command::LetGo(id.into()));
        }
        is_waited_for || state.is_in_background(id)
    }

    pub fn is_idle(&self) -> bool {
        self.lock().is_idle()
    }

    /// Some things have to wait until the agent has nothing to do.
    pub fn check_is_idle(&self) -> Result<(), Invalid> {
        match self.is_idle() {
            true => Ok(()),
            false => Err(self.is_busy()),
        }
    }

    /// Some changes only count once the agent starts again, and that would end what it does in the
    /// background.
    pub fn check_change(&self, setup: &Setup) -> Result<(), Invalid> {
        let needs_restart = self.lock().needs_restart(setup);
        if needs_restart {
            self.check_is_done_behind()?;
        }
        Ok(())
    }

    /// Whether nothing is left in the background that would end with this run of the agent.
    pub fn check_is_done_behind(&self) -> Result<(), Invalid> {
        let state = self.lock();
        let tasks: Vec<_> = state.behind().map(|task| &*task.description).collect();
        if tasks.is_empty() {
            return Ok(());
        }
        let message = format!(
            "This would end what {} still does in the background: {}. Wait until that's done, or \
             stop it first.",
            self.agent.about().name,
            tasks.join(", ")
        );
        Err(Invalid::new("conversation", message).with_code("background_in_progress"))
    }

    fn is_busy(&self) -> Invalid {
        let message = format!(
            "{} is still working in this conversation.",
            self.agent.about().name
        );
        Invalid::new("conversation", message).with_code("conversation_locked")
    }

    /// Tell the agent what the user said. What it does then is the response. If it's still working on
    /// something else, it may hear that right there. Then this response goes on from there.
    pub fn respond(
        self: &Arc<Self>,
        request: &Request,
        input: Input,
        setup: Setup,
    ) -> Result<Arc<Live>> {
        if self.is_idle() {
            self.check_change(&setup)?; // This could have begun after the change.
        }
        let mut state = self.lock();
        let state = &mut *state;
        let name = self.agent.about().name;
        let is_working = state.writer.is_some();
        let makes_room = state.is_alone && self.agent.yields();
        let hears = matches!(&input, Input::Message(message) if self.agent.hears(message));
        if state.is_stopping || is_working && !makes_room && !hears {
            return Err(self.is_busy().into());
        }
        // What it does by itself in between is nothing a client has to know about.
        let known = [&state.latest, &state.latest_asked, &state.current()];
        if request.previous.is_some() && !known.contains(&&request.previous) {
            let message = "A conversation can only go on from its newest response.";
            return Err(Invalid::new("previous_response_id", message).into());
        }
        let commands = match (&state.waiting, input) {
            (Some(waiting), input) => waiting.answer(input)?,
            (None, Input::Message(message)) => vec![Command::Say(message)],
            (None, Input::Answers(_)) => {
                let message = format!("{name} isn't waiting for an answer.");
                return Err(Invalid::new("input", message).into());
            }
        };
        self.run(state, setup)?;
        state.can_choose = request.can_choose;
        let (writer, live) = self.open(state, Some(request));
        if is_working && !makes_room {
            state.next.push_back(Some(writer));
        } else {
            if let Some(writer) = &state.writer {
                state.left = writer.open_calls();
                state.end(Status::Cancelled);
                state.is_yielding = true;
            }
            state.writer = Some(writer);
            state.is_alone = false;
        }
        if let Some(waiting) = state.waiting.take() {
            self.go_on(state, waiting, &commands);
        }
        for command in commands {
            state.tell(command);
        }
        self.changed.send_replace(());
        Ok(live)
    }

    /// Tell the agent to stop working on this response, if it still is, and on all that the user
    /// said since then. It keeps running.
    pub fn stop(&self, response: &str) {
        let mut state = self.lock();
        let mut open = state.writer.iter().chain(state.next.iter().flatten());
        let is_open = open.any(|writer| writer.response.id == response)
            || state.latest.as_deref() == Some(response);
        if is_open && !state.is_idle() && !state.is_stopping {
            state.is_stopping = true;
            state.waiting = None;
            state.tell(Command::Stop);
        }
    }

    /// The same, because whoever asked for it is gone. If the user said more since then, that still
    /// counts.
    pub fn leave(&self, response: &str) {
        let is_newest = self.lock().latest.as_deref() == Some(response);
        if is_newest {
            self.stop(response);
        }
    }

    pub async fn stopped(&self) {
        self.until(|state| !state.is_stopping).await;
    }

    /// Send the agent away, and wait until it's gone.
    pub async fn close(&self) {
        self.lock().send_away();
        self.until(|state| state.run.is_none()).await;
    }

    async fn until(&self, is_so: impl Fn(&State) -> bool) {
        let mut changed = self.changed.subscribe();
        while !is_so(&self.lock()) {
            let _ = changed.changed().await;
        }
    }

    /// Start the agent if it isn't running. If it is, but with another setup, change that. If it
    /// has to start again for that, wait until it's idle, and has nothing left in the background.
    fn run(self: &Arc<Self>, state: &mut State, setup: Setup) -> Result<()> {
        if let Some(Run {
            setup: current,
            commands: Some(commands),
            ..
        }) = &mut state.run
            && !current.needs_restart(&setup)
        {
            if current.permissions != setup.permissions {
                current.permissions = setup.permissions;
                let _ = commands.send(Command::SetPermissions(setup.permissions));
            }
            if current.model != setup.model {
                current.model.clone_from(&setup.model);
                let _ = commands.send(Command::SetModel(setup.model));
            }
            if current.effort != setup.effort {
                current.effort.clone_from(&setup.effort);
                let _ = commands.send(Command::SetEffort(setup.effort));
            }
            if current.folders != setup.folders {
                current.folders.clone_from(&setup.folders);
                let _ = commands.send(Command::SetFolders(setup.folders));
            }
            return Ok(());
        }
        if state.commands().is_some() && (!state.is_idle() || state.behind().next().is_some()) {
            return Ok(());
        }
        let running = self.agent.start(setup.clone())?;
        state.runs += 1;
        state.is_yielding = false;
        state.background.clear();
        // If there was another run, this sends it away.
        state.run = Some(Run {
            number: state.runs,
            setup,
            commands: Some(running.commands),
        });
        tokio::spawn(self.clone().listen(state.runs, running.steps));
        Ok(())
    }

    /// Listen to one run of the agent until it's gone, or another took its place.
    async fn listen(self: Arc<Self>, number: u64, mut steps: UnboundedReceiver<Step>) {
        loop {
            let heard = timeout(REST, steps.recv()).await;
            let mut state = self.lock();
            if state.run.as_ref().is_none_or(|run| run.number != number) {
                return;
            }
            let is_gone = matches!(heard, Ok(None));
            match heard {
                Ok(Some(step)) => self.take(&mut state, step),
                Ok(None) => self.gone(&mut state),
                Err(_quiet) if state.is_idle() && state.background.is_empty() => {
                    state.send_away();
                }
                Err(_quiet) => {}
            }
            drop(state);
            self.changed.send_replace(());
            if is_gone {
                return;
            }
        }
    }

    /// The agent did something.
    fn take(&self, state: &mut State, step: Step) {
        if state.is_yielding && step.is_work() {
            // This is still from before, until it hears what the user wants.
            let has_heard = matches!(step, Step::Heard(_));
            if !has_heard && step != Step::Began {
                return;
            }
            state.is_yielding = false;
            let left = mem::take(&mut state.left);
            if has_heard {
                return state.take_over(left);
            }
        }
        match step {
            Step::Session(id) => self.keep_session(state, id),
            Step::Title(title) => self.note(|metadata| metadata.set("title", title)),
            Step::Permissions(permissions) => {
                if let Some(run) = &mut state.run {
                    run.setup.permissions = permissions;
                }
                self.note(|metadata| metadata.set("permissions", Some(permissions.id())));
            }
            Step::Info(info) => state.info = info,
            Step::Limits(limits) => state.quota.update(limits),
            Step::Background(tasks) => state.background = tasks,
            Step::Stopped => state.is_stopping = false,
            Step::Withdrawn => {
                if let Some(waiting) = state.waiting.take() {
                    self.begin(state);
                    self.go_on(state, waiting, &[]);
                }
            }
            step if let Some(waiting) = &mut state.waiting => waiting.later.push(step),
            Step::Woke if state.writer.is_some() => state.is_yielding = true,
            Step::Began | Step::Woke => {
                if state.writer.is_none() && !state.is_stopping {
                    self.begin(state);
                }
            }
            Step::Ask(mut asks) => {
                if !state.can_choose {
                    let questions = asks.extract_if(.., |ask| ask.wants == Wants::Choice);
                    for Ask { id: ask, .. } in questions {
                        let answer = Answer::Unseen;
                        state.tell(Command::Answer { ask, answer });
                    }
                }
                if asks.is_empty() {
                    return;
                }
                if state.writer.is_none() {
                    self.begin(state);
                }
                // It didn't hear yet what the user said since then. But what they look at now is
                // the newest response, so that one has to ask.
                for place in 0..state.next.len() {
                    if let Some(next) = state.next[place].take() {
                        state.steer(next);
                    }
                }
                if let Some(mut writer) = state.writer.take() {
                    let calls = writer.end_with_asks(&asks);
                    writer.publish();
                    let later = Vec::new();
                    state.waiting = Some(Waiting { asks, calls, later });
                }
            }
            Step::Heard(usage) => {
                state.count(&usage);
                if let Some(Some(next)) = state.next.pop_front() {
                    state.steer(next);
                }
            }
            Step::Finished(usage) => {
                state.count(&usage);
                state.end(Status::Completed);
            }
            Step::Failed(error) => state.fail(error),
            Step::Lost => {
                self.keep_session(state, None);
                // It's about to leave, so the next message needs another run.
                if let Some(run) = &mut state.run {
                    run.commands = None;
                }
                let name = self.agent.about().name;
                state.fail(format!(
                    "{name} no longer has this conversation. Send the message again to start over."
                ));
            }
            step => {
                if let Some(writer) = &mut state.writer {
                    writer.write(step);
                    writer.publish();
                }
            }
        }
    }

    fn gone(&self, state: &mut State) {
        loop {
            state.fail(format!("{} is gone.", self.agent.about().name));
            if state.writer.is_none() {
                break;
            }
        }
        state.run = None;
        state.waiting = None;
        state.background.clear();
    }

    /// Begin a response to something that the agent does by itself.
    fn begin(&self, state: &mut State) {
        let (writer, _) = self.open(state, None);
        state.writer = Some(writer);
        state.is_alone = true;
    }

    /// Make a new response, either to a request, or to something the agent does by itself.
    fn open(&self, state: &mut State, request: Option<&Request>) -> (Writer, Arc<Live>) {
        let id = new_id("resp");
        let live = Live::new(&id, &self.conversation);
        let mut response = Response::new(&id, self.agent.about().id, &self.conversation);
        response.background = request.is_none_or(|request| request.background);
        if let Some(request) = request {
            response.metadata = request.metadata.clone();
            state.latest_asked = Some(id.clone());
        }
        response.previous = state.latest.replace(id);
        let mut writer = Writer::new(response, live.clone());
        writer.publish();
        self.responses.add(live.clone());
        (writer, live)
    }

    /// The agent got its answers. Take up what had to wait for them.
    fn go_on(&self, state: &mut State, waiting: Waiting, answers: &[Command]) {
        // The ID of the request for each call, and what came back.
        let mut asks = HashMap::new();
        for answer in answers {
            if let Command::Answer { ask, answer } = answer {
                let asked = waiting.asks.iter().find(|asked| asked.id == *ask);
                asks.extend(asked.map(|asked| (asked.call.as_str(), (ask, answer))));
            }
        }
        if let Some(writer) = &mut state.writer {
            for mut call in waiting.calls {
                match asks.get(call["id"].as_str().unwrap_or_default()) {
                    Some((_, Answer::No(_) | Answer::Unseen)) => continue,
                    Some((ask, Answer::Yes | Answer::Always)) => {
                        call["approval_request_id"] = json!(ask);
                    }
                    Some((_, Answer::Chose(_))) | None => {}
                }
                writer.continue_call(call);
            }
            writer.publish();
        }
        for step in waiting.later {
            self.take(state, step);
        }
    }

    /// Remember the agent's own ID for the conversation, to go on there after a restart.
    fn keep_session(&self, state: &mut State, session: Option<String>) {
        let Some(run) = &mut state.run else { return };
        if run.setup.session == session {
            return;
        }
        run.setup.session.clone_from(&session);
        run.setup.fork = false;
        run.setup.rewind = None;
        self.note(|metadata| {
            metadata.set("session", session);
            metadata.set("fork", None::<String>);
            metadata.set("rewind", None::<String>);
        });
    }

    /// Change what's written on the conversation.
    fn note(&self, change: impl FnOnce(&mut Metadata)) {
        if let Err(error) = self.store.change_metadata(&self.conversation, change) {
            error!("can't change {}: {error:#}", self.conversation);
        }
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

impl State {
    /// Whether the agent runs, and can't change to this without starting again.
    fn needs_restart(&self, setup: &Setup) -> bool {
        let mut runs = self.run.iter().filter(|run| run.commands.is_some());
        runs.any(|run| run.setup.needs_restart(setup))
    }

    /// What goes on in the background. What's only planned isn't a part of that.
    fn behind(&self) -> impl Iterator<Item = &Task> {
        let tasks = self.background.iter();
        tasks.filter(|task| task.status != TaskStatus::Scheduled)
    }

    fn is_in_background(&self, id: &str) -> bool {
        self.background.iter().any(|task| task.id == id)
    }

    /// Whether this is a call that isn't done, and that the user can stop or let go by itself.
    fn can_let_go(&self, id: &str) -> bool {
        let open = self.writer.iter().flat_map(Writer::open_calls);
        let waiting = self.waiting.iter().flat_map(|waiting| &waiting.calls);
        open.chain(waiting.cloned())
            .any(|call| call["id"] == id && call["action"]["started_at"].is_i64())
    }

    fn is_idle(&self) -> bool {
        self.writer.is_none() && self.waiting.is_none() && !self.is_stopping
    }

    fn commands(&self) -> Option<&UnboundedSender<Command>> {
        self.run.as_ref()?.commands.as_ref()
    }

    fn tell(&self, command: Command) {
        if let Some(commands) = self.commands() {
            let _ = commands.send(command);
        }
    }

    /// What it was doing counts as stopped by the user.
    fn send_away(&mut self) {
        let is_idle = self.is_idle();
        if let Some(run) = &mut self.run {
            run.commands = None;
            self.is_stopping = !is_idle;
        }
    }

    fn fail(&mut self, error: String) {
        if self.is_stopping {
            return self.end(Status::Cancelled);
        }
        if let Some(writer) = &mut self.writer {
            writer.response.error = Some(error);
        }
        self.end(Status::Failed);
    }

    /// This response is over. If the user said more since it began, the agent answers that now,
    /// unless it was told to stop.
    fn end(&mut self, status: Status) {
        if let Some(mut writer) = self.writer.take() {
            writer.end(status);
            writer.publish();
        }
        let mut next = mem::take(&mut self.next).into_iter().flatten();
        if mem::take(&mut self.is_stopping) {
            for mut writer in next {
                writer.end(Status::Cancelled);
                writer.publish();
            }
        } else if let Some(first) = next.next() {
            self.writer = Some(first);
            self.is_alone = false;
            self.next = next.map(Some).collect();
        }
    }

    /// The user said more before this response was done. From here on, the next one goes on, also
    /// with the calls that aren't done.
    fn steer(&mut self, next: Writer) {
        if let Some(mut writer) = self.writer.take() {
            let calls = writer.open_calls();
            writer.end(Status::Steered);
            writer.publish();
            self.writer = Some(next);
            self.take_over(calls);
        } else {
            self.writer = Some(next);
        }
        self.is_alone = false;
    }

    /// Go on with calls of the response before. Only a part of one is nothing to go on with.
    fn take_over(&mut self, calls: Vec<Value>) {
        if let Some(writer) = &mut self.writer {
            for call in calls.into_iter().filter(|call| call["arguments"] != "") {
                writer.continue_call(call);
            }
            writer.publish();
        }
    }

    fn count(&mut self, usage: &Usage) {
        if let Some(writer) = &mut self.writer {
            let all = writer.response.usage.get_or_insert_default();
            all.add(usage);
        }
    }

    /// The ID of the response that's being made.
    fn current(&self) -> Option<String> {
        Some(self.writer.as_ref()?.response.id.clone())
    }
}

impl Waiting {
    /// What to tell the agent. A message instead of answers means no. If it asked for more than one
    /// thing, it hears that only once.
    fn answer(&self, input: Input) -> Result<Vec<Command>, Invalid> {
        let replies = match input {
            Input::Answers(replies) => replies,
            Input::Message(message) => {
                let no = |(n, ask): (usize, &Ask)| Command::Answer {
                    ask: ask.id.clone(),
                    answer: Answer::No((n + 1 == self.asks.len()).then(|| message.text.clone())),
                };
                let mut commands: Vec<_> = self.asks.iter().enumerate().map(no).collect();
                // There's no room for a picture in a "no".
                if !message.attachments.is_empty() {
                    commands.push(Command::Say(message));
                }
                return Ok(commands);
            }
        };
        let answer = |ask: &Ask| {
            let mut replies = replies.iter().filter(|reply| reply.to == ask.id);
            let reply = replies.next().filter(|_| replies.next().is_none())?;
            Some(Command::Answer {
                ask: ask.id.clone(),
                answer: reply.answer(ask)?,
            })
        };
        let commands: Option<Vec<_>> = self.asks.iter().map(answer).collect();
        match commands {
            Some(commands) if commands.len() == replies.len() => Ok(commands),
            _ => {
                let ids: Vec<_> = self.asks.iter().map(|ask| ask.id.as_str()).collect();
                let message = format!("Answer each of these once: {}.", ids.join(", "));
                Err(Invalid::new("input", message))
            }
        }
    }
}
