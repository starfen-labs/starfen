//! Stands in for `tailscale`. It keeps what was set in files next to the name it was started by,
//! and logs every call there. The file `mood` there changes how it answers, such as `stopped`.

use std::{
    env,
    fs::{self, OpenOptions},
    io::Write,
    path::Path,
    process,
};

use serde_json::{Map, Value, json};

use crate::scenarios::scenario;

#[allow(dead_code)]
#[path = "../../../scenarios/src/lib.rs"]
mod scenarios;

/// This computer in the tailnet, at the port that HTTPS has.
fn site() -> String {
    format!("{}:443", &scenario()["owner.mac"])
}

fn main() {
    let words: Vec<String> = env::args().collect();
    // Each test links this program into a folder of its own, so its name says which folder.
    let dir = Path::new(&words[0]).parent().expect("a folder");
    let said = words[1..].join(" ");
    let mut calls = OpenOptions::new()
        .create(true)
        .append(true)
        .open(dir.join("calls"))
        .expect("the list of calls");
    writeln!(calls, "{said}").expect("the list of calls");
    let mood = fs::read_to_string(dir.join("mood")).unwrap_or_default();
    let mood = mood.trim();
    if mood == "stopped" {
        eprintln!("failed to connect to local Tailscale service; is Tailscale running?");
        process::exit(1);
    }
    let route = dir.join("route");
    match said.as_str() {
        "status --json" => println!("{}", status(mood)),
        "serve status --json" if mood == "garbled" => println!("<html>503</html>"),
        "serve status --json" => {
            let to = fs::read_to_string(&route).ok();
            println!("{}", serve(mood, to.as_deref().map(str::trim)));
        }
        "serve --https=443 --set-path=/ off" if mood == "asks" => {
            println!("Continue? [y/n]");
            process::exit(1);
        }
        "serve --https=443 --set-path=/ off" if mood == "stuck" => {}
        "serve --https=443 --set-path=/ off" | "serve --yes --https=443 --set-path=/ off" => {
            fs::remove_file(&route).ok();
        }
        _ if said.starts_with("serve --bg --https=443 ") => {
            if mood == "no-https" || mood == "old" {
                println!("Serve is not enabled on your tailnet.");
            } else {
                fs::write(&route, &words[4]).expect("the route");
            }
        }
        _ => {
            eprintln!("unknown: {said}");
            process::exit(2);
        }
    }
}

/// What `status --json` says. Older versions don't say what the tailnet allows.
fn status(mood: &str) -> Value {
    // Tailscale writes the name as the user does, with a dot at the end.
    let name = format!("{}.", scenario()["owner.mac"].to_uppercase());
    let mut me = json!({ "DNSName": name });
    match mood {
        "old" => {}
        "no-https" | "certs" => me["CapMap"] = json!({ "funnel": null }),
        _ => me["CapMap"] = json!({ "https": null, "funnel": null }),
    }
    let state = match mood {
        "signed-out" => "NeedsLogin",
        // The app runs, and its owner switched it off.
        "switched-off" => "Stopped",
        _ => "Running",
    };
    let mut status = json!({ "BackendState": state, "Self": me });
    if mood == "certs" {
        status["CertDomains"] = json!([scenario()["owner.mac"]]);
    }
    status
}

/// What `serve status --json` says, with the forward that was set, if one was.
fn serve(mood: &str, route: Option<&str>) -> Value {
    let https = json!({ "443": { "HTTPS": true } });
    let proxy = |to: &str| json!({ "Proxy": to });
    match (mood, route) {
        // A terminal keeps this one for as long as it runs.
        ("terminal", _) => {
            let handlers = json!({ "/": proxy("http://127.0.0.1:3000") });
            let web = at(&site(), json!({ "Handlers": handlers }));
            json!({ "Foreground": { "a1": { "TCP": https, "Web": web } } })
        }
        ("tcp", _) => json!({ "TCP": { "443": { "TCPForward": "127.0.0.1:5432" } } }),
        (_, Some(to)) => {
            let mut handlers = json!({ "/": proxy(to) });
            if mood == "paths" {
                handlers["/notes"] = proxy("http://127.0.0.1:3000");
            }
            let mut serve =
                json!({ "TCP": https, "Web": at(&site(), json!({ "Handlers": handlers })) });
            if mood == "funnel" {
                serve["AllowFunnel"] = at(&site(), json!(true));
            }
            serve
        }
        ("elsewhere", None) => {
            let handlers = json!({ "/": { "Text": "hello" } });
            let elsewhere = format!("{}:443", &scenario()["hosts.elsewhere"]);
            let web = at(&elsewhere, json!({ "Handlers": handlers }));
            json!({ "TCP": https, "Web": web })
        }
        _ => json!({}),
    }
}

/// What Tailscale has for one site, in a list of its own.
fn at(site: &str, what: Value) -> Value {
    Value::Object(Map::from_iter([(site.to_owned(), what)]))
}
