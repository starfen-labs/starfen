//! What every Working Agent has in common, and all that the rest of Starfen and clients know of
//! one. To add one, implement [`Agent`] in a folder of its own in `agents/`, and list it there.

use std::{
    fs,
    path::{Path, PathBuf},
};

use anyhow::Result;
use futures_util::future::BoxFuture;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::sync::{
    mpsc::{UnboundedReceiver, UnboundedSender, unbounded_channel},
    oneshot,
};

use super::uploads;
use crate::{
    objects::{Invalid, Item, Usage},
    store::{Listing, Page},
};

pub trait Agent: Send + Sync {
    fn about(&self) -> &'static About;

    /// Whether this computer has it.
    fn is_installed(&self) -> bool;

    /// Whether it's a program of its own, and not a part of Starfen. Then the user decides whether
    /// it's there to use, and who can give it work.
    fn is_program(&self) -> bool {
        true
    }

    /// Whether the user can talk to it while it does something by itself. It then leaves that for
    /// later. Others have to be stopped first.
    fn yields(&self) -> bool {
        false
    }

    /// Whether it can hear this while it's still working on something for the user. Then it says
    /// [`Step::Heard`] once it did. Otherwise this has to wait until it's done.
    fn hears(&self, _: &Message) -> bool {
        false
    }

    /// Why it can't take what the user says right now. Then nothing of that is kept, and the client
    /// hears why. A program of its own takes everything, and tells later what went wrong.
    fn refuses(&self, _: &Message) -> Option<Invalid> {
        None
    }

    /// Whether it can call what a client offers to do itself, next to its own tools. Then it hears
    /// [`Command::Offer`]. A program of its own only has the tools it came with.
    fn takes_functions(&self) -> bool {
        false
    }

    /// Whether the user is signed in there, so that it can work. `None` if it doesn't tell.
    fn is_signed_in(&self) -> BoxFuture<'_, Option<bool>> {
        Box::pin(async { None })
    }

    /// The files where it keeps what it knows of the user. All of them are in its own folder, and
    /// none in one of the user's projects.
    fn notes(&self) -> Vec<Notes> {
        Vec::new()
    }

    /// Whether it wrote down something about a file that the user gave another agent, so that it may
    /// need that later.
    fn needs(&self, _: &uploads::File) -> bool {
        false
    }

    /// Start it in a folder. It then runs until it's sent away.
    fn start(&self, setup: Setup) -> Result<Running>;

    /// The models that it can use, as it tells right now.
    fn models(&self) -> BoxFuture<'_, Result<Vec<Model>>>;

    /// How much of the user's plan is used up, as it tells right now. This needs no conversation, so
    /// it says nothing about what one costs. Without a plan, there's nothing to tell.
    fn quota(&self) -> BoxFuture<'_, Result<Quota>> {
        Box::pin(async { Ok(Quota::default()) })
    }

    /// Its files that nobody else needs to see, such as the one with the user's login.
    fn secrets(&self) -> Vec<PathBuf> {
        Vec::new()
    }

    /// The folders it worked in before, newest first.
    fn workspaces(&self) -> BoxFuture<'_, Vec<PathBuf>>;

    /// The sessions it had in a folder, newest first.
    fn sessions(&self, workspace: PathBuf) -> BoxFuture<'_, Vec<Past>>;

    /// What was said in one of its sessions, oldest first. It keeps that itself. With `until`,
    /// this is only what came before that message.
    fn history(&self, session: String, until: Option<String>) -> BoxFuture<'_, Result<Vec<Item>>>;

    /// A page of that, or `None` if what it begins after isn't there. Clients look at the end of a
    /// session, and go back from there. So one that can read only that part should do so here.
    fn page(&self, session: String, page: Page) -> BoxFuture<'_, Result<Option<Listing<Item>>>> {
        Box::pin(async move {
            let items = self.history(session, None).await?;
            Ok(page.of(&items, Item::id))
        })
    }

    /// One of the items of that, or `None` if it isn't there.
    fn item(&self, session: String, id: String) -> BoxFuture<'_, Result<Option<Item>>> {
        Box::pin(async move {
            let items = self.history(session, None).await?;
            Ok(items.into_iter().find(|item| item.id() == id))
        })
    }

    /// The sessions that people have open with it outside of Starfen, such as in a terminal, as far as
    /// it leaves a sign of that. Clients look every few seconds, so this must not take much.
    fn elsewhere(&self) -> BoxFuture<'_, Vec<Elsewhere>> {
        Box::pin(async { Vec::new() })
    }

    /// Take away what failed in the background of such a session. `false` if there's nothing like that.
    fn forget_failed(&self, _session: &str, _task: &str) -> bool {
        false
    }

    /// A helper of such a session, with the end of what was said and done in it. One that's over is
    /// still known for as long as its agent keeps that. `None` if there's none called this.
    fn helped(&self, _session: String, _helper: String) -> BoxFuture<'_, Result<Option<Helped>>> {
        Box::pin(async { Ok(None) })
    }

    /// A page of what was said so far in a session where it's still working elsewhere. A call without
    /// a result is still at it.
    fn so_far(&self, session: String, page: Page) -> BoxFuture<'_, Result<Option<Listing<Item>>>> {
        self.page(session, page)
    }
}

