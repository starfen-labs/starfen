//! What Claude Code tells about itself when it's asked.

use anyhow::{Result, anyhow, bail};
use jiff::Timestamp;
use serde_json::{Value, json};

use super::{talk::result, text};
use crate::working::{
    agent::{Context, File, Habit, Info, Limit, McpServer, Model, Quota, Shortcut, Skill},
    agents::process::Process,
};

/// What to ask first. It tells this only once.
pub const FIRST: &str = "initialize";

/// What to ask whenever something could have changed, one after another. The first waits until
/// the MCP servers are connected, so the next has their final state.
pub const AGAIN: [&str; 3] = ["get_context_usage", "mcp_status", "get_settings"];

/// What to ask to know how much of the plan is used up.
pub const USAGE: &str = "get_usage";

/// Ask for all models, outside of any conversation. `process` is only there for that.
pub async fn ask_models(process: Process) -> Result<Vec<Model>> {
    // It also says who the user is. Take nothing else than this.
    let [answer] = ask(process, [FIRST]).await?;
    Ok(models(&answer))
}

/// The same for how much of the plan is used up.
pub async fn ask_quota(process: Process) -> Result<Quota> {
    let [first, usage] = ask(process, [FIRST, USAGE]).await?;
    Ok(quota(&models(&first), &usage))
}

/// Ask these one after another. Only the last one has to have an answer.
async fn ask<const N: usize>(mut process: Process, questions: [&str; N]) -> Result<[Value; N]> {
    for question in questions {
        process.tell(json!({
            "type": "control_request",
            "request_id": question,
            "request": { "subtype": question },
        }));
    }
    let mut answers = [const { Value::Null }; N];
    while let Some(line) = process.hear().await {
        let id = &line["response"]["request_id"];
        let place = questions.iter().position(|question| id == question);
        let Some(place) = place.filter(|_| line["type"] == "control_response") else {
            continue;
        };
        let answer = result(&line["response"]).cloned();
        if place + 1 == N {
            tokio::spawn(process.end());
            answers[place] = answer.map_err(|error| anyhow!(error))?;
            return Ok(answers);
        }
        answers[place] = answer.unwrap_or_default();
    }
    bail!(process.end().await)
}

fn models(answer: &Value) -> Vec<Model> {
    list(&answer["models"], |model| Model {
        id: text(&model["value"]),
        name: text(&model["displayName"]),
        description: text(&model["description"]),
        efforts: list(&model["supportedEffortLevels"], text),
        is_default: model["value"] == "default",
    })
}

impl Info {
    /// Take over what's in the answer to one of the questions.
    pub fn learn(&mut self, question: &str, answer: &Value) {
        match question {
            "initialize" => {
                self.version = text(&answer["claude_code_version"]);
                self.models = models(answer);
                self.commands = list(&answer["commands"], |command| Shortcut {
                    name: text(&command["name"]),
                    // What it shows in its own menu, if that's different.
                    description: match command["menuDescription"].as_str() {
                        Some(short) => short.to_owned(),
                        None => text(&command["description"]),
                    },
                    hint: text(&command["argumentHint"]),
                    aliases: list(&command["aliases"], text),
                });
                // These are for its own use.
                self.commands
                    .retain(|command| !command.name.starts_with("__"));
            }
            "get_context_usage" => {
                self.model = model_name(answer["model"].as_str().unwrap_or_default());
                // Before the first message, it already knows at which size it will sum up.
                let ahead = answer["autoWindowAhead"].as_u64();
                self.context = Context {
                    used: count(&answer["totalTokens"]),
                    limit: ahead.unwrap_or_else(|| count(&answer["maxTokens"])),
                };
                self.instructions = list(&answer["memoryFiles"], |file| File {
                    path: text(&file["path"]),
                    tokens: file["tokens"].as_u64(),
                });
                self.skills = list(&answer["skills"]["skillFrontmatter"], |skill| Skill {
                    name: text(&skill["name"]),
                    description: self.describe(&skill["name"]),
                });
            }
            "mcp_status" => {
                self.mcp_servers = list(&answer["mcpServers"], |server| McpServer {
                    name: text(&server["name"]).replace("claude.ai ", ""),
                    status: text(&server["status"]),
                    tools: server["tools"].as_array().map(Vec::len),
                });
            }
            // These are all of its settings, and some are private. Take nothing else.
            "get_settings" => self.effort = text(&answer["applied"]["effort"]),
            _ => {}
        }
    }

