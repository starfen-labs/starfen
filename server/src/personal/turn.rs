//! One turn: the agent hears what's new, thinks, uses its tools, and says something, or nothing.

use std::{
    collections::HashMap,
    fmt::Write,
    mem,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::{Duration, Instant},
};

use base64::{Engine, prelude::BASE64_STANDARD as BASE64};
use serde_json::{Value, json};
use tokio::{
    sync::{mpsc::UnboundedSender, oneshot},
    time::sleep,
};
use tracing::{error, warn};

use super::{
    Personal, Wanted,
    choice::{Choice, SWITCH, StandIns, Switch},
    clock::{self, Due},
    context::{self, Window, begins_a_turn, now},
    history::{self, RESULT, WAKE},
    inbox::{Inbox, News, What},
    jobs::{Job, Jobs},
    providers::{Event, Request, Trouble},
    question::Question,
    scopes::{self, Call, Outcome, SENT, Scope},
    settings::{Settings, rank},
    summary,
};
use crate::{
    computers::Seen,
    config::patched,
    objects::{Item, Usage, new_id},
    working::{
        Uploads,
        agent::{
            Action, Answer, Ask, Attachment, Content, Function, Kind, Message, Reply, Step, Wants,
            undecided,
        },
    },
};

/// How many times it can go back to the model. After that, something is wrong. On a screen, each
/// step is small, so it can take more of those.
const ROUNDS: usize = 200;
const USUAL: usize = 5;

/// How many times in a row it tries again if the answer broke off.
const TRIES: u64 = 2;

/// How many letters of the conversation it reads, while the user is there and while they aren't.
pub const TOGETHER: usize = 200_000;
const ALONE: usize = 40_000;

/// More items than ever fit into that.
pub const MOST: u32 = 2_000;

pub struct Turn {
    pub agent: Arc<Personal>,
    pub conversation: String,
    pub why: Why,
    report: UnboundedSender<Step>,
    wanted: Wanted,
    choice: Mutex<Option<Choice>>,
    /// Who answers instead of whom, as far as the user knows.
    stand_ins: Mutex<StandIns>,
    /// The part of the conversation that it reads.
    window: Arc<Mutex<Window>>,
    /// What the client that asked last does itself.
    functions: Arc<Mutex<Vec<Function>>>,
    /// What this turn added so far, as the model wrote it.
    items: Mutex<Vec<Value>>,
    /// What the model sees next to the result of the call that it's in, and what can be pressed there.
    pictures: Mutex<Vec<String>>,
    list: Mutex<Option<String>>,
    /// What it's saying right now, and the ID of that.
    draft: Mutex<(String, String)>,
    /// What it waits for, and since when.
    asks: Mutex<HashMap<String, (Reply<Answer>, Instant)>>,
    /// The ID of what's kept about that.
    question: Mutex<Option<String>>,
    /// What it had asked when Starfen ended, if it goes on from there.
    again: Option<Question>,
    /// What comes in while it's at this.
    pub inbox: Inbox,
    /// What runs for this conversation, also when no turn is on.
    pub jobs: Arc<Jobs>,
}

/// What the user allowed.
#[derive(Default)]
struct May {
    always: bool,
    /// What they changed in the input before they said yes, as in RFC 7396.
    change: Option<Value>,
}

/// The scope that it can always use, also when it sums up.
const MEMORY: &str = "memory";

/// What it hears about a call that it wrote, but that the user was faster than. Maybe they said not
/// to do it.
const SKIPPED: &str = "You didn't do this, because the user said something first. Do it only if it \
still makes sense after that.";

/// The same for something that takes long.
pub const LATER: &str = "This takes a while, so it goes on by itself, and you hear what comes of it as \
soon as it's done. You don't have to look after it.";

/// What it hears about a command that the user didn't want it to wait for.
const LET_GO: &str = "The user let this go on in the background, so don't wait for it. It can take as \
long as it needs, and you hear what comes of it, even if you're done here by then.";

/// What a turn is about.
pub enum Why {
    /// The user said something.
    Said(Message),
    /// The user can talk to it for the first time.
    Met,
    /// It's time for something. The user isn't there.
    Due(Due),
    /// There's news about something that goes on in the background, or it's over. If it began that
    /// when the user wasn't there, they aren't there for this either.
    News { alone: bool },
    /// The conversation got long, so it sums that up. Nobody sees any of this but the summary. This
    /// is what the user said about it, if they did.
    SumUp(String),
}

impl Why {
    /// Whether the user didn't bring this about, and isn't there. Then only what the agent tells
    /// them on purpose reaches them, and the fast model begins.
    pub fn is_alone(&self) -> bool {
        match self {
            Self::Due(_) => true,
            Self::News { alone } => *alone,
            // A summary goes on with the conversation, and with the model that knows it.
            Self::Said(_) | Self::Met | Self::SumUp(_) => false,
        }
    }

    /// The models that it begins with.
    pub fn line(&self) -> &'static str {
        match self.is_alone() {
            true => Settings::FAST,
            false => Settings::STRONG,
        }
    }
}

impl Turn {
    pub fn new(
        agent: Arc<Personal>,
        conversation: &str,
        why: Why,
        wanted: Wanted,
        window: Arc<Mutex<Window>>,
        jobs: Arc<Jobs>,
        report: UnboundedSender<Step>,
    ) -> Self {
        Self {
            agent,
            conversation: conversation.into(),
            why,
            report,
            wanted,
            choice: Mutex::default(),
            stand_ins: Mutex::default(),
            window,
            functions: Arc::default(),
            items: Mutex::default(),
            pictures: Mutex::default(),
            list: Mutex::default(),
            draft: Mutex::default(),
            asks: Mutex::default(),
            question: Mutex::default(),
            again: None,
            inbox: Inbox::default(),
            jobs,
        }
    }

    /// The same turn, which can also call what the client does itself, as that is now and later.
    pub fn offered(self, functions: Arc<Mutex<Vec<Function>>>) -> Self {
        Self { functions, ..self }
    }

    /// The same turn, which goes on where it asked this before Starfen ended.
    pub fn after(self, question: Question) -> Self {
        let again = Some(question);
        Self { again, ..self }
    }

    pub fn is_alone(&self) -> bool {
        self.why.is_alone()
    }

    /// Whether it began without a word from the user.
    pub fn is_by_itself(&self) -> bool {
        !matches!(self.why, Why::Said(_))
    }

    /// Whether it comes again by itself if nothing came of it.
    pub fn comes_again(&self) -> bool {
        matches!(self.why, Why::Due(_) | Why::Met)
    }

    /// Whether nobody sees what it does, and nothing of it is kept.
    fn is_silent(&self) -> bool {
        matches!(self.why, Why::SumUp(_))
    }

