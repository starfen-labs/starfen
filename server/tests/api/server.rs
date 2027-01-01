//! A whole server in a temporary folder, with stand-ins for the agents, Lima, Tailscale and the
//! local network.

use std::{
    fs,
    net::SocketAddr,
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex,
        atomic::{AtomicUsize, Ordering},
    },
    time::Duration,
};

use axum::{
    Router,
    body::Body,
    extract::ConnectInfo,
    http::{HeaderMap, HeaderValue, Method, Request, StatusCode},
    response::Response,
};
use http_body_util::BodyExt;
use serde_json::{Value, json};
use starfen::{
    api::{self, Ends},
    computers::{Computers, Sources},
    keys::{Keys, Scopes},
    network::{self, Network},
    personal::{
        Personal,
        providers::{self, OpenAi},
    },
    store::Store,
    tailscale::Tailscale,
    working::{
        Trash, Working,
        agent::Agent,
        agents::{
            ClaudeCode, Codex, OpenCode,
            programs::{Lists, Program, Programs, Running},
        },
    },
};
use tempfile::TempDir;
use tokio::time::sleep;
use tower::ServiceExt;

/// Where this computer is on the local network at home, and a tablet there.
pub const NEAR: &str = "http://192.168.1.23:7827";
pub const TABLET: &str = "192.168.1.40:52114";

/// What goes to the Trash is here, in the folder that holds everything Starfen keeps.
pub const TRASH: &str = "Trash";

/// Where the server says it is, on its own computer.
pub const HERE: &str = "http://127.0.0.1:7827";

pub const CLAUDE: &str = env!("CARGO_BIN_EXE_stand-in-claude");

const CODEX: &str = env!("CARGO_BIN_EXE_stand-in-codex");

const OPENCODE: &str = env!("CARGO_BIN_EXE_stand-in-opencode");

const LIMA: &str = env!("CARGO_BIN_EXE_stand-in-lima");

const TAILSCALE: &str = env!("CARGO_BIN_EXE_stand-in-tailscale");

/// The programs that run on the server's computer, as far as a test says that some do.
#[derive(Clone, Default)]
pub struct Table {
    all: Arc<Mutex<Vec<Program>>>,
    named: Arc<Mutex<Vec<(&'static str, Running)>>>,
    /// How often someone wanted to see all of them. That takes a while.
    looks: Arc<AtomicUsize>,
}

impl Table {
    /// One after the other, each started by the one after it. Those from before are gone.
    pub fn is(&self, programs: &[(u32, &str, bool)]) {
        let parents = programs.iter().skip(1).map(|(id, ..)| *id).chain([0]);
        let all = programs.iter().zip(parents);
        let all = all.map(|((id, file, has_terminal), parent)| Program {
            id: *id,
            parent,
            file: file.into(),
            has_terminal: *has_terminal,
        });
        *self.all.lock().unwrap() = all.collect();
    }

    /// One more of this name runs.
    pub fn has(&self, name: &'static str, program: Running) {
        self.named.lock().unwrap().push((name, program));
    }

    pub fn looks(&self) -> usize {
        self.looks.load(Ordering::Relaxed)
    }
}

impl Lists for Table {
    fn all(&self) -> Vec<Program> {
        self.looks.fetch_add(1, Ordering::Relaxed);
        self.all.lock().unwrap().clone()
    }

    fn named(&self, name: &str, _variable: &str) -> Vec<Running> {
        let named = self.named.lock().unwrap();
        let named = named.iter().filter(|(one, _)| *one == name);
        named.map(|(_, program)| program.clone()).collect()
    }
}

pub struct Server {
    pub dir: Arc<TempDir>,
    /// The user's home folder, with nothing in it at first. After a restart it's another one.
    pub user: TempDir,
    pub working: Arc<Working>,
    pub programs: Table,
    /// A key for a script, which is what a test is.
    pub key: String,
    bearer: String,
    personal: Arc<Personal>,
    router: Router,
    owner: Router,
    plain: Router,
    openai: Option<String>,
}

impl Server {
    pub fn start() -> Self {
        Self::start_in(folder(), CLAUDE)
    }

    /// `claude` is the program to use as Claude Code.
    pub fn start_in(dir: Arc<TempDir>, claude: &str) -> Self {
        Self::build(dir, claude, "http://127.0.0.1:9")
    }

    /// The Personal Agent is awake in this one, and `openai` is the address to use as OpenAI.
    pub fn start_with(dir: Arc<TempDir>, openai: &str) -> Self {
        let mut server = Self::build(dir, CLAUDE, openai);
        server.openai = Some(openai.into());
        // Otherwise the computer would show real notifications.
        server.personal.is_seen(None, true);
        server
            .working
            .open(&server.personal.home().unwrap())
            .unwrap();
        server
    }

