//! What the agent asked the user, for as long as they haven't answered. It's kept in the
//! conversation, so that it asks again if Starfen ends before that, such as with their app.

use anyhow::Result;
use serde::{Deserialize, Serialize};
use serde_json::json;

use super::{Personal, clock::Due, turn::Why};
use crate::{
    objects::{Item, new_id},
    working::agent::{Ask, Message, Wants},
};

/// Our own kind of item. No model ever reads it, and no client.
const KIND: &str = "starfen:question";

/// It's among this many of the last items. Only news can come after it.
const RECENT: u32 = 100;

#[derive(Debug, Deserialize, Serialize)]
pub struct Question {
    pub id: String,
    #[serde(rename = "type")]
    kind: String,
    /// The ID of the call that waits for the answer.
    pub call: String,
    /// Only for permissions: what the user should know, the folder where another agent would do it,
    /// and what it won't ask for again.
    pub reason: Option<String>,
    #[serde(default)]
    pub workspace: Option<String>,
    pub always: Option<String>,
    /// Why it was awake.
    is_alone: bool,
    due: Option<Due>,
}

impl Question {
    /// `None` if nobody can answer it later. Its computer is off by then, and what a client does
    /// itself goes with that client.
    pub fn of(ask: &Ask, why: &Why) -> Option<Self> {
        let always = match &ask.wants {
            Wants::Permission { always, .. } => always.clone(),
            Wants::Choice if ask.action.computer.is_none() => None,
            Wants::Choice | Wants::Output => return None,
        };
        let due = match why {
            Why::Due(due) => Some(due.clone()),
            _ => None,
        };
        Some(Self {
            id: new_id("item"),
            kind: KIND.into(),
            call: ask.call.clone(),
            reason: ask.action.reason.clone(),
            workspace: ask.action.workspace.clone(),
            always,
            is_alone: why.is_alone(),
            due,
        })
    }

    pub fn item(&self) -> Item {
        Item::stored(json!(self))
    }

    /// What the turn is about that goes on with it.
    pub fn why(&self) -> Why {
        match &self.due {
            Some(due) => Why::Due(due.clone()),
            None if self.is_alone => Why::News { alone: true },
            None => Why::Said(Message::default()),
        }
    }
}

impl Personal {
    /// What the user hadn't answered in a conversation when Starfen ended.
    pub fn open_question(&self, conversation: &str) -> Result<Option<Question>> {
        let recent = self.store.naming(conversation, KIND, RECENT)?;
        let last = recent.into_iter().rfind(|item| item.kind() == KIND);
        let last = last.map(|item| serde_json::from_value(item.into_body()));
        Ok(last.transpose()?)
    }
}
