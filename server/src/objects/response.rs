use serde::{Deserialize, Serialize};
use serde_json::{Value, json};

use super::{Metadata, now};

/// One answer from an agent: what was asked of it, everything it did, and how that ended.
#[derive(Debug)]
pub struct Response {
    pub id: String,
    pub created_at: i64,
    pub completed_at: Option<i64>,
    pub status: Status,
    /// Why it failed.
    pub error: Option<String>,
    /// Which agent it's from.
    pub model: String,
    pub conversation: String,
    pub previous: Option<String>,
    pub background: bool,
    pub metadata: Metadata,
    /// The items it made, finished or not.
    pub output: Vec<Value>,
    pub usage: Option<Usage>,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    InProgress,
    Completed,
    Failed,
    Cancelled,
    /// The user said more before it was done, and the next response goes on from here.
    #[serde(rename = "incomplete")]
    Steered,
}

impl Status {
    /// The event that announces it. OpenAI has none for a cancelled response, and clients only
    /// know three endings, so that one is announced as incomplete.
    pub fn event(self) -> &'static str {
        match self {
            Self::InProgress => "response.in_progress",
            Self::Completed => "response.completed",
            Self::Failed => "response.failed",
            Self::Cancelled | Self::Steered => "response.incomplete",
        }
    }
}

/// Tokens the agent used.
#[derive(Debug, Default, PartialEq)]
pub struct Usage {
    /// Everything it read, including what came from or went into a cache.
    pub input: u64,
    pub cache_read: u64,
    pub cache_write: u64,
    /// Everything it wrote, including its reasoning.
    pub output: u64,
    pub reasoning: u64,
}

impl Response {
    pub fn new(id: &str, model: &str, conversation: &str) -> Self {
        Self {
            id: id.into(),
            created_at: now(),
            completed_at: None,
            status: Status::InProgress,
            error: None,
            model: model.into(),
            conversation: conversation.into(),
            previous: None,
            background: false,
            metadata: Metadata::default(),
            output: Vec::new(),
            usage: None,
        }
    }

    /// The whole object, as the API returns it.
    pub fn to_json(&self) -> Value {
        let mut whole = self.head();
        whole["output"] = json!(self.output);
        whole
    }

    /// The same without its output, which may be long.
    pub fn head(&self) -> Value {
        let error = |message| json!({ "code": "server_error", "message": message });
        let steered = (self.status == Status::Steered).then(|| json!({ "reason": "steered" }));
        json!({
            "id": self.id,
            "object": "response",
            "created_at": self.created_at,
            "completed_at": self.completed_at,
            "status": self.status,
            "background": self.background,
            "error": self.error.as_ref().map(error),
            "incomplete_details": steered,
            "model": self.model,
            "conversation": { "id": self.conversation },
            "previous_response_id": self.previous,
            "instructions": null,
            "output": [],
            "usage": self.usage.as_ref().map(Usage::to_json),
            "metadata": self.metadata,
            // Agents bring their own tools and settings, so these are always the same.
            "tools": [],
            "tool_choice": "auto",
            "parallel_tool_calls": true,
            "temperature": null,
            "top_p": null,
            "access_programs": null,
        })
    }
}

impl Usage {
    pub fn add(&mut self, more: &Self) {
        self.input += more.input;
        self.cache_read += more.cache_read;
        self.cache_write += more.cache_write;
        self.output += more.output;
        self.reasoning += more.reasoning;
    }

    fn to_json(&self) -> Value {
        json!({
            "input_tokens": self.input,
            "input_tokens_details": {
                "cached_tokens": self.cache_read,
                "cache_write_tokens": self.cache_write,
            },
            "output_tokens": self.output,
            "output_tokens_details": { "reasoning_tokens": self.reasoning },
            "total_tokens": self.input + self.output,
        })
    }
}