    fn build(dir: Arc<TempDir>, claude: &str, openai: &str) -> Self {
        let store = Arc::new(Store::open(&dir.path().join("starfen.db")).unwrap());
        let sources = Sources {
            limactl: Some(LIMA.into()),
            debian: format!("{openai}/debian"),
        };
        let computers = Computers::open(dir.path(), sources).unwrap();
        let sources = providers::Sources {
            openai: OpenAi {
                auth: openai.into(),
                api: format!("{openai}/v1"),
            },
            anthropic: format!("{openai}/anthropic"),
        };
        let personal = Personal::open(dir.path(), store.clone(), computers.clone(), sources);
        let personal = personal.unwrap();
        let table = Table::default();
        let programs = Arc::new(Programs::new(table.clone()));
        let claude = ClaudeCode::new(claude, dir.path().join("claude"), programs.clone());
        // Where a test can put the stand-ins. Without them, there are no others.
        let place = |name: &str| dir.path().canonicalize().unwrap().join(name);
        let codex = Codex::new(
            place("codex"),
            place("codex-home"),
            dir.path(),
            programs.clone(),
        );
        let opencode = OpenCode::new(
            place("opencode"),
            place("opencode-data"),
            place("opencode-settings"),
            place("opencode-state"),
            programs,
        );
        let agents: Vec<Arc<dyn Agent>> = vec![
            personal.clone(),
            Arc::new(claude),
            Arc::new(codex),
            Arc::new(opencode),
        ];
        // Never the user's own.
        let trash = Trash::at(dir.path().join(TRASH));
        let user = tempfile::tempdir().unwrap();
        let working = Working::load(agents, store.clone(), dir.path(), user.path(), trash);
        let working = Arc::new(working.unwrap());
        personal.lead(&working);
        let keys = Keys::open(store.clone(), HERE).unwrap();
        let (_, key) = keys.make("Tests", None, Scopes::all()).unwrap();
        // Where a test can put the stand-in. Without one, there is no Tailscale to ask.
        let tailscale = dir.path().join("tailscale");
        let tailscale = Tailscale::open(dir.path(), HERE, Some(tailscale.into())).unwrap();
        // The file in which a test says where the computer is. Without one, it's on no network.
        let near = network::probe(7827, Some(dir.path().join("where").into()));
        let near = Network::open(dir.path(), near).unwrap();
        listen(&near);
        let api = api::routers(
            store,
            working.clone(),
            personal.clone(),
            computers,
            keys.clone(),
            tailscale,
            near,
        );
        Self {
            router: api.network,
            owner: api.owner,
            plain: api.plain,
            bearer: format!("Bearer {key}"),
            key,
            dir,
            user,
            working,
            programs: table,
            personal,
            openai: None,
        }
    }

    /// The header that lets a test in.
    pub fn auth(&self) -> (&str, &str) {
        ("authorization", &self.bearer)
    }

    /// What answers over the network, for a test that needs a real connection.
    pub fn network(&self) -> Router {
        self.router.clone()
    }

    pub async fn restart(self) -> Self {
        self.working.close_all().await;
        match self.openai {
            Some(openai) => Self::start_with(self.dir, &openai),
            None => Self::start_in(self.dir, CLAUDE),
        }
    }

    pub async fn answer(
        &self,
        method: Method,
        path: &str,
        token: Option<&str>,
        body: Body,
    ) -> Response {
        let mut request = Request::builder()
            .method(method)
            .uri(path)
            .header("content-type", "application/json");
        if let Some(token) = token {
            request = request.header("authorization", format!("Bearer {token}"));
        }
        self.pass(request.body(body).unwrap()).await
    }

    async fn pass(&self, mut request: Request<Body>) -> Response {
        // A client always says which host it wants. This is the server's own computer.
        let host = HeaderValue::from_static("127.0.0.1:7827");
        request.headers_mut().entry("host").or_insert(host);
        let response = self.router.clone().oneshot(request).await.unwrap();
        assert!(response.headers().contains_key("x-request-id"));
        response
    }

    /// The computer is on this network now, such as `home`. Without a name, on none.
    pub fn moves(&self, network: Option<&str>) {
        let place = network.map(|network| format!("{} {network}", &NEAR["http://".len()..]));
        fs::write(self.dir.path().join("where"), place.unwrap_or_default()).unwrap();
    }