    pub async fn run(&self) -> Result<Usage, Trouble> {
        self.tell(if self.is_by_itself() {
            Step::Woke
        } else {
            Step::Began
        });
        let (agent, conversation) = (&self.agent, &self.conversation);
        let switches = agent.store.naming(conversation, SWITCH, MOST);
        *lock(&self.stand_ins) = StandIns::after(&switches.map_err(broken)?);
        let items = agent.counting(conversation).map_err(broken)?;
        let (summary, mut items) = summary::latest(&items);
        let choice = self.agent.choose(&self.why, &self.wanted);
        *lock(&self.choice) = choice.as_ref().ok().cloned();
        if let Some(question) = &self.again {
            items = self.ask_again(question, items).await?;
        }
        let mut room = self.room();
        let (mut head, mut before, news) = self.look(items, summary, room)?;
        let held = match self.why {
            Why::Said(_) | Why::Met => self.agent.plans().map_err(broken)?.held,
            _ => Vec::new(),
        };
        // What the user said stays, even if there's nobody to ask.
        self.begin(news, &held)?;
        choice?;
        if let Why::Said(message) = &self.why {
            self.open_skill(&message.text).await?;
        }

        let mut usage = Usage::default();
        let (mut rounds, mut tries) = (0, 0);
        while rounds < ROUNDS {
            if self.hear(&mut usage).await? {
                (rounds, tries) = (0, 0);
            }
            let answer = tokio::select! {
                answer = self.think(&head, before, room / 2, &mut usage) => answer,
                // The user says something. What it was writing ends here.
                () = self.inbox.rings() => {
                    self.drop_thoughts();
                    self.keep_draft();
                    continue;
                }
            };
            let calls = match answer {
                Ok(calls) => calls,
                // It can try again, unless that would say something twice.
                Err(Trouble::BrokeOff) if tries < TRIES && lock(&self.draft).1.is_empty() => {
                    tries += 1;
                    sleep(Duration::from_secs(tries)).await;
                    self.drop_thoughts();
                    continue;
                }
                Err(Trouble::TooLong(_)) if !before.is_empty() => {
                    room = room.min(context::size_of(before)) / 2;
                    (head, before, _) = self.look(items, summary, room)?;
                    continue;
                }
                Err(trouble) => {
                    self.pass_on(trouble)?;
                    (room, tries) = (self.room(), 0);
                    (head, before, _) = self.look(items, summary, room)?;
                    continue;
                }
            };
            if calls.is_empty() && (self.inbox.is_at_work() || self.has_news()) {
                self.wait().await;
                continue;
            }
            if calls.is_empty() {
                self.end(&held).map_err(broken)?;
                return Ok(usage);
            }
            for call in &calls {
                if !self.inbox.has_mail() {
                    self.perform(call).await?;
                }
            }
            let is_on_screen = calls.iter().any(|call| call["namespace"] == "computer");
            rounds += if is_on_screen { 1 } else { USUAL };
            tries = 0;
        }
        let message = "It went on for too long, so it was stopped.";
        Err(Trouble::Over(message.into()))
    }

