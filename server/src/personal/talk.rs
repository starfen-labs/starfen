//! A conversation with the agent. One of them is its home. It's always open, and there the agent
//! also wakes up by itself.

use std::{
    collections::HashSet,
    future::pending,
    sync::{Arc, Mutex},
    time::Duration,
};

use serde_json::json;
use tokio::{
    sync::{
        Notify,
        mpsc::{UnboundedReceiver, UnboundedSender},
    },
    task::JoinHandle,
    time::sleep,
};
use tracing::{error, warn};

use super::{
    Personal, Wanted,
    context::{Window, now},
    history,
    jobs::Jobs,
    providers::Trouble,
    summary::{self, Cut, Reason},
    turn::{self, Turn, Why, aside, lock},
};
use crate::{
    objects::{Item, Usage, new_id},
    working::agent::{Command, Compacted, Function, Message, Quota, Setup, Step, Task, TaskStatus},
};

/// How long it waits for an answer before something else is more important.
const PATIENCE: Duration = Duration::from_secs(5 * 60);

/// If a model can't be reached, it tries again after this many seconds, then after twice as long,
/// and so on, up to the second number.
const AGAIN: (i64, i64) = (10 * 60, 6 * 60 * 60);

/// The ID of the task that's always there, next to what it planned.
const LOOK_AROUND: &str = "look-around";

struct Talk {
    agent: Arc<Personal>,
    conversation: String,
    is_home: bool,
    report: UnboundedSender<Step>,
    wanted: Wanted,
    window: Arc<Mutex<Window>>,
    /// What the client that asked last does itself. A turn that's on sees it change.
    functions: Arc<Mutex<Vec<Function>>>,
    work: Option<Work>,
    /// What goes on in the background for this conversation. It ends with the conversation.
    jobs: Arc<Jobs>,
    /// There was news about that, but the agent couldn't do anything about it yet. `true` is for
    /// what it began while the user wasn't there.
    owes: HashSet<bool>,
    /// When to sum up because the user left, and from when on it's too late. It's empty if there's
    /// nothing to wait for.
    leaves: Option<(i64, i64)>,
    /// How many times in a row it woke up for nothing, and when to try again.
    failures: u32,
    not_before: i64,
    title: Option<String>,
}

/// The turn it's in.
struct Work {
    turn: Arc<Turn>,
    task: JoinHandle<Result<Usage, Trouble>>,
    stop: Arc<Notify>,
    /// What comes after the turn, if that sums up the conversation.
    then: Option<Then>,
}

struct Then {
    cut: Cut,
    /// The ID that clients already know the summary by. Without one, nobody has to wait for it.
    shown: Option<String>,
    /// What the user said. There has to be room for it first.
    next: Option<Message>,
    /// What else they said since then.
    later: Vec<Message>,
}

/// The first word of a message, and the rest.
fn split(text: &str) -> (&str, &str) {
    let text = text.trim();
    let (first, rest) = text.split_once(char::is_whitespace).unwrap_or((text, ""));
    (first, rest.trim())
}

/// Whether this is for Starfen, and not for a model.
pub fn is_command(text: &str) -> bool {
    matches!(split(text).0, "/clear" | "/compact")
}

/// This runs for as long as the conversation is open.
pub async fn talk(
    agent: Arc<Personal>,
    setup: Setup,
    mut commands: UnboundedReceiver<Command>,
    report: UnboundedSender<Step>,
) {
    let mut changes = agent.changes();
    let mut talk = Talk {
        is_home: agent.is_home(&setup.conversation),
        agent,
        conversation: setup.conversation,
        report,
        wanted: (setup.model, setup.effort),
        window: Arc::default(),
        functions: Arc::default(),
        work: None,
        jobs: Arc::default(),
        owes: HashSet::new(),
        leaves: None,
        failures: 0,
        not_before: 0,
        title: setup.title,
    };
    talk.settle(setup.rewind.as_deref());
    let mut jobs = talk.jobs.changes();
    loop {
        let wait = talk.wait();
        tokio::select! {
            command = commands.recv() => match command {
                Some(command) => talk.hear(command).await,
                None => break,
            },
            result = turn_ends(&mut talk.work) => {
                if let Some(work) = talk.work.take() {
                    talk.finish(work, result);
                }
            }
            () = sleep(wait) => {}
            _ = changes.changed() => talk.tell_about_itself(),
            _ = jobs.changed() => {
                talk.take_news();
                talk.tell_tasks();
            }
        }
        talk.look_at_the_clock();
    }
    talk.leave().await;
}

