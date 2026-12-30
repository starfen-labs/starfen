//! Work that one agent gives another in the user's name, only as the user allowed, whatever a
//! model wants. It's a conversation like any other, and only the user answers what it asks.

use std::{
    collections::HashSet,
    path::{Path, PathBuf},
    sync::Arc,
};

use anyhow::{Context, Result};
use futures_util::future::join_all;
use serde_json::{Value, json};

use super::{
    Working,
    agent::{About, Mode, Permissions},
    live::Responses,
    machine::Rules,
    places::{Area, folders_of},
    request::Request,
    session::{Session, Standing},
};
use crate::{
    objects::{Conversation, Invalid, Item, Metadata, now},
    store::Page,
};

/// What's written on such a conversation: the ID of the agent that gave the work.
const GIVEN_BY: &str = "given_by";

/// How many conversations to look through for such work.
const RECENT: u32 = 500;

pub struct Work<'a> {
    /// The ID that its conversation gets.
    pub id: &'a str,
    /// Who gives it, and who should do it.
    pub by: &'a str,
    pub to: &'a str,
    pub title: &'a str,
    pub task: &'a str,
    /// A folder of the user: its path, or only its name. Or the ID of other such work, to go on in
    /// the same folder. Without one, it's done in a new folder.
    pub folder: Option<&'a str>,
    /// Whether the user said yes to just this.
    pub is_agreed: bool,
}

/// How it would be done.
pub struct Way {
    /// `None` is a new one.
    pub folder: Option<PathBuf>,
    /// The user didn't open this folder for such work, so it takes a yes from them each time.
    pub is_closed: bool,
    /// What the agent may do there without asking the user.
    pub mode: &'static Mode,
    rules: Rules,
}

/// Such work, for whoever gave it.
#[derive(Clone)]
pub struct Given {
    pub conversation: String,
    pub title: String,
    /// Who does it.
    pub agent: &'static About,
    pub workspace: PathBuf,
    session: Arc<Session>,
    responses: Responses,
}

/// What came of it so far.
pub struct Report {
    pub end: End,
    /// What the agent said last. It can also be empty.
    pub words: String,
    /// The files that it made, changed, or deleted.
    pub files: Vec<String>,
}

#[derive(Debug, PartialEq)]
pub enum End {
    Done,
    /// Someone stopped it.
    Stopped,
    Failed(String),
}

impl Working {
    /// Who takes such work, with what the user said about them.
    pub fn takers(&self) -> Vec<(&'static About, Rules)> {
        let machine = self.machine();
        let takers = self.programs().filter(|agent| self.is_here(agent));
        let takers = takers.map(|agent| (agent.about(), machine.rules(agent.about().id)));
        takers.filter(|(_, rules)| rules.led).collect()
    }

    /// Whether the user allows this, and how it would be done.
    pub fn check_work(&self, work: &Work) -> Result<Way> {
        let (about, rules) = self.taker(work.to)?;
        let folder = work.folder.map(|wanted| self.folder_for(work.by, wanted));
        let (folder, is_closed) = folder.transpose()?.unzip();
        check_words(work.task)?;
        self.check_room()?;
        let mut modes = about.permissions.iter();
        let mode = modes.find(|mode| mode.id == rules.permissions);
        let mode = mode.context("the agent has this mode")?;
        Ok(Way {
            folder,
            is_closed: is_closed == Some(true),
            mode,
            rules,
        })
    }

    /// Have an agent begin with this.
    pub fn give(&self, work: &Work) -> Result<Given> {
        let way = self.check_work(work)?;
        if way.is_closed && !work.is_agreed {
            let message = "Only the user can say that work goes into this folder.";
            return Err(Invalid::new("folder", message).into());
        }
        let Way { folder, rules, .. } = way;
        let title: String = work.title.chars().take(80).collect();
        let mut metadata = Metadata::default();
        metadata.set("agent", Some(work.to));
        metadata.set(GIVEN_BY, Some(work.by));
        metadata.set("title", Some(title));
        metadata.set(
            "workspace",
            folder.map(|folder| folder.to_string_lossy().into_owned()),
        );
        metadata.set("permissions", Some(rules.permissions.id()));
        self.machine().begin(&mut metadata);
        let conversation = Conversation::stored(work.id.into(), now(), metadata.check()?);
        self.store.add_conversation(&conversation, &[])?;
        let begun = self.tell(&conversation, work.task);
        if begun.is_err() {
            self.store.delete_conversation(&conversation.id)?;
            self.workspaces.drop_empty(&conversation.id);
        }
        begun?;
        self.as_given(&conversation)
    }

