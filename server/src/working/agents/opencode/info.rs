//! What OpenCode tells about itself when it's asked.

use std::{
    collections::HashMap,
    env, fs,
    path::{Path, PathBuf},
};

use anyhow::Result;
use serde_json::Value;
use tokio::{time::timeout, try_join};

use super::{
    list,
    rules::fits,
    server::{Server, WAIT},
    text,
};
use crate::working::agent::{File, McpServer, Model, Shortcut, Skill};

/// What a message can start with, besides what OpenCode lists itself. It has these only in a
/// terminal, so `talk.rs` does the same for it.
const COMMANDS: [(&str, &str, &str); 2] = [
    ("clear", "new", "Start over with an empty mind"),
    (
        "compact",
        "summarize",
        "Sum up the conversation to have room for more",
    ),
];

/// It thinks as much as it does if nobody says something about that.
pub const DEFAULT: &str = "default";

/// Ask for all models, outside of any conversation.
pub async fn ask_models(program: &Path) -> Result<Vec<Model>> {
    let server = Server::visit(program).await?;
    let look = async {
        let http = &server.http;
        let (folders, settings, providers) = try_join!(
            http.get("/path"),
            http.get("/config"),
            http.get("/config/providers"),
        )?;
        Ok(Models::new(&providers, &settings, &folders).all)
    };
    let models = timeout(WAIT, look).await;
    server.leave();
    models?
}

/// The models that it can use. An ID consists of who runs the model, and what they call it.
#[derive(Default)]
pub struct Models {
    pub all: Vec<Model>,
    /// The one it uses if nobody chose another. Empty if it has none.
    pub default: String,
    /// How many tokens fit into each of them.
    limits: HashMap<String, u64>,
    /// How much they thought when the user had them in a terminal.
    efforts: Value,
}

impl Models {
    /// `providers` and `settings` can have the user's keys in them. Take nothing else than this.
    /// `folders` say where OpenCode keeps what it remembers from a terminal.
    pub fn new(providers: &Value, settings: &Value, folders: &Value) -> Self {
        let state = Path::new(&text(&folders["state"])).join("model.json");
        let state = fs::read(state).ok();
        let state = state.and_then(|state| serde_json::from_slice(&state).ok());
        let state: Value = state.unwrap_or_default();
        let mut models = Self {
            efforts: state["variant"].clone(),
            ..Self::default()
        };
        for provider in list(&providers["providers"]) {
            for (name, model) in provider["models"].as_object().into_iter().flatten() {
                let id = format!("{}/{name}", text(&provider["id"]));
                let limit = model["limit"]["context"].as_u64().unwrap_or_default();
                models.limits.insert(id.clone(), limit);
                let mut efforts = names(&model["variants"]);
                if !efforts.is_empty() {
                    efforts.insert(0, DEFAULT.into());
                }
                models.all.push(Model {
                    id,
                    name: text(&model["name"]),
                    description: text(&provider["name"]),
                    efforts,
                    is_default: false,
                });
            }
        }
        models.default = models.choose(providers, settings, &state);
        for model in &mut models.all {
            model.is_default = model.id == models.default;
        }
        models
    }

    /// The one it uses by itself, found in the same way as it does that.
    fn choose(&self, providers: &Value, settings: &Value, state: &Value) -> String {
        if let Some(model) = settings["model"].as_str() {
            return model.to_owned();
        }
        let recent = list(&state["recent"])
            .map(|one| format!("{}/{}", text(&one["providerID"]), text(&one["modelID"])));
        let mut known = recent.filter(|id| self.limits.contains_key(id));
        if let Some(model) = known.next() {
            return model;
        }
        let own = names(&settings["provider"]);
        let mut names = list(&providers["providers"]).map(|provider| text(&provider["id"]));
        match names.find(|name| own.is_empty() || own.contains(name)) {
            Some(provider) => format!("{provider}/{}", text(&providers["default"][&provider])),
            None => String::new(),
        }
    }

    pub fn find(&self, id: &str) -> Option<&Model> {
        self.all.iter().find(|model| model.id == id)
    }

    pub fn limit(&self, id: &str) -> u64 {
        self.limits.get(id).copied().unwrap_or_default()
    }

    /// How much a model thinks. Not all of them can do what the user `wants`.
    pub fn effort(&self, id: &str, wants: Option<&str>) -> String {
        let Some(model) = self.find(id).filter(|model| !model.efforts.is_empty()) else {
            return String::new();
        };
        let before = self.efforts[id].as_str();
        let mut efforts = [wants, before].into_iter().flatten();
        let effort = efforts.find(|effort| model.efforts.iter().any(|one| one == effort));
        effort.unwrap_or(DEFAULT).to_owned()
    }
}

/// One of its agents that can do everything, unless the user said which one it should be.
pub fn worker(agents: &Value) -> String {
    let mut agents = list(agents).filter(|agent| {
        // The first one is the user's choice, if there is one.
        agent["mode"] != "subagent" && agent["hidden"] != true && agent["name"] != "plan"
    });
    agents
        .next()
        .map_or("build".into(), |one| text(&one["name"]))
}