async fn turn_ends(work: &mut Option<Work>) -> Result<Usage, Trouble> {
    let Some(work) = work else {
        return pending().await;
    };
    let result = (&mut work.task).await;
    result.unwrap_or_else(|_| Err(Trouble::Over("Something went wrong on the server.".into())))
}

impl Talk {
    /// Get ready. If the user went back, forget what came after that.
    fn settle(&mut self, rewind: Option<&str>) {
        if let Some(message) = rewind {
            if let Err(error) = self.agent.store.delete_from(&self.conversation, message) {
                error!("can't go back in {}: {error:#}", self.conversation);
            }
            self.tell(Step::Session(None));
        }
        if let Err(error) = self.look_for_lost_jobs() {
            error!("can't look at {}: {error:#}", self.conversation);
        }
        self.tell(Step::Session(Some(self.conversation.clone())));
        self.tell_about_itself();
        self.take_up();
    }

    /// If the user hadn't answered something when Starfen ended, it asks that again, and goes on from
    /// there.
    fn take_up(&mut self) {
        match self.agent.open_question(&self.conversation) {
            Ok(Some(question)) => {
                let turn = self.turn(question.why()).after(question);
                self.work = Some(self.start(turn, None));
            }
            Ok(None) => {}
            Err(error) => error!("can't look for what it asked: {error:#}"),
        }
    }

    /// Jobs end with Starfen. If that cut some off, the agent should know.
    fn look_for_lost_jobs(&self) -> anyhow::Result<()> {
        let items = self.agent.items(&self.conversation, turn::MOST)?;
        let lost = turn::lost_jobs(&self.agent, &items);
        self.agent.store.add_items(&self.conversation, &lost)
    }

    fn tell_about_itself(&mut self) {
        let tokens = lock(&self.window).tokens;
        self.tell(Step::Info(self.agent.info(&self.wanted, tokens)));
        self.tell_tasks();
        if self.is_home
            && let Some(name) = self.agent.files.name()
            && self.title.as_ref() != Some(&name)
        {
            self.title = Some(name.clone());
            self.tell(Step::Title(Some(name)));
        }
    }

    /// What runs in the background, and what it planned.
    fn tell_tasks(&self) {
        let mut tasks = self.jobs.tasks();
        let settings = self.agent.settings().unwrap_or_default();
        if self.is_home && settings.has("automation") {
            let planned = |id, description| Task {
                status: TaskStatus::Scheduled,
                ..Task::new(id, description)
            };
            let plans = self.agent.plans().unwrap_or_default();
            let plans = plans.automations.into_iter().filter(|one| one.on);
            tasks.extend(plans.map(|one| {
                let description = format!("{}: {}", one.title, one.when.say());
                planned(one.id, description)
            }));
            if settings.looks_around {
                let longest = super::clock::span(settings.wake.max);
                let description = format!("A look around, after {longest} of quiet");
                tasks.push(planned(LOOK_AROUND.into(), description));
            }
        }
        self.tell(Step::Background(tasks));
    }

