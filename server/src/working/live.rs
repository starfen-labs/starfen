//! A response while it's being made, and for an hour after. It's only kept in memory, for clients
//! that lost their connection.

use std::{
    collections::HashMap,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::{Duration, Instant},
};

use serde_json::Value;
use tokio::sync::watch;

use crate::objects::Event;

const KEEP: Duration = Duration::from_secs(60 * 60);

pub struct Live {
    pub id: String,
    pub conversation: String,
    state: Mutex<State>,
    /// Changes whenever `state` does.
    changed: watch::Sender<()>,
}

#[derive(Default)]
struct State {
    /// The whole response, as the API returns it.
    body: Value,
    /// Each event is at the place that its number says.
    events: Vec<Event>,
    ended: Option<Instant>,
}

impl Live {
    pub fn new(id: &str, conversation: &str) -> Arc<Self> {
        Arc::new(Self {
            id: id.into(),
            conversation: conversation.into(),
            state: Mutex::default(),
            changed: watch::Sender::new(()),
        })
    }

    /// `body` is the response as it is now, if that changed.
    pub fn add(&self, mut events: Vec<Event>, body: Option<Value>, has_ended: bool) {
        let mut state = self.lock();
        state.events.append(&mut events);
        if let Some(body) = body {
            state.body = body;
        }
        if has_ended {
            state.ended = Some(Instant::now());
        }
        drop(state);
        self.changed.send_replace(());
    }

    pub fn body(&self) -> Value {
        self.lock().body.clone()
    }

    pub fn has_ended(&self) -> bool {
        self.lock().ended.is_some()
    }

    /// Wait until it has ended.
    pub async fn ended(&self) {
        let mut changed = self.changed.subscribe();
        while !self.has_ended() {
            let _ = changed.changed().await;
        }
    }

    /// Read what happens after the event with this number, until the end.
    pub fn follow(self: Arc<Self>, after: Option<u64>) -> Follower {
        let next = after.map_or(0, |number| number.saturating_add(1));
        Follower {
            changed: self.changed.subscribe(),
            next: usize::try_from(next).unwrap_or(usize::MAX),
            live: self,
        }
    }

    fn lock(&self) -> MutexGuard<'_, State> {
        self.state.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

pub struct Follower {
    live: Arc<Live>,
    /// The number of the event to read next.
    next: usize,
    changed: watch::Receiver<()>,
}

impl Follower {
    /// Wait for the next event. `None` after the last one.
    pub async fn next(&mut self) -> Option<Event> {
        loop {
            // Do this before reading, or a change in between would be missed.
            self.changed.mark_unchanged();
            {
                let state = self.live.lock();
                if let Some(event) = state.events.get(self.next) {
                    self.next += 1;
                    return Some(event.clone());
                }
                if state.ended.is_some() {
                    return None;
                }
            }
            let _ = self.changed.changed().await;
        }
    }
}

/// The responses of the last hour, by ID.
#[derive(Clone, Default)]
pub struct Responses(Arc<Mutex<HashMap<String, Arc<Live>>>>);

impl Responses {
    /// Also forgets the old ones.
    pub fn add(&self, live: Arc<Live>) {
        let mut responses = self.lock();
        let is_old = |ended: Instant| ended.elapsed() > KEEP;
        responses.retain(|_, live| !live.lock().ended.is_some_and(is_old));
        responses.insert(live.id.clone(), live);
    }

    pub fn get(&self, id: &str) -> Option<Arc<Live>> {
        self.lock().get(id).cloned()
    }

    pub fn remove(&self, id: &str) {
        self.lock().remove(id);
    }

    fn lock(&self) -> MutexGuard<'_, HashMap<String, Arc<Live>>> {
        self.0.lock().unwrap_or_else(PoisonError::into_inner)
    }
}