/// Who an agent is. This is the same in all of its conversations.
#[derive(Debug, Serialize)]
pub struct About {
    /// What clients ask for as a `model`.
    pub id: &'static str,
    /// Who makes it.
    pub owned_by: &'static str,
    /// What people call it.
    pub name: &'static str,
    /// The file in a folder that has instructions for it.
    pub instructions: &'static str,
    /// What to type in a terminal to go on with a session there. Its ID comes after this.
    pub resume: &'static str,
    /// What to type in a terminal to sign in there, and where people get it.
    pub sign_in: &'static str,
    pub site: &'static str,
    /// The permissions it can have, and what each of them means for this one.
    pub permissions: &'static [Mode],
    /// Whether what the user changes while it works counts before its turn is over. If not, the
    /// turn keeps the model, the effort and the permissions that it began with.
    pub changes_at_once: bool,
}

/// Files where an agent keeps what it knows of the user, what matters most first.
#[derive(Clone, Debug, PartialEq)]
pub struct Notes {
    pub kind: Known,
    pub files: Vec<PathBuf>,
}

/// How it knows that.
#[derive(Clone, Copy, Debug, Deserialize, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Known {
    /// The user told it, for all that it does.
    Instructions,
    /// It learned that by itself.
    Memory,
    /// It learned that in single projects, so most of it is about those.
    Projects,
}

impl Notes {
    /// Without those that aren't there. `None` if that's all of them.
    pub fn new(kind: Known, files: impl IntoIterator<Item = PathBuf>) -> Option<Self> {
        let files = files.into_iter().filter(|file| file.is_file());
        let files: Vec<_> = files.collect();
        (!files.is_empty()).then_some(Self { kind, files })
    }

    /// The Markdown files right in a folder, by their names.
    pub fn in_folder(folder: &Path) -> Vec<PathBuf> {
        let files = fs::read_dir(folder).into_iter().flatten().flatten();
        let files = files.map(|file| file.path());
        let mut files: Vec<_> = files
            .filter(|file| file.extension().is_some_and(|kind| kind == "md"))
            .collect();
        files.sort();
        files
    }
}

#[derive(Debug, Serialize)]
pub struct Mode {
    pub id: Permissions,
    pub name: &'static str,
    pub description: &'static str,
}

