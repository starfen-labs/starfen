//! Tailscale's forward to the server, with the stand-in for `tailscale`. Each trial has a folder of
//! its own, for Starfen's file and for what the stand-in was told.

use std::{fs, sync::Arc, time::Duration};

use serde_json::{Value, json};
use starfen::tailscale::Tailscale;
use tempfile::TempDir;
use tokio::time::sleep;

use crate::{
    keys::{host, there},
    server::{HERE, tailscale_in},
};

/// Where Starfen writes down whether it keeps the forward, and which one is its own.
const KEPT: &str = "tailscale.json";

const ON: &str = "serve --bg --https=443 http://127.0.0.1:7827";
const OFF: &str = "serve --https=443 --set-path=/ off";

struct Trial {
    dir: TempDir,
    tailscale: Arc<Tailscale>,
}

impl Trial {
    fn new() -> Self {
        let dir = tempfile::tempdir().unwrap();
        let command = tailscale_in(dir.path());
        let tailscale = Tailscale::open(dir.path(), HERE, Some(command.into())).unwrap();
        Self { dir, tailscale }
    }

    /// The same folder, as after a restart.
    fn again(&self) -> Arc<Tailscale> {
        self.at(HERE)
    }

    /// The same folder, with the server at another address.
    fn at(&self, here: &str) -> Arc<Tailscale> {
        let command = self.dir.path().join("tailscale");
        Tailscale::open(self.dir.path(), here, Some(command.into())).unwrap()
    }

    fn mood(&self, mood: &str) {
        fs::write(self.dir.path().join("mood"), mood).unwrap();
    }

    /// As if someone set a forward by hand.
    fn lead(&self, to: &str) {
        fs::write(self.dir.path().join("route"), to).unwrap();
    }

    fn route(&self) -> Option<String> {
        let route = fs::read_to_string(self.dir.path().join("route")).ok();
        route.map(|route| route.trim().to_owned())
    }

    /// What was asked of the command that changes something.
    fn changes(&self) -> Vec<String> {
        let calls = fs::read_to_string(self.dir.path().join("calls")).unwrap_or_default();
        let changes = calls.lines().filter(|call| !call.ends_with("--json"));
        changes.map(str::to_owned).collect()
    }

    /// What Starfen wrote down as its own.
    fn kept(&self) -> Value {
        let kept = fs::read_to_string(self.dir.path().join(KEPT)).unwrap();
        serde_json::from_str(&kept).unwrap()
    }
}

/// Switch it on where something is in the way: the switch stays where the owner put it, and
/// there's no address. Returns what the owner reads about that.
async fn why_not(tailscale: &Tailscale) -> String {
    tailscale.turn(true).await.unwrap();
    let shown = tailscale.show();
    assert_eq!(
        (&shown["on"], &shown["address"]),
        (&json!(true), &Value::Null),
        "{shown}"
    );
    shown["problem"].as_str().expect("a reason").to_owned()
}

/// Wait for what `start` does by itself.
async fn started(tailscale: &Tailscale, is_there: impl Fn(&Value) -> bool) {
    for _ in 0..300 {
        if is_there(&tailscale.show()) {
            return;
        }
        sleep(Duration::from_millis(10)).await;
    }
    panic!("it stayed at {}", tailscale.show());
}

#[tokio::test]
async fn the_forward_is_set_and_taken_away_again() {
    let trial = Trial::new();
    let tailscale = &trial.tailscale;
    assert_eq!(
        tailscale.show(),
        json!({ "on": false, "address": null, "problem": null, "fix": null })
    );
    assert_eq!(tailscale.address(), None);
    // As long as it's off, Starfen asks Tailscale nothing.
    let idle = trial.again();
    idle.start();
    idle.close().await;
    assert!(!trial.dir.path().join("calls").exists());

    tailscale.turn(true).await.unwrap();
    assert_eq!(trial.route().as_deref(), Some(HERE));
    assert_eq!(tailscale.address().as_deref(), Some(there()));
    assert_eq!(trial.changes(), [ON]);
    // It's written down as Starfen's own.
    let own = json!({ "at": host(), "to": HERE });
    assert_eq!(trial.kept(), json!({ "on": true, "set": own }));
    // Once more changes nothing.
    tailscale.turn(true).await.unwrap();
    assert_eq!(trial.changes().len(), 1);

    // It's kept: after a restart, it's set again, and when the server stops, it goes.
    tailscale.close().await;
    assert_eq!(trial.route(), None);
    assert_eq!(trial.kept(), json!({ "on": true }));
    let after = trial.again();
    assert_eq!(after.show()["on"], true);
    after.start();
    started(&after, |shown| shown["address"].is_string()).await;
    assert_eq!(after.address().as_deref(), Some(there()));
    assert_eq!(trial.route().as_deref(), Some(HERE));

    after.turn(false).await.unwrap();
    assert_eq!(trial.route(), None);
    assert_eq!(
        after.show(),
        json!({ "on": false, "address": null, "problem": null, "fix": null })
    );
    assert_eq!(trial.again().show()["on"], false);
    assert_eq!(trial.changes()[1..], [OFF, ON, OFF]);
}

