//! What Codex tells about itself when it's asked.

use anyhow::Result;
use serde_json::{Value, json};

use super::{
    server::{Host, Server},
    text,
};
use crate::working::agent::{Limit, McpServer, Model, Quota, Shortcut, Skill};

/// What a message can start with, besides a skill. It has these only in a terminal, so `mod.rs`
/// does the same for it.
const COMMANDS: [(&str, &str, &str); 4] = [
    ("clear", "", "Start over with an empty mind"),
    (
        "compact",
        "",
        "Sum up the conversation to have room for more",
    ),
    ("init", "", "Write down in AGENTS.md how to work here"),
    ("review", "[what]", "Look for mistakes in your changes"),
];

/// What to ask to know how much of the plan is used up.
pub const USAGE: &str = "account/rateLimits/read";

/// Ask how much of the plan is used up, outside of any conversation.
pub async fn ask_quota(host: &Host) -> Result<Quota> {
    let mut server = Server::visit(host).await?;
    let answer = server.ask(USAGE, json!({})).await;
    server.leave();
    Ok(quota(&answer?))
}

/// Ask for all models, outside of any conversation.
pub async fn ask_models(host: &Host) -> Result<Vec<Model>> {
    let mut server = Server::visit(host).await?;
    let answer = server.ask("model/list", json!({})).await;
    let settings = server.ask("config/read", json!({})).await;
    server.leave();
    let (answer, settings) = (answer?, settings.unwrap_or_default());
    // The settings can have the user's keys in them. Take nothing else than this.
    let own = settings["config"]["model"].as_str();
    let mut known = answer["data"].as_array().into_iter().flatten();
    let usual = known.find(|model| model["isDefault"] == true);
    let usual = own.or_else(|| usual?["model"].as_str());
    Ok(models(&answer, usual.unwrap_or_default()))
}

/// `default` is the one it uses if nobody chose another.
pub fn models(answer: &Value, default: &str) -> Vec<Model> {
    list(&answer["data"], |model| Model {
        id: text(&model["model"]),
        name: text(&model["displayName"]),
        description: text(&model["description"]),
        efforts: list(&model["supportedReasoningEfforts"], |effort| {
            text(&effort["reasoningEffort"])
        }),
        is_default: model["model"] == default,
    })
}

/// How much a model thinks if nobody chose that, or if it can't think as much as they chose.
pub fn effort(answer: &Value, model: &str) -> Option<String> {
    let mut models = answer["data"].as_array()?.iter();
    let model = models.find(|known| known["model"] == model)?;
    model["defaultReasoningEffort"].as_str().map(str::to_owned)
}

/// All of its skills that can be used, from the answer to `skills/list`.
pub fn skills(mut answer: Value) -> Value {
    let skills = answer.pointer_mut("/data/0/skills");
    let mut skills = skills.map(Value::take).unwrap_or_default();
    if let Value::Array(skills) = &mut skills {
        skills.retain(|skill| skill["enabled"] != false);
    }
    skills
}

pub fn known_skills(skills: &Value) -> Vec<Skill> {
    list(skills, |skill| Skill {
        name: text(&skill["name"]),
        description: describe(skill),
    })
}

/// Every skill is a command too.
pub fn commands(skills: &Value) -> Vec<Shortcut> {
    let own = COMMANDS.map(|(name, hint, description)| Shortcut {
        name: name.into(),
        description: description.into(),
        hint: hint.into(),
        aliases: Vec::new(),
    });
    let skills = list(skills, |skill| Shortcut {
        name: text(&skill["name"]),
        description: describe(skill),
        hint: String::new(),
        aliases: Vec::new(),
    });
    own.into_iter().chain(skills).collect()
}

fn describe(skill: &Value) -> String {
    let short = [
        &skill["interface"]["shortDescription"],
        &skill["shortDescription"],
        &skill["description"],
    ];
    let description = short.into_iter().find_map(Value::as_str);
    description.unwrap_or_default().to_owned()
}

pub fn servers(answer: &Value) -> Vec<McpServer> {
    list(&answer["data"], |server| McpServer {
        name: text(&server["name"]),
        status: match server["runtimeStatus"].as_str() {
            Some("connected") => "connected",
            Some("authenticationRequired") => "needs-auth",
            Some("failed" | "cancelled") => "failed",
            Some("disabled") => "disabled",
            _ => "pending",
        }
        .into(),
        tools: server["tools"].as_object().map(|tools| tools.len()),
    })
}

/// How much of the plan is used up, from the answer to [`USAGE`]. That also has other things about
/// the account. Take nothing else.
pub fn quota(answer: &Value) -> Quota {
    let shared = &answer["rateLimits"];
    // Some models have a limit of their own.
    let others = answer["rateLimitsByLimitId"].as_object().into_iter();
    let others = others.flatten().map(|(_, limit)| limit);
    let others = others.filter(|limit| limit["limitId"] != shared["limitId"]);
    Quota {
        plan: text(&shared["planType"]),
        limits: [shared]
            .into_iter()
            .chain(others)
            .flat_map(limits)
            .collect(),
        ..Quota::default()
    }
}

pub fn limits(limit: &Value) -> Vec<Limit> {
    let windows = [&limit["primary"], &limit["secondary"]];
    let windows = windows.into_iter().filter_map(|window| {
        let minutes = window["windowDurationMins"].as_u64().unwrap_or_default();
        Some(Limit {
            window: match minutes / 60 / 24 {
                0 => "session",
                1..=7 => "week",
                _ => "month",
            },
            model: limit["limitName"].as_str().map(str::to_owned),
            used: window["usedPercent"].as_f64()?,
            resets_at: window["resetsAt"].as_i64(),
        })
    });
    windows.collect()
}

pub fn list<T>(values: &Value, read: impl Fn(&Value) -> T) -> Vec<T> {
    values.as_array().into_iter().flatten().map(read).collect()
}
