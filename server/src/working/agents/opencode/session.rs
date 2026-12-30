//! A session of OpenCode, and what Starfen changes about it while it's in there.

use std::path::PathBuf;

use serde_json::{Value, json};

use super::{
    list,
    rules::Rules,
    server::{Http, MARK, Refusal},
    text,
};
use crate::working::agent::Setup;

/// What says which other folders it may use. It keeps that in mind next to its instructions.
const FOLDERS: &str = "starfen.folders";

/// How it should go about what the user wants.
pub struct Wants {
    /// The one of its own agents that does it.
    pub agent: String,
    pub model: Option<Value>,
    pub folders: Vec<PathBuf>,
    /// What it has to ask for.
    pub asks: Vec<Value>,
}

/// A session, as it is now.
#[derive(Clone)]
pub struct Session {
    pub id: String,
    pub agent: String,
    /// What it was called at first. A new one gets a title once it's known what this is about.
    pub title: Option<String>,
    model: Value,
    folders: Vec<PathBuf>,
    /// What it had to ask for before Starfen came.
    rules: Value,
    /// What's noted about it. Starfen's part has what the user typed for some of the messages.
    metadata: Value,
}

impl Session {
    /// The one from before, a copy of that, or a new one.
    pub async fn arrive(
        http: &Http,
        setup: &Setup,
        title: Option<String>,
        wants: Wants,
    ) -> Result<Self, Refusal> {
        let about = match &setup.session {
            None => Value::Null,
            Some(session) if !setup.fork => http.get(&format!("/api/session/{session}")).await?,
            Some(session) => match http.copy(session, setup.rewind.as_deref()).await {
                // Nothing was said there, so a new one is the same.
                Err(refusal) if refusal.is_empty() => Value::Null,
                copy => copy?,
            },
        };
        // One that goes on already has its own.
        let is_new = about.is_null() || setup.fork;
        let title = title.or_else(|| setup.title.clone().filter(|_| is_new));
        if about.is_null() {
            return Self::make(http, setup, title, wants).await;
        }
        let mut metadata = about["metadata"].clone();
        if !metadata.is_object() {
            metadata = json!({});
        }
        if !metadata[MARK].is_object() {
            metadata[MARK] = json!({});
        }
        let session = Self {
            id: text(&about["id"]),
            agent: text(&about["agent"]),
            title: title.clone().or(about["title"].as_str().map(str::to_owned)),
            model: about["model"].clone(),
            folders: Vec::new(),
            rules: Rules::loose(&about["permissions"]),
            metadata,
        };
        let rules = list(&session.rules).chain(&wants.asks);
        let mut change = json!({
            "metadata": session.metadata,
            "permissions": rules.collect::<Vec<_>>(),
        });
        if let Some(title) = title {
            change["title"] = json!(title);
        }
        http.change(&session.id, change).await?;
        session.prepare(http, wants).await
    }

    async fn make(
        http: &Http,
        setup: &Setup,
        title: Option<String>,
        wants: Wants,
    ) -> Result<Self, Refusal> {
        let metadata = json!({ MARK: {} });
        let mut session = json!({
            "location": { "directory": setup.workspace },
            "agent": wants.agent,
            "metadata": metadata,
            "permissions": wants.asks,
        });
        if let Some(model) = &wants.model {
            session["model"] = model.clone();
        }
        if let Some(title) = &title {
            session["title"] = json!(title);
        }
        let about = http.post("/api/session", session).await?;
        let session = Self {
            id: text(&about["id"]),
            agent: wants.agent.clone(),
            title,
            model: wants.model.clone().unwrap_or_default(),
            folders: Vec::new(),
            rules: json!([]),
            metadata,
        };
        session.prepare(http, wants).await
    }

    /// Get it ready for what the user says next.
    pub async fn prepare(mut self, http: &Http, wants: Wants) -> Result<Self, Refusal> {
        let path = format!("/api/session/{}", self.id);
        if self.agent != wants.agent {
            let agent = json!({ "agent": wants.agent });
            http.post(&format!("{path}/agent"), agent).await?;
            self.agent = wants.agent;
        }
        if let Some(model) = wants.model.filter(|model| self.model != *model) {
            let new = json!({ "model": model });
            http.post(&format!("{path}/model"), new).await?;
            self.model = model;
        }
        if self.folders != wants.folders {
            let path = format!("/api/experimental/session/{}", self.id);
            let path = format!("{path}/instructions/entries/{FOLDERS}");
            let folders = wants.folders.iter().map(|folder| folder.display());
            let folders = folders.map(|folder| format!("\n- {folder}"));
            let folders = folders.collect::<String>();
            let entry = format!("The user also lets you use these folders:{folders}");
            if wants.folders.is_empty() {
                http.delete(&path).await?;
            } else {
                http.put(&path, json!({ "value": entry })).await?;
            }
            self.folders = wants.folders;
        }
        Ok(self)
    }

    /// It was got ready again in the meantime. The rest of it stays as it is here.
    pub fn follow(&mut self, ready: Self) {
        (self.agent, self.model, self.folders) = (ready.agent, ready.model, ready.folders);
    }

    /// Remember what the user typed for a message. Returns what to change for that.
    pub fn note(&mut self, message: &str, typed: &str) -> Value {
        self.metadata[MARK][message] = json!(typed);
        json!({ "metadata": self.metadata })
    }

    /// In a terminal, it only has to ask for what it had to before.
    pub async fn leave(self, http: &Http) -> Result<Value, Refusal> {
        let rules = json!({ "permissions": self.rules });
        http.change(&self.id, rules).await
    }
}
