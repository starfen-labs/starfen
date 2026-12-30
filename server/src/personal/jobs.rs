//! What goes on for the agent: commands in a computer, and work given to others. A job belongs
//! to the conversation, not a turn. When it's over, the agent hears of it, and wakes up if needed.

use std::{
    mem,
    panic::AssertUnwindSafe,
    sync::{Arc, Mutex},
};

use futures_util::FutureExt;
use tokio::{sync::watch, task::AbortHandle};

use super::{
    inbox::{BROKE_OFF, News, What},
    scopes::Outcome,
    turn::lock,
};
use crate::working::agent::{Task, TaskKind, TaskStatus};

/// How many can go on at the same time. Each also needs a program on this computer.
const MOST: usize = 10;

#[derive(Default)]
pub struct Jobs {
    all: Mutex<Vec<Arc<Job>>>,
    /// Says when something is different about one of them.
    changed: watch::Sender<()>,
}

pub struct Job {
    /// The ID of the call that began it.
    pub id: String,
    /// What it does, such as the whole command, or what the work is called.
    pub about: String,
    /// The user wasn't there when it began. So only the agent can tell them what came of it.
    is_alone: bool,
    pub state: State,
    task: AbortHandle,
}

/// How a job is. Whoever works on it keeps this up to date, and hears here what others want.
#[derive(Clone)]
pub struct State {
    now: watch::Sender<Now>,
    changed: watch::Sender<()>,
}

#[derive(Clone, Default)]
pub struct Now {
    /// Nobody waits for it any longer, and it can take as long as it needs.
    pub is_background: bool,
    /// It should end.
    pub is_unwanted: bool,
    /// When it began, in Unix time. Without this, it hasn't yet.
    pub since: Option<i64>,
    pub place: Option<Place>,
    /// It waits until the user is done with the computer.
    pub is_held: bool,
    /// It can't go on without the user.
    pub needs_user: bool,
    /// What the agent should hear now, and not only when it's over.
    pub news: Vec<String>,
    outcome: Option<Outcome>,
}

/// Where it goes on.
#[derive(Clone)]
pub enum Place {
    /// In a computer. All that the process writes is in this file there.
    Process { id: u32, file: String },
    /// In a conversation of another agent, with this ID.
    Conversation(String),
}

impl State {
    pub fn now(&self) -> Now {
        self.now.borrow().clone()
    }

    pub fn change(&self, change: impl FnOnce(&mut Now)) {
        self.now.send_modify(change);
        self.changed.send_replace(());
    }

    pub async fn until(&self, is_so: impl FnMut(&Now) -> bool) -> Now {
        let mut now = self.now.subscribe();
        match now.wait_for(is_so).await {
            Ok(now) => now.clone(),
            Err(_) => self.now(),
        }
    }
}

impl Job {
    /// Wait until it's over.
    pub async fn over(&self) -> Outcome {
        let now = self.state.until(|now| now.outcome.is_some()).await;
        now.outcome.unwrap_or(Err(BROKE_OFF.into()))
    }

    /// Wait until nobody has to wait for it any longer.
    pub async fn let_go(&self) {
        self.state.until(|now| now.is_background).await;
    }

    fn is_over(&self) -> bool {
        self.state.now.borrow().outcome.is_some()
    }

    /// Whether there's something about it that the agent still has to hear.
    fn is_news(&self, is_alone: bool) -> bool {
        let now = self.state.now.borrow();
        let is_news = now.outcome.is_some() || !now.news.is_empty();
        self.is_alone == is_alone && now.is_background && is_news
    }

    /// The same, for the agent to hear it now.
    fn news(&self) -> Vec<News> {
        let news = |what| News {
            call: Some(self.id.clone()),
            about: self.about.clone(),
            what,
        };
        let mut words = Vec::new();
        self.state.now.send_if_modified(|now| {
            words = mem::take(&mut now.news);
            false // Nobody has to look again for that.
        });
        let words = words.into_iter().map(|word| news(What::Word(word)));
        let outcome = self.state.now().outcome;
        words
            .chain(outcome.map(|outcome| news(What::Over(outcome))))
            .collect()
    }
}

impl Drop for Job {
    fn drop(&mut self) {
        self.task.abort();
    }
}

impl Jobs {
    /// Whether there can be one more.
    pub fn check_room(&self) -> Result<(), String> {
        room(&lock(&self.all))
    }

    /// Begin one. `work` does it, and gets to know how others see it.
    pub fn begin<Work>(
        &self,
        (id, about): (&str, &str),
        is_alone: bool,
        is_background: bool,
        work: impl FnOnce(State) -> Work,
    ) -> Result<Arc<Job>, String>
    where
        Work: Future<Output = Outcome> + Send + 'static,
    {
        let mut all = lock(&self.all);
        room(&all)?;
        let now = Now {
            is_background,
            ..Now::default()
        };
        let state = State {
            now: watch::Sender::new(now),
            changed: self.changed.clone(),
        };
        let work = AssertUnwindSafe(work(state.clone())).catch_unwind();
        let place = state.clone();
        let task = tokio::spawn(async move {
            let outcome = work.await.unwrap_or(Err(BROKE_OFF.into()));
            place.change(|now| now.outcome = Some(outcome));
        });
        let job = Arc::new(Job {
            id: id.into(),
            about: about.into(),
            is_alone,
            state,
            task: task.abort_handle(),
        });
        all.push(job.clone());
        self.changed.send_replace(());
        Ok(job)
    }

    /// Says when something is different about one of them.
    pub fn changes(&self) -> watch::Receiver<()> {
        self.changed.subscribe()
    }

