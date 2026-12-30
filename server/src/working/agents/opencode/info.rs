//! What OpenCode tells about itself when it's asked.

use std::{collections::HashMap, env, fs, path::Path};

use anyhow::Result;
use serde_json::Value;
use tokio::{time::timeout, try_join};

use super::{
    list,
    server::{Http, Refusal, Server, WAIT},
    text,
};
use crate::working::{
    agent::{File, McpServer, Model, Shortcut, Skill},
    agents::visits::Visits,
};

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
pub async fn ask_models(visits: &Visits<Server>) -> Result<Vec<Model>> {
    let server = visits.one().await?;
    let home = env::home_dir().unwrap_or_default();
    let look = async {
        server.http.settle(&home).await;
        Models::ask(&server.http, &home, &visits.host.state).await
    };
    let models = timeout(WAIT, look).await;
    visits.done(server, matches!(models, Ok(Ok(_))));
    Ok(models??.all)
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
    /// Those for a folder. `state` is where OpenCode keeps what it remembers from a terminal.
    pub async fn ask(http: &Http, folder: &Path, state: &Path) -> Result<Self, Refusal> {
        let (models, providers, first, settings) = try_join!(
            http.look("/api/model", folder),
            // These two can have the user's keys in them. Take nothing else than this.
            http.look("/api/provider", folder),
            http.look("/api/model/default", folder),
            http.look("/api/config", folder),
        )?;
        let state = fs::read(state.join("model.json")).ok();
        let state = state.and_then(|state| serde_json::from_slice(&state).ok());
        let state = state.unwrap_or_default();
        Ok(Self::new(&models, &providers, &first, &settings, &state))
    }

    fn new(
        models: &Value,
        providers: &Value,
        first: &Value,
        settings: &Value,
        state: &Value,
    ) -> Self {
        let mut found = Self {
            efforts: state["variant"].clone(),
            ..Self::default()
        };
        for model in list(models) {
            // Others make pictures or read something out.
            let talks = matches!(model["type"].as_str(), None | Some("chat"));
            if !talks || model["enabled"] == false {
                continue;
            }
            let id = id(model);
            let limit = model["limit"]["context"].as_u64().unwrap_or_default();
            found.limits.insert(id.clone(), limit);
            let mut efforts: Vec<_> = list(&model["variants"])
                .map(|variant| text(&variant["id"]))
                .collect();
            if !efforts.is_empty() {
                efforts.insert(0, DEFAULT.into());
            }
            let mut providers = list(providers);
            let provider = providers.find(|one| one["id"] == model["providerID"]);
            found.all.push(Model {
                id,
                name: text(&model["name"]),
                description: text(&provider.unwrap_or(model)["name"]),
                efforts,
                is_default: false,
            });
        }
        found.default = found.choose(first, settings, state);
        for model in &mut found.all {
            model.is_default = model.id == found.default;
        }
        found
    }

    /// The one it uses by itself, found in the same way as a terminal does that.
    fn choose(&self, first: &Value, settings: &Value, state: &Value) -> String {
        let settings: Vec<_> = list(settings).map(|file| &file["info"]["model"]).collect();
        let wanted = settings.iter().rfind(|model| !model.is_null());
        let wanted = wanted.map(|model| match model.as_str() {
            Some(model) => model.to_owned(),
            None => format!("{}/{}", text(&model["providerID"]), text(&model["model"])),
        });
        let recent = list(&state["recent"])
            .map(|one| format!("{}/{}", text(&one["providerID"]), text(&one["modelID"])));
        let mut known = wanted
            .into_iter()
            .chain(recent)
            .filter(|id| self.limits.contains_key(id));
        known.next().unwrap_or_else(|| match first.is_null() {
            true => String::new(),
            false => id(first),
        })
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

/// What Starfen calls a model.
pub fn id(model: &Value) -> String {
    format!("{}/{}", text(&model["providerID"]), text(&model["id"]))
}

/// One of its agents that can do everything, unless the user said which one it should be.
pub fn worker(agents: &Value) -> String {
    let mut agents = list(agents).filter(|agent| {
        // The first one is the user's choice, if there is one.
        agent["mode"] != "subagent" && agent["hidden"] != true && agent["id"] != "plan"
    });
    agents.next().map_or("build".into(), |one| text(&one["id"]))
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
    // It doesn't tell what can come after one.
    let others = list(answer).map(|command| Shortcut {
        name: text(&command["name"]),
        description: text(&command["description"]),
        hint: String::new(),
        aliases: Vec::new(),
    });
    own.into_iter().chain(others).collect()
}

/// It doesn't tell how many tools they have.
pub fn servers(answer: &Value) -> Vec<McpServer> {
    let servers = list(answer).map(|server| McpServer {
        name: text(&server["name"]),
        status: match server["status"]["status"].as_str() {
            Some("connected") => "connected",
            Some("needs_auth") => "needs-auth",
            Some("disabled") => "disabled",
            Some("failed") => "failed",
            _ => "pending",
        }
        .into(),
        tools: None,
    });
    servers.collect()
}

/// The files with instructions that a session always keeps in mind. `usage` is what fills its
/// context.
pub fn instructions(usage: &Value) -> Vec<File> {
    let parts = list(&usage["prompt"]["system"]);
    let files = parts.filter(|part| part["source"] == "core/instructions");
    let files = files.map(|part| File {
        path: text(&part["label"]),
        tokens: part["tokens"].as_u64(),
    });
    files.collect()
}

/// What the names of the tools from the user's servers begin with.
pub fn prefixes(servers: &Value) -> Vec<String> {
    let tidy = |letter: char| match letter {
        '_' | '-' => letter,
        _ if letter.is_ascii_alphanumeric() => letter,
        _ => '_',
    };
    let names = list(servers).map(|server| text(&server["name"]));
    names.map(|name| name.chars().map(tidy).collect()).collect()
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    #[test]
    fn the_model_is_the_one_that_a_terminal_would_take() {
        let model = |id: &str, more: Value| {
            let mut model = json!({
                "id": id, "providerID": "one", "name": id.to_uppercase(), "enabled": true,
                "limit": { "context": 100 }, "variants": [{ "id": "low" }],
            });
            let more = more.as_object().unwrap().clone();
            model.as_object_mut().unwrap().extend(more);
            model
        };
        let models = json!([
            model("a", json!({ "type": "chat" })),
            model("b", json!({})),
            model("c", json!({ "variants": [] })),
            model("off", json!({ "enabled": false })),
            model("paints", json!({ "type": "image" })),
        ]);
        let providers = json!([{ "id": "one", "name": "One", "settings": { "apiKey": "hidden" } }]);
        let recent = json!({
            "recent": [{ "providerID": "one", "modelID": "gone" }, { "providerID": "one", "modelID": "b" }],
            "variant": { "one/b": "low" },
        });
        let file = |model: Value| json!({ "type": "document", "info": { "model": model } });
        let choose = |settings: Value, state: &Value| {
            Models::new(&models, &providers, &models[0], &settings, state)
        };
        let found = choose(json!([]), &Value::Null);
        assert_eq!(found.default, "one/a");
        assert_eq!(found.effort("one/a", None), DEFAULT);
        let all: Vec<_> = found
            .all
            .iter()
            .map(|one| (&*one.id, one.is_default))
            .collect();
        assert_eq!(all, [("one/a", true), ("one/b", false), ("one/c", false)]);
        assert_eq!(found.all[0].description, "One");
        assert_eq!(found.limit("one/a"), 100);

        let found = choose(json!([]), &recent);
        assert_eq!(found.default, "one/b");
        assert_eq!(found.effort("one/b", None), "low");
        assert_eq!(found.effort("one/b", Some("much")), "low");
        assert_eq!(found.effort("one/c", Some("low")), "");
        let named = json!({ "providerID": "one", "model": "c" });
        for settings in [
            json!([file(json!("one/a")), file(json!("one/c"))]),
            json!([file(json!("one/a")), file(named), { "type": "directory" }, file(Value::Null)]),
        ] {
            assert_eq!(choose(settings, &recent).default, "one/c");
        }
    }
}
