//! Talks to a service over the Model Context Protocol. Only this file knows how. It tries version
//! 2026-07-28 first, and begins the older way with services that don't know it yet.

use std::{collections::HashMap, env, error::Error, process::Stdio, sync::Arc, time::Duration};

use reqwest::header::{HeaderName, HeaderValue, USER_AGENT};
use rmcp::{
    ClientHandler, Peer, RoleClient, ServiceError,
    model::{
        CallToolRequestParams, CallToolResult, ClientConfig, ContentBlock, Implementation,
        ProtocolVersion, ResourceContents, SubscriptionFilter,
    },
    service::{
        ClientInitializeError, ClientLifecycleMode, ClientServiceExt, NotificationContext,
        RunningService, RunningServiceCancellationToken,
    },
    transport::{
        DynamicTransportError, StreamableHttpClientTransport, TokioChildProcess,
        child_process::process_wrap::tokio::{CommandWrap, KillOnDrop, ProcessGroup},
        streamable_http_client::StreamableHttpClientTransportConfig,
    },
};
use serde_json::Value;
use tokio::{
    io::{AsyncBufReadExt, BufReader},
    process::{ChildStderr, Command},
    sync::Notify,
    task::JoinHandle,
    time::{sleep, timeout},
};

use super::place::Place;

/// How long a service gets to begin, and to say which tools it has. Some programs have to be
/// downloaded first.
const START: Duration = Duration::from_secs(60);

/// How long one call can take.
const LONGEST: Duration = Duration::from_secs(5 * 60);

/// How many letters of a result a model gets to read.
const RESULT: usize = 30_000;

/// What a program gets to know. Everything else that Starfen was started with, such as a key for
/// something else, is none of its business.
const KNOWN: [&str; 15] = [
    "HOME",
    "LANG",
    "LC_ALL",
    "LOGNAME",
    "PATH",
    "SHELL",
    "TERM",
    "TMPDIR",
    "USER",
    "HTTP_PROXY",
    "HTTPS_PROXY",
    "NO_PROXY",
    "http_proxy",
    "https_proxy",
    "no_proxy",
];

/// Why there's no connection.
#[derive(Clone, Debug, PartialEq)]
pub enum Trouble {
    /// It wants to know who's there.
    Locked,
    Failed(String),
}

/// A tool, as the service describes it.
#[derive(Clone)]
pub struct Offer {
    pub name: String,
    pub title: Option<String>,
    pub about: String,
    pub input: Value,
    /// It says that it changes nothing.
    pub only_looks: bool,
}

/// An open connection. It lasts until [`Session::close`], or until the service is gone.
pub struct Session {
    line: Line,
    stop: RunningServiceCancellationToken,
    end: JoinHandle<()>,
    news: Option<JoinHandle<()>>,
    complaint: Option<JoinHandle<String>>,
}

/// Uses the tools of a service. Any number of calls can go on at once.
#[derive(Clone)]
pub struct Line {
    peer: Peer<RoleClient>,
    /// Its tools may be different now.
    changed: Arc<Notify>,
}

/// What a service can ask Starfen for, which is nothing yet. It can only say that it has new tools.
struct Starfen(Arc<Notify>);

impl ClientHandler for Starfen {
    fn get_info(&self) -> ClientConfig {
        let mut me = ClientConfig::default();
        me.client_info = Implementation::new("starfen", env!("CARGO_PKG_VERSION"));
        me
    }

    async fn on_tool_list_changed(&self, _: NotificationContext<RoleClient>) {
        self.0.notify_one();
    }
}

impl Session {
    pub async fn open(place: &Place) -> Result<Self, Trouble> {
        let slow = format!("It didn't answer within {} seconds.", START.as_secs());
        match timeout(START, begin(place)).await {
            Ok(session) => session,
            Err(_) => Err(Trouble::Failed(slow)),
        }
    }