    /// Whether the user allows to say more to the agent that has this work.
    pub fn check_more(&self, given: &Given, text: &str) -> Result<()> {
        self.taker(given.agent.id)?;
        check_words(text)?;
        let standing = given.standing();
        if !standing.asks.is_empty() {
            let message = "It waits for an answer that only the user can give, in its own window.";
            return Err(Invalid::new("work", message).into());
        }
        match standing.is_busy {
            true => Ok(()),
            false => self.check_room(),
        }
    }

    /// Say more to it. If it's still at it, it may hear that right there.
    pub fn say_more(&self, given: &Given, text: &str) -> Result<()> {
        self.check_more(given, text)?;
        let (_, rules) = self.taker(given.agent.id)?;
        // In the meantime, the user may have allowed it more there. That was for what they wanted
        // themselves.
        let modes = given.agent.permissions;
        let changed = self
            .store
            .change_metadata(&given.conversation, |metadata| {
                let now = metadata.get("permissions").unwrap_or_default();
                let now = modes.iter().find(|mode| mode.id.id() == now);
                let now = now.map_or(Permissions::default(), |mode| mode.id);
                if now > rules.permissions {
                    metadata.set("permissions", Some(rules.permissions.id()));
                }
            })?;
        let conversation = changed.ok_or_else(|| no_such_work(&given.conversation))?;
        self.tell(&conversation, text)
    }

    /// All the work that an agent gave, the newest first.
    pub fn all_given(&self, by: &str) -> Result<Vec<Given>> {
        let recent = Page {
            limit: RECENT,
            after: None,
            newest_first: true,
        };
        let found = self.store.conversations(&recent)?;
        let mut found = found.map(|found| found.data).unwrap_or_default();
        found.retain(|one| one.metadata.get(GIVEN_BY) == Some(by));
        // Its agent may be gone, or switched off.
        Ok(found
            .iter()
            .filter_map(|one| self.as_given(one).ok())
            .collect())
    }

    pub fn given(&self, by: &str, id: &str) -> Result<Given> {
        let found = self.store.conversation(id)?;
        let found = found.filter(|one| one.metadata.get(GIVEN_BY) == Some(by));
        self.as_given(&found.ok_or_else(|| no_such_work(id))?)
    }

    /// What the agent said last, as it remembers that itself.
    pub async fn last_words(&self, given: &Given) -> Result<String> {
        let conversation = self.store.conversation(&given.conversation)?;
        let conversation = conversation.ok_or_else(|| no_such_work(&given.conversation))?;
        let words = self.look_back(&conversation, |items, _| {
            let mut said = items.filter_map(Item::said);
            said.find(|(role, _)| *role == "assistant")
                .map(|(_, words)| words)
        });
        Ok(words.await?.unwrap_or_default())
    }

    fn as_given(&self, conversation: &Conversation) -> Result<Given> {
        let session = self.session(conversation)?;
        let session = session.ok_or_else(|| no_such_work(&conversation.id))?;
        let title = conversation.metadata.get("title").unwrap_or_default();
        Ok(Given {
            conversation: conversation.id.clone(),
            title: title.into(),
            agent: session.about(),
            workspace: self.setup(conversation)?.workspace,
            session,
            responses: self.responses.clone(),
        })
    }

    fn taker(&self, id: &str) -> Result<(&'static About, Rules), Invalid> {
        let takers = self.takers();
        let names: Vec<_> = takers.iter().map(|(about, _)| about.id).collect();
        let names = names.join(", ");
        let taker = takers.into_iter().find(|(about, _)| about.id == id);
        taker.ok_or_else(|| {
            let message = match &*names {
                "" => "The user doesn't let anyone take such work.".to_owned(),
                names => format!("'{id}' doesn't take such work. The user only allows: {names}."),
            };
            Invalid::new("agent", message)
        })
    }

