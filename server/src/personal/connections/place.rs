//! Where a service is. Other apps write this down in the same way, so an entry can move from one to
//! the other.

use std::{collections::BTreeMap, path::Path};

use reqwest::Url;
use serde_json::Value;

/// There can be keys in it, so clients only get to see [`Place::show`].
#[derive(Clone)]
pub enum Place {
    /// A program on this computer.
    Program {
        command: String,
        args: Vec<String>,
        env: BTreeMap<String, String>,
    },
    Address {
        url: Url,
        headers: BTreeMap<String, String>,
    },
}

impl Place {
    /// Understand an entry, or say what's wrong with it.
    pub fn read(entry: &Value) -> Result<Self, String> {
        let text = |name: &str| match &entry[name] {
            Value::Null => Ok(None),
            Value::String(text) => complete(text.trim()).map(Some),
            _ => Err(format!("'{name}' has to be a text.")),
        };
        let texts = |name: &str| match &entry[name] {
            Value::Null => Ok(BTreeMap::new()),
            Value::Object(all) => all.iter().map(|(key, value)| pair(key, value)).collect(),
            _ => Err(format!(
                "'{name}' has to be an object with names and texts."
            )),
        };
        if entry["type"] == "sse" {
            return Err(
                "This is an address of the old kind, which Starfen can't use. Most services have a \
                 newer one, which often ends with '/mcp'."
                    .into(),
            );
        }
        if let Some(command) = text("command")?.filter(|command| !command.is_empty()) {
            let args = match &entry["args"] {
                Value::Null => Ok(Vec::new()),
                Value::Array(all) => all
                    .iter()
                    .map(|one| complete(one.as_str().ok_or("'args' has to be a list of texts.")?))
                    .collect(),
                _ => Err("'args' has to be a list of texts.".into()),
            };
            return Ok(Self::Program {
                command,
                args: args?,
                env: texts("env")?,
            });
        }
        let url = text("url")?.ok_or("It needs a 'command' or a 'url'.")?;
        let url = Url::parse(&url).ok();
        let url = url.filter(|url| matches!(url.scheme(), "http" | "https") && url.has_host());
        Ok(Self::Address {
            url: url.ok_or("Its 'url' has to begin with 'https://' or 'http://'.")?,
            headers: texts("headers")?,
        })
    }

    /// The name and the value that clients see. The rest could have a key in it.
    pub fn show(&self) -> (&'static str, String) {
        match self {
            Self::Program { command, .. } => {
                let name = Path::new(command).file_name();
                let name = name.map(|name| name.to_string_lossy().into_owned());
                ("command", name.unwrap_or_default())
            }
            Self::Address { url, .. } => {
                let origin = url.origin().ascii_serialization();
                ("url", format!("{origin}{}", url.path()))
            }
        }
    }

    /// What makes it this service, and not another one with the same name.
    pub fn identity(&self) -> String {
        match self {
            Self::Program { command, args, .. } => format!("{command} {args:?}"),
            Self::Address { url, .. } => url.to_string(),
        }
    }
}

fn pair(name: &str, value: &Value) -> Result<(String, String), String> {
    let value = value
        .as_str()
        .ok_or_else(|| format!("'{name}' has to be a text."))?;
    Ok((name.into(), complete(value)?))
}

/// Some apps fill in a part such as `${API_KEY}` later. Here, the value itself has to be there.
fn complete(text: &str) -> Result<String, String> {
    let gap = text
        .split_once("${")
        .and_then(|(_, rest)| rest.split_once('}'));
    match gap {
        Some((name, _)) => Err(format!("Put the value itself where '${{{name}}}' is.")),
        None => Ok(text.into()),
    }
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;
    use serde_json::json;

    use super::*;

    #[test]
    fn it_understands_what_other_apps_write() {
        let program = json!({ "command": "/usr/bin/npx", "args": ["-y", "files", "--key=1"], "env": { "KEY": "2" } });
        let program = Place::read(&program).ok().unwrap();
        assert_eq!(program.show(), ("command", "npx".into()));
        let url = scenario().fill("https://{owner.name}:3@{hosts.service}/mcp?key=4");
        let address = json!({ "type": "http", "url": url, "headers": { "X-Key": "5" } });
        let address = Place::read(&address).ok().unwrap();
        let shown = scenario().fill("https://{hosts.service}/mcp");
        assert_eq!(address.show(), ("url", shown));

        for (wrong, reason) in [
            (json!({}), "'command' or a 'url'"),
            (json!({ "command": "npx", "args": "-y" }), "'args'"),
            (json!({ "command": "npx", "env": { "PORT": 1 } }), "'PORT'"),
            (
                json!({ "command": "npx", "env": { "KEY": "${KEY}" } }),
                "'${KEY}'",
            ),
            (json!({ "url": "example.com/mcp" }), "'https://'"),
            (
                json!({ "type": "sse", "url": "https://example.com/sse" }),
                "old kind",
            ),
        ] {
            let problem = Place::read(&wrong).err().unwrap();
            assert!(problem.contains(reason), "{problem}");
        }
    }
}