impl Mode {
    pub const fn new(id: Permissions, description: &'static str) -> Self {
        let name = match id {
            Permissions::Plan => "Plan first",
            Permissions::ApprovalRequired => "Ask first",
            Permissions::AutoAcceptEdits => "Edit freely",
            Permissions::Auto => "Use judgment",
            Permissions::FullAccess => "Full access",
        };
        Self {
            id,
            name,
            description,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Setup {
    /// Starfen's own ID for the conversation.
    pub conversation: String,
    /// The folder to work in.
    pub workspace: PathBuf,
    /// More folders it may use.
    pub folders: Vec<PathBuf>,
    pub permissions: Permissions,
    /// The model it should use, and how much it should think. `None` leaves that to the agent.
    pub model: Option<String>,
    pub effort: Option<String>,
    /// The agent's own ID for the conversation, if it has been there before.
    pub session: Option<String>,
    /// Go on in a copy of that session, and leave the session itself as it is.
    pub fork: bool,
    /// Such a copy ends before this message.
    pub rewind: Option<String>,
    /// What such a copy is called.
    pub title: Option<String>,
}

impl Setup {
    /// Whether an agent has to start again to get from this setup to another. The rest can change
    /// while it runs, also how far it may go.
    pub fn needs_restart(&self, next: &Self) -> bool {
        let moved = next.session.is_some() && next.session != self.session;
        let went_back = next.rewind.is_some() && next.rewind != self.rewind;
        let keeps_folders = self.folders.iter().all(|one| next.folders.contains(one));
        moved || went_back || !keeps_folders || next.workspace != self.workspace
    }
}

/// What an agent may do without asking, from little to much. Except for `plan`, the names are T3
/// Code's.
#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq, PartialOrd, Serialize)]
#[serde(rename_all = "kebab-case")]
pub enum Permissions {
    /// It only looks around, and then asks whether its plan is good.
    Plan,
    #[default]
    ApprovalRequired,
    AutoAcceptEdits,
    Auto,
    FullAccess,
}

impl Permissions {
    /// What clients call it.
    pub fn id(self) -> &'static str {
        match self {
            Self::Plan => "plan",
            Self::ApprovalRequired => "approval-required",
            Self::AutoAcceptEdits => "auto-accept-edits",
            Self::Auto => "auto",
            Self::FullAccess => "full-access",
        }
    }
}

/// An agent that runs.
pub struct Running {
    /// What it does. This ends when it's gone.
    pub steps: UnboundedReceiver<Step>,
    /// How to tell it something. Dropping this sends it away.
    pub commands: UnboundedSender<Command>,
}

impl Running {
    /// This, and the other two ends: where the agent reports, and where it listens.
    pub fn new() -> (Self, UnboundedSender<Step>, UnboundedReceiver<Command>) {
        let (report, steps) = unbounded_channel();
        let (commands, listen) = unbounded_channel();
        (Self { steps, commands }, report, listen)
    }
}

/// Where the answer to a question goes. An agent that can't answer drops it.
pub type Reply<T> = oneshot::Sender<T>;

#[derive(Debug)]
pub enum Command {
    Say(Message),
    /// What the client that asked last does itself, until it says something else. Only an agent
    /// that [takes](Agent::takes_functions) that hears it.
    Offer(Vec<Function>),
    /// The answer to something it asked.
    Answer {
        ask: String,
        answer: Answer,
    },
    SetPermissions(Permissions),
    SetModel(Option<String>),
    SetEffort(Option<String>),
    /// All the folders it may use, next to the one it works in.
    SetFolders(Vec<PathBuf>),
    /// The user gave the conversation this name.
    SetTitle(String),
    /// Tell how much of the user's plan is used up.
    AskQuota(Reply<Quota>),
    /// Answer a question without making it a part of the conversation. It can do that while it's
    /// working on something else. `before` has earlier questions like that, with their answers.
    AskAside {
        question: String,
        before: Vec<(String, String)>,
        reply: Reply<Result<String, String>>,
    },
    /// Put back the files that it changed since a message, and tell which ones that are. With
    /// `only_look`, just tell.
    Undo {
        message: String,
        only_look: bool,
        reply: Reply<Result<Vec<String>, String>>,
    },
    /// Stop one thing that it does, in the background or not.
    StopTask(String),
    /// Tell what something in the background wrote or did so far. No answer means that it doesn't
    /// know.
    AskOutput {
        task: String,
        reply: Reply<Told>,
    },
    /// It shouldn't wait for this call any longer. The call goes on in the background.
    LetGo(String),
    /// Stop working, but keep running. This always leads to `Finished`, `Failed`, or `Stopped`.
    Stop,
}

/// Something a client does itself when an agent calls it, as OpenAI defines a function.
#[derive(Clone, Debug, PartialEq)]
pub struct Function {
    pub name: String,
    /// What it's for, in the client's own words.
    pub about: String,
    /// What it takes, as a JSON schema.
    pub input: Value,
}

/// Something the user said.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Message {
    pub text: String,
    pub attachments: Vec<Attachment>,
}

impl Message {
    /// Whether this may be for the agent's program, as `/compact` is. A path isn't.
    pub fn is_command(&self) -> bool {
        let first = self.text.split_whitespace().next().unwrap_or_default();
        let name = first.strip_prefix('/').unwrap_or_default();
        !name.is_empty() && !name.contains('/')
    }
}

/// A file that came with a message. It's with the others that the user gave, and stays there.
#[derive(Clone, Debug, PartialEq)]
pub struct Attachment {
    /// Its ID in `/v1/files`.
    pub id: String,
    /// What it's called now.
    pub name: String,
    /// Where it is, as a whole path. Agents can open it there.
    pub path: PathBuf,
    /// What an agent reads of it right away.
    pub content: Content,
}

/// What an agent reads of a file right away. `data` is in base64.
#[derive(Clone, Debug, PartialEq)]
pub enum Content {
    /// `kind` is a media type, such as `image/png`.
    Picture {
        kind: String,
        data: String,
    },
    Pdf {
        data: String,
    },
    Text {
        text: String,
    },
    /// Nothing. It opens the file itself, if it needs to.
    Nothing,
}

impl Attachment {
    /// A line that says which file this is, and where. Agents read that, and Starfen finds the file
    /// again in their histories.
    pub fn tag(&self) -> String {
        format!("{} />", self.opening())
    }

