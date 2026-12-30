//! What OpenCode may do without asking the user. It asks Starfen first, which decides whether the
//! user hears of it, since they can change that while it works, and want to know what helpers do.

use std::{
    collections::HashMap,
    env,
    path::{Component, Path, PathBuf},
};

use serde_json::{Value, json};

use super::{list, text};
use crate::working::agent::Permissions;

/// What it has to ask for. The last of these is what the user's servers can do, and everything
/// outside of its folder.
const ASKS: [&str; 5] = ["edit", "shell", "webfetch", "websearch", "*_*"];

/// It has this only if the user wants it to. Asking for it would already give it to it.
const BROWSER: &str = "browser";

/// What its rules say about paths. On a Mac, upper and lower case don't make a difference there.
const PLACES: [&str; 3] = ["edit", "read", "external_directory"];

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
    effect: Effect,
}

/// From the most generous to the strictest.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
enum Effect {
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
    /// `agents` are its own agents, and `settings` are the files with the user's, the one that counts
    /// most at the end.
    pub fn new(agents: &Value, settings: &Value) -> Self {
        let mut rules = Self::default();
        let settings = || list(settings).map(|file| &file["info"]);
        for agent in list(agents) {
            let name = text(&agent["id"]);
            let own = list(&agent["permissions"]).filter_map(Rule::new);
            let own = own.map(Rule::at_home);
            let all = settings().map(|file| &file["permissions"]);
            let for_it = settings().map(|file| &file["agents"][&name]["permissions"]);
            let user = all.chain(for_it).flat_map(list).filter_map(Rule::new);
            // Those about everything at once are for a terminal. Here, the user chooses that for
            // each conversation.
            let user = user.filter(|rule| rule.name != "*").map(Rule::at_home);
            let user = user.collect();
            rules.own.insert(name.clone(), own.collect());
            rules.settings.insert(name, user);
        }
        rules
    }

    /// What a session has to ask for. These come after its own rules, so they count.
    pub fn asks(&self) -> Vec<Value> {
        let any = ["*".to_owned()];
        let mut own = self.own.values();
        let has_browser = own.any(|own| strictest(own, BROWSER, &any) != Some(Effect::Deny));
        let asks = ASKS.into_iter().chain(has_browser.then_some(BROWSER));
        asks.map(ask).collect()
    }

    /// The rules of a session without those. It still has them if Starfen ended all of a sudden.
    pub fn loose(rules: &Value) -> Value {
        let ours: Vec<_> = ASKS.into_iter().chain([BROWSER]).map(ask).collect();
        let rules: Vec<_> = list(rules).collect();
        let last = rules.iter().rposition(|rule| !ours.contains(rule));
        let own = &rules[..last.map_or(0, |last| last + 1)];
        own.iter().map(|rule| (*rule).clone()).collect()
    }

    /// `agent` is the one of its own agents that asks, and `folders` are those that it may use.
    pub fn judge(
        &self,
        request: &Value,
        agent: &str,
        permissions: Permissions,
        folders: &[&Path],
    ) -> Verdict {
        let name = text(&request["action"]);
        let patterns: Vec<_> = list(&request["resources"]).map(text).collect();
        let all = |fits: &dyn Fn(&str) -> bool| {
            !patterns.is_empty() && patterns.iter().all(|pattern| fits(pattern))
        };
        let own = self.own.get(agent);
        let own = own.and_then(|rules| strictest(rules, &name, &patterns));
        let allows = |rules: &[Rule]| strictest(rules, &name, &patterns) == Some(Effect::Allow);

        let is_edit = name == "edit";
        let is_outside = name == "external_directory";
        if is_edit && all(&is_plan) {
            return Verdict::Yes;
        }
        if is_edit && permissions == Permissions::Plan {
            return Verdict::No("Don't change anything yet. The user wants to see a plan first.");
        }
        if own == Some(Effect::Deny) {
            return Verdict::No("The settings of OpenCode don't allow this.");
        }
        let may = match permissions {
            Permissions::Plan | Permissions::ApprovalRequired => false,
            Permissions::AutoAcceptEdits => is_edit,
            // By itself, it doesn't even ask about other folders.
            Permissions::Auto => own == Some(Effect::Allow) && !is_outside,
            Permissions::FullAccess => true,
        };
        let is_near = |pattern: &str| folders.iter().any(|folder| contains(folder, pattern));
        if may
            || allows(&self.allowed)
            || self.settings.get(agent).is_some_and(|rules| allows(rules))
            || (is_outside && all(&is_near))
        {
            Verdict::Yes
        } else {
            Verdict::Ask
        }
    }