    /// Ask from the local network, as a device at `from` does, with exactly these headers.
    pub async fn near(
        &self,
        from: &str,
        method: &str,
        path: &str,
        headers: &[(&str, &str)],
        body: Option<Value>,
    ) -> (StatusCode, HeaderMap, Value) {
        let mut request = Request::builder().method(method).uri(path);
        let host = &NEAR["http://".len()..];
        if !headers.iter().any(|(name, _)| *name == "host") {
            request = request.header("host", host);
        }
        for (name, value) in headers {
            request = request.header(*name, *value);
        }
        let body = match body {
            Some(body) => {
                request = request.header("content-type", "application/json");
                Body::from(body.to_string())
            }
            None => Body::empty(),
        };
        let mut request = request.body(body).unwrap();
        let ends = Ends {
            here: host.parse().unwrap(),
            there: from.parse::<SocketAddr>().unwrap(),
        };
        request.extensions_mut().insert(ConnectInfo(ends));
        let response = self.plain.clone().oneshot(request).await.unwrap();
        let (status, headers) = (response.status(), response.headers().clone());
        let body = response.into_body().collect().await.unwrap().to_bytes();
        let body: Value = serde_json::from_slice(&body).unwrap_or(Value::Null);
        let message = body["error"]["message"].as_str().unwrap_or_default();
        assert!(!message.contains("  "), "{message:?}");
        (status, headers, body)
    }

    /// Ask for a file or a folder, the way a browser or another program does.
    pub async fn file(
        &self,
        method: &str,
        path: &str,
        headers: &[(&str, &str)],
    ) -> (StatusCode, HeaderMap, String) {
        let mut request = Request::builder().method(method).uri(path);
        for (name, value) in headers {
            request = request.header(*name, *value);
        }
        let response = self.pass(request.body(Body::empty()).unwrap()).await;
        let (status, headers) = (response.status(), response.headers().clone());
        let body = response.into_body().collect().await.unwrap().to_bytes();
        (status, headers, String::from_utf8_lossy(&body).into_owned())
    }

    /// Ask with exactly these headers, and nothing that lets a test in by itself.
    pub async fn call(
        &self,
        method: &str,
        path: &str,
        headers: &[(&str, &str)],
        body: Option<Value>,
    ) -> (StatusCode, HeaderMap, Value) {
        let mut request = Request::builder().method(method).uri(path);
        for (name, value) in headers {
            request = request.header(*name, *value);
        }
        let body = match body {
            Some(body) => {
                request = request.header("content-type", "application/json");
                Body::from(body.to_string())
            }
            None => Body::empty(),
        };
        let response = self.pass(request.body(body).unwrap()).await;
        let (status, headers) = (response.status(), response.headers().clone());
        let body = response.into_body().collect().await.unwrap().to_bytes();
        let body: Value = serde_json::from_slice(&body).unwrap_or(Value::Null);
        // What it says when it refuses is for people to read.
        let message = body["error"]["message"].as_str().unwrap_or_default();
        assert!(!message.contains("  "), "{message:?}");
        (status, headers, body)
    }

    /// Ask as the owner does, through the socket that only they can open.
    pub async fn owner(
        &self,
        method: &str,
        path: &str,
        headers: &[(&str, &str)],
        body: Option<Value>,
    ) -> (StatusCode, Value) {
        let mut request = Request::builder().method(method).uri(path);
        for (name, value) in headers {
            request = request.header(*name, *value);
        }
        let body = match body {
            Some(body) => {
                request = request.header("content-type", "application/json");
                Body::from(body.to_string())
            }
            None => Body::empty(),
        };
        let request = request.header("host", "starfen").body(body).unwrap();
        let response = self.owner.clone().oneshot(request).await.unwrap();
        let status = response.status();
        let body = response.into_body().collect().await.unwrap().to_bytes();
        (status, serde_json::from_slice(&body).unwrap_or(Value::Null))
    }

    pub async fn send(
        &self,
        method: Method,
        path: &str,
        token: Option<&str>,
        body: Body,
    ) -> (StatusCode, Value) {
        let response = self.answer(method, path, token, body).await;
        let status = response.status();
        let bytes = response.into_body().collect().await.unwrap().to_bytes();
        let body: Value = serde_json::from_slice(&bytes).unwrap();
        // Holds for every answer, so check it on every answer.
        let explained = body["error"]["message"].is_string() && body["object"].is_null();
        assert_ne!(status.is_success(), explained, "{status} {body}");
        (status, body)
    }