    async fn hear(&mut self, command: Command) {
        match command {
            Command::Say(message) => {
                if self.pass_on(&message) {
                    return;
                }
                self.make_room().await;
                match split(&message.text) {
                    ("/clear", _) => self.start_over(),
                    ("/compact", wish) => {
                        if !self.sum_up(Reason::Asked, wish.into(), None) {
                            self.tell(Step::Failed("There's nothing to sum up yet.".into()));
                        }
                    }
                    _ => self.answer(message),
                }
            }
            Command::Offer(functions) => *lock(&self.functions) = functions,
            Command::Answer { ask, answer } => {
                if let Some(work) = &self.work {
                    work.turn.answer(&ask, answer);
                }
            }
            Command::SetModel(model) => {
                self.wanted.0 = model;
                self.tell_about_itself();
            }
            Command::SetEffort(effort) => {
                self.wanted.1 = effort;
                self.tell_about_itself();
            }
            Command::AskQuota(reply) => {
                let _ = reply.send(Quota::default());
            }
            Command::AskAside {
                question,
                before,
                reply,
            } => {
                let (agent, conversation) = (self.agent.clone(), self.conversation.clone());
                let wanted = self.wanted.clone();
                tokio::spawn(async move {
                    let answer = aside(&agent, &conversation, wanted, question, before).await;
                    let _ = reply.send(answer.map_err(|trouble| trouble.to_string()));
                });
            }
            // It only changes its own files, and those are what it remembers.
            Command::Undo { reply, .. } => {
                let _ = reply.send(Ok(Vec::new()));
            }
            // Its commands tell what they wrote in the conversation.
            Command::AskOutput { .. } => {}
            Command::StopTask(id) if self.jobs.change(&id, |now| now.is_unwanted = true) => {}
            Command::LetGo(id) => {
                self.jobs.change(&id, |now| now.is_background = true);
            }
            Command::StopTask(id) => {
                let patch = match &*id {
                    LOOK_AROUND => json!({ "settings": { "looks_around": false } }),
                    _ => json!({ "automations": { id: { "on": false } } }),
                };
                if let Err(error) = self.agent.change(patch) {
                    error!("can't stop a task: {error:#}");
                }
            }
            Command::Stop => match &self.work {
                Some(work) => work.stop.notify_one(),
                None => self.tell(Step::Stopped),
            },
            // Its scopes say what it may do, it has only one folder, and no list of its sessions.
            Command::SetPermissions(_) | Command::SetFolders(_) | Command::SetTitle(_) => {}
        }
    }

    /// If it's working on something for the user, they can say more right there. Returns `false` if
    /// it isn't.
    fn pass_on(&mut self, message: &Message) -> bool {
        if is_command(&message.text) {
            return false;
        }
        match &mut self.work {
            // They're waiting for the summary. This comes right after it.
            Some(Work {
                then: Some(then), ..
            }) if then.shown.is_some() => {
                then.later.push(message.clone());
                true
            }
            Some(work) => work.turn.say(message),
            None => false,
        }
    }

    /// Begin with what the user said. If there's no room for it, it sums up first.
    fn answer(&mut self, message: Message) {
        let reason = Reason::Over(turn::size(&message));
        if !self.sum_up(reason, String::new(), Some(message.clone())) {
            self.begin(Why::Said(message));
        }
    }

    /// Take up what the user said while it was at something else. If they stopped that, it's only
    /// written down.
    fn catch_up(&mut self, said: Vec<Message>, was_stopped: bool) {
        if was_stopped {
            let items: Vec<_> = said.iter().map(turn::said).map(Item::stored).collect();
            if let Err(error) = self.agent.store.add_items(&self.conversation, &items) {
                error!("can't keep what the user said: {error:#}");
            }
            return;
        }
        for message in said {
            if !self.pass_on(&message) {
                self.answer(message);
            }
        }
    }

    /// The user comes first. What it was doing by itself is still due after that.
    async fn make_room(&mut self) {
        while self.work.is_some() {
            if let Some(work) = &self.work {
                work.stop.notify_one();
            }
            let result = turn_ends(&mut self.work).await;
            let Some(work) = self.work.take() else { return };
            let was_stopped = matches!(result, Err(Trouble::Stopped));
            if was_stopped && work.turn.is_alone() && !work.turn.has_told() {
                self.put_off(&work.turn);
            } else {
                self.finish(work, result);
            }
        }
    }

