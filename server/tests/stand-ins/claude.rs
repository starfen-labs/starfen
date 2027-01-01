//! Stands in for Claude Code in the tests. Each message is one of the tasks in `work`, such as
//! `say hello` or `crash`. What it heard goes to `heard`, unless it only answers a question.

use std::{
    env,
    fs::{File, OpenOptions},
    io::{self, BufRead, Write},
    path::Path,
    process, thread,
    time::Duration,
};

use serde_json::json;
use tokio::signal::unix::{SignalKind, signal};

use crate::scenarios::scenario;

#[allow(dead_code)]
#[path = "../../../scenarios/src/lib.rs"]
mod scenarios;

const USAGE: &str = r#"{"subscription_type":"max","session":{"total_cost_usd":0.5},"rate_limits":{"five_hour":{"utilization":80,"utilization_precise":79.5,"resets_at":"2026-12-15T11:10:00.139330+00:00"},"seven_day_big":{"utilization":12,"resets_at":null},"seven_day_secret":{"utilization":3,"resets_at":null},"model_scoped":[{"display_name":"Bigger","utilization":47,"resets_at":null}]},"behaviors":{"day":{"recommendations":[{"pct":95,"title":"Rest more","detail":"run /clear"}]}}}"#;
const SERVICES: &str = r#"{"mcpServers":[{"name":"files","status":"connected","tools":[{},{}]}]}"#;
const LIMITS: &str = r#"{"type":"rate_limit_event","rate_limit_info":{"unifiedWindows":{"five_hour":{"utilization":0.25,"resetsAt":1797333000}}}}"#;
const FINISH: &str = r#"{"type":"result","subtype":"success","is_error":false,"result":"","usage":{"input_tokens":3,"cache_read_input_tokens":100,"cache_creation_input_tokens":20,"output_tokens":9,"output_tokens_details":{"thinking_tokens":4}}}"#;
const STOPPED: &str = r#"{"type":"result","subtype":"error_during_execution","is_error":true,"errors":["[diagnostic]"]}"#;
const MESSAGE_STOP: &str = r#"{"type":"message_stop"}"#;

/// What Claude Code says about itself, with the commands that the user gave it.
fn initialize() -> String {
    let s = scenario();
    let commands = json!([
        { "name": s["commands.first"], "description": s["commands.first_about"], "argumentHint": s["commands.first_hint"] },
        { "name": s["commands.second"], "description": s["commands.second_about"], "aliases": [s["commands.second_alias"]] },
    ]);
    let models = r#"[{"value":"big","displayName":"Big","supportedEffortLevels":["low","high"]}]"#;
    format!(
        r#"{{"claude_code_version":"9.9.9","account":{{"email":"private"}},"models":{models},"commands":{commands}}}"#
    )
}

/// A question with choices, as Claude Code asks it.
fn choice() -> String {
    let options: Vec<_> = scenario()
        .list("choice.options")
        .iter()
        .map(|label| json!({ "label": label }))
        .collect();
    json!({ "questions": [{ "question": scenario()["choice.question"], "options": options }] })
        .to_string()
}

struct Claude {
    log: Option<File>,
    line: String,
    task: String,
    model: String,
    effort: String,
    session: String,
    messages: u32,
    /// How far it may go without asking, in its own words.
    mode: String,
    /// Whether it may be given full access while it runs.
    takes_all: bool,
    /// The calls that it asked about. With full access, it doesn't ask.
    asked: Vec<String>,
}

/// The mode in which it never asks.
const ALL: &str = "bypassPermissions";