    /// Give a file the way OpenAI's SDKs do, as a form.
    pub async fn upload(
        &self,
        name: &str,
        data: &[u8],
        purpose: Option<&str>,
    ) -> (StatusCode, Value) {
        let purpose = purpose.map(|purpose| ("purpose", None, purpose.as_bytes()));
        let fields = purpose.into_iter().chain([("file", Some(name), data)]);
        self.form("/v1/files", &fields.collect::<Vec<_>>()).await
    }

    /// Send a form. Each field has its name, the name of the file if it's one, and what's in it.
    pub async fn form(
        &self,
        path: &str,
        fields: &[(&str, Option<&str>, &[u8])],
    ) -> (StatusCode, Value) {
        const BORDER: &str = "starfen-form";
        let mut body = Vec::new();
        for (name, file, data) in fields {
            let file = file.map(|file| format!("; filename=\"{file}\""));
            let file = file.unwrap_or_default();
            let field = format!("content-disposition: form-data; name=\"{name}\"{file}");
            body.extend(format!("--{BORDER}\r\n{field}\r\n\r\n").as_bytes());
            body.extend(*data);
            body.extend(b"\r\n");
        }
        body.extend(format!("--{BORDER}--\r\n").as_bytes());
        let request = Request::builder()
            .method(Method::POST)
            .uri(path)
            .header(
                "content-type",
                format!("multipart/form-data; boundary={BORDER}"),
            )
            .header("authorization", &self.bearer);
        let response = self.pass(request.body(Body::from(body)).unwrap()).await;
        let status = response.status();
        let bytes = response.into_body().collect().await.unwrap().to_bytes();
        (status, serde_json::from_slice(&bytes).unwrap())
    }

    pub async fn get(&self, path: &str) -> (StatusCode, Value) {
        self.send(Method::GET, path, Some(&self.key), Body::empty())
            .await
    }

    pub async fn post(&self, path: &str, body: Value) -> (StatusCode, Value) {
        let body = Body::from(body.to_string());
        self.send(Method::POST, path, Some(&self.key), body).await
    }

    pub async fn patch(&self, path: &str, body: Value) -> (StatusCode, Value) {
        let body = Body::from(body.to_string());
        self.send(Method::PATCH, path, Some(&self.key), body).await
    }

    pub async fn delete(&self, path: &str) -> (StatusCode, Value) {
        self.send(Method::DELETE, path, Some(&self.key), Body::empty())
            .await
    }

    /// A conversation holding these messages. Returns its address.
    pub async fn conversation(&self, messages: &[&str]) -> String {
        let items: Vec<_> = messages
            .iter()
            .map(|text| json!({ "role": "user", "content": text }))
            .collect();
        let (status, body) = self
            .post("/v1/conversations", json!({ "items": items }))
            .await;
        assert_eq!(status, StatusCode::OK, "{body}");
        format!("/v1/conversations/{}", id(&body))
    }

    /// Ask Claude Code, and wait for the response. `more` adds to the request.
    pub async fn ask(&self, input: impl Into<Value>, more: Value) -> Value {
        let (status, response) = self.post("/v1/responses", request(input, more)).await;
        assert_eq!(status, StatusCode::OK, "{response}");
        response
    }

    /// Ask Claude Code, and read along.
    pub async fn ask_and_follow(&self, input: &str, more: Value) -> Events {
        let mut request = request(input, more);
        request["stream"] = json!(true);
        let body = Body::from(request.to_string());
        Events::new(
            self.answer(Method::POST, "/v1/responses", Some(&self.key), body)
                .await,
        )
    }

    /// Read along with a response. `query` comes after `stream=true`.
    pub async fn follow(&self, response: &str, query: &str) -> Events {
        let path = format!("/v1/responses/{response}?stream=true{query}");
        Events::new(
            self.answer(Method::GET, &path, Some(&self.key), Body::empty())
                .await,
        )
    }

    /// Let the Personal Agent read these, and read along with what it finds out.
    pub async fn read_about_me(&self, sources: &[&str]) -> Events {
        let body = Body::from(json!({ "sources": sources }).to_string());
        let answer = self.answer(Method::POST, "/v1/introduction", Some(&self.key), body);
        Events::new(answer.await)
    }

    /// Tell the Personal Agent what's right about the user, each with what it's about.
    pub async fn introduce(&self, lines: &[(&str, &str)]) -> (StatusCode, Value) {
        let lines = lines.iter();
        let lines = lines.map(|(about, text)| json!({ "about": about, "text": text }));
        let body = Body::from(json!({ "lines": lines.collect::<Vec<_>>() }).to_string());
        self.send(Method::PUT, "/v1/introduction", Some(&self.key), body)
            .await
    }