    /// The user doesn't want to hear about this again.
    pub fn allow(&mut self, request: &Value) {
        let name = text(&request["action"]);
        self.allowed
            .extend(list(&request["save"]).map(|pattern| Rule {
                name: name.clone(),
                pattern: text(pattern),
                effect: Effect::Allow,
            }));
    }
}

fn ask(name: &str) -> Value {
    json!({ "action": name, "resource": "*", "effect": "ask" })
}

impl Rule {
    fn new(rule: &Value) -> Option<Self> {
        Some(Self {
            name: rule["action"].as_str()?.to_owned(),
            pattern: rule["resource"].as_str()?.to_owned(),
            effect: match rule["effect"].as_str()? {
                "allow" => Effect::Allow,
                "deny" => Effect::Deny,
                _ => Effect::Ask,
            },
        })
    }

    /// The user can write a path as in a terminal.
    fn at_home(mut self) -> Self {
        if let Some(("~" | "$HOME", rest)) = self.pattern.split_once('/') {
            let place = env::home_dir().unwrap_or_default().join(rest);
            self.pattern = place.to_string_lossy().into_owned();
        }
        self
    }

    fn fits(&self, name: &str, pattern: &str) -> bool {
        if !fits(&self.name, name) {
            return false;
        }
        if cfg!(target_os = "macos") && PLACES.contains(&name) {
            return fits(&self.pattern.to_lowercase(), &pattern.to_lowercase());
        }
        fits(&self.pattern, pattern)
    }
}

/// What the rules say about all of this together. `None` if they don't say something about each.
fn strictest(rules: &[Rule], name: &str, patterns: &[String]) -> Option<Effect> {
    let effects = patterns.iter().map(|pattern| {
        let mut rules = rules.iter().rev();
        let rule = rules.find(|rule| rule.fits(name, pattern));
        rule.map(|rule| rule.effect)
    });
    effects.collect::<Option<Vec<_>>>()?.into_iter().max()
}