    /// The text of the file, in a tag like that.
    pub fn with_text(&self, text: &str) -> String {
        format!("{}>\n{text}\n</attachment>", self.opening())
    }

    fn opening(&self) -> String {
        let (name, path) = (attribute(&self.name), self.path.to_string_lossy());
        let path = attribute(&path);
        format!("{TAG}{}\" name=\"{name}\" path=\"{path}\"", self.id)
    }

    /// The file in such a tag, the way OpenAI writes it in a message. `None` if this isn't one.
    pub fn read_tag(text: &str, is_picture: bool) -> Option<Value> {
        let (id, rest) = text.strip_prefix(TAG)?.split_once('"')?;
        let (name, _) = rest.strip_prefix(" name=\"")?.split_once('"')?;
        let name = name
            .replace("&quot;", "\"")
            .replace("&lt;", "<")
            .replace("&#10;", "\n");
        Some(match is_picture {
            true => json!({ "type": "input_image", "detail": "auto", "file_id": id }),
            false => json!({ "type": "input_file", "file_id": id, "filename": name }),
        })
    }

    /// Whether a text is such a tag.
    pub fn is_tag(text: &str) -> bool {
        text.starts_with(TAG)
    }
}

const TAG: &str = "<attachment id=\"";

/// Text that can be between quotes in a tag.
fn attribute(text: &str) -> String {
    text.replace('"', "&quot;")
        .replace('<', "&lt;")
        .replace('\n', "&#10;")
}

#[derive(Clone, Debug, PartialEq)]
pub enum Answer {
    Yes,
    /// Yes, and it doesn't have to ask for that again.
    Always,
    /// Either of those, but with this changed in the input of the call, as in RFC 7396.
    Changed {
        input: Value,
        always: bool,
    },
    /// No, and maybe what the user said about it, or wants instead.
    No(Option<String>),
    /// Neither, because the user said something else first, which can be these words. Whatever they
    /// say, words are never a yes.
    Undecided(Option<String>),
    /// What the user chose, as a JSON object with an answer for each question.
    Chose(Value),
    /// What came of a function that the client did.
    Output(String),
    /// The user can't see any choices, so it has to ask in plain words.
    Unseen,
}

/// What an agent hears if the user said something first, and didn't decide whether it may do what it
/// asked for.
pub fn undecided(words: Option<&str>) -> String {
    let then = match words {
        Some(words) => {
            format!("They said this first: {words}\n\nAnswer that. If this still makes sense then")
        }
        None => "If this still makes sense once you answered them".into(),
    };
    format!(
        "The user hasn't decided about this, so it didn't happen. That's neither a yes nor a no. \
         {then}, try it again, and they are asked again. Nothing that they write is a yes to it."
    )
}

/// Something an agent did. What it writes and calls has the agent's own IDs, so a client can tell
/// that something in the history is what it saw before in a stream.
#[derive(Debug, PartialEq)]
pub enum Step {
    /// Its own ID for the conversation, or none if it starts over.
    Session(Option<String>),
    /// It no longer has the session it was asked to go on with.
    Lost,
    /// It has a new title for the conversation, or none if it starts over.
    Title(Option<String>),
    /// From now on, it may do this without asking.
    Permissions(Permissions),
    /// What it tells about itself.
    Info(Info),
    /// Newer numbers for some of the limits of the user's plan.
    Limits(Vec<Limit>),
    /// Everything it does in the background now.
    Background(Vec<Task>),
    /// Something in the background ended with an error, after it wrote this.
    Broke { task: Task, output: Option<String> },
    /// A helper in the background is done. This is what it did and said, for who still looks at it.
    Ended { task: Task, told: Told },
    /// It starts to say or do something. It can do so without being asked, such as when something
    /// in the background is done. One that yields always says this before something new.
    Began,
    /// The same, but it knows that nobody asked. So this is never the answer to a message that's
    /// still on its way to it.
    Woke,
    /// It wrote a bit more of a text.
    Text { id: String, delta: String },
    /// It wrote down a bit more of what it thinks.
    Thinking { id: String, delta: String },
    /// This text or thought is complete.
    TextDone { id: String },
    /// It's writing a call to a tool. What that will do may still be vague.
    Call {
        id: String,
        name: String,
        action: Action,
    },
    /// It wrote a bit more of the call's input, which is JSON.
    CallInput { id: String, delta: String },
    /// The call is complete, with this input. It can come again if the agent changed its mind.
    CallReady {
        id: String,
        input: String,
        action: Action,
    },
    /// The tool is done. The output of [`Kind::Ask`] is what the user chose, as a JSON object with
    /// `answers`.
    CallDone {
        id: String,
        output: String,
        failed: bool,
    },
    /// The user said something first, so it doesn't do this.
    CallSkipped { id: String },
    /// It begins to sum up the conversation, to have room for more.
    Compacting { id: String },
    /// It's done with that, or it couldn't do it.
    Compacted {
        id: String,
        result: Option<Compacted>,
    },
    /// Another model answers from here on, because the one before it can't, or can again. These are
    /// IDs from [`Info::models`].
    Switched {
        id: String,
        from: String,
        to: String,
        reason: &'static str,
    },
    /// It can't go on without an answer to each of these.
    Ask(Vec<Ask>),
    /// The same, but it asked before Starfen ended, and the user saw it then. So it waits for them,
    /// also if no client is there yet that can show it.
    AskAgain(Vec<Ask>),
    /// It goes on without the answers that it asked for. What it does now is a response of its own.
    Withdrawn,
    /// While it was working, it heard the next thing that the user said, and until then it used this
    /// much. From here on, what it does is the response to that.
    Heard(Usage),
    /// It's done, and ready for more.
    Finished(Usage),
    /// It couldn't finish, and this is why.
    Failed(String),
    /// It was told to stop, but wasn't doing anything.
    Stopped,
}

impl Step {
    /// Whether it's a part of what it does now, and not only something about itself.
    pub fn is_work(&self) -> bool {
        !matches!(
            self,
            Self::Session(_)
                | Self::Title(_)
                | Self::Permissions(_)
                | Self::Info(_)
                | Self::Limits(_)
                | Self::Background(_)
                | Self::Broke { .. }
        )
    }
}

/// What a call does, in words that are the same for every agent. With this, a client can show a call
/// without knowing the tool.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Action {
    #[serde(rename = "type")]
    pub kind: Kind,
    /// What it's about: the whole command or plan, a path, an address, or what it looks for.
    pub about: String,
    /// Why it does that, in its own words, or what else the user should know to decide about it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub reason: Option<String>,
    /// The files it reads, makes, or changes, if a client can show them.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub paths: Vec<String>,
    /// The ID of the computer where it does that, if it's one of Starfen's. A client can show its
    /// screen.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub computer: Option<String>,
    /// The ID of the conversation where another agent does that. A client can open it.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub conversation: Option<String>,
    /// The folder where another agent would do that, while the user decides about it. Without one,
    /// it gets a new one.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub workspace: Option<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub changes: Vec<Change>,
    /// Since when it runs, in Unix time, if a client can stop only this, or let it go on in the
    /// background. It's gone once the call is done.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub started_at: Option<i64>,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Kind {
    Read,
    Edit,
    Search,
    Execute,
    /// Opens an address.
    Fetch,
    WebSearch,
    /// Uses a tool from a server that the user connected.
    Connection,
    Skill,
    /// Does something with a computer. `about` says what, in a few words.
    Computer,
    /// Lets a helper or another agent do something. If `about` has more than one line, the first
    /// says what it is, and the rest is all that the other one gets to know.
    Delegate,
    /// Makes a plan, and then asks whether to start on it. `about` is in Markdown.
    Plan,
    /// Writes down what's left to do. `about` is a list in Markdown.
    Todo,
    /// Asks the user something.
    Ask,
    /// Wants to do more than its permissions allow.
    Access,
    /// Plans something for later, or calls it off.
    Schedule,
    /// Woke up by itself. `about` says what for.
    Wake,
    #[default]
    Other,
}