    /// Take up the turn where it was when Starfen ended: ask that again, and then do the calls that
    /// were left. Returns what came before the turn.
    async fn ask_again<'a>(
        &self,
        question: &Question,
        items: &'a [Item],
    ) -> Result<&'a [Item], Trouble> {
        let asked = items.iter().position(|item| item.id() == question.id);
        let (known, news) = items.split_at(asked.unwrap_or(items.len()));
        let begins = known.iter().rposition(|item| begins_a_turn(item.body()));
        let (before, turn) = known.split_at(begins.unwrap_or_default());
        let bodies = |items: &[Item]| -> Vec<_> {
            let bodies = items.iter().map(Item::body);
            bodies.cloned().collect()
        };
        *lock(&self.items) = bodies(turn);
        let store = &self.agent.store;
        let forgotten = store.delete_item(&self.conversation, &question.id);
        forgotten.map_err(broken)?;
        let calls = self.open_calls();
        for call in &calls {
            let text = |name: &str| call[name].as_str().unwrap_or_default();
            if (text("namespace"), text("name")) != ("contact", "tell") {
                self.tell(self.begun(call));
            }
        }
        for call in &calls {
            if !self.inbox.has_mail() {
                self.perform(call).await?;
            }
        }
        // It hears this only now, because a result has to come right after its call.
        lock(&self.items).extend(bodies(news.get(1..).unwrap_or_default()));
        Ok(before)
    }

    /// Whoever was asked can't answer. Someone else goes on from here, if there is anyone.
    fn pass_on(&self, trouble: Trouble) -> Result<(), Trouble> {
        // They would say again what's already there.
        let has_begun = !lock(&self.draft).1.is_empty();
        let mut choice = lock(&self.choice);
        match choice
            .as_mut()
            .filter(|_| trouble.is_only_here() && !has_begun)
        {
            Some(Choice { line, .. }) => {
                warn!("{} can't answer: {trouble}", line.entry().id);
                line.pass_on(trouble)?;
            }
            None => return Err(trouble),
        }
        self.drop_thoughts();
        Ok(())
    }

    /// If someone else answers than the last time, the user should know that.
    fn say_who_answers(&self) -> Result<(), Trouble> {
        if self.is_alone() || self.is_silent() {
            return Ok(());
        }
        let switch = {
            let mut stand_ins = lock(&self.stand_ins);
            let choice = lock(&self.choice);
            let switch = choice.as_ref().and_then(|one| one.line.switch(&stand_ins));
            if let Some(Switch { from, to, reason }) = &switch {
                stand_ins.add(from, to, reason);
            }
            switch
        };
        let Some(Switch { from, to, reason }) = switch else {
            return Ok(());
        };
        let id = new_id("item");
        self.add(json!({
            "id": id,
            "type": SWITCH,
            "status": "completed",
            "from": from,
            "to": to,
            "reason": reason,
            "at": now(),
        }))?;
        self.tell(Step::Switched {
            id,
            from,
            to,
            reason,
        });
        Ok(())
    }

    /// How many letters of the conversation fit, for whoever answers now.
    fn room(&self) -> usize {
        let most = if self.is_alone() { ALONE } else { TOGETHER };
        let choice = lock(&self.choice);
        let room = choice.as_ref().map(|one| self.agent.room(one.line.entry()));
        room.unwrap_or(most).min(most)
    }

    /// Take in what came in since the last time. Returns whether the user said something.
    async fn hear(&self, usage: &mut Usage) -> Result<bool, Trouble> {
        let said = self.inbox.said();
        if !said.is_empty() {
            self.skip_calls()?;
        }
        for news in self.inbox.news() {
            self.learn(news)?;
        }
        if !self.is_silent() {
            for news in self.jobs.news(self.is_alone()) {
                self.learn(news)?;
            }
        }
        for message in &said {
            self.tell(Step::Heard(mem::take(usage)));
            self.take_up(message)?;
            self.open_skill(&message.text).await?;
        }
        Ok(!said.is_empty())
    }

    /// Whether there's something to hear about what goes on in the background.
    fn has_news(&self) -> bool {
        !self.is_silent() && self.jobs.has_news(self.is_alone())
    }

    /// Wait until anything comes in.
    async fn wait(&self) {
        tokio::select! {
            () = self.inbox.wait() => {}
            () = self.jobs.rings(self.is_alone()) => {}
        }
    }

    /// Hear about something that goes on by itself.
    fn learn(&self, news: News) -> Result<(), Trouble> {
        let done = match &news.what {
            What::Over(Ok(output)) => Some((history::cut(output), false)),
            What::Over(Err(reason)) => Some((history::cut(reason), true)),
            What::LetGo => Some((LET_GO.into(), false)),
            What::Word(_) => None,
        };
        if let (Some(id), Some((output, failed))) = (news.call.clone(), done) {
            self.tell(Step::CallDone { id, output, failed });
        }
        match as_note(&news) {
            Some(note) => self.add(note),
            None => Ok(()),
        }
    }

    /// The calls that nothing came of yet.
    fn open_calls(&self) -> Vec<Value> {
        let items = lock(&self.items);
        let all = |kind: &'static str| items.iter().filter(move |item| item["type"] == kind);
        let is_done = |call: &&Value| {
            let mut outputs = all("function_call_output");
            outputs.any(|output| output["call_id"] == call["call_id"])
        };
        let open = all("function_call").filter(|call| !is_done(call));
        open.cloned().collect()
    }

    /// The user was faster than these calls, so they don't happen.
    fn skip_calls(&self) -> Result<(), Trouble> {
        for call in &self.open_calls() {
            self.tell(self.ready(call));
            let id = call["id"].as_str().unwrap_or_default().into();
            self.tell(Step::CallSkipped { id });
            self.add(json!({
                "id": new_id("fco"),
                "type": "function_call_output",
                "status": "incomplete",
                "call_id": call["call_id"],
                "output": SKIPPED,
            }))?;
        }
        Ok(())
    }

    /// Models don't take a thought that led to nothing.
    fn drop_thoughts(&self) {
        let mut items = lock(&self.items);
        while items.pop_if(|item| item["type"] == "reasoning").is_some() {}
    }

    /// What the model reads: what comes first, and then the part of the conversation that fits.
    /// There may also be news about how things are.
    fn look<'a>(
        &self,
        items: &'a [Item],
        summary: Option<&str>,
        room: usize,
    ) -> Result<(String, &'a [Item], Option<String>), Trouble> {
        let briefing = self.agent.briefing(&self.settings().map_err(broken)?);
        let choice = lock(&self.choice).clone();
        let provider = choice.map(|choice| choice.line.entry().provider.clone());
        let memory = self
            .agent
            .providers
            .remembers(&provider.unwrap_or_default());
        let mut window = lock(&self.window);
        let before = window.fit(items, room);
        let (head, news) = window.head(briefing, summary, memory);
        Ok((head, before, news))
    }

    /// It's done. `held` is what it was told to say now.
    fn end(&self, held: &[String]) -> anyhow::Result<()> {
        if !held.is_empty() {
            self.agent
                .change_plans(|plans| plans.held.retain(|one| !held.contains(one)))?;
        }
        if !self.is_silent() {
            let briefing = self.agent.briefing(&self.settings()?);
            lock(&self.window).learn(briefing);
        }
        Ok(())
    }

    /// Write down what the user said, because it's the agent's turn now.
    fn take_up(&self, message: &Message) -> Result<(), Trouble> {
        self.agent
            .change_plans(|plans| plans.spoke_at = now())
            .map_err(broken)?;
        self.add(said(message))
    }

    /// Write down what the turn is about.
    fn begin(&self, news: Option<String>, held: &[String]) -> Result<(), Trouble> {
        let mut news: Vec<_> = news.into_iter().collect();
        if !held.is_empty() {
            let held: Vec<_> = held.iter().map(|text| format!("- {text}")).collect();
            news.push(format!(
                "You wanted to tell the user this, but it was too soon. Say it now if it still \
                 matters:\n\n{}",
                held.join("\n")
            ));
        }
        if !news.is_empty() {
            self.add(note(&news.join("\n\n")))?;
        }
        if self.again.is_some() {
            return Ok(()); // That's written down since then.
        }
        match &self.why {
            Why::Said(message) => self.take_up(message),
            Why::Met => {
                let language = self.agent.language().unwrap_or_else(|| "en".into());
                let mut item = note(&format!(
                    "This is a new conversation, and the user just opened it. Say hello in one or \
                     two lines, or a few more if you know them a little. If you don't know each \
                     other yet, begin with that. Their browser asks for these languages: \
                     {language}. Use the first one, unless you know that they want another."
                ));
                item[WAKE] = json!({ "alone": false });
                self.add(item)
            }
            Why::Due(due) => self.wake_up(&about(due), &task(due)),
            Why::News { alone: true } => self.wake_up("News about what it began", NEWS_ALONE),
            Why::News { alone: false } => {
                let mut item = note(NEWS);
                item[WAKE] = json!({ "alone": false });
                self.add(item)
            }
            Why::SumUp(wish) => {
                let settings = self.settings().map_err(broken)?;
                let can_remember = scopes::can_change(&self.agent.scopes(), &settings, MEMORY);
                let remember = can_remember.then(|| self.agent.way().wording().summing_up);
                self.add(note(&summary::task(remember, wish)))
            }
        }
    }

    /// Write down why it woke up while the user isn't there. They can see that later.
    fn wake_up(&self, about: &str, task: &str) -> Result<(), Trouble> {
        let action = Action::new(Kind::Wake, about);
        let mut item = note(task);
        item[WAKE] = json!({ "alone": true, "about": about });
        let id = item["id"].as_str().unwrap_or_default().to_owned();
        self.tell(Step::Call {
            id: id.clone(),
            name: "wake".into(),
            action: action.clone(),
        });
        self.tell(Step::CallReady {
            id: id.clone(),
            input: "{}".into(),
            action,
        });
        self.tell(Step::CallDone {
            id,
            output: String::new(),
            failed: false,
        });
        self.add(item)
    }

    /// If the message begins with the name of a skill, such as `/weekly-report`, it opens that
    /// first. It looks as if the model had done it, because that's what it knows best.
    async fn open_skill(&self, text: &str) -> Result<(), Trouble> {
        let name = text.strip_prefix('/');
        let name = name.and_then(|text| text.split_whitespace().next());
        let skills = self.agent.skills(&self.settings().map_err(broken)?);
        let mut skills = skills.iter().filter(|skill| skill.for_user);
        let Some(name) = name.filter(|name| skills.any(|skill| skill.name == *name)) else {
            return Ok(());
        };
        let id = new_id("fc");
        self.tell(Step::Call {
            id: id.clone(),
            name: "open".into(),
            action: Action::new(Kind::Skill, name),
        });
        let call = json!({
            "id": id,
            "type": "function_call",
            "status": "completed",
            "call_id": new_id("call"),
            "namespace": "skills",
            "name": "open",
            "arguments": json!({ "name": name }).to_string(),
        });
        self.add(call.clone())?;
        self.perform(&call).await
    }

    /// What it can do now: the agent's scopes, and one more for what the client does itself.
    fn scopes(&self) -> Vec<Box<dyn Scope>> {
        let mut scopes = self.agent.scopes();
        let client = scopes::Client::new(lock(&self.functions).clone());
        scopes.extend(client.map(|client| Box::new(client) as Box<dyn Scope>));
        scopes
    }

    /// Ask the model once. Returns the calls it wants to make.
    async fn think(
        &self,
        head: &str,
        before: &[Item],
        results: usize,
        usage: &mut Usage,
    ) -> Result<Vec<Value>, Trouble> {
        let choice = lock(&self.choice).clone().ok_or(Trouble::NoModel)?;
        let entry = choice.line.entry();
        let provider = &entry.provider;
        let model = format!("{provider}/{}", entry.model);
        let effort = self.agent.fit(entry, choice.effort.clone());
        let settings = self.settings().map_err(broken)?;
        let request = Request {
            conversation: &self.conversation,
            model: &entry.model,
            effort: effort.as_deref(),
            head,
            items: context::input(
                before,
                &lock(&self.items),
                results,
                &model,
                &|part, whole| read_in(&self.agent.uploads, part, whole),
            ),
            tools: scopes::offer(&self.scopes(), &settings, self.is_alone()),
        };
        let is_last = choice.line.is_last();
        let mut answer = self
            .agent
            .providers
            .ask(provider, &request, is_last, settings.patience())
            .await?;
        let mut has_begun = false;

        // Where each item is in the answer. They get our own IDs, because not everyone makes good
        // ones. Those without a place here are nobody's business.
        let mut ids: HashMap<u64, (String, bool)> = HashMap::new();
        let mut calls = Vec::new();
        loop {
            let event = answer.next().await?;
            if !mem::replace(&mut has_begun, true) {
                self.say_who_answers()?;
            }
            match event {
                Event::Begins { index, item } => {
                    let kind = item["type"].as_str().unwrap_or_default();
                    let id = new_id(match kind {
                        "message" => "msg",
                        "reasoning" => "rs",
                        "function_call" => "fc",
                        _ => "item",
                    });
                    let mut is_shown = true;
                    if kind == "function_call" {
                        let text = |name: &str| item[name].as_str().unwrap_or_default();
                        let (scope, tool) = (text("namespace"), text("name"));
                        // A message isn't a call to anyone but the agent.
                        is_shown = (scope, tool) != ("contact", "tell");
                        if is_shown {
                            let call = Call::new(&id, tool, &Value::Null);
                            let action = self.agent.describe(scope, call);
                            self.tell(Step::Call {
                                id: id.clone(),
                                name: tool.into(),
                                action,
                            });
                        }
                    }
                    ids.insert(index, (id, is_shown));
                }
                Event::Text { index, delta } => {
                    let (id, _) = ids.entry(index).or_insert_with(|| (new_id("msg"), true));
                    self.write(id, delta);
                }
                Event::Thought { index, delta } => {
                    let (id, _) = ids.entry(index).or_insert_with(|| (new_id("rs"), true));
                    self.tell(Step::Thinking {
                        id: id.clone(),
                        delta,
                    });
                }
                Event::Input { index, delta } => {
                    if let Some((id, true)) = ids.get(&index) {
                        self.tell(Step::CallInput {
                            id: id.clone(),
                            delta,
                        });
                    }
                }
                Event::Done { index, item } => {
                    let (id, _) = ids.remove(&index).unwrap_or_else(|| (new_id("item"), true));
                    calls.extend(self.done(id, item, &model)?);
                }
                Event::End(more) => {
                    usage.add(&more);
                    lock(&self.window).tokens = more.input + more.output;
                    return Ok(calls);
                }
            }
        }
    }

    /// The model is done with an item. Returns it if it's a call.
    fn done(&self, id: String, item: Value, model: &str) -> Result<Option<Value>, Trouble> {
        match item["type"].as_str().unwrap_or_default() {
            "message" => {
                let text = all_text(&item["content"]);
                let said = mem::take(&mut *lock(&self.draft));
                if said.0 != id && !text.is_empty() {
                    self.write(&id, text.clone()); // It came all at once.
                    lock(&self.draft).1.clear();
                }
                self.tell(Step::TextDone { id: id.clone() });
                let mut message = history::message(&json!(id), &text);
                if item["phase"].is_string() {
                    message["phase"] = item["phase"].clone();
                }
                if self.is_alone() {
                    message["alone"] = json!(true);
                }
                if !text.is_empty() {
                    self.add(message)?;
                }
            }
            "reasoning" => {
                self.tell(Step::TextDone { id: id.clone() });
                let text = match all_text(&item["summary"]) {
                    text if text.is_empty() => all_text(&item["content"]),
                    text => text,
                };
                if !text.is_empty() {
                    let summary = json!([{ "type": "summary_text", "text": text }]);
                    self.store(json!({ "id": id, "type": "reasoning", "summary": summary }))?;
                }
                // The model needs the rest only until this turn is over.
                lock(&self.items).push(json!({
                    "id": id,
                    "type": "reasoning",
                    "by": model,
                    "sealed": item["sealed"],
                }));
            }
            "function_call" => {
                let call = json!({
                    "id": id,
                    "type": "function_call",
                    "status": "completed",
                    "call_id": self.named(&item["call_id"])?,
                    "namespace": item["namespace"],
                    "name": item["name"],
                    "arguments": item["arguments"],
                });
                self.add(call.clone())?;
                return Ok(Some(call));
            }
            _ => {}
        }
        Ok(None)
    }

    /// What a call goes by. Some models count from one again after a while, and what came of a call
    /// is found by its `call_id`: one that was there before gets another.
    fn named(&self, call: &Value) -> Result<Value, Trouble> {
        let id = call.as_str().unwrap_or_default();
        let is_here = || lock(&self.items).iter().any(|item| item["call_id"] == id);
        let store = &self.agent.store;
        let is_new = !id.is_empty()
            && !is_here()
            && store
                .about_calls(&self.conversation, &[id], 0..0)
                .map_err(broken)?
                .is_empty();
        Ok(match is_new {
            true => json!(id),
            false => json!(new_id("call")),
        })
    }

    /// A call the way clients see it, once all of it is there.
    fn ready(&self, item: &Value) -> Step {
        let text = |name: &str| item[name].as_str().unwrap_or_default().to_owned();
        Step::CallReady {
            id: text("id"),
            input: text("arguments"),
            action: self.action(item),
        }
    }

    /// The same call, for clients that don't know of it yet.
    fn begun(&self, item: &Value) -> Step {
        let text = |name: &str| item[name].as_str().unwrap_or_default().to_owned();
        Step::Call {
            id: text("id"),
            name: text("name"),
            action: self.action(item),
        }
    }

    fn action(&self, item: &Value) -> Action {
        let text = |name: &str| item[name].as_str().unwrap_or_default();
        let input = serde_json::from_str(text("arguments")).unwrap_or_default();
        let call = Call::new(text("id"), text("name"), &input);
        self.agent.describe(text("namespace"), call)
    }

    /// Use a tool, and write down what came of it.
    async fn perform(&self, item: &Value) -> Result<(), Trouble> {
        let text = |name: &str| item[name].as_str().unwrap_or_default();
        let (id, scope, tool, arguments) = (
            text("id"),
            text("namespace"),
            text("name"),
            text("arguments"),
        );
        let input: Value = serde_json::from_str(if arguments.is_empty() {
            "{}"
        } else {
            arguments
        })
        .unwrap_or_default();
        let call = Call::new(id, tool, &input);
        let action = self.agent.describe(scope, call);
        let is_message = (scope, tool) == ("contact", "tell");
        if !is_message {
            self.tell(self.ready(item));
        }
        let outcome = match input.is_object() {
            true => self.try_to(scope, call, arguments, &action).await,
            false => Err("The input has to be a JSON object.".into()),
        };
        let (output, failed) = match outcome {
            Ok(output) => (output, false),
            Err(reason) => (reason, true),
        };
        let goes_on = self.inbox.goes_on(id);
        let is_job = self.jobs.is_open(id);
        let mut result = json!({
            "id": new_id("fco"),
            "type": "function_call_output",
            "status": if goes_on || is_job { "in_progress" } else { "completed" },
            "call_id": item["call_id"],
            "output": output,
            "failed": failed,
            "about": action.about,
        });
        if is_job {
            result[JOB] = json!(true);
        }
        if !action.changes.is_empty() {
            result["paths"] = json!(action.paths);
            result["changes"] = json!(action.changes);
        }
        // The model sees the pictures until the turn is over. After that, it only knows that there
        // were some.
        let pictures = mem::take(&mut *lock(&self.pictures));
        let list = lock(&self.list).take();
        if !pictures.is_empty() {
            result["pictures"] = json!(pictures.len());
        }
        self.store(result.clone())?;
        if !pictures.is_empty() {
            result["pictures"] = json!(pictures);
            result["list"] = json!(list);
        }
        lock(&self.items).push(result);
        if goes_on {
            return Ok(());
        }
        if is_message && output == SENT {
            let delta = call.text("text").unwrap_or_default().to_owned();
            self.agent.store.add_text(id, &delta).map_err(broken)?;
            self.tell(Step::Text {
                id: id.into(),
                delta,
            });
            self.tell(Step::TextDone { id: id.into() });
            return Ok(());
        }
        if is_message {
            self.tell(Step::Call {
                id: id.into(),
                name: tool.into(),
                action,
            });
            self.tell(self.ready(item));
        }
        let output = history::cut(&output);
        self.tell(Step::CallDone {
            id: id.into(),
            output,
            failed,
        });
        Ok(())
    }

    /// Do it if the user allows that.
    async fn try_to(
        &self,
        scope: &str,
        call: Call<'_>,
        arguments: &str,
        action: &Action,
    ) -> Outcome {
        // It asked for this before Starfen ended. What it takes may not be there yet, so that comes
        // after the answer.
        let (mut may, mut input) = (None, call.input.clone());
        if let Some(question) = self.again.as_ref().filter(|again| again.call == call.id)
            && let Some(always) = &question.always
        {
            let action = Action {
                reason: question.reason.clone().or_else(|| action.reason.clone()),
                workspace: question.workspace.clone(),
                ..action.clone()
            };
            may = Some(
                self.may(call, arguments, action, always, &mut input)
                    .await?,
            );
            self.agent.connections.wait_for(scope).await?;
        }
        let settings = self.settings().map_err(|error| error.to_string())?;
        let scopes = self.scopes();
        let scope = scopes.iter().find(|one| one.id() == scope);
        let scope = &**scope.ok_or("There's no such tool.")?;
        let tools = scopes::tools(scope, &settings, self.is_alone());
        let tool = tools.iter().find(|tool| tool.id == call.tool);
        let is_gone = || !scope.tools().iter().any(|tool| tool.id == call.tool);
        let tool = tool.ok_or_else(|| match is_gone() {
            // It may have used one before that isn't there any longer.
            true => "There's no such tool.",
            false => "The user doesn't allow this, or it makes no sense now.",
        })?;
        // Nobody has to decide about something that can't work.
        let mut terms = scope.check(call.with(&input), &self.agent)?;
        let must_ask = terms.is_closed || scopes::must_ask(scope, tool, &settings);
        if self.is_silent() && (scope.id() != MEMORY || must_ask) {
            return Err("You can't do this now. Put it into the summary.".into());
        }
        let folder = terms.workspace.as_ref();
        let folder = folder.map(|one| one.display().to_string());
        // The name of a folder can lead to another one by now, which isn't the one that they saw.
        let seen = self
            .again
            .as_ref()
            .and_then(|again| again.workspace.as_ref());
        may = may.filter(|may| {
            may.change.is_some() || seen.is_none_or(|seen| folder.as_ref() == Some(seen))
        });
        if must_ask && may.is_none() {
            let always = match &folder {
                Some(folder) if terms.is_closed => format!("{} in {folder}", scope.name()),
                _ => format!("{}: {}", scope.name(), tool.name),
            };
            let action = Action {
                reason: terms.reason.take().or_else(|| action.reason.clone()),
                workspace: folder,
                ..action.clone()
            };
            may = Some(
                self.may(call, arguments, action, &always, &mut input)
                    .await?,
            );
            // They may have changed it to something that can't work, or that they opened before.
            terms = scope.check(call.with(&input), &self.agent)?;
        }
        let call = Call {
            is_agreed: may.is_some(),
            ..call.with(&input)
        };
        let May { always, change } = may.unwrap_or_default();
        if always {
            let saved = match terms.workspace.filter(|_| terms.is_closed) {
                Some(folder) => self.agent.open_folder(&folder),
                None => self.agent.change_settings(|settings| {
                    let switch = settings.scopes.entry(scope.id().into()).or_default();
                    switch.always.insert(tool.id.clone(), tool.print());
                }),
            };
            saved.map_err(|error| format!("{error:#}."))?;
        }
        let outcome = scope.call(call, self).await;
        let Some(change) = change else { return outcome };
        let more = |came| format!("The user said yes, but with this changed: {change}\n\n{came}");
        outcome.map(more).map_err(more)
    }

    /// Ask the user whether it may do this. If not, that's what it hears of them. If they change
    /// something first, that's in the `input` then.
    async fn may(
        &self,
        call: Call<'_>,
        arguments: &str,
        action: Action,
        always: &str,
        input: &mut Value,
    ) -> Result<May, String> {
        let answer = self.ask(Ask {
            id: new_id("mcpr"),
            call: call.id.into(),
            tool: call.tool.into(),
            input: arguments.into(),
            action,
            wants: Wants::Permission {
                always: Some(always.into()),
                can_change: true,
            },
        });
        Err(match answer.await {
            Some(Answer::Yes | Answer::Chose(_)) => return Ok(May::default()),
            Some(Answer::Always) => {
                return Ok(May {
                    always: true,
                    change: None,
                });
            }
            Some(Answer::Changed {
                input: change,
                always,
            }) => {
                *input = patched(input, change.clone()).map_err(|error| error.to_string())?;
                let change = Some(change);
                return Ok(May { always, change });
            }
            Some(Answer::No(Some(words))) => format!("The user said no, and: {words}"),
            Some(Answer::No(None)) => "The user said no.".into(),
            Some(Answer::Undecided(words)) => undecided(words.as_deref()),
            Some(Answer::Unseen | Answer::Output(_)) | None => {
                "The user hasn't answered yet. Don't wait for it, and don't try again now.".into()
            }
        })
    }

    /// Ask the user, and wait. `None` if it can't wait any longer.
    pub async fn ask(&self, ask: Ask) -> Option<Answer> {
        let (reply, answer) = oneshot::channel();
        lock(&self.asks).insert(ask.id.clone(), (reply, Instant::now()));
        let is_again = self
            .again
            .as_ref()
            .is_some_and(|again| again.call == ask.call);
        if self.is_alone() && !is_again {
            let about = ask.action.about.lines().next().unwrap_or_default();
            self.agent.notify(&match ask.wants {
                Wants::Permission { .. } => format!("May it do this? {about}"),
                Wants::Choice | Wants::Output => about.to_owned(),
            });
        }
        self.keep_question(&ask);
        self.tell(match is_again {
            true => Step::AskAgain(vec![ask]),
            false => Step::Ask(vec![ask]),
        });
        let answer = tokio::select! {
            biased;
            answer = answer => answer.ok(),
            // They said something before they saw this.
            () = self.inbox.rings() => {
                self.withdraw();
                None
            }
        };
        self.drop_question();
        answer
    }

    /// Write down what it asks. If Starfen ends before the user answers, it asks that again.
    fn keep_question(&self, ask: &Ask) {
        let Some(question) = Question::of(ask, &self.why) else {
            return;
        };
        let store = &self.agent.store;
        match store.add_items(&self.conversation, &[question.item()]) {
            Ok(()) => *lock(&self.question) = Some(question.id),
            Err(error) => error!("can't keep a question: {error:#}"),
        }
    }

    /// It's answered, or nobody has to answer it any longer.
    pub fn drop_question(&self) {
        let Some(id) = lock(&self.question).take() else {
            return;
        };
        if let Err(error) = self.agent.store.delete_item(&self.conversation, &id) {
            error!("can't forget a question: {error:#}");
        }
    }

    /// Whether the user can still answer it after Starfen was closed in the meantime.
    pub fn has_question(&self) -> bool {
        lock(&self.question).is_some()
    }

    /// The user says more while it's at this. Returns `false` if this has nothing to do with them.
    pub fn say(&self, message: &Message) -> bool {
        let is_theirs = matches!(self.why, Why::Said(_) | Why::News { alone: false });
        if is_theirs {
            self.inbox.put(message.clone());
        }
        is_theirs
    }

    /// Do something that can take long. The user can talk to it in the meantime.
    pub async fn take_time(
        &self,
        call: Call<'_>,
        about: &str,
        work: impl Future<Output = Outcome> + Send + 'static,
    ) -> Outcome {
        let outcome = self
            .inbox
            .wait_for(Some(call.id), about, Duration::MAX, work);
        outcome.await.unwrap_or_else(|| Ok(LATER.into()))
    }

    /// Wait for a job, but not for longer than `patience`. After that, it goes on by itself, and this
    /// returns `None`.
    pub async fn wait_for_job(&self, job: &Arc<Job>, patience: Duration) -> Option<Outcome> {
        let was_let_go = job.state.now().is_background;
        tokio::select! {
            biased;
            outcome = job.over() => {
                self.jobs.forget(|one| one.id == job.id);
                return Some(outcome);
            }
            () = job.let_go(), if !was_let_go => return Some(Ok(LET_GO.into())),
            _ = job.state.until(|now| now.is_held) => {}
            () = self.inbox.hurry(patience) => {}
        }
        if !was_let_go {
            let (job, jobs) = (job.clone(), self.jobs.clone());
            let (id, about) = (job.id.clone(), job.about.clone());
            self.inbox.follow(Some(&id), &about, async move {
                tokio::select! {
                    biased;
                    outcome = job.over() => {
                        jobs.forget(|one| one.id == job.id);
                        Some(outcome)
                    }
                    () = job.let_go() => None,
                }
            });
        }
        None
    }

    /// The turn is over, and with it what went on by itself. The agent should know that.
    pub fn end_work(&self) {
        for (call, about) in self.inbox.open() {
            let mut note = note(&format!("This ended too, because you had to stop: {about}"));
            if let Some(id) = call {
                note[RESULT] = json!({ "id": id });
            }
            let _ = self.add(note);
        }
        self.jobs.end_turn();
    }

    pub fn answer(&self, ask: &str, answer: Answer) {
        if let Some((reply, _)) = lock(&self.asks).remove(ask) {
            let _ = reply.send(answer);
        }
    }

    /// Whether it has waited for an answer at least this long.
    pub fn has_waited(&self, time: Duration) -> bool {
        lock(&self.asks)
            .values()
            .any(|(_, since)| since.elapsed() >= time)
    }

    /// Go on without the answers.
    pub fn withdraw(&self) {
        self.tell(Step::Withdrawn);
        lock(&self.asks).clear();
    }

    /// What the user decides. If that's also which model to use now, there's nothing left to switch.
    fn settings(&self) -> anyhow::Result<Settings> {
        let mut settings = self.agent.settings()?;
        let choice = lock(&self.choice);
        let is_decided = |choice: &Choice| choice.keeps_model && choice.keeps_effort;
        if choice.as_ref().is_some_and(is_decided) {
            settings.scopes.entry("models".into()).or_default().on = false;
        }
        Ok(settings)
    }

    /// Think with another model from here on, or more or less than before. What the user chose
    /// stays as it is.
    pub fn switch(&self, model: Option<&str>, effort: Option<&str>) -> Outcome {
        let settings = self.agent.settings().map_err(|error| error.to_string())?;
        let mut choice = lock(&self.choice);
        let choice = choice.as_mut().ok_or("There's no model.")?;
        let model = model.filter(|_| !choice.keeps_model);
        let effort = effort.filter(|_| !choice.keeps_effort);
        if model.or(effort).is_none() {
            return Err("The user decided that for now. Go on with what you have.".into());
        }
        if let Some(model) = model {
            let Some(called) = settings.called(model) else {
                return Err(format!("You have no model called '{model}'."));
            };
            let line = self.agent.line_up(&settings, &called, &self.why);
            choice.line = line.map_err(|trouble| trouble.to_string())?;
        }
        if let Some(effort) = effort {
            choice.effort = Some(settings.within(effort));
        }
        let line = &choice.line;
        let effort = self.agent.fit(line.entry(), choice.effort.clone());
        let effort = effort.as_deref().unwrap_or("its usual");
        let called = settings.handle_of(&line.called);
        let (name, note) = match line.is_first() {
            true => (called, String::new()),
            false => {
                let note = format!("`{called}` can't answer right now. ");
                (settings.handle(line.entry()), note)
            }
        };
        Ok(format!(
            "{note}From here on, it's `{name}` with {effort} effort."
        ))
    }

    /// It looks at a screen from here on. That takes a strong model, and at least as much thought as
    /// at first.
    fn think_for_screens(&self) {
        let settings = self.agent.settings().unwrap_or_default();
        let mut choice = lock(&self.choice);
        let Some(choice) = choice.as_mut() else {
            return;
        };
        if !choice.keeps_model && choice.line.called != Settings::STRONG {
            let line = self.agent.line_up(&settings, Settings::STRONG, &self.why);
            if let Ok(line) = line {
                choice.line = line;
            }
        }
        if !choice.keeps_effort {
            let effort = [choice.effort.take(), Some(settings.effort.clone())];
            let effort = effort.into_iter().flatten();
            choice.effort = effort.max_by_key(|effort| rank(effort));
        }
    }

    /// Show the model a screen, next to the result of the call that it's in.
    pub fn show(&self, seen: Seen) {
        let picture = BASE64.encode(seen.picture);
        lock(&self.pictures).push(format!("data:image/png;base64,{picture}"));
        *lock(&self.list) = seen.list;
        self.think_for_screens();
    }

    /// Tell clients more about a call that's on its way, because now there's more to say.
    pub fn describe_again(&self, scope: &str, call: Call) {
        self.begins(scope, call)(None);
    }

    /// The same for a job, as soon as it begins to run. From then on, clients can stop only that.
    pub fn begins(&self, scope: &str, call: Call) -> impl Fn(Option<i64>) + Send + use<> {
        let report = self.report.clone();
        let (id, input) = (call.id.to_owned(), call.input.to_string());
        let action = self.agent.describe(scope, call);
        move |started_at| {
            let _ = report.send(Step::CallReady {
                id: id.clone(),
                input: input.clone(),
                action: Action {
                    started_at,
                    ..action.clone()
                },
            });
        }
    }

    /// The last thing that it wrote.
    pub fn last_words(&self) -> Option<String> {
        let items = lock(&self.items);
        let last = items.iter().rfind(|item| item["role"] == "assistant")?;
        Some(all_text(&last["content"]))
    }

    /// What it told the user by itself, because there was news about something in the background.
    pub fn has_reported(&self) -> Option<String> {
        let is_heard = lock(&self.items).iter().any(|item| item["role"] == "user");
        let is_report = matches!(self.why, Why::News { alone: false }) && !is_heard;
        self.last_words().filter(|_| is_report)
    }

    /// Whether it told the user something while they weren't there.
    pub fn has_told(&self) -> bool {
        lock(&self.items).iter().any(|item| item["output"] == SENT)
    }

    /// As if it had never been. It comes again later.
    pub fn forget(&self) {
        let ids: Vec<_> = lock(&self.items)
            .iter()
            .filter_map(|item| Some(item["id"].as_str()?.to_owned()))
            .collect();
        self.jobs.forget(|job| ids.contains(&job.id));
        for id in ids {
            if let Err(error) = self.agent.store.delete_item(&self.conversation, &id) {
                error!("can't forget {id}: {error:#}");
            }
        }
    }

    /// It couldn't finish what it was saying. What's there so far stays.
    pub fn keep_draft(&self) {
        let (id, text) = mem::take(&mut *lock(&self.draft));
        if !text.is_empty() && !self.is_alone() {
            let mut message = history::message(&json!(id), &text);
            message["status"] = json!("incomplete");
            let _ = self.add(message);
        }
    }

    fn write(&self, id: &str, delta: String) {
        let mut draft = lock(&self.draft);
        if draft.0 != id {
            *draft = (id.into(), String::new());
        }
        draft.1.push_str(&delta);
        let id = id.to_owned();
        self.tell(match self.is_alone() {
            true => Step::Thinking { id, delta },
            false => Step::Text { id, delta },
        });
    }

    fn add(&self, item: Value) -> Result<(), Trouble> {
        lock(&self.items).push(item.clone());
        self.store(item)
    }

    fn store(&self, item: Value) -> Result<(), Trouble> {
        if self.is_silent() {
            return Ok(());
        }
        let item = Item::stored(item);
        self.agent
            .store
            .add_items(&self.conversation, &[item])
            .map_err(broken)
    }

    fn tell(&self, step: Step) {
        if !self.is_silent() {
            let _ = self.report.send(step);
        }
    }
}

