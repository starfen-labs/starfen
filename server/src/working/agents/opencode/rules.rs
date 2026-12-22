//! What OpenCode may do without asking the user. It asks Starfen first, which decides whether the
//! user hears of it, since its own rules miss its helpers and can't change while it works.

use std::{
    collections::HashMap,
    env,
    path::{Component, Path, PathBuf},
};

use serde_json::{Value, json};

use super::{list, text};
use crate::working::agent::Permissions;

/// Settings that make it ask. All of the names have wildcards in places where nobody needs them. So
/// they never replace one of the user's own, and can be told apart from those.
pub fn settings() -> Value {
    json!({
        "permission": {
            "e?it": "ask",
            "b?sh": "ask",
            "we?*": "ask",
            // What the user's servers can do, and everything outside of its folder.
            "?*_*": "ask",
            // Only the one that plans has these.
            "plan?e*": "deny",
        },
        "agent": {
            "plan": { "permission": { "plan?exit": "allow" } },
            // This helper only looks around, and shouldn't even know that it could do more.
            "explore": { "permission": {
                "ed?t": "deny",
                "*?_*": "deny",
                "external?directory": "ask",
                "doom?loop": "ask",
            } },
        },
    })
}

const OURS: [&str; 10] = [
    "e?it",
    "b?sh",
    "we?*",
    "?*_*",
    "plan?e*",
    "plan?exit",
    "ed?t",
    "*?_*",
    "external?directory",
    "doom?loop",
];

/// What it may do by itself.
#[derive(Default)]
pub struct Rules {
    /// What OpenCode itself would say, for each of its own agents.
    own: HashMap<String, Vec<Rule>>,
    /// The part of that which comes from the user's settings.
    settings: HashMap<String, Vec<Rule>>,
    /// What the user allowed in this conversation.
    allowed: Vec<Rule>,
}

/// One of OpenCode's own rules. The last one that fits is the one that counts.
struct Rule {
    name: String,
    pattern: String,
    action: Action,
}

/// From the most generous to the strictest.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Action {
    Allow,
    Ask,
    Deny,
}

/// What to say when it asks.
#[derive(Debug, PartialEq)]
pub enum Verdict {
    Yes,
    /// No, and why.
    No(&'static str),
    /// That's up to the user.
    Ask,
}

impl Rules {
    /// `agents` are its own agents, and `settings` are what it made of all the settings.
    pub fn new(agents: &Value, settings: &Value) -> Self {
        let mut rules = Self::default();
        for agent in list(agents) {
            let name = text(&agent["name"]);
            let own = list(&agent["permission"]).filter_map(|rule| {
                let (name, pattern) = (text(&rule["permission"]), text(&rule["pattern"]));
                Rule::new(&name, &pattern, &rule["action"])
            });
            let user = [
                &settings["permission"],
                &settings["agent"][&name]["permission"],
            ];
            let user = user.into_iter().flat_map(written).collect();
            rules.own.insert(name.clone(), own.collect());
            rules.settings.insert(name, user);
        }
        rules
    }

    /// `agent` is the one of its own agents that asks, and `folders` are those that it may use.
    pub fn judge(
        &self,
        request: &Value,
        agent: &str,
        permissions: Permissions,
        folders: &[&Path],
    ) -> Verdict {
        let name = text(&request["permission"]);
        let patterns: Vec<_> = list(&request["patterns"]).map(text).collect();
        let all = |fits: &dyn Fn(&str) -> bool| {
            !patterns.is_empty() && patterns.iter().all(|pattern| fits(pattern))
        };
        let own = self.own.get(agent);
        let own = own.and_then(|rules| strictest(rules, &name, &patterns));
        let allows = |rules: &[Rule]| strictest(rules, &name, &patterns) == Some(Action::Allow);

        let is_edit = name == "edit";
        if is_edit && all(&is_plan) {
            return Verdict::Yes;
        }
        if is_edit && permissions == Permissions::Plan {
            return Verdict::No("Don't change anything yet. The user wants to see a plan first.");
        }
        if own == Some(Action::Deny) {
            return Verdict::No("The settings of OpenCode don't allow this.");
        }
        let may = match permissions {
            Permissions::Plan | Permissions::ApprovalRequired => false,
            Permissions::AutoAcceptEdits => is_edit,
            Permissions::Auto => own == Some(Action::Allow),
            Permissions::FullAccess => true,
        };
        let is_near = |pattern: &str| folders.iter().any(|folder| contains(folder, pattern));
        if may
            || allows(&self.allowed)
            || self.settings.get(agent).is_some_and(|rules| allows(rules))
            || (name == "external_directory" && all(&is_near))
        {
            Verdict::Yes
        } else {
            Verdict::Ask
        }
    }