#[tokio::test]
async fn what_someone_else_set_stays() {
    let trial = Trial::new();
    let tailscale = &trial.tailscale;

    // Another program has the address. Where that leads is its own business.
    trial.lead("http://127.0.0.1:3773");
    let why = why_not(tailscale).await;
    assert!(why.contains("Something else"), "{why}");
    assert!(!why.contains("3773") && !why.contains(" off"), "{why}");
    tailscale.turn(false).await.unwrap();
    assert_eq!(trial.route().as_deref(), Some("http://127.0.0.1:3773"));

    // The owner set the forward to Starfen themselves, in their own words. Starfen uses it,
    // and it stays theirs: switched off, or stopped, Starfen doesn't take it away.
    trial.lead("http://localhost:7827");
    tailscale.turn(true).await.unwrap();
    assert_eq!(tailscale.address().as_deref(), Some(there()));
    assert_eq!(trial.kept(), json!({ "on": true }));
    tailscale.turn(false).await.unwrap();
    assert_eq!(trial.route().as_deref(), Some("http://localhost:7827"));
    tailscale.turn(true).await.unwrap();
    tailscale.close().await;
    assert_eq!(trial.route().as_deref(), Some("http://localhost:7827"));
    assert!(trial.changes().is_empty(), "{:?}", trial.changes());

    // What Starfen set and the owner then led elsewhere isn't Starfen's anymore either.
    let trial = Trial::new();
    trial.tailscale.turn(true).await.unwrap();
    trial.lead("http://127.0.0.1:3773");
    trial.tailscale.turn(false).await.unwrap();
    assert_eq!(trial.route().as_deref(), Some("http://127.0.0.1:3773"));
    assert_eq!(trial.kept(), json!({ "on": false }));
    assert_eq!(trial.changes(), [ON]);
}

#[tokio::test]
async fn what_starfen_set_before_moves_with_it() {
    // The server ended without a chance to take the forward away, and comes back at another
    // port. The forward is its own, so it follows.
    let trial = Trial::new();
    trial.tailscale.turn(true).await.unwrap();
    let moved = trial.at("http://127.0.0.1:7900");
    moved.start();
    started(&moved, |shown| shown["address"].is_string()).await;
    assert_eq!(trial.route().as_deref(), Some("http://127.0.0.1:7900"));
    let there = "serve --bg --https=443 http://127.0.0.1:7900";
    assert_eq!(trial.changes(), [ON, OFF, there]);
    // And it goes when that one stops.
    moved.close().await;
    assert_eq!(trial.route(), None);

    // One to the same old port that Starfen didn't set is someone else's.
    let trial = Trial::new();
    trial.lead(HERE);
    let moved = trial.at("http://127.0.0.1:7900");
    let why = why_not(&moved).await;
    assert!(why.contains("Something else"), "{why}");
    assert_eq!(trial.route().as_deref(), Some(HERE));
    assert!(trial.changes().is_empty());
}

#[tokio::test]
async fn nothing_is_set_once_the_server_stops() {
    let trial = Trial::new();
    let tailscale = &trial.tailscale;
    tailscale.turn(true).await.unwrap();
    tailscale.close().await;
    assert_eq!(trial.route(), None);
    // Whatever still comes after that sets nothing.
    let why = tailscale.turn(true).await.unwrap_err().message;
    assert!(why.contains("stopping"), "{why}");
    tailscale.start();
    sleep(Duration::from_millis(200)).await;
    assert_eq!(trial.route(), None);
    assert_eq!(trial.changes(), [ON, OFF]);
    assert_eq!(tailscale.address(), None);
}