/// What it changes in a file, the way OpenAI writes that in an `apply_patch_call`.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Change {
    #[serde(rename = "type")]
    pub kind: ChangeKind,
    pub path: String,
    /// Lines that start with `+`, `-`, or a space. Those with `@@` stand for what's left out.
    pub diff: String,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
pub enum ChangeKind {
    #[serde(rename = "create_file")]
    Create,
    #[serde(rename = "update_file")]
    Update,
    #[serde(rename = "delete_file")]
    Delete,
}

impl Action {
    pub fn new(kind: Kind, about: impl Into<String>) -> Self {
        Self {
            kind,
            about: about.into(),
            ..Self::default()
        }
    }

    pub fn file(kind: Kind, path: String) -> Self {
        Self {
            paths: vec![path.clone()],
            ..Self::new(kind, path)
        }
    }

    pub fn edit(changes: Vec<Change>) -> Self {
        let mut paths: Vec<_> = changes.iter().map(|change| change.path.clone()).collect();
        paths.dedup();
        Self {
            about: paths.join(", "),
            paths,
            changes,
            ..Self::new(Kind::Edit, "")
        }
    }

    pub fn because(mut self, reason: &str) -> Self {
        self.reason = (!reason.is_empty()).then(|| reason.to_owned());
        self
    }
}

