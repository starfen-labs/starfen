//! What comes in during a turn: more from the user, and what came of things that went on by
//! themselves. The turn isn't over before those are. What goes on after it is in `jobs.rs`.

use std::{future::poll_fn, mem, panic::AssertUnwindSafe, sync::Mutex, time::Duration};

use futures_util::FutureExt;
use tokio::{sync::Notify, task::JoinSet, time::sleep};

use super::{scopes::Outcome, turn::lock};
use crate::working::agent::Message;

/// How long something may still take once the user said more. They shouldn't have to wait for it.
const GRACE: Duration = Duration::from_secs(3);

#[derive(Default)]
pub struct Inbox {
    /// What the user said, and the agent hasn't heard yet.
    said: Mutex<Vec<Message>>,
    bell: Notify,
    /// What goes on by itself. All of it stops with the turn.
    work: Mutex<JoinSet<News>>,
    /// The same in words, with the ID of the call that did this, if it was what the call is for.
    open: Mutex<Vec<(Option<String>, String)>>,
    /// What came of it, and the agent hasn't heard yet.
    news: Mutex<Vec<News>>,
}

/// There's something to hear about what goes on by itself.
#[derive(Debug, PartialEq)]
pub struct News {
    pub call: Option<String>,
    pub about: String,
    pub what: What,
}

#[derive(Debug, PartialEq)]
pub enum What {
    /// It's over, and this came of it.
    Over(Outcome),
    /// The user let it go on in the background. So it's no longer up to this turn.
    LetGo,
    /// It's not over, but the agent should know this.
    Word(String),
}

impl Inbox {
    pub fn put(&self, message: Message) {
        lock(&self.said).push(message);
        self.bell.notify_one();
    }

    /// What the user said. The agent hears it now.
    pub fn said(&self) -> Vec<Message> {
        mem::take(&mut *lock(&self.said))
    }

    /// What came of the things that went on by themselves and are done by now.
    pub fn news(&self) -> Vec<News> {
        let mut news = mem::take(&mut *lock(&self.news));
        let mut work = lock(&self.work);
        while let Some(done) = work.try_join_next() {
            news.extend(done.ok());
        }
        lock(&self.open).retain(|(call, about)| {
            let mut news = news.iter();
            !news.any(|one| one.call == *call && one.about == *about)
        });
        news
    }

    /// Whether this call still goes on by itself.
    pub fn goes_on(&self, call: &str) -> bool {
        let open = lock(&self.open);
        open.iter().any(|(one, _)| one.as_deref() == Some(call))
    }

    /// What still goes on by itself, with the IDs of the calls.
    pub fn open(&self) -> Vec<(Option<String>, String)> {
        lock(&self.open).clone()
    }

    pub fn has_mail(&self) -> bool {
        !lock(&self.said).is_empty()
    }

    /// Whether something still goes on by itself.
    pub fn is_at_work(&self) -> bool {
        !lock(&self.work).is_empty()
    }

    /// Wait until the user says something, if they didn't yet.
    pub async fn rings(&self) {
        while !self.has_mail() {
            self.bell.notified().await;
        }
    }

    /// Wait until anything comes in.
    pub async fn wait(&self) {
        tokio::select! {
            () = self.rings() => {}
            Some(done) = poll_fn(|context| lock(&self.work).poll_join_next(context)) => {
                lock(&self.news).extend(done.ok());
            }
        }
    }

    /// Returns once it's no longer good to wait for something. That's after `patience`, or soon after
    /// the user said something.
    pub async fn hurry(&self, patience: Duration) {
        let is_urgent = async {
            self.rings().await;
            sleep(GRACE).await;
        };
        tokio::select! {
            () = sleep(patience) => {}
            () = is_urgent => {}
        }
    }

    /// Let something go on by itself. The agent hears later what came of it. `call` is the ID of the
    /// call that's for this, and `about` says what it is. Without a call, once is enough.
    pub fn follow(
        &self,
        call: Option<&str>,
        about: &str,
        work: impl Future<Output = Option<Outcome>> + Send + 'static,
    ) {
        let this = (call.map(str::to_owned), about.to_owned());
        {
            let mut open = lock(&self.open);
            if open.contains(&this) {
                return;
            }
            open.push(this.clone());
        }
        let (call, about) = this;
        let work = AssertUnwindSafe(work).catch_unwind();
        lock(&self.work).spawn(async move {
            let outcome = work.await.unwrap_or(Some(Err(BROKE_OFF.into())));
            News {
                call,
                about,
                what: outcome.map_or(What::LetGo, What::Over),
            }
        });
    }

    /// Do something that can take long. If it does, it goes on by itself, and this returns `None`.
    pub async fn wait_for(
        &self,
        call: Option<&str>,
        about: &str,
        patience: Duration,
        work: impl Future<Output = Outcome> + Send + 'static,
    ) -> Option<Outcome> {
        let mut work = Box::pin(work);
        tokio::select! {
            outcome = &mut work => return Some(outcome),
            () = self.hurry(patience) => {}
        }
        self.follow(call, about, work.map(Some));
        None
    }
}

pub const BROKE_OFF: &str = "Something went wrong on the server.";

#[cfg(test)]
mod tests {
    use super::*;

    fn after(seconds: u64, text: &str) -> impl Future<Output = Outcome> + use<> {
        let text = text.to_owned();
        async move {
            sleep(Duration::from_secs(seconds)).await;
            Ok(text)
        }
    }

    #[tokio::test(start_paused = true)]
    async fn what_takes_long_goes_on_by_itself() {
        let inbox = Inbox::default();
        let hour = Duration::from_secs(60 * 60);
        let done = inbox.wait_for(None, "Sleep", hour, after(600, "awake"));
        assert_eq!(done.await, Some(Ok("awake".into())));

        inbox.put(Message::default());
        let done = inbox.wait_for(None, "Blink", hour, after(1, "blinked"));
        assert_eq!(done.await, Some(Ok("blinked".into())));
        let sleep = inbox.wait_for(Some("fc_1"), "Sleep", hour, after(60, "awake"));
        assert_eq!(sleep.await, None);
        assert!(inbox.is_at_work() && inbox.news().is_empty());
        assert!(inbox.goes_on("fc_1"));

        // The agent hears the user first, and then what came of it.
        inbox.wait().await;
        assert_eq!(inbox.said(), [Message::default()]);
        inbox.wait().await;
        assert!(!inbox.is_at_work());
        let news = News {
            call: Some("fc_1".into()),
            about: "Sleep".into(),
            what: What::Over(Ok("awake".into())),
        };
        assert_eq!(inbox.news(), [news]);
        assert!(inbox.news().is_empty() && !inbox.goes_on("fc_1"));

        // The same happens if it takes longer than the agent wants to wait.
        let blink = Duration::from_secs(1);
        let sleep = inbox.wait_for(None, "Sleep", blink, after(60, "awake"));
        assert_eq!(sleep.await, None);
    }
}