    /// The user doesn't want to hear about this again.
    pub fn allow(&mut self, request: &Value) {
        let name = text(&request["permission"]);
        self.allowed
            .extend(list(&request["always"]).map(|pattern| Rule {
                name: name.clone(),
                pattern: text(pattern),
                action: Action::Allow,
            }));
    }
}

impl Rule {
    /// `None` if it's one of ours.
    fn new(name: &str, pattern: &str, action: &Value) -> Option<Self> {
        let action = match action.as_str()? {
            "allow" => Action::Allow,
            "deny" => Action::Deny,
            _ => Action::Ask,
        };
        (!OURS.contains(&name)).then(|| Self {
            name: name.to_owned(),
            pattern: pattern.to_owned(),
            action,
        })
    }
}

/// The rules in the user's settings, except for those about everything at once. They are for a
/// terminal. Here, the user chooses that for each conversation.
fn written(permission: &Value) -> Vec<Rule> {
    let home = env::home_dir().unwrap_or_default();
    let expand = |pattern: &str| match pattern.split_once('/') {
        Some(("~" | "$HOME", rest)) => home.join(rest).to_string_lossy().into_owned(),
        _ => pattern.to_owned(),
    };
    let mut rules = Vec::new();
    for (name, rule) in permission.as_object().into_iter().flatten() {
        if name == "*" {
            continue;
        }
        match rule.as_object() {
            Some(patterns) => rules.extend(
                patterns
                    .iter()
                    .filter_map(|(pattern, action)| Rule::new(name, &expand(pattern), action)),
            ),
            None => rules.extend(Rule::new(name, "*", rule)),
        }
    }
    rules
}

/// What the rules say about all of this together. `None` if they don't say something about each.
fn strictest(rules: &[Rule], name: &str, patterns: &[String]) -> Option<Action> {
    let actions = patterns.iter().map(|pattern| {
        let mut rules = rules.iter().rev();
        let rule = rules.find(|rule| fits(&rule.name, name) && fits(&rule.pattern, pattern));
        rule.map(|rule| rule.action)
    });
    actions.collect::<Option<Vec<_>>>()?.into_iter().max()
}

/// Whether a text is what a pattern describes. `*` stands for any text, and `?` for one letter.
pub fn fits(pattern: &str, text: &str) -> bool {
    // `ls *` also means `ls` alone.
    if let Some(command) = pattern.strip_suffix(" *")
        && fits(command, text)
    {
        return true;
    }
    let letters = |text: &str| text.replace('\\', "/").chars().collect::<Vec<_>>();
    let (pattern, text) = (letters(pattern), letters(text));
    // The last `*`, and where the text goes on if that stands for nothing.
    let mut star = None;
    let (mut p, mut t) = (0, 0);
    while t < text.len() {
        match pattern.get(p) {
            Some('*') => {
                star = Some((p, t));
                p += 1;
            }
            Some(letter) if *letter == '?' || *letter == text[t] => {
                p += 1;
                t += 1;
            }
            _ => {
                // So it has to stand for one letter more.
                let Some((at, from)) = star else {
                    return false;
                };
                star = Some((at, from + 1));
                p = at + 1;
                t = from + 1;
            }
        }
    }
    pattern[p..].iter().all(|letter| *letter == '*')
}

/// Whether it keeps a plan there. It has a folder for these, in the project or with its own files.
pub fn is_plan(path: &str) -> bool {
    let path = Path::new(path);
    let folder = path.parent().unwrap_or(path);
    let is_there = [".opencode/plans", "opencode/plans"]
        .iter()
        .any(|plans| folder.ends_with(plans));
    is_there && path.extension().is_some_and(|extension| extension == "md")
}

/// Whether all that a pattern such as `/etc/*` describes is in a folder.
fn contains(folder: &Path, pattern: &str) -> bool {
    let path = PathBuf::from(pattern.trim_end_matches('*'));
    if path.components().any(|part| part == Component::ParentDir) {
        return false;
    }
    let Ok(folder) = folder.canonicalize() else {
        return false;
    };
    // It may want to make something new, so look at what's already there.
    let mut places = path.ancestors();
    let place = places.find_map(|place| place.canonicalize().ok());
    place.is_some_and(|place| place.starts_with(folder))
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    const ALL: [Permissions; 5] = [
        Permissions::Plan,
        Permissions::ApprovalRequired,
        Permissions::AutoAcceptEdits,
        Permissions::Auto,
        Permissions::FullAccess,
    ];

    /// What OpenCode says about its agents, for a user who allows `git status`, and no `rm`.
    fn rules() -> Rules {
        let rule = |name: &str, pattern: &str, action: &str| json!({ "permission": name, "pattern": pattern, "action": action });
        let user = [
            rule("bash", "git status *", "allow"),
            rule("bash", "rm *", "deny"),
        ];
        let ours = [rule("e?it", "*", "ask"), rule("b?sh", "*", "ask")];
        let start = [
            rule("*", "*", "allow"),
            rule("external_directory", "*", "ask"),
        ];
        let build = [&start[..], &user, &ours].concat();
        let plan = [&start[..], &[rule("edit", "*", "deny")], &user, &ours].concat();
        let agents = json!([
            { "name": "build", "permission": build },
            { "name": "plan", "permission": plan },
        ]);
        let bash = json!({ "git status *": "allow", "rm *": "deny" });
        Rules::new(
            &agents,
            &json!({ "permission": { "*": "allow", "bash": bash, "b?sh": "ask" } }),
        )
    }

    fn judge(rules: &Rules, name: &str, patterns: &[&str]) -> [Verdict; 5] {
        let request = json!({ "permission": name, "patterns": patterns });
        ALL.map(|permissions| {
            let agent = match permissions {
                Permissions::Plan => "plan",
                _ => "build",
            };
            rules.judge(&request, agent, permissions, &[&env::temp_dir()])
        })
    }

    #[test]
    fn the_user_decides_about_what_matters() {
        use Verdict::{Ask, Yes};
        let mut rules = rules();

        // It asks about a command, unless all of it is allowed. Nothing can allow what isn't.
        assert_eq!(judge(&rules, "bash", &["ls"]), [Ask, Ask, Ask, Yes, Yes]);
        let status = ["git status", "git status -s"];
        assert_eq!(judge(&rules, "bash", &status), [Yes, Yes, Yes, Yes, Yes]);
        let both = ["git status", "ls"];
        assert_eq!(judge(&rules, "bash", &both), [Ask, Ask, Ask, Yes, Yes]);
        let verdicts = judge(&rules, "bash", &["git status", "rm -r ."]);
        assert!(verdicts.iter().all(|one| matches!(one, Verdict::No(_))));
        assert_eq!(judge(&rules, "bash", &[]), [Ask, Ask, Ask, Ask, Yes]);

        // While it plans, it can only write down its plan.
        let plan_txt = &scenario()["files.plan"];
        let edits = judge(&rules, "edit", &[plan_txt]);
        assert!(matches!(edits, [Verdict::No(_), Ask, Yes, Yes, Yes]));
        let made = format!(".opencode/plans/{}-{}.md", 1, "a");
        let plan = judge(&rules, "edit", &[&made]);
        assert_eq!(plan, [Yes, Yes, Yes, Yes, Yes]);
        let more = judge(&rules, "edit", &[&made, plan_txt]);
        assert!(matches!(more, [Verdict::No(_), Ask, Yes, Yes, Yes]));

        // It can use its folders, but no others.
        let near = format!("{}/new/*", env::temp_dir().display());
        let folder = judge(&rules, "external_directory", &[&near]);
        assert_eq!(folder, [Yes, Yes, Yes, Yes, Yes]);
        let far = format!("{}/../*", env::temp_dir().display());
        for far in ["/etc/*", &far] {
            let folder = judge(&rules, "external_directory", &[far]);
            assert_eq!(folder, [Ask, Ask, Ask, Ask, Yes]);
        }

        // What the user allowed in the conversation counts from then on, but not for anything else.
        rules.allow(&json!({ "permission": "bash", "always": ["ls *"] }));
        let list = judge(&rules, "bash", &["ls", "ls -la"]);
        assert_eq!(list, [Yes, Yes, Yes, Yes, Yes]);
        assert_eq!(judge(&rules, "bash", &["lsof"]), [Ask, Ask, Ask, Yes, Yes]);
        assert_eq!(judge(&rules, "a_b", &["ls"]), [Ask, Ask, Ask, Yes, Yes]);
    }
}
