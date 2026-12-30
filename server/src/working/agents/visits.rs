//! A program that was only started to look something up stays for a moment. Whoever looks up one thing
//! often looks up more, such as the sessions of each folder, and starting it takes far longer than that.

use std::{
    future::Future,
    ops::{Deref, DerefMut},
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    time::Duration,
};

use anyhow::Result;
use tokio::{
    sync::{OwnedSemaphorePermit, Semaphore},
    time::{sleep, timeout},
};

/// How long it stays after its last question.
const STAYS: Duration = Duration::from_secs(30);

/// How many there may be. A client that opens asks for many histories at once, and to wait for one that
/// is here is quicker than to start another for each.
const AT_ONCE: usize = 2;

/// How long to wait for one of them. If those hang, nobody else has to hang with them.
const PATIENCE: Duration = Duration::from_secs(10);

/// Something that answers questions until it's sent away.
pub trait Visitor: Send + Sized + 'static {
    /// What it takes to start one, such as the path of a program.
    type Host: Send + Sync;

    /// Start one. Nothing runs in it.
    fn come(host: &Self::Host) -> impl Future<Output = Result<Self>> + Send;

    /// Whether it still runs.
    fn is_there(&mut self) -> bool;

    /// There's nothing more to ask. It leaves by itself, so nobody has to wait for that.
    fn leave(self);
}

/// All visits to one host.
pub struct Visits<V: Visitor> {
    pub host: V::Host,
    waiting: Arc<Mutex<Waiting<V>>>,
    seats: Arc<Semaphore>,
}

struct Waiting<V> {
    /// Each with its turn. The one that answered last is at the end.
    all: Vec<(u64, V)>,
    /// How often one began to wait.
    turns: u64,
}

/// One that answers a question right now. While it's here, there's room for one less.
pub struct Guest<V> {
    one: V,
    /// `None` if there was no room for it.
    seat: Option<OwnedSemaphorePermit>,
}

impl<V> Deref for Guest<V> {
    type Target = V;

    fn deref(&self) -> &V {
        &self.one
    }
}

impl<V> DerefMut for Guest<V> {
    fn deref_mut(&mut self) -> &mut V {
        &mut self.one
    }
}

impl<V: Visitor> Visits<V> {
    pub fn new(host: V::Host) -> Self {
        let waiting = Waiting {
            all: Vec::new(),
            turns: 0,
        };
        Self {
            host,
            waiting: Arc::new(Mutex::new(waiting)),
            seats: Arc::new(Semaphore::new(AT_ONCE)),
        }
    }

    /// One that waits for a question, or else a new one. If there are enough, this waits for one of them.
    pub async fn one(&self) -> Result<Guest<V>> {
        self.one_within(PATIENCE).await
    }

    /// The same for whoever has less time than others.
    pub async fn one_within(&self, patience: Duration) -> Result<Guest<V>> {
        let seat = timeout(patience, self.seats.clone().acquire_owned()).await;
        let seat = seat.ok().transpose()?;
        while let Some(mut one) = self.next() {
            if one.is_there() {
                return Ok(Guest { one, seat });
            }
            one.leave();
        }
        let one = V::come(&self.host).await?;
        Ok(Guest { one, seat })
    }

    fn next(&self) -> Option<V> {
        lock(&self.waiting).all.pop().map(|(_, one)| one)
    }

    /// It answered. Only one that did so well waits for the next question, if there's room for it.
    pub fn done(&self, guest: Guest<V>, went_well: bool) {
        let Guest { one, seat } = guest;
        if !went_well || seat.is_none() {
            return one.leave();
        }
        let turn = lock(&self.waiting).add(one);
        // Whoever waits for a seat finds it there.
        drop(seat);
        let waiting = self.waiting.clone();
        tokio::spawn(async move {
            sleep(STAYS).await;
            if let Some(one) = lock(&waiting).remove(turn) {
                one.leave();
            }
        });
    }
}

impl<V> Waiting<V> {
    /// Returns its turn.
    fn add(&mut self, one: V) -> u64 {
        self.turns += 1;
        self.all.push((self.turns, one));
        self.turns
    }