#[tokio::test]
async fn it_says_what_is_in_the_way() {
    for (mood, reason, fix) in [
        ("no-https", "HTTPS isn't switched on for your tailnet", None),
        ("old", "took the command, but set nothing", None),
        // Not running, switched off by its owner, or signed out: opening it is what helps.
        ("stopped", "Tailscale is off", Some("open")),
        ("switched-off", "Tailscale is off", Some("open")),
        ("signed-out", "Tailscale is signed out", Some("open")),
        // What can't be read is no sign that the address is free.
        ("garbled", "can't be read", None),
        // A terminal keeps the address, or it's for something that isn't a page.
        ("terminal", "Something else", None),
        ("tcp", "Something else", None),
    ] {
        let trial = Trial::new();
        trial.mood(mood);
        let why = why_not(&trial.tailscale).await;
        assert!(why.contains(reason), "{mood}: {why}");
        assert_eq!(trial.tailscale.show()["fix"], json!(fix), "{mood}");
        assert_eq!(trial.route(), None, "{mood}");
        // What the owner wants is kept, so that it's set once this is out of the way.
        assert_eq!(trial.kept(), json!({ "on": true }), "{mood}");
        let changes = trial.changes();
        assert!(changes.is_empty() || mood == "old", "{mood}: {changes:?}");
    }

    // The forward leads here, but something makes the address more than Starfen's own: it's
    // open to the internet, or another program has a path at it.
    for (mood, reason) in [("funnel", "Funnel"), ("paths", "Something else")] {
        let trial = Trial::new();
        trial.lead(HERE);
        trial.mood(mood);
        let why = why_not(&trial.tailscale).await;
        assert!(why.contains(reason), "{mood}: {why}");
        assert_eq!(trial.tailscale.address(), None, "{mood}");
        assert!(trial.changes().is_empty(), "{mood}");
    }

    // What's at another name of this port has nothing to do with it.
    let trial = Trial::new();
    trial.mood("elsewhere");
    trial.tailscale.turn(true).await.unwrap();
    assert_eq!(trial.changes(), [ON]);

    // Without the command, there's nothing to ask.
    let dir = tempfile::tempdir().unwrap();
    let missing = dir.path().join("nowhere");
    let tailscale = Tailscale::open(dir.path(), HERE, Some(missing.into())).unwrap();
    let why = why_not(&tailscale).await;
    assert_eq!(why, "Tailscale isn't on this computer yet.");
    assert_eq!(tailscale.show()["fix"], "get");

    // If it's on and Tailscale isn't there when the server starts, the owner sees why.
    let trial = Trial::new();
    trial.tailscale.turn(true).await.unwrap();
    trial.tailscale.close().await;
    trial.mood("stopped");
    let after = trial.again();
    after.start();
    started(&after, |shown| shown["problem"].is_string()).await;
    let shown = after.show();
    assert_eq!(
        (&shown["on"], &shown["address"]),
        (&json!(true), &Value::Null)
    );
    assert!(
        shown["problem"]
            .as_str()
            .unwrap()
            .contains("Tailscale is off"),
        "{shown}"
    );
    // Switching it off still counts. Nothing of Starfen's is there, so nothing is left to do.
    after.turn(false).await.unwrap();
    assert_eq!(
        after.show(),
        json!({ "on": false, "address": null, "problem": null, "fix": null })
    );

    // If Tailscale is gone while Starfen's forward is there, the owner hears what's left to
    // do. And Starfen tries once more when it stops.
    let trial = Trial::new();
    trial.tailscale.turn(true).await.unwrap();
    trial.mood("stopped");
    trial.tailscale.turn(false).await.unwrap();
    let shown = trial.tailscale.show();
    assert_eq!(shown["on"], false);
    let problem = shown["problem"].as_str().unwrap();
    assert!(
        problem.contains("serve --https=443 --set-path=/ off"),
        "{problem}"
    );
    assert_eq!(trial.route().as_deref(), Some(HERE));
    trial.mood("");
    trial.tailscale.close().await;
    assert_eq!(trial.route(), None);
}