fn main() {
    let words: Vec<String> = env::args().skip(1).collect();
    if words == ["auth", "status"] {
        // Someone is signed in, unless a file next to its others says that nobody is.
        let files = env::var("CLAUDE_CONFIG_DIR").expect("files of its own");
        println!(r#"{{"email":"private"}}"#);
        process::exit(Path::new(&files).join("signed-out").exists().into());
    }
    let safe = env::var_os("CLAUDE_CODE_SAFE_MODE").is_some_and(|mode| !mode.is_empty());
    let mut claude = Claude {
        log: (!safe).then(|| append("heard")),
        line: String::new(),
        task: String::new(),
        model: "normal".into(),
        effort: "high".into(),
        session: process::id().to_string(),
        messages: 0,
        mode: "default".into(),
        takes_all: false,
        asked: Vec::new(),
    };
    claude.note(&format!("started: {}", words.join(" ")));
    let mode = words.iter().position(|word| word == "--permission-mode");
    claude.mode = mode
        .and_then(|at| words.get(at + 1))
        .cloned()
        .unwrap_or(claude.mode);
    // A file next to its others turns full access off, as an organization can.
    let is_off = Path::new("no-full-access").exists();
    let allows = words
        .iter()
        .any(|word| word == "--allow-dangerously-skip-permissions");
    claude.takes_all = !is_off && (allows || claude.mode == ALL);
    for word in &words {
        if let Some(model) = word.strip_prefix("--model=") {
            claude.model = model.into();
        } else if let Some(session) = word.strip_prefix("--resume=") {
            claude.session = session.into();
            if !Path::new(&format!("session-{session}")).exists() {
                claude.write(&format!(
                    r#"{{"type":"result","subtype":"error_during_execution","is_error":true,"errors":["No conversation found with session ID: {session}"]}}"#
                ));
                process::exit(1);
            }
        }
    }
    if !safe {
        append(&format!("session-{}", claude.session));
    }
    while claude.listen() {
        if claude.line.contains(r#""type":"user""#) {
            claude.work();
        } else {
            claude.tell();
        }
    }
    claude.note("left");
}

/// A file to add to, made if it isn't there yet.
fn append(path: &str) -> File {
    let file = OpenOptions::new().create(true).append(true).open(path);
    file.expect("a file to add to")
}

/// What follows the first `mark` in `line`, up to a quote. Without `mark`, the line itself.
fn after_first<'a>(line: &'a str, mark: &str) -> &'a str {
    up_to_quote(line.find(mark).map_or(line, |at| &line[at + mark.len()..]))
}

/// The same, after the last `mark`.
fn after_last<'a>(line: &'a str, mark: &str) -> &'a str {
    up_to_quote(line.rfind(mark).map_or(line, |at| &line[at + mark.len()..]))
}

fn up_to_quote(text: &str) -> &str {
    text.split_once('"').map_or(text, |(head, _)| head)
}

impl Claude {
    fn note(&mut self, text: &str) {
        if let Some(log) = &mut self.log {
            let _ = writeln!(log, "{text}");
        }
    }

    fn write(&self, line: &str) {
        let mut out = io::stdout().lock();
        if writeln!(out, "{line}").and_then(|()| out.flush()).is_err() {
            process::exit(141);
        }
    }

    fn event(&self, event: &str) {
        self.write(&format!(
            r#"{{"type":"stream_event","parent_tool_use_id":null,"event":{event}}}"#
        ));
    }

    /// Reads a line, and keeps it in the log. False once nothing more comes.
    fn hear(&mut self) -> bool {
        let mut bytes = Vec::new();
        let read = io::stdin().lock().read_until(b'\n', &mut bytes);
        if read.is_err() || bytes.pop() != Some(b'\n') {
            return false;
        }
        self.line = String::from_utf8_lossy(&bytes)
            .trim_matches([' ', '\t'])
            .into();
        if let Some(log) = &mut self.log {
            let _ = writeln!(log, "{}", self.line);
        }
        true
    }