/// Answer a question on the side, without any tools. Nobody sees any of that before all of it is
/// there, so anyone can take over.
pub async fn aside(
    agent: &Personal,
    conversation: &str,
    wanted: Wanted,
    question: String,
    before: Vec<(String, String)>,
) -> Result<String, Trouble> {
    let why = Why::Said(Message::default());
    let mut choice = agent.choose(&why, &wanted)?;
    let settings = agent.settings().map_err(broken)?;
    let items = agent.counting(conversation).map_err(broken)?;
    let (summary, items) = summary::latest(&items);
    let user = |text: &str| json!({ "type": "message", "role": "user", "content": [{ "type": "input_text", "text": text }] });
    let mut now = vec![context::note(
        "The user asks something on the side. Answer it briefly. You can't use any tools now.",
    )];
    for (question, answer) in &before {
        now.extend([user(question), history::message(&Value::Null, answer)]);
    }
    now.push(user(&question));
    loop {
        let entry = choice.line.entry();
        let mut window = Window::default();
        let items = window.fit(items, ALONE.min(agent.room(entry)));
        let (head, _) = window.head(agent.briefing(&settings), summary, 0);
        let effort = agent.fit(entry, choice.effort.clone());
        let request = Request {
            conversation,
            model: &entry.model,
            effort: effort.as_deref(),
            head: &head,
            items: context::input(items, &now, 0, "", &|part, whole| {
                read_in(&agent.uploads, part, whole)
            }),
            tools: Vec::new(),
        };
        let (is_last, patience) = (choice.line.is_last(), settings.patience());
        match ask(agent, &entry.provider, &request, is_last, patience).await {
            Err(trouble) if trouble.is_only_here() => choice.line.pass_on(trouble)?,
            answer => return answer,
        }
    }
}