#[tokio::test]
async fn whoever_asks_hears_how_it_is_now_and_it_comes_back_by_itself() {
    let trial = Trial::new();
    let tailscale = &trial.tailscale;
    let asked = || {
        let calls = fs::read_to_string(trial.dir.path().join("calls")).unwrap_or_default();
        calls.lines().count()
    };
    // Off: asking costs nothing.
    tailscale.look().await;
    tailscale.ask().await;
    assert_eq!(asked(), 0);

    tailscale.turn(true).await.unwrap();
    assert_eq!(tailscale.address().as_deref(), Some(there()));
    // The owner switches Tailscale off. The switch here stays where they put it, and whoever
    // asks hears that nothing gets through, and what would help.
    trial.mood("switched-off");
    tailscale.ask().await;
    let off = "Tailscale is off, so your devices can't reach it.";
    assert_eq!(
        tailscale.show(),
        json!({ "on": true, "address": null, "problem": off, "fix": "open" })
    );
    assert_eq!(trial.kept()["on"], true);

    // Tailscale is back: so is the address, and nothing had to be set again.
    trial.mood("");
    tailscale.ask().await;
    assert_eq!(
        tailscale.show(),
        json!({ "on": true, "address": there(), "problem": null, "fix": null })
    );
    assert_eq!(trial.changes(), [ON]);
    // And if the forward went meanwhile, it's set again.
    fs::remove_file(trial.dir.path().join("route")).unwrap();
    tailscale.ask().await;
    assert_eq!(trial.route().as_deref(), Some(HERE));
    assert_eq!(trial.changes(), [ON, ON]);

    // Many ask at once, as a page does that stays open: Tailscale is asked once in a while.
    let before = asked();
    for _ in 0..5 {
        tailscale.look().await;
    }
    assert_eq!(asked(), before);
    sleep(Duration::from_millis(3200)).await;
    trial.mood("signed-out");
    for _ in 0..5 {
        tailscale.look().await;
    }
    assert_eq!(asked(), before + 1);
    let shown = tailscale.show();
    let signed_out = "Tailscale is signed out, so your devices can't reach it.";
    assert_eq!(
        (&shown["problem"], &shown["fix"]),
        (&json!(signed_out), &json!("open"))
    );
}

#[tokio::test]
async fn it_copes_with_how_versions_of_tailscale_differ() {
    // One that tells of certificates, and not of what the tailnet may do.
    let trial = Trial::new();
    trial.mood("certs");
    trial.tailscale.turn(true).await.unwrap();
    assert_eq!(trial.route().as_deref(), Some(HERE));
    // One that asks before it takes a route away, where nobody is there to answer.
    trial.mood("asks");
    trial.tailscale.turn(false).await.unwrap();
    assert_eq!(trial.route(), None);
    assert_eq!(trial.tailscale.show()["problem"], Value::Null);
    let sure = "serve --yes --https=443 --set-path=/ off";
    assert_eq!(trial.changes()[1..], [OFF, sure]);

    // One that says yes and does nothing: the owner hears that the forward is still there.
    let trial = Trial::new();
    trial.tailscale.turn(true).await.unwrap();
    trial.mood("stuck");
    trial.tailscale.turn(false).await.unwrap();
    let shown = trial.tailscale.show();
    assert_eq!(shown["on"], false);
    let problem = shown["problem"].as_str().unwrap();
    assert!(problem.contains("still there"), "{problem}");
    assert_eq!(trial.route().as_deref(), Some(HERE));
}

#[test]
fn a_patch_says_on_or_off() {
    let trial = Trial::new();
    let check = |patch: Value| trial.tailscale.check(&patch);
    assert_eq!(check(json!({ "on": true })).unwrap(), Some(true));
    assert_eq!(check(json!({ "on": false })).unwrap(), Some(false));
    // One that says nothing changes nothing.
    assert_eq!(check(json!({})).unwrap(), None);
    for wrong in [
        json!(true),
        json!({ "on": "yes" }),
        json!({ "on": null }),
        json!({ "address": "x" }),
        json!(null),
    ] {
        assert!(check(wrong.clone()).is_err(), "{wrong}");
    }
}