    /// Starfen ends. What the user hasn't answered stays, so that it can ask that again.
    async fn leave(&mut self) {
        let asks = |work: &mut Work| work.turn.has_question();
        if let Some(work) = self.work.take_if(asks) {
            work.stop.notify_one();
            let _ = work.task.await;
            work.turn.end_work();
        }
        self.make_room().await;
    }

    /// Nothing came of this turn, so it comes again later.
    fn put_off(&mut self, turn: &Turn) {
        turn.drop_question();
        turn.end_work();
        if turn.comes_again() {
            turn.forget();
        } else {
            self.owes.insert(turn.is_alone());
        }
    }

    fn begin(&mut self, why: Why) {
        self.work = Some(self.start(self.turn(why), None));
    }

    fn turn(&self, why: Why) -> Turn {
        // Nothing that it does by itself changes what it has in mind of the talk.
        let window = match why.is_alone() {
            true => Arc::default(),
            false => self.window.clone(),
        };
        let turn = Turn::new(
            self.agent.clone(),
            &self.conversation,
            why,
            self.wanted.clone(),
            window,
            self.jobs.clone(),
            self.report.clone(),
        );
        turn.offered(self.functions.clone())
    }

    fn start(&self, turn: Turn, then: Option<Then>) -> Work {
        let (turn, stop) = (Arc::new(turn), Arc::new(Notify::new()));
        let task = tokio::spawn({
            let (turn, stop) = (turn.clone(), stop.clone());
            async move {
                tokio::select! {
                    biased; // Whatever happens, what the user said is written down first.
                    result = turn.run() => result,
                    () = stop.notified() => Err(Trouble::Stopped),
                }
            }
        });
        Work {
            turn,
            task,
            stop,
            then,
        }
    }

    fn finish(&mut self, work: Work, result: Result<Usage, Trouble>) {
        let turn = work.turn;
        if let Some(then) = work.then {
            return self.go_on(&turn, then, result);
        }
        turn.drop_question();
        turn.keep_draft();
        let now = now();
        let is_done = matches!(result, Ok(_) | Err(Trouble::Stopped)) || turn.has_told();
        if turn.is_by_itself() && !is_done {
            self.put_off(&turn);
            let pause = AGAIN.0 << self.failures.min(8);
            self.not_before = now + pause.min(AGAIN.1);
            self.failures += 1;
        } else {
            turn.end_work();
            if is_done && !matches!(turn.why, Why::Due(_)) {
                self.owes.remove(&turn.is_alone());
            }
            self.failures = 0;
            let changed = self.agent.change_plans(|plans| match &turn.why {
                Why::Due(due) => plans.done(due, now),
                Why::News { alone: true } => plans.woke_at = now,
                _ => (plans.woke_at, plans.spoke_at) = (now, now),
            });
            if let Err(error) = changed {
                error!("can't keep the plans: {error:#}");
            }
        }
        if !turn.is_alone() {
            let choice = self.agent.choose(&Why::Met, &self.wanted).ok();
            let provider = choice.map(|choice| choice.line.entry().provider.clone());
            let memory = self
                .agent
                .providers
                .remembers(&provider.unwrap_or_default());
            self.leaves = Some(summary::after(now, memory));
        }
        let went_well = result.is_ok();
        let was_stopped = matches!(result, Err(Trouble::Stopped));
        self.tell(match result {
            Ok(usage) => Step::Finished(usage),
            Err(trouble) => {
                if trouble != Trouble::Stopped {
                    warn!("the Personal Agent couldn't go on: {trouble}");
                }
                Step::Failed(trouble.to_string())
            }
        });
        self.tell_about_itself();
        if went_well && let Some(words) = turn.has_reported() {
            self.agent.notify(&words);
        }
        let said = turn.inbox.said();
        if !said.is_empty() {
            self.catch_up(said, was_stopped);
        } else if went_well {
            self.sum_up(Reason::Nearly, String::new(), None);
        }
    }