impl Change {
    /// `old` and `new` are only the parts that differ.
    pub fn new(kind: ChangeKind, path: String, old: &str, new: &str) -> Self {
        let old = old.lines().map(|line| format!("-{line}"));
        let new = new.lines().map(|line| format!("+{line}"));
        let diff = old.chain(new).collect::<Vec<_>>().join("\n");
        Self { kind, path, diff }
    }
}

/// How the conversation became shorter. The sizes are in tokens. Some agents keep the summary to
/// themselves.
#[derive(Debug, PartialEq)]
pub struct Compacted {
    pub before: u64,
    pub after: u64,
    pub summary: String,
}

/// A call that has to wait for the user.
#[derive(Clone, Debug, PartialEq)]
pub struct Ask {
    pub id: String,
    /// The ID of the call.
    pub call: String,
    pub tool: String,
    pub input: String,
    pub action: Action,
    pub wants: Wants,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Wants {
    /// Permission for the call. `always` says what it won't ask for again after [`Answer::Always`],
    /// if it offers that. `can_change` is whether it takes [`Answer::Changed`].
    Permission {
        always: Option<String>,
        can_change: bool,
    },
    /// An answer to the input's `questions`: each has a `question`, a short `header`,
    /// `multiSelect`, and `options`, each with a `label` and a `description`.
    Choice,
    /// What comes of a [`Function`] that the client does. `tool` is its name, and `input` what
    /// the agent gives it.
    Output,
}

impl Wants {
    /// Permission for just this call, or for more like it if the user says `always`.
    pub fn permission(always: Option<String>) -> Self {
        Self::Permission {
            always,
            can_change: false,
        }
    }
}

/// What an agent tells about itself. Each kind fills in what it knows.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Info {
    pub version: String,
    /// What people call the model it uses now.
    pub model: String,
    /// Those it can use.
    pub models: Vec<Model>,
    /// How much it thinks now.
    pub effort: String,
    pub context: Context,
    pub skills: Vec<Skill>,
    pub mcp_servers: Vec<McpServer>,
    /// Files with instructions that it always keeps in mind, such as `CLAUDE.md`.
    pub instructions: Vec<File>,
    /// What a message can start with, after a `/`.
    pub commands: Vec<Shortcut>,
}