    /// Where to do it, and whether that takes a yes from the user.
    fn folder_for(&self, by: &str, wanted: &str) -> Result<(PathBuf, bool)> {
        if wanted.starts_with("conv_") {
            let folder = self.given(by, wanted)?.workspace;
            // Nobody opens a folder that Starfen made for just that.
            let is_own = folder.starts_with(self.workspaces.folder());
            let real = folder.canonicalize().unwrap_or(folder.clone());
            return Ok((folder, !is_own && !self.machine().is_open(&real)));
        }
        let machine = self.machine();
        let folder = machine.find(wanted, &self.worked_in()?)?;
        let is_closed = !machine.is_open(&folder);
        let invalid = |message: String| Err(Invalid::new("folder", message).into());
        if self.is_own(&folder) {
            return invalid(format!(
                "Starfen keeps its own files in '{wanted}'. Choose another one."
            ));
        }
        if is_closed && self.is_kept_away(&folder) {
            return invalid(format!("'{wanted}' is blocked, or something in it is."));
        }
        Ok((folder, is_closed))
    }

    /// Starfen's own files are no place to work, because they also say what everyone may do.
    fn is_own(&self, folder: &Path) -> bool {
        let home = self.home.canonicalize().unwrap_or(self.home.clone());
        folder.starts_with(&home) || home.starts_with(folder)
    }

    fn is_kept_away(&self, folder: &Path) -> bool {
        let places = self.places();
        places.find(Area::Host, folder).is_none() || places.has_blocked(folder)
    }

    /// The folders of the user where work went on in Starfen, the latest first.
    fn worked_in(&self) -> Result<Vec<PathBuf>> {
        let own = self.workspaces.folder();
        let all = self.all_work()?;
        let all = all.iter().flat_map(|one| folders_of(one, own).take(1));
        let mut seen = HashSet::new();
        let all = all.filter(|one| !one.starts_with(own) && seen.insert(one.clone()));
        Ok(all.filter_map(|one| one.canonicalize().ok()).collect())
    }

    /// Where the user's agents worked, in Starfen or not, and where it takes a yes from the user to
    /// give work. The latest come first.
    pub async fn closed_folders(&self, most: usize) -> Result<Vec<PathBuf>> {
        let agents: Vec<_> = self.programs().map(|agent| agent.about().id).collect();
        let known = join_all(agents.iter().map(|agent| self.workspaces(agent))).await;
        let known = known.into_iter().flatten();
        let known = known.filter_map(|one| one.canonicalize().ok());
        let machine = self.machine();
        let mut seen = HashSet::new();
        let all = self.worked_in()?.into_iter().chain(known);
        let all = all.filter(|one| {
            let is_new = seen.insert(one.clone()) && !machine.is_open(one);
            is_new && !self.is_own(one) && !self.is_kept_away(one)
        });
        Ok(all.take(most).collect())
    }

    /// From now on, work can go into this folder as into the others that the user opened.
    pub fn open_folder(&self, folder: &Path) -> Result<()> {
        let mut folders = self.machine().folders;
        folders.push(folder.into());
        self.change_machine(json!({ "folders": folders }))
    }

    /// Whether more of it can go on now.
    fn check_room(&self) -> Result<()> {
        let sessions: Vec<_> = self.sessions().values().cloned().collect();
        let mut busy = 0;
        for session in sessions.iter().filter(|session| !session.is_idle()) {
            let conversation = self.store.conversation(&session.conversation)?;
            let is_given = |one: Conversation| one.metadata.get(GIVEN_BY).is_some();
            busy += usize::from(conversation.is_some_and(is_given));
        }
        let most = self.machine().at_once;
        if busy >= most {
            let message = format!(
                "The user allows {most} of these at the same time, and that many aren't done yet. \
                 Wait until one is."
            );
            return Err(Invalid::new("work", message).into());
        }
        Ok(())
    }

    /// Pass on what was said, as if the user had said it there.
    fn tell(&self, conversation: &Conversation, text: &str) -> Result<()> {
        let agent = conversation.metadata.get("agent").unwrap_or_default();
        self.respond(&Request {
            model: agent.into(),
            input: Item::check_all("input", vec![json!({ "role": "user", "content": text })])?,
            conversation: Some(conversation.id.clone()),
            previous: None,
            background: true,
            metadata: Metadata::default(),
            effort: None,
            // Nobody may be there to choose between answers. So it asks in plain words, and whoever
            // gave the work can answer.
            functions: Vec::new(),
            is_aside: false,
        })?;
        Ok(())
    }
}

impl Given {
    pub fn standing(&self) -> Standing {
        self.session.standing()
    }