    fn new(
        service: RunningService<RoleClient, Starfen>,
        complaint: Option<JoinHandle<String>>,
    ) -> Self {
        let line = Line {
            peer: service.peer().clone(),
            changed: service.service().0.clone(),
        };
        let stop = service.cancellation_token();
        let end = tokio::spawn(async move {
            let _ = service.waiting().await;
        });
        let info = line.peer.peer_info();
        let tools = info
            .as_ref()
            .and_then(|info| info.capabilities.tools.as_ref());
        let tells = tools.is_some_and(|tools| tools.list_changed == Some(true));
        // Since 2026-07-28, services only tell those who asked for it.
        let must_ask = info.is_some_and(|info| !info.protocol_version.has_initialize());
        let news = (tells && must_ask).then(|| tokio::spawn(listen(line.clone())));
        Self {
            line,
            stop,
            end,
            news,
            complaint,
        }
    }

    pub fn line(&self) -> Line {
        self.line.clone()
    }

    /// What it's called, and what a model should know about it. Both can be empty.
    pub fn about(&self) -> (String, String) {
        let Some(info) = self.line.peer.peer_info() else {
            return Default::default();
        };
        let name = info.server_info.as_ref().map(|server| {
            let name = server.title.as_ref().unwrap_or(&server.name);
            format!("{name} {}", server.version)
        });
        let guide = info.instructions.clone();
        (name.unwrap_or_default(), guide.unwrap_or_default())
    }

    pub async fn tools(&self) -> Result<Vec<Offer>, Trouble> {
        let info = self.line.peer.peer_info();
        if info.is_some_and(|info| info.capabilities.tools.is_none()) {
            return Ok(Vec::new());
        }
        let tools = match timeout(START, self.line.peer.list_all_tools()).await {
            Ok(Ok(tools)) => tools,
            Ok(Err(error)) if error.auth_challenge().is_some() => return Err(Trouble::Locked),
            Ok(Err(ServiceError::TransportSend(error))) => return Err(broken(&error)),
            Ok(Err(ServiceError::McpError(error))) => {
                return Err(Trouble::Failed(error.message.into()));
            }
            Ok(Err(error)) => return Err(Trouble::Failed(format!("{error}."))),
            Err(_) => return Err(Trouble::Failed("It doesn't say which tools it has.".into())),
        };
        let offers = tools.into_iter().map(|tool| {
            let hints = tool.annotations.unwrap_or_default();
            Offer {
                name: tool.name.into_owned(),
                title: tool.title.or(hints.title),
                about: tool.description.unwrap_or_default().into_owned(),
                input: Value::Object(tool.input_schema.as_ref().clone()),
                only_looks: hints.read_only_hint == Some(true),
            }
        });
        Ok(offers.collect())
    }

    /// Wait until its tools may have changed. `false` if it's gone.
    pub async fn news(&mut self) -> bool {
        tokio::select! {
            () = self.line.changed.notified() => true,
            _ = &mut self.end => false,
        }
    }

    /// Returns once it's gone, with the last things that it complained about.
    pub async fn close(self) -> String {
        if let Some(news) = self.news {
            news.abort();
        }
        if !self.end.is_finished() {
            self.stop.cancel();
            let _ = self.end.await;
        }
        last_words(self.complaint).await
    }
}