    /// Sum up the older part of the conversation. `false` if that isn't worth it. The user sees it
    /// at once if they asked for it, or if `next` has to wait for it.
    fn sum_up(&mut self, reason: Reason, wish: String, next: Option<Message>) -> bool {
        let cut = match self.agent.cut(&self.conversation, &self.wanted, reason) {
            Ok(Some(cut)) => cut,
            Ok(None) => return false,
            Err(error) => {
                error!("can't look at {}: {error:#}", self.conversation);
                return false;
            }
        };
        let shown = (reason == Reason::Asked || next.is_some()).then(|| new_id("cmp"));
        if let Some(id) = &shown {
            self.tell(Step::Began);
            self.tell(Step::Compacting { id: id.clone() });
        }
        let then = Then {
            cut,
            shown,
            next,
            later: Vec::new(),
        };
        self.work = Some(self.start(self.turn(Why::SumUp(wish)), Some(then)));
        true
    }

    /// The summary is there, or it didn't work. Then everything stays as it was.
    fn go_on(&mut self, turn: &Turn, then: Then, result: Result<Usage, Trouble>) {
        let before = lock(&self.window).tokens;
        let wrote = result
            .as_ref()
            .map_or(0, |usage| usage.output.saturating_sub(usage.reasoning));
        let after = (before as f64 * then.cut.share) as u64 + wrote;
        let is_shown = then.shown.is_some();
        let id = then.shown.unwrap_or_else(|| new_id("cmp"));
        let summary = result.as_ref().ok().and_then(|_| turn.last_words());
        let kept = summary.and_then(|summary| {
            let keeps = then.cut.keeps.as_deref();
            let item = summary::item(&id, &summary, keeps, (before, after));
            let items = [Item::stored(item)];
            match self.agent.store.add_items(&self.conversation, &items) {
                Ok(()) => Some(Compacted {
                    before,
                    after,
                    summary,
                }),
                Err(error) => {
                    error!("can't keep a summary: {error:#}");
                    None
                }
            }
        });
        if kept.is_some() {
            let mut window = lock(&self.window);
            *window = Window::default();
            window.tokens = after;
        }
        if let Err(trouble) = &result
            && *trouble != Trouble::Stopped
        {
            warn!("the Personal Agent couldn't sum up: {trouble}");
        }
        if !is_shown {
            if kept.is_none() {
                return; // The user doesn't know that it tried.
            }
            self.tell(Step::Woke);
            self.tell(Step::Compacting { id: id.clone() });
        }
        self.tell(Step::Compacted { id, result: kept });
        let was_stopped = matches!(result, Err(Trouble::Stopped));
        if let Some(message) = then.next {
            self.begin(Why::Said(message));
            self.catch_up(then.later, false);
            if let Some(work) = self.work.as_ref().filter(|_| was_stopped) {
                work.stop.notify_one();
            }
            return;
        }
        self.tell(match result {
            Ok(usage) => Step::Finished(usage),
            Err(trouble) => Step::Failed(trouble.to_string()),
        });
        self.tell_about_itself();
        self.catch_up(then.later, was_stopped);
    }

    /// Writes down news from the background, if the agent wouldn't hear it otherwise. It has to do
    /// something about that, unless the user knows already.
    fn take_news(&mut self) {
        if self.work.is_some() {
            return;
        }
        for alone in [false, true] {
            if self.jobs.wakes(alone) {
                self.owes.insert(alone);
            }
            let news = self.jobs.news(alone);
            let notes: Vec<_> = news.iter().filter_map(turn::as_note).collect();
            let notes: Vec<_> = notes.into_iter().map(Item::stored).collect();
            if let Err(error) = self.agent.store.add_items(&self.conversation, &notes) {
                error!("can't keep what came of something: {error:#}");
            }
        }
    }