pub fn skills(answer: &Value) -> Vec<Skill> {
    let skills = list(answer).map(|skill| Skill {
        name: text(&skill["name"]),
        description: text(&skill["description"]),
    });
    skills.collect()
}

pub fn commands(answer: &Value) -> Vec<Shortcut> {
    let own = COMMANDS.map(|(name, alias, description)| Shortcut {
        name: name.into(),
        description: description.into(),
        hint: String::new(),
        aliases: vec![alias.into()],
    });
    let others = list(answer).map(|command| Shortcut {
        name: text(&command["name"]),
        description: text(&command["description"]),
        hint: match list(&command["hints"]).next() {
            Some(_) => "[what]".into(),
            None => String::new(),
        },
        aliases: Vec::new(),
    });
    own.into_iter().chain(others).collect()
}

/// It doesn't tell how many tools they have.
pub fn servers(answer: &Value) -> Vec<McpServer> {
    let servers = answer.as_object().into_iter().flatten();
    let servers = servers.map(|(name, server)| McpServer {
        name: name.clone(),
        status: match server["status"].as_str() {
            Some("connected") => "connected",
            Some("needs_auth" | "needs_client_registration") => "needs-auth",
            Some("disabled") => "disabled",
            Some("failed") => "failed",
            _ => "pending",
        }
        .into(),
        tools: None,
    });
    servers.collect()
}

/// The files with instructions that it always keeps in mind, found in the same way as it does that.
/// `folders` are where it and the project are.
pub fn instructions(folders: &Value, settings: &Value) -> Vec<File> {
    let of = |name: &str| PathBuf::from(text(&folders[name]));
    let (home, here, root) = (of("home"), of("directory"), of("worktree"));
    let reads_claude = [
        "OPENCODE_DISABLE_CLAUDE_CODE",
        "OPENCODE_DISABLE_CLAUDE_CODE_PROMPT",
    ]
    .iter()
    .all(|name| env::var_os(name).is_none());

    // One that's for everything.
    let own = of("config").join("AGENTS.md");
    let claude = home.join(".claude/CLAUDE.md");
    let shared = [Some(own), reads_claude.then_some(claude)];
    let shared = shared.into_iter().flatten().find(|file| file.is_file());
    let mut files: Vec<_> = shared.into_iter().collect();

    // Those of the project, from its folder up to the root. It only looks for the next name if
    // there's none with the one before.
    let up: Vec<_> = here
        .ancestors()
        .take_while(|folder| folder.starts_with(&root))
        .collect();
    let names = ["AGENTS.md", "CLAUDE.md", "CONTEXT.md"];
    let names = names
        .into_iter()
        .filter(|name| reads_claude || *name != "CLAUDE.md");
    let mut found = names.map(|name| {
        let files = up.iter().map(|folder| folder.join(name));
        files.filter(|file| file.is_file()).collect::<Vec<_>>()
    });
    files.extend(found.find(|files| !files.is_empty()).into_iter().flatten());

    // Those that the user's settings name.
    for pattern in list(&settings["instructions"]).filter_map(Value::as_str) {
        match pattern.strip_prefix("~/") {
            Some(rest) => files.extend(matching(&home, rest)),
            None if pattern.starts_with('/') => files.extend(matching(Path::new("/"), pattern)),
            None => files.extend(up.iter().flat_map(|folder| matching(folder, pattern))),
        }
    }
    let mut paths: Vec<String> = Vec::new();
    for file in files {
        let path = file.to_string_lossy().into_owned();
        if !paths.contains(&path) {
            paths.push(path);
        }
    }
    let files = paths.into_iter().map(|path| File { path, tokens: None });
    files.collect()
}

/// The files that a pattern such as `docs/*.md` stands for.
fn matching(folder: &Path, pattern: &str) -> Vec<PathBuf> {
    let path = folder.join(pattern);
    let name = path.file_name().unwrap_or_default().to_string_lossy();
    let files = path.parent().and_then(|folder| fs::read_dir(folder).ok());
    let files = files.into_iter().flatten().flatten();
    let files = files.filter(|file| fits(&name, &file.file_name().to_string_lossy()));
    let mut files: Vec<_> = files.map(|file| file.path()).collect();
    files.sort();
    files
}

/// What the names of the tools from the user's servers begin with.
pub fn prefixes(settings: &Value) -> Vec<String> {
    let tidy = |letter: char| match letter {
        '_' | '-' => letter,
        _ if letter.is_ascii_alphanumeric() => letter,
        _ => '_',
    };
    let names = names(&settings["mcp"]).into_iter();
    names.map(|name| name.chars().map(tidy).collect()).collect()
}

fn names(values: &Value) -> Vec<String> {
    let values = values.as_object().into_iter().flatten();
    values.map(|(name, _)| name.clone()).collect()
}