    /// Every skill is a command too, and only commands come with a description.
    fn describe(&self, skill: &Value) -> String {
        let mut commands = self.commands.iter();
        let command = commands.find(|command| *skill == command.name.as_str());
        command.map_or_else(String::new, |command| command.description.clone())
    }
}

/// `claude-opus-5-5-20261001[1m]` is called Opus 5.5.
fn model_name(id: &str) -> String {
    let id = id.split('[').next().unwrap_or_default();
    let is_date = |part: &&str| part.len() == 8 && part.parse::<u32>().is_ok();
    let mut parts = id.trim_start_matches("claude-").split('-');
    let name = parts.next().unwrap_or_default();
    let version: Vec<_> = parts.filter(|part| !is_date(part)).collect();
    let (first, rest) = name.split_at(name.chars().next().map_or(0, char::len_utf8));
    let name = format!("{}{rest} {}", first.to_uppercase(), version.join("."));
    name.trim().to_owned()
}

/// How much of the plan is used up, from the answer to [`USAGE`]. For that, it asks Anthropic, and
/// goes through everything it did in the last week. `models` are those that it has.
pub fn quota(models: &[Model], answer: &Value) -> Quota {
    let limits = &answer["rate_limits"];
    let mut found = vec![
        limit("session", None, &limits["five_hour"]),
        limit("week", None, &limits["seven_day"]),
    ];
    // Some are only for a kind of model, and are called after it.
    let others = limits.as_object().into_iter().flatten();
    found.extend(others.map(|(name, one)| {
        let kind = kind(models, name.strip_prefix("seven_day_")?)?;
        limit("week", Some(kind), one)
    }));
    found.extend(list(&limits["model_scoped"], |one| {
        limit("week", Some(text(&one["display_name"])), one)
    }));
    found.push(limit("extra", None, &limits["extra_usage"]));
    let habits = |time: &str| {
        list(&answer["behaviors"][time]["recommendations"], |habit| {
            Habit {
                share: habit["pct"].as_f64().unwrap_or_default(),
                advice: text(&habit["title"]),
                detail: text(&habit["detail"]),
            }
        })
    };
    Quota {
        plan: text(&answer["subscription_type"]),
        limits: found.into_iter().flatten().collect(),
        day: habits("day"),
        week: habits("week"),
        cost: answer["session"]["total_cost_usd"]
            .as_f64()
            .unwrap_or_default(),
    }
}

/// A kind of model, as Claude Code itself writes it. `None` if it has none that's called like this.
fn kind(models: &[Model], name: &str) -> Option<String> {
    let texts = models.iter().flat_map(|one| [&one.name, &one.description]);
    let mut words = texts.flat_map(|text| text.split(|letter: char| !letter.is_alphanumeric()));
    let kind = words.find(|word| word.eq_ignore_ascii_case(name))?;
    Some(kind.to_owned())
}

fn limit(window: &'static str, model: Option<String>, limit: &Value) -> Option<Limit> {
    let used = [&limit["utilization_precise"], &limit["utilization"]];
    let resets_at = limit["resets_at"].as_str();
    let resets_at = resets_at.and_then(|time| time.parse::<Timestamp>().ok());
    Some(Limit {
        window,
        model,
        used: used.into_iter().find_map(Value::as_f64)?,
        resets_at: resets_at.map(Timestamp::as_second),
    })
}

/// The files it can put back, from the answer to `rewind_files`.
pub fn changed(answer: &Value) -> Result<Vec<String>, String> {
    match answer["canRewind"].as_bool() {
        Some(true) => Ok(list(&answer["filesChanged"], text)),
        _ => Err(text(&answer["error"])),
    }
}

/// What it hears about the limits with every answer from a model.
pub fn limits(news: &Value) -> Vec<Limit> {
    let windows = [("session", "five_hour"), ("week", "seven_day")];
    let limits = windows.into_iter().filter_map(|(window, name)| {
        let limit = &news["unifiedWindows"][name];
        Some(Limit {
            window,
            model: None,
            used: limit["utilization"].as_f64()? * 100.0,
            resets_at: limit["resetsAt"].as_i64(),
        })
    });
    limits.collect()
}

fn list<T>(values: &Value, read: impl Fn(&Value) -> T) -> Vec<T> {
    values.as_array().into_iter().flatten().map(read).collect()
}

fn count(value: &Value) -> u64 {
    value.as_u64().unwrap_or_default()
}