    /// Those in the background, for clients.
    pub fn tasks(&self) -> Vec<Task> {
        let all = lock(&self.all);
        let tasks = all.iter().filter_map(|job| {
            let now = job.state.now();
            let is_there = now.is_background && now.outcome.is_none();
            let since = now.since.filter(|_| !now.is_held);
            is_there.then(|| Task {
                status: match since {
                    _ if now.needs_user => TaskStatus::Waiting,
                    Some(_) => TaskStatus::InProgress,
                    None => TaskStatus::Queued,
                },
                started_at: since,
                kind: now.place.as_ref().map(|place| match place {
                    Place::Process { .. } => TaskKind::Command,
                    Place::Conversation(_) => TaskKind::Agent,
                }),
                conversation: match now.place {
                    Some(Place::Conversation(id)) => Some(id),
                    _ => None,
                },
                ..Task::new(job.id.clone(), job.about.clone())
            })
        });
        tasks.collect()
    }

    /// Whether it isn't over yet.
    pub fn is_open(&self, id: &str) -> bool {
        lock(&self.all)
            .iter()
            .any(|job| job.id == id && !job.is_over())
    }

    /// Whether one that isn't over goes on in this conversation.
    pub fn is_in(&self, conversation: &str) -> bool {
        lock(&self.all).iter().any(|job| {
            let place = job.state.now().place;
            let is_there = matches!(place, Some(Place::Conversation(id)) if id == conversation);
            is_there && !job.is_over()
        })
    }

    /// The user wants something else with one. `false` if there's no such job.
    pub fn change(&self, id: &str, change: impl FnOnce(&mut Now)) -> bool {
        let job = lock(&self.all).iter().find(|job| job.id == id).cloned();
        let job = job.filter(|job| !job.is_over());
        if let Some(job) = &job {
            job.state.change(change);
        }
        job.is_some()
    }

    /// These don't matter any longer. If one still runs, it ends.
    pub fn forget(&self, is_it: impl Fn(&Job) -> bool) {
        lock(&self.all).retain(|job| !is_it(job));
        self.changed.send_replace(());
    }

    /// The turn is over, and with it all that it waited for.
    pub fn end_turn(&self) {
        self.forget(|job| !job.state.now.borrow().is_background);
    }

    /// What there is to hear about those in the background. The agent hears it now. Those that are
    /// over don't matter after that.
    pub fn news(&self, is_alone: bool) -> Vec<News> {
        let mut all = lock(&self.all);
        let mut news = Vec::new();
        all.retain(|job| {
            let is_news = job.is_news(is_alone);
            let is_over = job.is_over();
            if is_news {
                news.extend(job.news());
            }
            !(is_news && is_over)
        });
        news
    }

    pub fn has_news(&self, is_alone: bool) -> bool {
        lock(&self.all).iter().any(|job| job.is_news(is_alone))
    }

    /// Wait until there is some.
    pub async fn rings(&self, is_alone: bool) {
        let mut changes = self.changes();
        while !self.has_news(is_alone) {
            let _ = changes.changed().await;
        }
    }

    /// Whether there's something that the agent should wake up for. If the user ended a job, they
    /// know that already.
    pub fn wakes(&self, is_alone: bool) -> bool {
        let is_it = |job: &Arc<Job>| job.is_news(is_alone) && !job.state.now.borrow().is_unwanted;
        lock(&self.all).iter().any(is_it)
    }
}

fn room(all: &[Arc<Job>]) -> Result<(), String> {
    match all.iter().filter(|job| !job.is_over()).count() {
        ..MOST => Ok(()),
        _ => Err(format!(
            "{MOST} things go on already. Wait until one is over, or end one."
        )),
    }
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use tokio::time::sleep;

    use super::*;

    async fn hears(state: State) -> Outcome {
        tokio::select! {
            _ = state.until(|now| now.is_unwanted) => Err("ended".into()),
            () = sleep(Duration::from_secs(60)) => Ok("done".into()),
        }
    }

    #[tokio::test(start_paused = true)]
    async fn only_what_nobody_waits_for_is_news() {
        let jobs = Jobs::default();
        let begin = |id, is_background| jobs.begin((id, "Sleep"), false, is_background, hears);
        let waited_for = begin("fc_1", false).unwrap();
        let in_background = begin("fc_2", true).unwrap();
        begin("fc_3", true).unwrap();
        let ids = || jobs.tasks().into_iter().map(|task| task.id);
        assert_eq!(ids().collect::<Vec<_>>(), ["fc_2", "fc_3"]);

        // The user ends one, so nobody has to wake up for that.
        assert!(jobs.change("fc_3", |now| now.is_unwanted = true));
        jobs.rings(false).await;
        assert!(!jobs.wakes(false) && !jobs.has_news(true));
        assert_eq!(jobs.news(false)[0].what, What::Over(Err("ended".into())));
        assert!(!jobs.change("fc_3", |_| ()));

        assert_eq!(waited_for.over().await, Ok("done".into()));
        in_background.over().await.unwrap();
        assert!(jobs.wakes(false) && !jobs.is_open("fc_2"));
        let news = jobs.news(false);
        assert_eq!(news.len(), 1);
        assert_eq!(news[0].call.as_deref(), Some("fc_2"));

        // What the turn waits for ends with it. The rest goes on.
        begin("fc_4", false).unwrap();
        let left = begin("fc_5", false).unwrap();
        assert!(jobs.change("fc_5", |now| now.is_background = true));
        left.let_go().await;
        jobs.end_turn();
        assert!(!jobs.is_open("fc_4") && jobs.is_open("fc_5"));

        // There can be news before it's over.
        left.state.change(|now| now.news.push("half".into()));
        jobs.rings(false).await;
        assert!(jobs.wakes(false));
        assert_eq!(jobs.news(false)[0].what, What::Word("half".into()));
        assert!(!jobs.has_news(false) && jobs.is_open("fc_5"));
    }
}