/// Start the program, or call the address, and find out which version of the protocol to use.
async fn begin(place: &Place) -> Result<Session, Trouble> {
    let mode = ClientLifecycleMode::Auto {
        preferred_versions: vec![ProtocolVersion::V_2026_07_28],
        legacy_version: Some(ProtocolVersion::V_2025_11_25),
    };
    let me = Starfen(Arc::default());
    match place {
        Place::Program { command, args, env } => {
            let mut program = Command::new(command);
            program.args(args).env_clear();
            program.envs(
                KNOWN
                    .iter()
                    .filter_map(|name| Some((name, env::var_os(name)?))),
            );
            program.envs(env);
            if let Some(home) = env::home_dir() {
                program.current_dir(home);
            }
            // Many of these start another program, which has to end with them. Ctrl-C in Starfen's
            // terminal is for Starfen.
            let mut program = CommandWrap::from(program);
            program.wrap(ProcessGroup::leader()).wrap(KillOnDrop);
            let program = TokioChildProcess::builder(program).stderr(Stdio::piped());
            let (program, stderr) = program.spawn().map_err(|error| {
                Trouble::Failed(match error.kind() {
                    std::io::ErrorKind::NotFound => {
                        format!("There's no program called '{command}' on this computer.")
                    }
                    _ => format!("'{command}' can't be started: {error}."),
                })
            })?;
            let complaint = stderr.map(|stderr| tokio::spawn(listen_to(stderr)));
            match me.serve_with_lifecycle(program, mode).await {
                Ok(service) => Ok(Session::new(service, complaint)),
                Err(error) => {
                    let words = last_words(complaint).await;
                    Err(match words.is_empty() {
                        true => trouble(&error),
                        false => Trouble::Failed(words),
                    })
                }
            }
        }
        Place::Address { url, headers } => {
            let mut all = HashMap::new();
            let name = concat!("starfen/", env!("CARGO_PKG_VERSION"));
            all.insert(USER_AGENT, HeaderValue::from_static(name));
            for (name, value) in headers {
                let wrong = |_| Trouble::Failed(format!("The header '{name}' can't be sent."));
                let mut value = HeaderValue::try_from(value).map_err(|_| wrong(()))?;
                value.set_sensitive(true);
                all.insert(HeaderName::try_from(name).map_err(|_| wrong(()))?, value);
            }
            let address = StreamableHttpClientTransportConfig::with_uri(url.as_str());
            let address = StreamableHttpClientTransport::from_config(address.custom_headers(all));
            match me.serve_with_lifecycle(address, mode).await {
                Ok(service) => Ok(Session::new(service, None)),
                Err(error) => Err(trouble(&error)),
            }
        }
    }
}

/// Hear about new tools, for as long as it's there.
async fn listen(line: Line) {
    let wanted = SubscriptionFilter::builder().tools_list_changed().build();
    while !line.peer.is_transport_closed() {
        if let Ok(mut news) = line.peer.listen(wanted.clone()).await {
            while let Ok(Some(_)) = news.next().await {
                line.changed.notify_one();
            }
        }
        sleep(START).await;
        // Something may have happened in between.
        line.changed.notify_one();
    }
}

impl Line {
    /// Use a tool. Returns what it says, also if it didn't work.
    pub async fn call(&self, tool: &str, input: &Value) -> Result<String, String> {
        let mut call = CallToolRequestParams::new(tool.to_owned());
        if let Value::Object(input) = input {
            call = call.with_arguments(input.clone());
        }
        match timeout(LONGEST, self.peer.call_tool(call)).await {
            Ok(Ok(result)) => match (result.is_error, words(&result)) {
                (Some(true), said) if said.is_empty() => Err("It didn't work.".into()),
                (Some(true), said) => Err(said),
                (_, said) if said.is_empty() => Ok("Done.".into()),
                (_, said) => Ok(said),
            },
            Ok(Err(error)) => Err(self.explain(&error)),
            Err(_) => Err(format!(
                "It took longer than {} minutes, so it was stopped. Part of it may be done.",
                LONGEST.as_secs() / 60
            )),
        }
    }

    /// What went wrong, for someone who doesn't know the protocol.
    fn explain(&self, error: &ServiceError) -> String {
        match error {
            ServiceError::McpError(error) => error.message.to_string(),
            ServiceError::UnexpectedResponse => {
                "It wants something from the user that Starfen can't ask for yet.".into()
            }
            ServiceError::TransportSend(_) | ServiceError::TransportClosed => {
                // Find out whether it's still there.
                self.changed.notify_one();
                let reason = match error {
                    ServiceError::TransportSend(error) => cause(error),
                    _ => "It's gone.".into(),
                };
                format!(
                    "The connection broke off, so nobody knows whether it was done. Have a look \
                     before you try again. {reason}"
                )
            }
            error => format!("{error}."),
        }
    }
}