/// Ask for nothing but a text.
async fn ask(
    agent: &Personal,
    provider: &str,
    request: &Request<'_>,
    is_last: bool,
    patience: Duration,
) -> Result<String, Trouble> {
    let ask = agent.providers.ask(provider, request, is_last, patience);
    let mut answer = ask.await?;
    let mut said = String::new();
    loop {
        match answer.next().await? {
            Event::Text { delta, .. } => said.push_str(&delta),
            Event::End(_) => return Ok(said),
            _ => {}
        }
    }
}

/// What the agent reads about something that goes on by itself, the way it's kept.
pub fn as_note(news: &News) -> Option<Value> {
    let (how, words) = match &news.what {
        What::Over(Ok(output)) => ("This is done now", output),
        What::Over(Err(reason)) => ("This is over now, but it didn't work", reason),
        What::Word(words) => ("This still goes on, and there's news", words),
        What::LetGo => return None,
    };
    let mut note = note(&format!("{how}: {}\n\n{words}", news.about));
    if let (Some(id), What::Over(outcome)) = (&news.call, &news.what) {
        note[RESULT] = json!({ "id": id, "output": words, "failed": outcome.is_err() });
    }
    Some(note)
}

/// What makes it act when there's news about something in the background. It read that before this.
const NEWS: &str = "The user said nothing, but there's news about something that you began. If it \
matters to them, tell them in a sentence or two what came of it, or what it needs from them. If it \
was only a part of what they wanted, go on with the rest.";
const NEWS_ALONE: &str = "You woke up, because there's news about something that you began. The user \
isn't here, and doesn't see what you write. Only the tool `tell` reaches them. Go on with what it was \
for. When you're done, stop. If there's nothing worth telling, tell nothing.";