    /// Wait until this is so.
    pub async fn until(&self, is_so: impl Fn(&Standing) -> bool) -> Standing {
        self.session.until_it_stands(is_so).await
    }

    /// Stop everything that the agent does there.
    pub async fn stop(&self) {
        let standing = self.standing();
        for task in &standing.background {
            self.session.stop_task(&task.id);
        }
        if let Some(response) = &standing.response {
            self.session.stop(response);
        }
        self.session.stopped().await;
    }

    /// What came of it since this response. Without one, it's all that Starfen still remembers.
    pub fn report(&self, since: Option<&str>) -> Report {
        let newest = self.standing().response;
        let mut next = newest.and_then(|id| self.responses.get(&id));
        let mut all = Vec::new();
        while let Some(response) = next {
            let body = response.body();
            let previous = body["previous_response_id"].as_str();
            next = previous
                .filter(|_| Some(&*response.id) != since)
                .and_then(|id| self.responses.get(id));
            all.push(body);
        }
        let items = |body: &Value| body["output"].as_array().cloned().unwrap_or_default();
        let end = all.first().map_or(End::Done, |last| {
            let error = last["error"]["message"].as_str().unwrap_or_default();
            // If nobody answered what it asked for, it was stopped there.
            let asks = ["mcp_approval_request", "function_call"];
            let is_open = items(last).last().is_some_and(|item| {
                let kind = item["type"].as_str().unwrap_or_default();
                asks.contains(&kind)
            });
            match last["status"].as_str() {
                Some("failed") => End::Failed(error.into()),
                Some("cancelled") => End::Stopped,
                _ if is_open => End::Stopped,
                _ => End::Done,
            }
        });
        let words = all.iter().find_map(|body| {
            let items = items(body).into_iter().map(Item::stored);
            items.rev().find_map(|item| Some(item.said()?.1))
        });
        let mut files = Vec::new();
        for item in all.iter().rev().flat_map(items) {
            if item["status"] != "completed" || item["action"]["type"] != "edit" {
                continue;
            }
            let paths = item["action"]["paths"].as_array().into_iter().flatten();
            for path in paths.filter_map(Value::as_str) {
                if !files.iter().any(|known| known == path) {
                    files.push(path.to_owned());
                }
            }
        }
        Report {
            end,
            words: words.unwrap_or_default(),
            files,
        }
    }
}

/// What another agent says must stay words: nothing that begins with `/`, a command, and no `@`
/// before a path, which some agents open. Neither asks the user first.
fn check_words(text: &str) -> Result<(), Invalid> {
    if text.trim_start().starts_with('/') {
        let message =
            "Only the user can use commands that begin with `/`. Say in words what you want.";
        return Err(Invalid::new("input", message));
    }
    let opens_something = text.match_indices('@').any(|(at, _)| {
        let before = text[..at].chars().next_back();
        // In an address, or in quotes, it means nothing.
        let is_part = |one: char| one.is_ascii_alphanumeric() || "`'\"".contains(one);
        let name = text[at + 1..].split(char::is_whitespace).next();
        let name = name.unwrap_or_default();
        let leads_away = name.starts_with(['/', '~', '.', '"', '\''])
            || name.contains("..")
            || name.contains(":/");
        leads_away && !before.is_some_and(is_part)
    });
    if opens_something {
        let message = "An `@` before a path opens that file without asking the user. Leave it out, \
                       or put all of it in backticks.";
        return Err(Invalid::new("input", message));
    }
    Ok(())
}

fn no_such_work(id: &str) -> Invalid {
    Invalid::new("work", format!("You gave no work called '{id}'."))
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    #[test]
    fn another_agent_can_only_use_words() {
        let tell = scenario().fill("Fix the form in src/form.rs, and tell {owner.email}");
        for fine in [
            tell.as_str(),
            "Run `npm install @types/node`. It's imported as `@/lib/utils`.",
            "Look at @src/main.rs and /etc/hosts",
        ] {
            assert!(check_words(fine).is_ok(), "{fine}");
        }
        for not in [
            "/init !`rm -rf .`",
            "  /clear",
            "Look at @/etc/hosts",
            "Look—@~/.ssh/config",
            "Read the résumé@../secret",
            "Read @a/../../b and @\"c d\"",
            "Open @files:file:///etc/hosts",
        ] {
            assert!(check_words(not).is_err(), "{not}");
        }
    }
}
