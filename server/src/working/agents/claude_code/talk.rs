//! One conversation with a running `claude`.

use std::{
    collections::{HashMap, VecDeque},
    mem,
    time::Duration,
};

use serde_json::{Value, json};
use tokio::{
    sync::mpsc::{UnboundedReceiver, UnboundedSender},
    time::{Instant, sleep_until},
};

use super::{info, mode, reader::Reader, text, tools};
use crate::{
    objects::Usage,
    random::random_hex,
    working::{
        agent::{Answer, Ask, Command, Content, Info, Kind, Message, Reply, Step, Wants},
        agents::process::{PATIENCE, Process, SILENCE},
    },
};

/// How long something may take before it goes on in the background, so that `claude` can read what
/// the user said in the meantime.
const A_MOMENT: Duration = Duration::from_secs(3);

/// `claude` can need a little until something it began can go there. This is when to try again, and
/// how many times in all.
const AGAIN: Duration = Duration::from_secs(1);
const TRIES: u8 = 5;

/// Talk with a `claude` until it's gone.
pub async fn talk(
    process: Process,
    mut commands: UnboundedReceiver<Command>,
    report: UnboundedSender<Step>,
) {
    let mut talk = Talk {
        process,
        report,
        reader: Reader::default(),
        info: Info::default(),
        requests: 0,
        replies: HashMap::new(),
        open: HashMap::new(),
        asks: Vec::new(),
        last_change: Instant::now(),
        is_busy: false,
        unread: VecDeque::new(),
        tells: false,
        look_again: None,
        running: HashMap::new(),
    };
    // Stopping it then leaves alone what it does in the background. That can be stopped by itself.
    talk.request(info::FIRST, json!({ "perTaskStopAffordance": true }));
    talk.question(info::AGAIN[0]);

    loop {
        let next_move = talk.next_move();
        tokio::select! {
            line = talk.process.hear() => match line {
                Some(line) => talk.hear(&line),
                None => break,
            },
            command = commands.recv(), if !talk.process.is_leaving() => match command {
                Some(command) => talk.obey(command),
                None => talk.leave(),
            },
            () = sleep_until(talk.last_change + SILENCE), if talk.can_ask() => talk.ask(),
            () = sleep_until(next_move.unwrap_or_else(Instant::now)),
                if next_move.is_some() => talk.make_way(),
            () = sleep_until(talk.look_again.unwrap_or_else(Instant::now)),
                if talk.look_again.is_some() =>
            {
                talk.look_again = None;
                talk.question(info::AGAIN[1]);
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
        let error = format!("Claude Code stopped unexpectedly. {complaint}");
        let _ = report.send(Step::Failed(error.trim().into()));
    }
}

/// What to do with the answer to a request.
type Then = Box<dyn FnOnce(&Value) + Send>;

/// What's going on between Starfen and a running `claude`.
struct Talk {
    process: Process,
    report: UnboundedSender<Step>,
    reader: Reader,
    info: Info,
    /// How many requests it got from Starfen.
    requests: u64,
    /// What to do with the answers to some of them, by their IDs.
    replies: HashMap<String, Then>,
    /// Its own requests that have no answer yet, by their IDs.
    open: HashMap<String, Value>,
    /// Requests that weren't passed on yet. Tools that run side by side ask one after another, so
    /// this waits for a short silence, and then passes on all of them together.
    asks: Vec<Ask>,
    last_change: Instant,
    /// Whether a result is still to come.
    is_busy: bool,
    /// The IDs of what the user said since its turn began, and that it hasn't read yet.
    unread: VecDeque<String>,
    /// Whether it tells when it reads them. Older versions don't.
    tells: bool,
    /// When to ask about its MCP servers again, because some were still connecting.
    look_again: Option<Instant>,
    /// The commands and helpers that it waits for, by the IDs of their calls.
    running: HashMap<String, Running>,
}

/// Something that can go on in the background.
struct Running {
    /// When to move it there, if there's something to read by then.
    move_at: Instant,
    tries: u8,
}

impl Running {
    fn new() -> Self {
        Self {
            move_at: Instant::now() + A_MOMENT,
            tries: 0,
        }
    }
}

impl Talk {
    fn hear(&mut self, line: &Value) {
        let (id, request) = (text(&line["request_id"]), &line["request"]);
        match line["type"].as_str() {
            Some("control_request") if request["subtype"] == "can_use_tool" => {
                let tool = text(&request["tool_name"]);
                self.asks.push(Ask {
                    id: id.clone(),
                    call: text(&request["tool_use_id"]),
                    input: request["input"].to_string(),
                    action: tools::action(&tool, &request["input"]),
                    wants: if tool == tools::ASK {
                        Wants::Choice
                    } else {
                        let always = describe(&allowances(request));
                        Wants::Permission { always }
                    },
                    tool,
                });
                self.open.insert(id, request.clone());
                self.last_change = Instant::now();
            }
            // Without any answer, it would wait forever.
            Some("control_request") => self.say(refusal(&id)),
            Some("control_cancel_request") => {
                self.open.remove(&id);
                self.asks.retain(|ask| ask.id != id);
            }
            Some("control_response") => self.learn(&line["response"]),
            Some("command_lifecycle") => {
                self.tells = true;
                let unread = self.unread.front();
                if line["state"] == "started"
                    && unread.is_some_and(|id| line["command_uuid"] == **id)
                {
                    self.unread.pop_front();
                    self.report(Step::Heard(Usage::default()));
                }
            }
            _ => self.read(line),
        }
    }

    fn read(&mut self, line: &Value) {
        if self.reader.is_writing() {
            self.last_change = Instant::now();
        }
        for step in self.reader.read(line) {
            match step {
                Step::Began => self.is_busy = true,
                Step::CallReady {
                    ref id, ref action, ..
                } if matches!(action.kind, Kind::Execute | Kind::Delegate) => {
                    self.running.insert(id.clone(), Running::new());
                }
                Step::CallDone { ref id, .. } => {
                    self.running.remove(id);
                }
                Step::Finished(_) | Step::Failed(_) | Step::Lost => {
                    self.running.clear();
                    while !self.tells && self.unread.pop_front().is_some() {
                        self.report(Step::Heard(Usage::default()));
                    }
                    // It goes on right away with what it hasn't read, one after the other.
                    self.is_busy = self.unread.pop_front().is_some();
                    self.process.calm_down();
                    // Much of what it told about itself is old now.
                    self.question(info::AGAIN[0]);
                }
                _ => {}
            }
            self.report(step);
        }
    }

    /// An answer to one of Starfen's requests. Their IDs say what they were.
    fn learn(&mut self, response: &Value) {
        let id = text(&response["request_id"]);
        if let Some(reply) = self.replies.remove(&id) {
            return reply(response);
        }
        let question = id.rsplit_once('-').map_or("", |(question, _)| question);
        let place = info::AGAIN.iter().position(|again| *again == question);
        if let Some(next) = place.and_then(|place| info::AGAIN.get(place + 1)) {
            self.question(next);
        }
        if response["subtype"] == "success" && (place.is_some() || question == info::FIRST) {
            let before = self.info.clone();
            self.info.learn(question, &response["response"]);
            let mut servers = self.info.mcp_servers.iter();
            if question == info::AGAIN[1] && servers.any(|server| server.status == "pending") {
                self.look_again = Some(Instant::now() + PATIENCE);
            }
            if self.info != before {
                self.report(Step::Info(self.info.clone()));
            }
        }
    }

    fn obey(&mut self, command: Command) {
        match command {
            Command::Say(message) => {
                let id = new_uuid();
                let message = user(message, &id);
                if mem::replace(&mut self.is_busy, true) {
                    self.unread.push_back(id);
                }
                self.say(message);
            }
            Command::Answer { ask, answer } => {
                if let Some(request) = self.open.remove(&ask) {
                    // It only begins now.
                    if let Some(running) = self.running.get_mut(&text(&request["tool_use_id"])) {
                        *running = Running::new();
                    }
                    self.say(decision(&ask, &request, answer));
                }
            }
            Command::SetPermissions(permissions) => {
                self.request("set_permission_mode", json!({ "mode": mode(permissions) }));
            }
            Command::SetModel(model) => {
                let model = model.as_deref().unwrap_or("default");
                self.request("set_model", json!({ "model": model }));
                // How much fits in its mind depends on the model.
                self.question(info::AGAIN[0]);
            }
            Command::SetEffort(effort) => {
                let settings = json!({ "effortLevel": effort });
                self.request("apply_flag_settings", json!({ "settings": settings }));
                self.question(info::AGAIN[2]);
            }
            Command::SetFolders(folders) => {
                let permissions = json!({ "additionalDirectories": folders });
                let settings = json!({ "permissions": permissions });
                self.request("apply_flag_settings", json!({ "settings": settings }));
            }
            Command::AskQuota(reply) => self.ask_for("get_usage", json!({}), reply, |answer| {
                info::quota(&answer["response"])
            }),
            Command::AskAside {
                question,
                before,
                reply,
            } => {
                let before = before.iter();
                let before = before
                    .map(|(question, answer)| json!({ "question": question, "response": answer }));
                let request =
                    json!({ "question": question, "history": before.collect::<Vec<_>>() });
                self.ask_for("side_question", request, reply, |answer| {
                    result(answer).map(|answer| text(&answer["response"]))
                });
            }
            Command::Undo {
                message,
                only_look,
                reply,
            } => {
                let request = json!({ "user_message_id": message, "dry_run": only_look });
                self.ask_for("rewind_files", request, reply, |answer| {
                    result(answer).and_then(info::changed)
                });
            }
            Command::StopTask(id) => {
                self.request("stop_task", json!({ "task_id": id }));
            }
            // It decides that itself.
            Command::LetGo(_) => {}
            Command::Stop => self.stop(),
        }
    }

    fn stop(&mut self) {
        self.asks.clear();
        for (ask, request) in mem::take(&mut self.open) {
            self.say(decision(&ask, &request, Answer::No(None)));
        }
        if self.is_busy {
            self.unread.clear();
            self.request("interrupt", json!({ "cancel_queued": true }));
            self.process.hurry();
        } else {
            self.report(Step::Stopped);
        }
    }

    fn leave(&mut self) {
        self.stop();
        self.process.send_away();
    }

    /// `claude` can ask while it's still writing the same message. Wait for the end of that too.
    fn can_ask(&self) -> bool {
        !self.asks.is_empty() && !self.reader.is_writing()
    }

    fn ask(&mut self) {
        let asks = mem::take(&mut self.asks);
        self.report(Step::Ask(asks));
    }

    /// What keeps it from reading what the user said. What waits for the user hasn't begun yet.
    fn in_the_way(&self) -> impl Iterator<Item = (&String, &Running)> {
        self.running.iter().filter(|(id, running)| {
            let mut open = self.open.values();
            let waits = open.any(|ask| ask["tool_use_id"] == ***id);
            !self.unread.is_empty() && !waits && running.tries < TRIES
        })
    }

    fn next_move(&self) -> Option<Instant> {
        self.in_the_way().map(|(_, running)| running.move_at).min()
    }

    /// Let what takes long go on in the background, like Ctrl+B in a terminal. `claude` hears what
    /// came of it later.
    fn make_way(&mut self) {
        let now = Instant::now();
        let due = self.in_the_way().filter(|(_, it)| it.move_at <= now);
        let due: Vec<_> = due.map(|(id, _)| id.clone()).collect();
        for id in due {
            if let Some(running) = self.running.get_mut(&id) {
                running.move_at = now + AGAIN;
                running.tries += 1;
            }
            self.request("background_tasks", json!({ "tool_use_id": id }));
        }
    }

    fn question(&mut self, question: &str) {
        self.request(question, json!({}));
    }

    /// Returns the ID of the request.
    fn request(&mut self, subtype: &str, mut request: Value) -> String {
        self.requests += 1;
        request["subtype"] = json!(subtype);
        let id = format!("{subtype}-{}", self.requests);
        self.say(json!({ "type": "control_request", "request_id": id, "request": request }));
        id
    }

    /// Make a request for someone who waits for the answer.
    fn ask_for<T: Send + 'static>(
        &mut self,
        subtype: &str,
        request: Value,
        reply: Reply<T>,
        read: impl FnOnce(&Value) -> T + Send + 'static,
    ) {
        let id = self.request(subtype, request);
        let pass_on = move |answer: &Value| {
            let _ = reply.send(read(answer));
        };
        self.replies.insert(id, Box::new(pass_on));
    }

    fn say(&self, message: Value) {
        self.process.tell(message);
    }

    fn report(&self, step: Step) {
        let _ = self.report.send(step);
    }
}

/// What's in the answer to a request, or why it couldn't do it.
pub fn result(answer: &Value) -> Result<&Value, String> {
    match answer["subtype"].as_str() {
        Some("success") => Ok(&answer["response"]),
        _ => Err(text(&answer["error"])),
    }
}

/// Something the user said. The text comes last, or it wouldn't see a command in it.
fn user(message: Message, id: &str) -> Value {
    let base64 =
        |kind: &str, data: String| json!({ "type": "base64", "media_type": kind, "data": data });
    let mut content = Vec::new();
    // Each file says which one it is and where, before what it sees of it.
    for attachment in message.attachments {
        content.push(json!({ "type": "text", "text": attachment.tag() }));
        let name = attachment.name;
        content.extend(match attachment.content {
            Content::Picture { kind, data } => {
                Some(json!({ "type": "image", "source": base64(&kind, data) }))
            }
            Content::Pdf { data } => Some(
                json!({ "type": "document", "title": name, "source": base64("application/pdf", data) }),
            ),
            Content::Text { text } => {
                let source = json!({ "type": "text", "media_type": "text/plain", "data": text });
                Some(json!({ "type": "document", "title": name, "source": source }))
            }
            Content::Nothing => None,
        });
    }
    if !message.text.is_empty() {
        content.push(json!({ "type": "text", "text": message.text }));
    }
    let message = json!({ "role": "user", "content": content });
    json!({ "type": "user", "uuid": id, "priority": "next", "message": message })
}

/// It only takes IDs that look like this.
fn new_uuid() -> String {
    let digits = random_hex::<16>();
    let parts = [
        &digits[..8],
        &digits[8..12],
        &digits[13..16],
        &digits[17..20],
        &digits[20..],
    ];
    let [one, two, three, four, five] = parts;
    format!("{one}-{two}-4{three}-8{four}-{five}")
}

/// The answer to one of its requests.
fn decision(ask: &str, request: &Value, answer: Answer) -> Value {
    let mut input = request["input"].clone();
    let is_question = request["tool_name"] == tools::ASK;
    let no = |reason: String| json!({ "behavior": "deny", "message": reason });
    let decision = match answer {
        Answer::Yes => json!({ "behavior": "allow", "updatedInput": input }),
        Answer::Always => {
            let allowances = allowances(request);
            json!({ "behavior": "allow", "updatedInput": input, "updatedPermissions": allowances })
        }
        Answer::No(None) => no("The user said no.".into()),
        Answer::No(Some(words)) => {
            let did = if is_question {
                "didn't choose"
            } else {
                "said no"
            };
            no(format!("The user {did}, and wrote this instead: {words}"))
        }
        Answer::Unseen => no("The user can't see choices here. Ask in plain words instead.".into()),
        Answer::Chose(answers) => {
            input["answers"] = answers;
            json!({ "behavior": "allow", "updatedInput": input })
        }
    };
    let response = json!({ "subtype": "success", "request_id": ask, "response": decision });
    json!({ "type": "control_response", "response": response })
}

/// What it may do from now on if the answer is "always". It suggests that itself. As in T3 Code,
/// this only lasts as long as the session, and doesn't end up in the user's settings.
fn allowances(request: &Value) -> Vec<Value> {
    let edits = json!({ "type": "setMode", "mode": "acceptEdits", "destination": "session" });
    if request["tool_name"] == tools::PLAN {
        return vec![edits];
    }
    let suggestions = request["permission_suggestions"].as_array();
    let suggestions = suggestions.into_iter().flatten().cloned();
    let suggestions = suggestions.map(|mut suggestion| {
        suggestion["destination"] = json!("session");
        suggestion
    });
    // Nobody should end up in another mode than this one without choosing it.
    let is_fine = |suggestion: &Value| suggestion["type"] != "setMode" || *suggestion == edits;
    suggestions.filter(is_fine).collect()
}

fn describe(allowances: &[Value]) -> Option<String> {
    let list = |values: &Value, name: &dyn Fn(&Value) -> String| {
        let names = values.as_array().into_iter().flatten().map(name);
        names.collect::<Vec<_>>().join(", ")
    };
    let describe = |allowance: &Value| match allowance["type"].as_str()? {
        "addRules" => Some(list(
            &allowance["rules"],
            &|rule| match rule["ruleContent"].as_str() {
                Some(content) => format!("{}({content})", text(&rule["toolName"])),
                None => text(&rule["toolName"]),
            },
        )),
        "addDirectories" => Some(list(&allowance["directories"], &text)),
        "setMode" => Some("all edits".into()),
        _ => None,
    };
    let parts: Vec<_> = allowances.iter().filter_map(describe).collect();
    (!parts.is_empty()).then(|| parts.join(", "))
}

fn refusal(request: &str) -> Value {
    let error = "Starfen doesn't support this.";
    let response = json!({ "subtype": "error", "request_id": request, "error": error });
    json!({ "type": "control_response", "response": response })
}
