//! What a model is asked, and what it answers, the same for all of them. Only a [`Format`] knows how
//! that's written. Each has a file of its own in this folder, and nobody outside knows any of them.

use reqwest::StatusCode;
use serde_json::Value;

use super::{Model, Trouble};
use crate::objects::Usage;

/// A way to talk to models over HTTP. To add one, implement this in a file of its own, and say in
/// [`speaks`](super::Providers::speaks) who talks like that.
pub trait Format: Send + Sync {
    /// What goes with every request, besides the key.
    fn headers(&self) -> &'static [(&'static str, &'static str)] {
        &[]
    }

    /// Where the list of models is, after the address of the place.
    fn list(&self) -> &'static str {
        "/models"
    }

    /// Write down what a model is asked.
    fn write(&self, request: &Request) -> Post;

    /// Take out what not everyone understands, in case that's why it was refused. `false` if there's
    /// nothing like that in it.
    fn simplify(&self, _: &mut Post) -> bool {
        false
    }

    /// Read the answer to this, from its first event to the last.
    fn reader(&self, post: &Post) -> Reader;

    /// What's wrong if it says no.
    fn refused(&self, status: StatusCode, body: &Value) -> Trouble;

    /// The models on its list, the best one first. `None` if this isn't a list.
    fn models(&self, list: &Value) -> Option<Vec<Model>>;

    /// For how many seconds it surely still knows what it read.
    fn remembers(&self) -> i64;
}

/// Turns each event of an answer into what it means here. `None` if nobody needs to know.
pub type Reader = Box<dyn FnMut(Value) -> Result<Option<Event>, Trouble> + Send>;

/// What a model is asked.
pub struct Request<'a> {
    pub conversation: &'a str,
    pub model: &'a str,
    /// How much it should think.
    pub effort: Option<&'a str>,
    /// What comes before everything else.
    pub head: &'a str,
    /// What a model may know: `message` (role `developer` if from Starfen), `function_call` (scope
    /// as `namespace`), its `function_call_output` (maybe with `pictures`), and `reasoning`.
    pub items: Vec<Value>,
    pub tools: Vec<Group>,
}

/// The tools of a scope.
pub struct Group {
    pub scope: String,
    /// What a model should know about all of them.
    pub guide: String,
    pub tools: Vec<Tool>,
}

pub struct Tool {
    pub name: String,
    pub about: String,
    /// A JSON schema.
    pub input: Value,
}

/// A request that's ready to go out.
pub struct Post {
    /// What comes after the address of the place.
    pub path: &'static str,
    pub headers: Vec<(&'static str, String)>,
    pub body: Value,
}

/// What a model does while it answers. `index` is the place in its answer.
pub enum Event {
    /// It begins to write something.
    Begins {
        index: u64,
        item: Value,
    },
    Text {
        index: u64,
        delta: String,
    },
    Thought {
        index: u64,
        delta: String,
    },
    Input {
        index: u64,
        delta: String,
    },
    /// A complete item, as in a [`Request`]. A `reasoning`'s `summary` is for people, and what's
    /// `sealed` goes back unchanged to the model that wrote it, while that's mid-task.
    Done {
        index: u64,
        item: Value,
    },
    End(Usage),
}

/// The head for a place without groups. What a model should know about each of them comes last in it.
pub fn head_with_guides(request: &Request) -> String {
    let guides = request.tools.iter().map(|group| {
        let guide = group.guide.replace('\n', "\n  ");
        format!("- `{}`: {guide}", join(&group.scope, "*"))
    });
    let guides: Vec<_> = guides.collect();
    match guides.is_empty() {
        true => request.head.into(),
        false => format!("{}\n\n# Your tools\n\n{}", request.head, guides.join("\n")),
    }
}

/// What a tool is called where there are no groups.
pub fn join(scope: &str, tool: &str) -> String {
    match scope {
        "" => tool.into(),
        _ => format!("{scope}__{tool}"),
    }
}

/// The scope and the tool that such a name is for.
pub fn split(name: &str) -> (&str, &str) {
    name.split_once("__").unwrap_or(("", name))
}