/// Our own field on what a call returned while its job still ran.
const JOB: &str = "job";

/// What it should know about the jobs of a conversation that nobody heard of again, because Starfen
/// ended before they did.
pub fn lost_jobs(agent: &Personal, items: &[Item]) -> Vec<Item> {
    let items = || items.iter().map(Item::body);
    let is_heard = |id: &Value| items().any(|item| item[RESULT]["id"] == *id);
    let open = items().filter(|item| item[JOB] == true);
    let calls = open.filter_map(|output| {
        items().find(|item| item["type"] == "function_call" && item["call_id"] == output["call_id"])
    });
    let lost = calls.filter(|call| !is_heard(&call["id"])).map(|call| {
        let text = |name: &str| call[name].as_str().unwrap_or_default();
        let input = serde_json::from_str(text("arguments")).unwrap_or_default();
        let words = Call::new(text("id"), text("name"), &input);
        let action = agent.describe(text("namespace"), words);
        let about = match action.kind {
            Kind::Delegate => action.about.lines().next().unwrap_or_default(),
            _ => &action.about,
        };
        let more = match &action.conversation {
            Some(_) => "\n\nThe other agent still knows all about it. If the user wants that, tell it to go on.",
            None => "",
        };
        let mut note = note(&format!(
            "This broke off before it was done, because Starfen was restarted: {about}{more}"
        ));
        note[RESULT] = json!({ "id": call["id"] });
        Item::stored(note)
    });
    lost.collect()
}