    /// Waits for something other than a question.
    fn listen(&mut self) -> bool {
        while self.hear() {
            if self.line.contains(r#""subtype":"interrupt""#)
                || !self.line.contains(r#""type":"control_request""#)
            {
                return true;
            }
            self.tell();
        }
        false
    }

    /// Answers a question, or does as told.
    fn tell(&mut self) {
        let id = after_first(&self.line, r#""request_id":""#).to_owned();
        let answer = if id.starts_with("initialize") {
            initialize()
        } else if id.starts_with("get_context_usage") {
            format!(
                r#"{{"model":"{}","totalTokens":1200,"maxTokens":200000,"memoryFiles":[{{"path":"/home/CLAUDE.md","tokens":40}}],"skills":{{"skillFrontmatter":[{{"name":"{}","tokens":9}}]}}}}"#,
                self.model,
                &scenario()["commands.first"]
            )
        } else if id.starts_with("get_settings") {
            format!(
                r#"{{"applied":{{"effort":"{}"}},"effective":{{"env":{{"KEY":"private"}}}}}}"#,
                self.effort
            )
        } else if id.starts_with("get_usage") {
            USAGE.into()
        } else if id.starts_with("mcp_status") {
            SERVICES.into()
        } else if id.starts_with("side_question") {
            json!({ "response": &scenario()["chat.aside_answer"] }).to_string()
        } else {
            if id.starts_with("set_model") {
                self.model = after_last(&self.line, r#""model":""#).into();
            } else if id.starts_with("apply_flag_settings") {
                self.effort = after_last(&self.line, r#""effortLevel":""#).into();
            } else if id.starts_with("set_permission_mode") {
                let mode = after_last(&self.line, r#""mode":""#).to_owned();
                if mode == ALL && !self.takes_all {
                    return self.write(&format!(
                        r#"{{"type":"control_response","response":{{"subtype":"error","request_id":"{id}","error":"Cannot set permission mode to {ALL}"}}}}"#
                    ));
                }
                self.mode = mode;
            }
            String::from("{}")
        };
        self.write(&format!(
            r#"{{"type":"control_response","response":{{"subtype":"success","request_id":"{id}","response":{answer}}}}}"#
        ));
        if id.starts_with("stop_task") {
            // What it stops leaves its list, and then it says that this was stopped.
            let task = after_last(&self.line, r#""task_id":""#).to_owned();
            self.background("");
            let mut stopped = json!({ "type": "system", "subtype": "task_notification" });
            stopped["task_id"] = json!(task);
            stopped["status"] = json!("stopped");
            self.write(&stopped.to_string());
        }
        if id.starts_with("rename_session") {
            let title = after_last(&self.line, r#""title":""#);
            self.write(&format!(
                r#"{{"type":"system","subtype":"session_title_changed","title":"{title}"}}"#
            ));
        }
    }

    fn message(&self) -> String {
        format!("msg_{}_{}", process::id(), self.messages)
    }

    fn begin(&mut self) {
        self.messages += 1;
        let id = self.message();
        self.event(&format!(
            r#"{{"type":"message_start","message":{{"id":"{id}"}}}}"#
        ));
    }

    /// A block at `index` of a kind such as `text`, in two pieces, then whole.
    fn text(&self, index: u32, kind: &str, text: &str) {
        let (first, rest) = text.split_at(text.chars().next().map_or(0, char::len_utf8));
        self.event(&format!(
            r#"{{"type":"content_block_start","index":{index},"content_block":{{"type":"{kind}"}}}}"#
        ));
        for piece in [first, rest] {
            self.event(&format!(
                r#"{{"type":"content_block_delta","index":{index},"delta":{{"type":"{kind}_delta","{kind}":"{piece}"}}}}"#
            ));
        }
        let id = self.message();
        self.write(&format!(
            r#"{{"type":"assistant","message":{{"id":"{id}","content":[{{"type":"{kind}","{kind}":"{text}"}}]}}}}"#
        ));
        self.event(&format!(
            r#"{{"type":"content_block_stop","index":{index}}}"#
        ));
    }

    fn say(&mut self, text: &str) {
        self.begin();
        self.text(0, "text", text);
        self.event(MESSAGE_STOP);
    }

    /// A command for Bash at `index`, and the question whether it may run.
    fn call(&mut self, index: u32, id: &str, command: &str) {
        self.event(&format!(
            r#"{{"type":"content_block_start","index":{index},"content_block":{{"type":"tool_use","id":"{id}","name":"Bash","input":{{}}}}}}"#
        ));
        self.event(&format!(
            r#"{{"type":"content_block_delta","index":{index},"delta":{{"type":"input_json_delta","partial_json":"{{\"command\":"}}}}"#
        ));
        self.event(&format!(
            r#"{{"type":"content_block_delta","index":{index},"delta":{{"type":"input_json_delta","partial_json":"\"{command}\"}}"}}}}"#
        ));
        self.event(&format!(
            r#"{{"type":"content_block_stop","index":{index}}}"#
        ));
        if self.mode == ALL {
            return;
        }
        self.asked.push(id.into());
        self.write(&format!(
            r#"{{"type":"control_request","request_id":"ask-{id}","request":{{"subtype":"can_use_tool","tool_name":"Bash","input":{{"command":"{command}"}},"tool_use_id":"{id}"}}}}"#
        ));
    }

    /// Waits for the answer about the call `id`, and does what it says. False once the user stopped it.
    fn obey(&mut self, id: &str, command: &str) -> bool {
        let is_asked = self.asked.iter().any(|asked| asked == id);
        if is_asked && !self.listen() {
            process::exit(0);
        }
        let output = if !is_asked || self.line.contains(r#""behavior":"allow""#) {
            format!(r#""ran {command}","is_error":false"#)
        } else {
            let reason = after_last(&self.line, r#""message":""#);
            format!(r#""{reason}","is_error":true"#)
        };
        self.write(&format!(
            r#"{{"type":"user","message":{{"content":[{{"type":"tool_result","tool_use_id":"{id}","content":{output}}}]}}}}"#
        ));
        // A real one would go on for a moment too, before it hears that it should stop.
        if self.line.contains("The user stopped this.") {
            if self.listen() {
                self.stop();
            }
            return false;
        }
        true
    }

    /// Lets the user choose, and waits for what they chose.
    fn choose(&mut self) -> bool {
        let (id, choice) = (self.message(), choice());
        self.write(&format!(
            r#"{{"type":"assistant","message":{{"id":"{id}","content":[{{"type":"tool_use","id":"choice","name":"AskUserQuestion","input":{choice}}}]}}}}"#
        ));
        self.write(&format!(
            r#"{{"type":"control_request","request_id":"ask-choice","request":{{"subtype":"can_use_tool","tool_name":"AskUserQuestion","input":{choice},"tool_use_id":"choice"}}}}"#
        ));
        // A question is for the user, however far it may go.
        self.asked.push("choice".into());
        self.obey("choice", "choice")
    }

    fn compact(&self) {
        // The real one says so every few seconds, with another ID each time.
        for id in ["c1", "c1-again"] {
            self.write(&format!(
                r#"{{"type":"system","subtype":"status","status":"compacting","uuid":"{id}"}}"#
            ));
        }
        self.write(
            r#"{"type":"system","subtype":"status","status":null,"compact_result":"success","uuid":"c2"}"#,
        );
        self.start();
        self.write(
            r#"{"type":"system","subtype":"compact_boundary","uuid":"c3","compact_metadata":{"pre_tokens":900,"post_tokens":90}}"#,
        );
        let summary = &scenario()["chat.summary"];
        self.write(&format!(
            r#"{{"type":"user","isSynthetic":true,"message":{{"role":"user","content":"<system-reminder>For the model.</system-reminder>\n{summary}"}}}}"#
        ));
    }

    fn start(&self) {
        self.write(&format!(
            r#"{{"type":"system","subtype":"init","session_id":"{}"}}"#,
            self.session
        ));
    }

    fn stop(&mut self) {
        self.tell();
        self.write(STOPPED);
    }

    fn background(&self, tasks: &str) {
        self.write(&format!(
            r#"{{"type":"system","subtype":"background_tasks_changed","tasks":[{tasks}]}}"#
        ));
    }

    /// Reads what the user said, and tells that.
    fn take_up(&mut self) {
        self.task = after_last(&self.line, r#""text":""#).into();
        let uuid = after_last(&self.line, r#""uuid":""#);
        self.write(&format!(
            r#"{{"type":"command_lifecycle","state":"started","command_uuid":"{uuid}"}}"#
        ));
    }

    fn work(&mut self) {
        self.take_up();
        self.start();
        let task = self.task.clone();
        match task.as_str() {
            _ if task.starts_with("say") => {
                self.say(task.strip_prefix("say ").unwrap_or(&task));
                self.write(LIMITS);
            }
            "think" => {
                self.begin();
                self.text(0, "thinking", &scenario()["work.thought"]);
                self.text(1, "text", &scenario()["work.answer"]);
                self.event(MESSAGE_STOP);
            }
            "run both" => {
                let (one, two) = (
                    format!("one{}", process::id()),
                    format!("two{}", process::id()),
                );
                self.begin();
                self.call(0, &one, "one");
                self.call(1, &two, "two");
                self.event(MESSAGE_STOP);
                if !self.obey(&one, "one") || !self.obey(&two, "two") {
                    return;
                }
                self.say(&scenario()["work.both_done"]);
            }
            _ if task.starts_with("run") => {
                let command = task.strip_prefix("run ").unwrap_or(&task);
                self.begin();
                let id = format!("toolu_{}", self.messages);
                self.call(0, &id, command);
                self.event(MESSAGE_STOP);
                if !self.obey(&id, command) {
                    return;
                }
                self.say("Done.");
            }
            "choose" => {
                if !self.choose() {
                    return;
                }
                self.say("Thanks.");
            }
            "compact" => self.compact(),
            "later" => {
                self.background(
                    r#"{"task_id":"t1","task_type":"local_bash","description":"Waits"}"#,
                );
                self.say("Started.");
                self.write(FINISH);
                while !Path::new("done").exists() {
                    thread::sleep(Duration::from_millis(20));
                }
                self.background("");
                self.start();
                self.say(&scenario()["work.finished"]);
            }
            // Its server writes to a file, and ends with an error.
            "serve" => {
                let file = env::current_dir().unwrap().join("t3.output");
                std::fs::write(&file, "\u{1b}[32mready\u{1b}[0m\n").unwrap();
                let id = self.message();
                self.write(&json!({ "type": "assistant", "message": { "id": id, "content": [
                    { "type": "tool_use", "id": "serve1", "name": "Bash", "input": { "command": "serve" } },
                ] } }).to_string());
                let said = format!(
                    "Command running in background with ID: t3. Output is being written to: {}. You will hear about it.",
                    file.display()
                );
                self.write(
                    &json!({ "type": "user", "message": { "content": [
                    { "type": "tool_result", "tool_use_id": "serve1", "content": said },
                ] } })
                    .to_string(),
                );
                self.background(r#"{"task_id":"t3","description":"Serves"}"#);
                self.say("Started.");
                self.write(FINISH);
                while !Path::new("done").exists() {
                    thread::sleep(Duration::from_millis(20));
                }
                self.background("");
                self.write(r#"{"type":"system","subtype":"task_notification","task_id":"t3","status":"failed"}"#);
                return;
            }
            "help" => {
                self.help();
                return;
            }
            "listen" => {
                self.say(&scenario()["work.listening"]);
                if !self.listen() {
                    process::exit(0);
                }
                self.take_up();
                let said = self.task.clone();
                self.say(&said);
            }
            "build" => self.build(),
            "nap" => {
                thread::sleep(Duration::from_millis(300));
                self.say(&scenario()["work.awake"]);
            }
            "wait" => {
                self.begin();
                self.event(r#"{"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#);
                self.event(r#"{"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"Working"}}"#);
                if !self.listen() {
                    process::exit(0);
                }
                self.stop();
                return;
            }
            "ignore" => self.ignore(),
            "crash" => {
                eprintln!("a detail");
                eprintln!("out of luck");
                process::exit(1);
            }
            _ => {}
        }
        self.write(FINISH);
    }

    /// Sends a helper off that looks at a file in the background, and tells what it found, or
    /// fails. Its own lines name the call that sent it.
    fn help(&mut self) {
        let s = scenario();
        let (name, asked) = (&s["work.helper"], &s["work.subtask"]);
        let own = |role: &str, block: serde_json::Value| {
            let message = json!({ "content": [block] });
            json!({ "type": role, "parent_tool_use_id": "help1", "message": message }).to_string()
        };
        let words = |text: &str| json!({ "type": "text", "text": text });
        let sent = json!({ "description": name, "prompt": asked });
        let call = json!({ "type": "tool_use", "id": "help1", "name": "Agent", "input": sent });
        let message = json!({ "id": self.message(), "content": [call] });
        self.write(&json!({ "type": "assistant", "message": message }).to_string());
        // With a file `old`, the list doesn't say what a task is, and the helper speaks before
        // the line that tells how it began.
        let is_old = Path::new("old").exists();
        let mut about = json!({ "task_id": "h1", "task_type": "local_agent", "description": name });
        let mut began = about.clone();
        if is_old {
            about.as_object_mut().unwrap().remove("task_type");
            self.write(&own("assistant", words(&s["work.helper_says"])));
        }
        self.background(&about.to_string());
        began["type"] = json!("system");
        began["subtype"] = json!("task_started");
        began["tool_use_id"] = json!("help1");
        began["prompt"] = json!(asked);
        began["is_backgrounded"] = json!(true);
        self.write(&began.to_string());
        let result = json!({ "type": "tool_result", "tool_use_id": "help1", "content": "" });
        let message = json!({ "content": [result] });
        self.write(&json!({ "type": "user", "message": message }).to_string());
        // What it's told comes like this too. Those aren't its words.
        self.write(&own("user", words(asked)));
        if !is_old {
            self.write(&own("assistant", words(&s["work.helper_says"])));
        }
        let look = json!({ "file_path": s["files.sheet"] });
        let call = json!({ "type": "tool_use", "id": "look1", "name": "Read", "input": look });
        self.write(&own("assistant", call));
        self.say("Started.");
        self.write(FINISH);
        // With a file `stays`, it goes on until it's told to stop.
        if Path::new("stays").exists() {
            return;
        }
        while !Path::new("done").exists() {
            thread::sleep(Duration::from_millis(20));
        }
        let read = json!({ "type": "tool_result", "tool_use_id": "look1", "content": "" });
        self.write(&own("user", read));
        self.write(&own("assistant", words(&s["work.helper_found"])));
        self.background("");
        let status = match Path::new("broken").exists() {
            true => "failed",
            false => "completed",
        };
        let mut ended = json!({ "type": "system", "subtype": "task_notification" });
        ended["task_id"] = json!("h1");
        ended["tool_use_id"] = json!("help1");
        ended["status"] = json!(status);
        ended["summary"] = json!(s["work.helper_found"]);
        self.write(&ended.to_string());
    }

    /// Starts `make` in the background, and takes up the next message while it runs.
    fn build(&mut self) {
        let id = self.message();
        self.write(&format!(
            r#"{{"type":"assistant","message":{{"id":"{id}","content":[{{"type":"tool_use","id":"build1","name":"Bash","input":{{"command":"make"}}}}]}}}}"#
        ));
        if !self.listen() {
            process::exit(0);
        }
        let said = self.line.clone();
        while !self.line.contains(r#""subtype":"background_tasks""#) {
            if !self.hear() {
                process::exit(0);
            }
            self.tell();
        }
        self.write(r#"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"build1","content":"Running in the background.","is_error":false}]}}"#);
        self.background(r#"{"task_id":"t2","description":"make"}"#);
        self.line = said;
        self.take_up();
        let task = self.task.clone();
        self.say(&task);
    }

    /// Says it's working, then waits only to be ended. Being ended, it cleans up first.
    fn ignore(&mut self) -> ! {
        let runtime = tokio::runtime::Builder::new_current_thread()
            .enable_all()
            .build()
            .expect("a runtime");
        runtime.block_on(async {
            let mut end = signal(SignalKind::terminate()).expect("a way to hear the end");
            self.say("Working");
            end.recv().await;
        });
        let mut log = append("heard");
        let _ = writeln!(log, "cleaned up");
        process::exit(143);
    }
}