/// What a result says. Models can't see pictures from here yet.
fn words(result: &CallToolResult) -> String {
    let parts = result.content.iter().map(|part| match part {
        ContentBlock::Text(text) => text.text.clone(),
        ContentBlock::Image(picture) => format!("(a picture: {})", picture.mime_type),
        ContentBlock::Audio(sound) => format!("(a sound: {})", sound.mime_type),
        ContentBlock::Resource(file) => match &file.resource {
            ResourceContents::TextResourceContents { uri, text, .. } => format!("{uri}:\n{text}"),
            ResourceContents::BlobResourceContents { uri, .. } => format!("(a file: {uri})"),
            _ => "(a file)".into(),
        },
        ContentBlock::ResourceLink(link) => {
            let about = link.description.as_deref().unwrap_or_default();
            format!("[{}]({}) {about}", link.name, link.uri)
        }
        _ => "(something that Starfen doesn't know)".into(),
    });
    let mut said = parts.collect::<Vec<_>>().join("\n\n").trim().to_owned();
    if said.is_empty()
        && let Some(data) = &result.structured_content
    {
        said = data.to_string();
    }
    if let Some((end, _)) = said.char_indices().nth(RESULT) {
        said.truncate(end);
        said.push_str("… (cut, because it's too long. Ask for less at once.)");
    }
    said
}

fn trouble(error: &ClientInitializeError) -> Trouble {
    use ClientInitializeError::{
        ConnectionClosed, JsonRpcError, LegacyFallbackFailed, TransportError,
    };

    if error.auth_challenge().is_some() {
        return Trouble::Locked;
    }
    match error {
        LegacyFallbackFailed { fallback, .. } => trouble(fallback),
        TransportError { error, .. } => broken(error),
        ConnectionClosed(_) => Trouble::Failed("It ended at once.".into()),
        JsonRpcError(error) => Trouble::Failed(error.message.to_string()),
        error => Trouble::Failed(format!("{error}.")),
    }
}

/// Some say properly that they want to know who's there. Others only have a number for that.
fn broken(error: &DynamicTransportError) -> Trouble {
    let cause = cause(error);
    match ["HTTP 401", "HTTP 403"]
        .iter()
        .any(|code| cause.contains(code))
    {
        true => Trouble::Locked,
        false => Trouble::Failed(cause),
    }
}

/// What's behind an error, in a few words.
fn cause(error: &DynamicTransportError) -> String {
    let mut cause: &(dyn Error + 'static) = error.error.as_ref();
    while let Some(next) = cause.source() {
        cause = next;
    }
    let cause: String = cause.to_string().chars().take(300).collect();
    match cause.contains("error sending request") {
        true => "It can't be reached.".into(),
        false => format!("{}.", cause.trim_end_matches('.')),
    }
}

/// Read everything that a program complains about, and keep the end of that.
async fn listen_to(stderr: ChildStderr) -> String {
    let mut lines = BufReader::new(stderr).lines();
    let mut last: Vec<String> = Vec::new();
    while let Ok(Some(line)) = lines.next_line().await {
        if !line.trim().is_empty() {
            last.push(line.trim().chars().take(300).collect());
            let extra = last.len().saturating_sub(3);
            last.drain(..extra);
        }
    }
    last.join("\n")
}

async fn last_words(complaint: Option<JoinHandle<String>>) -> String {
    let Some(complaint) = complaint else {
        return String::new();
    };
    // Something it started may keep this open, so don't wait for long.
    let words = timeout(Duration::from_millis(500), complaint).await;
    words.ok().and_then(Result::ok).unwrap_or_default()
}