/// What woke it, in a few words.
fn about(due: &Due) -> String {
    let mut reasons: Vec<_> = due
        .automations
        .iter()
        .map(|one| one.title.as_str())
        .collect();
    if reasons.is_empty() {
        reasons.push(if due.is_silent {
            "A word to you"
        } else {
            "A look around"
        });
    }
    reasons.join(", ")
}

/// The same for the agent, with all it needs to know.
fn task(due: &Due) -> String {
    let mut text = String::from(
        "You woke up by yourself. The user isn't here, and doesn't see what you write. Only the \
         tool `tell` reaches them.\n",
    );
    for one in &due.automations {
        let _ = write!(text, "\n## {}\n\n{}\n", one.title, one.task);
        if let Some(last) = one.last {
            let _ = write!(text, "\nThe last time was {}.\n", clock::at(last));
        }
        let planned = one
            .next
            .filter(|next| now() - next > 15 * 60)
            .map(clock::at);
        if let Some(planned) = planned {
            let _ = write!(
                text,
                "\nThis was planned for {planned}, but you couldn't wake up then.\n"
            );
        }
    }
    if !due.automations.is_empty() {
        text.push_str(
            "\nThis is yours to do now, all of it, with your tools. If one way doesn't work, try \
             another. Tell the user of a result only once you have it. If you can't get it done, \
             tell them what's missing, and plan it again if it could work later.\n",
        );
    }
    if due.automations.is_empty() && due.is_quiet {
        text.push_str(
            "\nNothing else woke you for a long time, so have a look around. Is there something in \
             your notes or plans that's worth doing or telling now? Is something worth planning? \
             Often there's nothing, and that's fine.\n",
        );
    }
    if due.is_silent {
        text.push_str(
            "\nYou and the user haven't spoken for a long time. Tell them something short that's \
             worth reading, such as what's coming up for them. If it's night for them, plan that \
             for the morning instead.\n",
        );
    }
    text.push_str("\nWhen you're done, stop. If there's nothing worth telling, tell nothing.");
    text
}