    /// The folder that a conversation got, because it didn't ask for one.
    pub fn folder(&self, conversation: &Value) -> PathBuf {
        self.dir.path().join("workspaces").join(id(conversation))
    }

    /// Everything the stand-in for Claude Code was told in a conversation.
    pub fn heard(&self, conversation: &Value) -> String {
        read(&self.folder(conversation).join("heard"))
    }

    /// Wait until the agent of a conversation is in this state, and return all that is known
    /// about it.
    pub async fn until(&self, conversation: &Value, is_so: impl Fn(&Value) -> bool) -> Value {
        let path = format!("/v1/conversations/{}", id(conversation));
        for _ in 0..500 {
            let agent = self.get(&path).await.1["agent"].take();
            if is_so(&agent) {
                return agent;
            }
            sleep(Duration::from_millis(20)).await;
        }
        panic!("it never happened: {}", self.get(&path).await.1);
    }
}

/// A text with made-up names from the scenario in it, such as `{models.strong}`.
/// Stands in for the listener of the local network: it listens wherever it's told to.
fn listen(network: &Arc<Network>) {
    let (mut door, network) = (network.door(), network.clone());
    tokio::spawn(async move {
        loop {
            let wanted = *door.borrow_and_update();
            if let Some(at) = wanted {
                network.listening(at, Ok(()));
            }
            if door.changed().await.is_err() {
                return;
            }
        }
    });
}

pub fn filled(template: &str) -> &'static str {
    scenarios::scenario().fill(template).leak()
}

/// A new folder. Its path is short, because that of a socket can't be long.
pub fn folder() -> Arc<TempDir> {
    Arc::new(tempfile::tempdir_in("/tmp").unwrap())
}

/// Puts the stand-in for `tailscale` into a folder, where it keeps what it's told. Returns its path.
pub fn tailscale_in(dir: &Path) -> PathBuf {
    let command = dir.join("tailscale");
    std::os::unix::fs::symlink(TAILSCALE, &command).unwrap();
    command
}

/// Puts the stand-in for `codex` into a folder. Returns its home there.
pub fn codex_in(dir: &Path) -> PathBuf {
    agent_in(dir, CODEX, ["codex", "codex-home"])
}

/// Puts the stand-in for `opencode` into a folder. Returns where it keeps its sessions there.
pub fn opencode_in(dir: &Path) -> PathBuf {
    agent_in(dir, OPENCODE, ["opencode", "opencode-data"])
}

fn agent_in(dir: &Path, program: &str, [name, data]: [&str; 2]) -> PathBuf {
    let dir = dir.canonicalize().unwrap();
    std::os::unix::fs::symlink(program, dir.join(name)).unwrap();
    fs::create_dir(dir.join(data)).unwrap();
    dir.join(data)
}

/// The ID of an object.
pub fn id(object: &Value) -> &str {
    object["id"].as_str().unwrap()
}

pub fn request(input: impl Into<Value>, more: Value) -> Value {
    let mut request = json!({ "model": "claude-code", "input": input.into() });
    for (name, value) in more.as_object().unwrap() {
        request[name] = value.clone();
    }
    request
}

pub fn read(file: &Path) -> String {
    fs::read_to_string(file).unwrap()
}

/// A stream of events, the way a client reads it. Dropping it closes the connection.
pub struct Events {
    body: Body,
    text: String,
}

impl Events {
    fn new(response: Response) -> Self {
        assert_eq!(response.status(), StatusCode::OK);
        assert_eq!(response.headers()["content-type"], "text/event-stream");
        Self {
            body: response.into_body(),
            text: String::new(),
        }
    }

    pub async fn next(&mut self) -> Option<Value> {
        loop {
            if let Some((event, rest)) = self.text.split_once("\n\n") {
                let (name, data) = event.split_once('\n').unwrap();
                let data: Value =
                    serde_json::from_str(data.strip_prefix("data: ").unwrap()).unwrap();
                assert_eq!(name.strip_prefix("event: "), data["type"].as_str());
                self.text = rest.to_owned();
                return Some(data);
            }
            let frame = self.body.frame().await?.unwrap();
            let data = frame.into_data().unwrap();
            self.text += str::from_utf8(&data).unwrap();
        }
    }

    /// Read until an event of this kind.
    pub async fn until(&mut self, kind: &str) -> Value {
        loop {
            let event = self.next().await.expect(kind);
            if event["type"] == kind {
                return event;
            }
        }
    }

    pub async fn rest(mut self) -> Vec<Value> {
        let mut events = Vec::new();
        while let Some(event) = self.next().await {
            events.push(event);
        }
        events
    }
}
