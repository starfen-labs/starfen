//! A response while it's being made, and for an hour after, or for as long as the user has to answer
//! it. It's only kept in memory, for clients that lost their connection.

use std::{
    collections::HashMap,
    io::{Read, Write},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::{Duration, Instant},
};

use flate2::{Compression, read::DeflateDecoder, write::DeflateEncoder};
use serde_json::{Value, json};
use tokio::{sync::watch, task::spawn_blocking};

use crate::objects::Event;

const KEEP: Duration = Duration::from_secs(60 * 60);

/// How long after its end it may still be read by those who followed it all along.
const SOON: Duration = Duration::from_secs(60);

/// How many events are put away together.
const PACK: usize = 512;

pub struct Live {
    pub id: String,
    pub conversation: String,
    state: Mutex<State>,
    /// Changes whenever `state` does.
    changed: watch::Sender<()>,
}

#[derive(Default)]
struct State {
    /// The response as the API returns it, but for its output.
    head: Value,
    output: Vec<Value>,
    events: Events,
    ended: Option<Instant>,
}

/// All events, each at the place that its number says. There's one for every word, so an agent makes
/// tens of thousands in an hour. The old ones are only for clients that come back, so they're packed.
#[derive(Default)]
struct Events {
    old: Vec<Pack>,
    new: Vec<Event>,
}

/// [`PACK`] events, or fewer at the end. One is much like the next, so they get very small.
#[derive(Clone)]
struct Pack(Arc<[u8]>);

impl State {
    /// The next events to pack, and which pack they make. Whoever follows is hardly ever far behind,
    /// so the last ones stay as they are until it's over for good.
    fn old(&self) -> Option<(usize, Vec<Event>)> {
        let Events { old, new } = &self.events;
        let is_over = self.ended.is_some_and(|ended| ended.elapsed() > SOON);
        let count = match new.len() {
            count if is_over => count.min(PACK),
            count if count >= 2 * PACK => PACK,
            _ => 0,
        };
        (count > 0).then(|| (old.len(), new[..count].to_vec()))
    }
}

impl Pack {
    fn new(events: &[Event]) -> Self {
        let mut packed = DeflateEncoder::new(Vec::new(), Compression::fast());
        for event in events {
            writeln!(packed, "{}", event.data).expect("there's always room");
        }
        Self(packed.finish().expect("there's always room").into())
    }

    fn open(&self) -> Vec<Event> {
        let mut lines = String::new();
        let read = DeflateDecoder::new(&self.0[..]).read_to_string(&mut lines);
        read.expect("it's as it was packed");
        let events = lines.lines().map(|line| Event { data: line.into() });
        events.collect()
    }
}

/// What is new in a response.
pub struct News {
    pub head: Value,
    /// Each item that is new or different, with its place in the output.
    pub items: Vec<(usize, Value)>,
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

    pub fn add(&self, mut events: Vec<Event>, news: Option<News>, has_ended: bool) {
        let mut state = self.lock();
        state.events.new.append(&mut events);
        if let Some(News { head, items }) = news {
            state.head = head;
            for (index, item) in items {
                match state.output.get_mut(index) {
                    Some(old) => *old = item,
                    None => state.output.push(item),
                }
            }
        }
        if has_ended {
            state.ended = Some(Instant::now());
        }
        drop(state);
        self.changed.send_replace(());
    }

    /// Take less room. There can be long outputs to pack, so nobody has to wait for that.
    fn settle(&self) {
        loop {
            let Some((place, events)) = self.lock().old() else {
                return;
            };
            let pack = Pack::new(&events);
            let Events { old, new } = &mut self.lock().events;
            // Someone else may have done the same.
            if old.len() == place {
                old.push(pack);
                new.drain(..events.len());
            }
        }
    }