    /// The one that still waits since that turn.
    fn remove(&mut self, turn: u64) -> Option<V> {
        let place = self.all.iter().position(|(one, _)| *one == turn)?;
        Some(self.all.remove(place).1)
    }
}

fn lock<V>(waiting: &Mutex<Waiting<V>>) -> MutexGuard<'_, Waiting<V>> {
    waiting.lock().unwrap_or_else(PoisonError::into_inner)
}

#[cfg(test)]
mod tests {
    use std::sync::atomic::{AtomicUsize, Ordering};

    use super::*;

    /// How many came, and how many left. Each test has a host of its own, and that's a counter.
    static CAME: [AtomicUsize; 3] = [const { AtomicUsize::new(0) }; 3];
    static LEFT: [AtomicUsize; 3] = [const { AtomicUsize::new(0) }; 3];

    struct Guest {
        test: usize,
        is_there: bool,
    }

    impl Visitor for Guest {
        type Host = usize;

        async fn come(host: &usize) -> Result<Self> {
            let test = *host;
            CAME[test].fetch_add(1, Ordering::Relaxed);
            let is_there = true;
            Ok(Self { test, is_there })
        }

        fn is_there(&mut self) -> bool {
            self.is_there
        }

        fn leave(self) {
            LEFT[self.test].fetch_add(1, Ordering::Relaxed);
        }
    }

    fn count(test: usize) -> (usize, usize) {
        let count = |counters: &[AtomicUsize; 3]| counters[test].load(Ordering::Relaxed);
        (count(&CAME), count(&LEFT))
    }

    #[tokio::test(start_paused = true)]
    async fn one_answers_as_long_as_there_are_questions() {
        let visits = Visits::<Guest>::new(0);
        for _ in 0..5 {
            let guest = visits.one().await.unwrap();
            visits.done(guest, true);
            sleep(STAYS / 2).await;
        }
        assert_eq!(count(0), (1, 0));
        // Two questions at once need two, and both stay for more. A third waits for one of them.
        let (one, other) = (visits.one().await.unwrap(), visits.one().await.unwrap());
        let mut third = Box::pin(visits.one());
        assert!(timeout(PATIENCE / 2, &mut third).await.is_err());
        visits.done(one, true);
        let third = third.await.unwrap();
        visits.done(other, true);
        visits.done(third, true);
        assert_eq!(count(0), (2, 0));
        // One is enough for one question after the other, so the other one leaves.
        for _ in 0..3 {
            sleep(STAYS / 2).await;
            let guest = visits.one().await.unwrap();
            visits.done(guest, true);
        }
        assert_eq!(count(0), (2, 1));
        sleep(2 * STAYS).await;
        assert_eq!(count(0), (2, 2));
    }

    #[tokio::test(start_paused = true)]
    async fn one_that_is_of_no_use_is_not_asked_again() {
        let visits = Visits::<Guest>::new(1);
        let guest = visits.one().await.unwrap();
        visits.done(guest, false);
        assert_eq!(count(1), (1, 1));
        let mut guest = visits.one().await.unwrap();
        guest.is_there = false;
        visits.done(guest, true);
        assert!(visits.one().await.unwrap().is_there);
        assert_eq!(count(1), (3, 2));
        // Whoever gives up on an answer leaves the seat to others.
        for _ in 0..2 * AT_ONCE {
            drop(visits.one().await.unwrap());
        }
    }

    #[tokio::test(start_paused = true)]
    async fn those_that_hang_hold_up_nobody_else_for_long() {
        let visits = Visits::<Guest>::new(2);
        let hang = (visits.one().await.unwrap(), visits.one().await.unwrap());
        for others in 1..4 {
            let guest = timeout(2 * PATIENCE, visits.one()).await;
            visits.done(guest.unwrap().unwrap(), true);
            assert_eq!(count(2), (AT_ONCE + others, others));
        }
        // Whoever says that they have less time gets one of their own sooner.
        let guest = timeout(PATIENCE / 2, visits.one_within(PATIENCE / 5)).await;
        visits.done(guest.unwrap().unwrap(), true);
        assert_eq!(count(2), (AT_ONCE + 4, 4));
        visits.done(hang.0, true);
        visits.done(visits.one().await.unwrap(), true);
        assert_eq!(count(2), (AT_ONCE + 4, 4));
    }
}
