//! The local network: plain HTTP at this computer's own address there, only while the owner lets
//! that network in. A file stands in for the system, and says where the computer is.

use std::time::Duration;

use axum::http::{HeaderMap, StatusCode};
use scenarios::scenario;
use serde_json::{Value, json};
use tokio::time::sleep;

use crate::{
    keys::{Device, host},
    server::{NEAR, Server, TABLET, id},
};

const CLAIM: &str = "/v1/pairings/claim";
const COLLECT: &str = "/v1/pairings/claim/key";
/// For how long what was seen of the network counts, and a little more.
const STALE: Duration = Duration::from_millis(3200);

fn message(body: &Value) -> &str {
    body["error"]["message"].as_str().unwrap_or_default()
}

async fn turn(server: &Server, on: bool) -> Value {
    let patch = json!({ "network": { "on": on } });
    let (status, machine) = server.owner("POST", "/v1/machine", &[], Some(patch)).await;
    assert_eq!(status, StatusCode::OK, "{machine}");
    machine["network"].clone()
}

/// Ask from the tablet, with these headers.
async fn tablet(
    server: &Server,
    (method, path): (&str, &str),
    headers: &[(&str, &str)],
    body: Option<Value>,
) -> (StatusCode, HeaderMap, Value) {
    server.near(TABLET, method, path, headers, body).await
}

/// A device on the local network sends the code the owner made, and comes for its key once
/// they allowed it. Without a key pair of its own, it's a browser there.
async fn pair(server: &Server, device: Option<&Device>) -> Value {
    let (status, offer) = server
        .owner("POST", "/v1/pairings", &[], Some(json!({})))
        .await;
    assert_eq!(status, StatusCode::OK, "{offer}");
    // Tailscale isn't there, so the local network is how a new device gets in.
    assert_eq!(offer["address"], NEAR);
    let link = offer["link"].as_str().unwrap();
    assert!(link.starts_with(&format!("{NEAR}/#pair=")), "{link}");

    let proof =
        |path: &str| device.map(|device| device.prove("POST", &format!("{NEAR}{path}"), None));
    let claiming = json!({ "code": offer["code"], "name": "Tablet", "platform": "browser" });
    let claim_proof = proof(CLAIM);
    let headers: Vec<_> = claim_proof.iter().map(|proof| ("dpop", &**proof)).collect();
    let (status, _, claim) = tablet(server, ("POST", CLAIM), &headers, Some(claiming)).await;
    assert_eq!(status, StatusCode::OK, "{claim}");
    assert_eq!(claim["check"].as_str().unwrap().len(), 4);

    // The owner sees whether its key will be bound to a key pair, before allowing it.
    let (_, asking) = server
        .owner("GET", &format!("/v1/pairings/{}", id(&offer)), &[], None)
        .await;
    assert_eq!(asking["device"]["bound"], device.is_some(), "{asking}");
    assert_eq!(asking["device"]["from"], "192.168.1.40");
    assert_eq!(asking["check"], claim["check"]);
    let approve = format!("/v1/pairings/{}/approve", id(&offer));
    let (status, approved) = server.owner("POST", &approve, &[], None).await;
    assert_eq!(status, StatusCode::OK, "{approved}");

    let collect_proof = proof(COLLECT);
    let headers: Vec<_> = collect_proof
        .iter()
        .map(|proof| ("dpop", &**proof))
        .collect();
    let collecting = json!({ "claim": claim["claim"] });
    let (status, _, key) = tablet(server, ("POST", COLLECT), &headers, Some(collecting)).await;
    assert_eq!(status, StatusCode::OK, "{key}");
    assert_eq!(key["address"], NEAR);
    key
}