    /// See whether there's something to do without the user.
    fn look_at_the_clock(&mut self) {
        self.take_news();
        if self.work.is_none() && now() >= self.not_before && self.agent.can_think() {
            let mut both = [false, true].into_iter();
            if let Some(alone) = both.find(|alone| self.owes.contains(alone)) {
                return self.begin(Why::News { alone });
            }
        }
        if self.work.is_none()
            && let Some((from, until)) = self.leaves
            && now() >= from
        {
            self.leaves = None;
            if now() < until && self.sum_up(Reason::Left, String::new(), None) {
                return;
            }
        }
        if !self.is_home || !self.agent.can_think() {
            return;
        }
        let Ok(settings) = self.agent.settings() else {
            return;
        };
        if let Err(error) = self.agent.remember() {
            error!("can't remember the way that the user wants: {error:#}");
        }
        let Ok(plans) = self.agent.plans() else {
            return;
        };
        let now = now();
        let is_new = settings.has("contact")
            && self.agent.is_new(&self.conversation)
            && !self.agent.holds_back();
        if self.work.is_none() && is_new && now >= self.not_before {
            return self.begin(Why::Met);
        }
        let due = plans.due(&settings, now);
        let due = due.filter(|_| now >= self.not_before);
        if let Some(work) = &self.work {
            if due.is_some() && work.turn.has_waited(PATIENCE) {
                work.turn.withdraw();
            }
        } else if !plans.held.is_empty() && now >= plans.speaks_at(&settings) {
            self.say(&plans.held.join("\n\n"));
        } else if let Some(due) = due {
            self.begin(Why::Due(due));
        }
    }

    /// Tell the user what had to wait. Nobody has to think for that.
    fn say(&mut self, text: &str) {
        let id = new_id("msg");
        let mut message = history::message(&json!(id), text);
        message["told"] = json!(true);
        let stored = self
            .agent
            .store
            .add_items(&self.conversation, &[Item::stored(message)]);
        let changed = self.agent.change_plans(|plans| {
            plans.held.clear();
            plans.spoke_at = now();
        });
        if let Err(error) = stored.and(changed) {
            return error!("can't keep what the agent said: {error:#}");
        }
        self.tell(Step::Woke);
        self.tell(Step::Text {
            id: id.clone(),
            delta: text.into(),
        });
        self.tell(Step::TextDone { id });
        self.tell(Step::Finished(Usage::default()));
        self.agent.notify(text);
    }

    /// From here on, it only knows what it wrote down.
    fn start_over(&mut self) {
        let id = new_id("cmp");
        let before = lock(&self.window).tokens;
        let item = summary::fresh_start(&id, before);
        let summary = item["summary"][0]["text"].as_str().unwrap_or_default();
        let result = Compacted {
            before,
            after: 0,
            summary: summary.into(),
        };
        let stored = self
            .agent
            .store
            .add_items(&self.conversation, &[Item::stored(item)]);
        if let Err(error) = &stored {
            error!("can't begin afresh: {error:#}");
        }
        self.tell(Step::Began);
        self.tell(Step::Compacting { id: id.clone() });
        self.tell(Step::Compacted {
            id,
            result: stored.is_ok().then_some(result),
        });
        self.tell(Step::Finished(Usage::default()));
        *lock(&self.window) = Window::default();
        self.leaves = None;
        self.tell_about_itself();
    }

    /// How long until there may be something to do.
    fn wait(&self) -> Duration {
        let left = self.leaves.map(|(from, _)| (from - now()).max(1));
        let seconds = match (self.is_home, self.agent.settings(), self.agent.plans()) {
            _ if !self.owes.is_empty() => 30,
            (false, ..) => left.unwrap_or(60 * 60),
            (true, Ok(settings), Ok(plans))
                if self.not_before <= now() && self.agent.can_think() =>
            {
                plans.wait(&settings, now())
            }
            _ => 30,
        };
        Duration::from_secs(seconds.unsigned_abs())
    }

    fn tell(&self, step: Step) {
        let _ = self.report.send(step);
    }
}