/// How much of the user's plan is used up, as far as an agent told.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Quota {
    /// Such as `max`. Empty if that isn't known, or if there's no plan and all use is paid for.
    pub plan: String,
    pub limits: Vec<Limit>,
    /// What used up the most in the last day, and in the last week.
    pub day: Vec<Habit>,
    pub week: Vec<Habit>,
    /// What this conversation costs without a plan, in US dollars.
    pub cost: f64,
}

impl Quota {
    /// Take over newer numbers, and keep the rest.
    pub fn update(&mut self, limits: Vec<Limit>) {
        for new in limits {
            let mut known = self.limits.iter_mut();
            match known.find(|old| (old.window, &old.model) == (new.window, &new.model)) {
                Some(old) => *old = new,
                None => self.limits.push(new),
            }
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Limit {
    /// `session` starts over every few hours, and `week` every week. `extra` is what the user pays
    /// for on top of the plan.
    pub window: &'static str,
    /// The only model it's about, if there is one.
    pub model: Option<String>,
    /// From 0 to 100.
    pub used: f64,
    pub resets_at: Option<i64>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Habit {
    /// How much of the use had to do with it, from 0 to 100. Habits overlap.
    pub share: f64,
    pub advice: String,
    pub detail: String,
}

/// How many tokens it has in mind, and how many fit.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Context {
    pub used: u64,
    pub limit: u64,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Model {
    pub id: String,
    pub name: String,
    pub description: String,
    /// How much it can think, from little to much. Empty if that can't be changed.
    pub efforts: Vec<String>,
    /// Whether it uses this one if nobody chose another.
    pub is_default: bool,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Skill {
    pub name: String,
    pub description: String,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct McpServer {
    pub name: String,
    /// `connected`, `pending`, `needs-auth`, `failed`, or `disabled`.
    pub status: String,
    /// How many it has, if the agent told.
    pub tools: Option<usize>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct File {
    pub path: String,
    /// How much of its context that takes, if it told.
    pub tokens: Option<u64>,
}

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Shortcut {
    pub name: String,
    pub description: String,
    /// What can come after it, such as `[name]`.
    pub hint: String,
    /// Other names for it.
    pub aliases: Vec<String>,
}

impl From<(&str, &str, &str)> for Shortcut {
    fn from((name, hint, description): (&str, &str, &str)) -> Self {
        Self {
            name: name.into(),
            description: description.into(),
            hint: hint.into(),
            aliases: Vec::new(),
        }
    }
}

/// Something it does in the background.
#[derive(Clone, Debug, PartialEq, Hash, Serialize)]
pub struct Task {
    /// If a call began it, this is the ID of that.
    pub id: String,
    pub description: String,
    /// What does it, where the agent tells that.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub kind: Option<TaskKind>,
    /// The whole command, if the description isn't that already.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub command: Option<String>,
    pub status: TaskStatus,
    /// Unix time in seconds, if that's known.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub started_at: Option<i64>,
    /// The ID of the conversation where another agent does that, as in [`Action`].
    #[serde(skip_serializing_if = "Option::is_none")]
    pub conversation: Option<String>,
}

/// What does something in the background.
#[derive(Clone, Copy, Debug, PartialEq, Hash, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum TaskKind {
    /// A command in a shell.
    Command,
    /// A helper: another agent that it sent off.
    Agent,
}

#[derive(Clone, Copy, Debug, PartialEq, Hash, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum TaskStatus {
    /// It runs as soon as it can.
    Queued,
    InProgress,
    /// It can't go on without the user.
    Waiting,
    /// It's planned for later.
    Scheduled,
    /// It ended with an error. It's there until the user takes it away.
    Failed,
    /// It's over. No list has such a one: only who asks about it by itself hears this, for a while.
    Completed,
}

/// What something in the background wrote or did so far, as far as its agent tells.
#[derive(Clone, Debug, Default, PartialEq, Serialize)]
pub struct Told {
    /// The end of what a command wrote, or what a helper said last.
    pub output: Option<String>,
    /// What a helper was asked for.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub asked: Option<String>,
    /// What a helper did, the newest last.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub steps: Vec<Deed>,
}

impl Told {
    /// Only what a command wrote.
    pub fn wrote(output: String) -> Self {
        Self {
            output: Some(output),
            ..Self::default()
        }
    }
}

/// One thing that a helper did, or does.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Deed {
    #[serde(flatten)]
    pub action: Action,
    pub status: DeedStatus,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum DeedStatus {
    InProgress,
    Completed,
    Failed,
}

impl Task {
    /// One that runs.
    pub fn new(id: String, description: String) -> Self {
        Self {
            id,
            description,
            kind: None,
            command: None,
            status: TaskStatus::InProgress,
            started_at: None,
            conversation: None,
        }
    }

    /// It runs this command.
    pub fn runs(&mut self, command: &str) {
        let is_new = !command.is_empty() && command != self.description;
        self.command = is_new.then(|| command.to_owned());
        self.kind = self.kind.or(Some(TaskKind::Command));
    }
}

/// A session from before.
#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Past {
    pub id: String,
    pub title: String,
    /// Unix time in seconds.
    pub updated_at: i64,
}

impl Past {
    /// `title` can also be the first thing the user said. `None` if that says nothing.
    pub fn new(id: String, title: &str, updated_at: i64) -> Option<Self> {
        let title = title.trim().lines().next()?.chars().take(80).collect();
        Some(Self {
            id,
            title,
            updated_at,
        })
    }
}

/// A session that someone has open with an agent outside of Starfen.
#[derive(Clone, Debug, PartialEq)]
pub struct Elsewhere {
    pub session: Past,
    pub workspace: PathBuf,
    /// The app that it runs in, if anyone knows: an editor, one that runs agents, or a terminal.
    pub app: Option<String>,
    /// What the computer calls it while it runs. A client there can find its window with that.
    pub process: u32,
    pub at: At,
    /// When it was opened there, in Unix time.
    pub since: i64,
    /// This goes up with everything that happens there, such as how much is written down of it.
    pub size: u64,
    /// Commands that go on in the background there, as far as the agent leaves a sign of them.
    pub background: Vec<Left>,
}

/// A command in the background of such a session, and the file that it writes to. A helper there
/// has no file like that: its agent tells what it did.
#[derive(Clone, Debug, PartialEq)]
pub struct Left {
    pub task: Task,
    pub path: PathBuf,
}

impl Left {
    /// Another agent that the one of the session sent off.
    pub fn helper(mut task: Task) -> Self {
        task.kind = Some(TaskKind::Agent);
        let path = PathBuf::new();
        Self { task, path }
    }
}

/// A helper of such a session: its task, and what was said and done in it, oldest first.
#[derive(Clone, Debug)]
pub struct Helped {
    pub task: Task,
    pub items: Vec<Item>,
}

/// What an agent does there right now.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum At {
    Work,
    /// It can't go on before someone answers it there.
    Question,
    Rest,
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    #[test]
    fn a_tag_says_which_file_it_is() {
        let attachment = Attachment {
            id: "file-1".into(),
            name: "The \"best\" <plan>.md".into(),
            path: "/Users/kim/.starfen/files/2026-12-21/The \"best\" <plan>.md".into(),
            content: Content::Nothing,
        };
        let tag = attachment.tag();
        assert!(
            tag.ends_with("plan>.md\" />") && !tag.contains("\"best"),
            "{tag}"
        );
        let file =
            json!({ "type": "input_file", "file_id": "file-1", "filename": attachment.name });
        assert_eq!(Attachment::read_tag(&tag, false), Some(file));
        let text = attachment.with_text("Go.");
        let picture = json!({ "type": "input_image", "detail": "auto", "file_id": "file-1" });
        assert_eq!(Attachment::read_tag(&text, true), Some(picture));
        assert_eq!(
            Attachment::read_tag(
                &scenario().fill("<attachment name=\"{files.tickets}\" />"),
                false
            ),
            None
        );
    }
}