    /// The whole response, as the API returns it.
    pub fn body(&self) -> Value {
        let state = self.lock();
        let mut body = state.head.clone();
        body["output"] = json!(state.output);
        body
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
            open: None,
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
    /// The pack that it's in, if it's an old one, and which one that is.
    open: Option<(usize, Vec<Event>)>,
    changed: watch::Receiver<()>,
}

impl Follower {
    /// Wait for the next event. `None` after the last one.
    pub async fn next(&mut self) -> Option<Event> {
        loop {
            // Do this before reading, or a change in between would be missed.
            self.changed.mark_unchanged();
            let has_ended = self.live.has_ended();
            if let Some(event) = self.there() {
                self.next += 1;
                return Some(event);
            }
            if has_ended {
                return None;
            }
            let _ = self.changed.changed().await;
        }
    }

    /// The next event, if it's there already.
    fn there(&mut self) -> Option<Event> {
        let (pack, place) = (self.next / PACK, self.next % PACK);
        if self.open.as_ref().is_none_or(|(open, _)| *open != pack) {
            let old = {
                let events = &self.live.lock().events;
                match events.old.get(pack) {
                    Some(old) => old.clone(),
                    None => return events.new.get(self.next - events.old.len() * PACK).cloned(),
                }
            };
            self.open = Some((pack, old.open()));
        }
        let (_, open) = self.open.as_ref()?;
        open.get(place).cloned()
    }
}

/// The responses of the last hour, by ID, and older ones that someone still holds.
#[derive(Clone, Default)]
pub struct Responses(Arc<Mutex<HashMap<String, Arc<Live>>>>);

impl Responses {
    /// Also forgets the old ones.
    pub fn add(&self, live: Arc<Live>) {
        let mut responses = self.lock();
        let is_old = |ended: Instant| ended.elapsed() > KEEP;
        responses.retain(|_, live| {
            Arc::strong_count(live) > 1 || !live.lock().ended.is_some_and(is_old)
        });
        let others: Vec<_> = responses.values().cloned().collect();
        responses.insert(live.id.clone(), live);
        drop(responses);
        spawn_blocking(move || others.iter().for_each(|one| one.settle()));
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

#[cfg(test)]
impl Live {
    /// As if it had ended long ago.
    pub fn age(&self) {
        self.lock().ended = Instant::now().checked_sub(2 * KEEP);
    }
}

#[cfg(test)]
mod tests {
    use std::thread;

    use scenarios::scenario;

    use super::*;

    async fn rest(mut follower: Follower) -> Vec<Event> {
        let mut heard = Vec::new();
        while let Some(event) = follower.next().await {
            heard.push(event);
        }
        heard
    }

    #[tokio::test]
    async fn who_comes_back_hears_all_that_happened_since() {
        let words = scenario()["chat.answer"].split(' ').cycle();
        let events = words.enumerate().map(|(number, word)| {
            let said = json!({ "delta": word });
            Event::new("response.output_text.delta", number, said)
        });
        let all: Vec<_> = events.take(3 * PACK + 7).collect();
        let live = Live::new("resp", "conv");
        // Someone hears the beginning, and then nothing for long.
        let mut slow = live.clone().follow(None);
        for some in all.chunks(10) {
            live.add(some.to_vec(), None, false);
            if some[0] == all[0] {
                assert_eq!(slow.next().await.as_ref(), Some(&all[0]));
            }
            // It doesn't matter how many do that at once.
            thread::scope(|threads| [(); 2].map(|()| threads.spawn(|| live.settle())).len());
        }
        live.add(Vec::new(), None, true);
        live.settle();
        let count = |live: &Live| {
            let events = &live.lock().events;
            (events.old.len(), events.new.len())
        };
        assert_eq!(count(&live), (2, PACK + 7));
        assert_eq!(rest(slow).await, all[1..]);
        let size: usize = all[..PACK].iter().map(|event| event.data.len()).sum();
        assert!(live.lock().events.old[0].0.len() * 5 < size);

        for left in [PACK + 7, 0] {
            assert_eq!(count(&live).1, left);
            for heard in [0, 1, PACK - 1, PACK, 2 * PACK + 1, 3 * PACK, all.len()] {
                let after = heard.checked_sub(1).map(|last| last as u64);
                assert_eq!(rest(live.clone().follow(after)).await, all[heard..]);
            }
            assert!(rest(live.clone().follow(Some(u64::MAX))).await.is_empty());
            // The same once it has been over for a while.
            live.lock().ended = Instant::now().checked_sub(2 * SOON);
            live.settle();
        }
    }
}