#[tokio::test]
async fn the_local_network_is_closed_until_the_owner_lets_it_in() {
    let server = Server::start();
    server.moves(Some("home"));
    let (_, machine) = server.get("/v1/machine").await;
    let closed =
        json!({ "on": false, "address": null, "here": NEAR, "paused": false, "problem": null });
    assert_eq!(machine["network"], closed);
    // Nothing answers there, not even the page.
    for path in ["/", "/v1/models", CLAIM] {
        let (status, _, body) = tablet(&server, ("GET", path), &[], None).await;
        assert_eq!(status, StatusCode::FORBIDDEN, "{path}");
        assert!(
            message(&body).contains("doesn't answer on this network"),
            "{body}"
        );
    }
    // Nor does a wrong patch open it.
    for wrong in [
        json!({ "network": true }),
        json!({ "network": { "on": "yes" } }),
    ] {
        let (status, body) = server.owner("POST", "/v1/machine", &[], Some(wrong)).await;
        assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
        assert_eq!(body["error"]["param"], "network");
    }

    let open =
        json!({ "on": true, "address": NEAR, "here": NEAR, "paused": false, "problem": null });
    assert_eq!(turn(&server, true).await, open);
    // The page comes, and everything else still takes a key.
    let (status, _, _) = tablet(&server, ("GET", "/"), &[], None).await;
    assert_eq!(status, StatusCode::OK);
    let (status, _, body) = tablet(&server, ("GET", "/v1/models"), &[], None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED, "{body}");
    // A key that never crossed this network doesn't start to: not the one of a script here.
    let auth = server.auth();
    let (status, _, body) = tablet(&server, ("GET", "/v1/models"), &[auth], None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED, "{body}");
    assert!(
        message(&body).contains("doesn't count on the local network"),
        "{body}"
    );

    // What could only be a trick: a name for this address, something in front, the internet.
    let evil = format!("{}:7827", &scenario()["hosts.evil"]);
    let (status, _, body) = tablet(&server, ("GET", "/"), &[("host", &evil)], None).await;
    assert_eq!(status, StatusCode::MISDIRECTED_REQUEST, "{body}");
    let passed_on = [("x-forwarded-proto", "https")];
    let (status, _, _) = tablet(&server, ("GET", "/"), &passed_on, None).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    let (status, _, _) = server.near("203.0.113.9:443", "GET", "/", &[], None).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    // And the way that everything else comes in doesn't take the address either.
    let near = [("host", &NEAR["http://".len()..])];
    let (status, _, body) = server.call("GET", "/", &near, None).await;
    assert_eq!(status, StatusCode::FORBIDDEN, "{body}");

    // Another network with the same addresses: closed there, until the owner says yes here too.
    server.moves(Some("cafe"));
    sleep(STALE).await;
    let (status, _, _) = tablet(&server, ("GET", "/"), &[], None).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    let (_, machine) = server.get("/v1/machine").await;
    let paused =
        json!({ "on": true, "address": null, "here": NEAR, "paused": true, "problem": null });
    assert_eq!(machine["network"], paused);
    assert_eq!(turn(&server, true).await, open);
    let (status, _, _) = tablet(&server, ("GET", "/"), &[], None).await;
    assert_eq!(status, StatusCode::OK);

    // Off closes it, and forgets both: back home it asks again.
    assert_eq!(turn(&server, false).await, closed);
    let (status, _, _) = tablet(&server, ("GET", "/"), &[], None).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    // On no network, there's nothing to switch on.
    server.moves(None);
    sleep(STALE).await;
    let patch = json!({ "network": { "on": true }, "at_once": 2 });
    let (status, body) = server.owner("POST", "/v1/machine", &[], Some(patch)).await;
    assert_eq!(status, StatusCode::BAD_REQUEST, "{body}");
    assert!(
        message(&body).contains("isn't on a local network"),
        "{body}"
    );
    let (_, machine) = server.get("/v1/machine").await;
    assert_eq!(
        (&machine["network"]["on"], &machine["at_once"]),
        (&json!(false), &json!(3))
    );
}

#[tokio::test]
async fn a_key_from_the_local_network_only_counts_there() {
    let server = Server::start();
    server.moves(Some("home"));
    turn(&server, true).await;

    // An app keeps a key pair to itself, also here: its key needs a proof each time.
    let app = Device::new();
    let key = pair(&server, Some(&app)).await;
    let shown = key["key"].as_str().unwrap();
    let auth = format!("DPoP {shown}");
    let url = format!("{NEAR}/v1/models");
    let proof = app.prove("GET", &url, Some(shown));
    let headers = [("authorization", &*auth), ("dpop", &*proof)];
    let (status, _, body) = tablet(&server, ("GET", "/v1/models"), &headers, None).await;
    assert_eq!(status, StatusCode::OK, "{body}");
    // Whoever read along has the key and a used proof, and gets nowhere with them.
    let (status, _, body) = tablet(&server, ("GET", "/v1/models"), &headers, None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED, "{body}");
    let (status, _, body) = tablet(&server, ("GET", "/v1/models"), &headers[..1], None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED, "{body}");
    assert_eq!(body["error"]["code"], "invalid_dpop_proof");

    // A browser can't keep a key pair on a page that isn't encrypted. Its key works by itself.
    let key = pair(&server, None).await;
    let shown = key["key"].as_str().unwrap();
    let auth = format!("Bearer {shown}");
    let headers = [("authorization", &*auth)];
    let (status, _, body) = tablet(&server, ("GET", "/v1/models"), &headers, None).await;
    assert_eq!(status, StatusCode::OK, "{body}");
    // So it stays where it could be read: it counts neither on this computer nor over HTTPS.
    let (status, _, body) = server.call("GET", "/v1/models", &headers, None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED, "{body}");
    assert!(message(&body).contains("only counts there"), "{body}");
    let there = scenario().fill("https://{owner.mac}");
    let wanted = json!({ "address": there });
    let (status, _) = server
        .owner("POST", "/v1/pairings", &[], Some(wanted))
        .await;
    assert_eq!(status, StatusCode::OK);
    let https = [("host", host()), ("x-forwarded-proto", "https"), headers[0]];
    let (status, _, body) = server.call("GET", "/v1/models", &https, None).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED, "{body}");
    assert!(message(&body).contains("only counts there"), "{body}");

    // Everywhere else, a device still needs a key pair to ask for a key.
    let (_, offer) = server
        .owner(
            "POST",
            "/v1/pairings",
            &[],
            Some(json!({ "address": there })),
        )
        .await;
    let claiming = json!({ "code": offer["code"], "name": "Tablet", "platform": "browser" });
    let https = [("host", host()), ("x-forwarded-proto", "https")];
    let (status, _, body) = server.call("POST", CLAIM, &https, Some(claiming)).await;
    assert_eq!(status, StatusCode::UNAUTHORIZED, "{body}");
    assert_eq!(body["error"]["code"], "invalid_dpop_proof");

    // Once the owner switches the network off, the key gets nowhere, and it is still theirs to
    // take away.
    turn(&server, false).await;
    let (status, _, _) = tablet(&server, ("GET", "/v1/models"), &headers, None).await;
    assert_eq!(status, StatusCode::FORBIDDEN);
    let (status, keys) = server.owner("GET", "/v1/keys", &[], None).await;
    assert_eq!(status, StatusCode::OK);
    let near: Vec<_> = keys["data"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|key| key["address"] == NEAR)
        .collect();
    assert_eq!(near.len(), 2, "{keys}");
}