/// Whether a text is what a pattern describes. `*` stands for any text, and `?` for one letter.
fn fits(pattern: &str, text: &str) -> bool {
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

/// Whether it keeps a plan there. It has a folder for these in the user's home. OpenCode 1 had them in
/// the project or with its own files.
pub fn is_plan(path: &str) -> bool {
    let path = Path::new(path);
    let folder = path.parent().unwrap_or(path);
    let is_there = [".opencode/plan", ".opencode/plans", "opencode/plans"]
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

    fn rule(name: &str, pattern: &str, effect: &str) -> Value {
        json!({ "action": name, "resource": pattern, "effect": effect })
    }

    /// What OpenCode says about its agents, for a user who allows `git status` and one page, but no
    /// `rm`.
    fn rules() -> Rules {
        let start = [rule("*", "*", "allow"), rule("read", "*.env", "ask")];
        let user = [
            rule("shell", "git status *", "allow"),
            rule("shell", "rm *", "deny"),
        ];
        let page = [rule("webfetch", "https://a.b/*", "allow")];
        let end = [rule("browser", "*", "deny")];
        let build = [&start[..], &user, &page, &end].concat();
        let plan = [&start[..], &[rule("edit", "*", "deny")], &user, &end].concat();
        let looks = [rule("*", "*", "deny"), rule("shell", "*", "allow")];
        let looks = [&looks[..], &user, &end].concat();
        let agents = json!([
            { "id": "build", "permissions": build },
            { "id": "plan", "permissions": plan },
            { "id": "explore", "permissions": looks },
        ]);
        let all = [&[rule("*", "*", "allow")][..], &user].concat();
        let settings = json!([
            { "type": "directory", "path": "/a" },
            { "type": "document", "info": { "permissions": all } },
            { "type": "document", "info": { "agents": { "build": { "permissions": page } } } },
        ]);
        Rules::new(&agents, &settings)
    }

    fn judge(rules: &Rules, name: &str, patterns: &[&str]) -> [Verdict; 5] {
        let request = json!({ "action": name, "resources": patterns });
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
        assert_eq!(judge(&rules, "shell", &["ls"]), [Ask, Ask, Ask, Yes, Yes]);
        let status = ["git status", "git status -s"];
        assert_eq!(judge(&rules, "shell", &status), [Yes, Yes, Yes, Yes, Yes]);
        let both = ["git status", "ls"];
        assert_eq!(judge(&rules, "shell", &both), [Ask, Ask, Ask, Yes, Yes]);
        let verdicts = judge(&rules, "shell", &["git status", "rm -r ."]);
        assert!(verdicts.iter().all(|one| matches!(one, Verdict::No(_))));
        assert_eq!(judge(&rules, "shell", &[]), [Ask, Ask, Ask, Ask, Yes]);
        // This is only allowed for the one that works.
        let page = judge(&rules, "webfetch", &["https://a.b/c"]);
        assert_eq!(page, [Ask, Yes, Yes, Yes, Yes]);

        // What a helper may do by itself is OpenCode's choice, and not the user's.
        let request = json!({ "action": "shell", "resources": ["ls"] });
        let helper = |permissions| rules.judge(&request, "explore", permissions, &[]);
        assert_eq!(helper(Permissions::ApprovalRequired), Ask);
        assert_eq!(helper(Permissions::Auto), Yes);

        // While it plans, it can only write down its plan.
        let plan_txt = &scenario()["files.plan"];
        let edits = judge(&rules, "edit", &[plan_txt]);
        assert!(matches!(edits, [Verdict::No(_), Ask, Yes, Yes, Yes]));
        let made = format!("/a/.opencode/plan/{}-{}.md", 1, "a");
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
        rules.allow(&json!({ "action": "shell", "save": ["ls *"] }));
        let list = judge(&rules, "shell", &["ls", "ls -la"]);
        assert_eq!(list, [Yes, Yes, Yes, Yes, Yes]);
        assert_eq!(judge(&rules, "shell", &["lsof"]), [Ask, Ask, Ask, Yes, Yes]);
        assert_eq!(judge(&rules, "a_b", &["ls"]), [Ask, Ask, Ask, Yes, Yes]);
    }

    #[test]
    fn a_session_gets_back_the_rules_that_it_had() {
        let asks = rules().asks();
        assert_eq!(asks.last(), Some(&rule("*_*", "*", "ask")));
        for had in [
            vec![],
            vec![rule("edit", "*", "ask"), rule("shell", "ls", "allow")],
        ] {
            let strict = [&had[..], &asks].concat();
            assert_eq!(Rules::loose(&json!(strict)), json!(had));
        }
        // Who has a browser asks for that too.
        let agents = json!([{ "id": "build", "permissions": [rule("*", "*", "allow")] }]);
        let asks = Rules::new(&agents, &Value::Null).asks();
        assert_eq!(asks.last(), Some(&ask(BROWSER)));
    }

    #[test]
    fn paths_are_the_same_in_upper_and_lower_case_on_a_mac() {
        let closed = Rule::new(&rule("edit", "/a/Notes/*", "deny")).unwrap();
        let is_mac = cfg!(target_os = "macos");
        assert_eq!(closed.fits("edit", "/a/notes/b"), is_mac);
        let command = Rule::new(&rule("shell", "LS *", "deny")).unwrap();
        assert!(!command.fits("shell", "ls"));
    }
}