/// Something for the agent that isn't from the user, the way it's kept.
fn note(text: &str) -> Value {
    let mut note = context::note(text);
    note["id"] = json!(new_id("msg"));
    note["status"] = json!("completed");
    note["at"] = json!(now());
    note
}

/// The same for what the user said.
pub fn said(message: &Message) -> Value {
    let content = content(message);
    json!({ "id": new_id("msg"), "type": "message", "role": "user", "status": "completed", "content": content, "at": now() })
}

fn content(message: &Message) -> Vec<Value> {
    let mut content: Vec<_> = message.attachments.iter().map(attachment).collect();
    if !message.text.is_empty() {
        content.push(json!({ "type": "input_text", "text": message.text }));
    }
    content
}

/// About how many letters a model has to read for it.
pub fn size(message: &Message) -> usize {
    context::size(&json!({ "type": "message", "content": content(message) }))
}

/// What came with a message, the way OpenAI has it: only which file it is. The file stays where it
/// is, and it's read again for each request.
fn attachment(attachment: &Attachment) -> Value {
    let letters = attachment.tag().chars().count();
    let letters = letters
        + match &attachment.content {
            Content::Picture { .. } => {
                return json!({ "type": "input_image", "detail": "auto", "file_id": attachment.id });
            }
            Content::Pdf { data } => context::in_pdf(data.len()),
            Content::Text { text } => text.chars().count(),
            Content::Nothing => 0,
        };
    json!({ "type": "input_file", "file_id": attachment.id, "filename": attachment.name, "letters": letters })
}

/// A file that came with a message, for a model: what it reads of it, and where it is. Of an older
/// one, only where it is.
pub fn read_in(uploads: &Uploads, part: &Value, whole: bool) -> Vec<Value> {
    let said = |text: String| vec![json!({ "type": "input_text", "text": text })];
    let id = part["file_id"].as_str().unwrap_or_default();
    let name = part["filename"].as_str().unwrap_or("A picture");
    let found = match whole {
        true => uploads.attachment(id),
        false => uploads.find(id).map(|file| {
            file.map(|file| Attachment {
                id: file.id,
                name: file.name,
                path: file.path,
                content: Content::Nothing,
            })
        }),
    };
    let attachment = match found {
        Ok(Some(attachment)) => attachment,
        Ok(None) => return said(format!("({name} was here, but it's gone now.)")),
        Err(error) => {
            warn!("can't read the file {id}: {error:#}");
            return said(format!("({name} was here, but it can't be read now.)"));
        }
    };
    if !whole {
        let (name, path) = (&attachment.name, attachment.path.display());
        return said(format!("({name} was here, at {path})"));
    }
    let tag = || json!({ "type": "input_text", "text": attachment.tag() });
    match &attachment.content {
        Content::Picture { kind, data } => vec![
            tag(),
            json!({ "type": "input_image", "detail": "auto", "image_url": format!("data:{kind};base64,{data}") }),
        ],
        Content::Pdf { data } => vec![
            tag(),
            json!({ "type": "input_file", "filename": attachment.name, "file_data": format!("data:application/pdf;base64,{data}") }),
        ],
        Content::Text { text } => said(attachment.with_text(text)),
        Content::Nothing => vec![tag()],
    }
}

fn all_text(parts: &Value) -> String {
    let parts = parts.as_array().into_iter().flatten();
    let texts = parts.filter_map(|part| part["text"].as_str().or(part["refusal"].as_str()));
    texts.collect::<Vec<_>>().join("\n\n")
}

fn broken(error: anyhow::Error) -> Trouble {
    Trouble::Over(format!("{error:#}."))
}

pub fn lock<T>(place: &Mutex<T>) -> MutexGuard<'_, T> {
    place.lock().unwrap_or_else(PoisonError::into_inner)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_plan_is_to_be_done_and_not_only_told_of() {
        let at = clock::When::At("2026-12-28T20:00:00Z".into());
        let plan = clock::Automation::new("Call".into(), "Remind.".into(), at);
        let mut due = Due {
            automations: vec![plan],
            ..Due::default()
        };
        assert!(task(&due).contains("yours to do now"));

        // Nothing is asked of it when it only looks around.
        due.automations.clear();
        due.is_quiet = true;
        assert!(!task(&due).contains("yours to do now"));
    }
}
