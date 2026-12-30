//! Which requests are heard at all, before anyone looks for a key: from elsewhere only HTTPS at
//! an address where a device was paired, or the local network that the owner let in.

use std::{
    net::{IpAddr, SocketAddr},
    sync::Arc,
};

use axum::{
    extract::{ConnectInfo, Request, State},
    http::{
        HeaderMap, HeaderValue,
        header::{HOST, ORIGIN, STRICT_TRANSPORT_SECURITY},
    },
    middleware::Next,
    response::{IntoResponse, Response},
};

use super::{error::Error, files, plain::Ends};
use crate::{
    keys::{Keys, LOCAL},
    network::Network,
};

/// How a request came in.
#[derive(Clone, Debug)]
pub struct Via {
    /// The address that the client used, such as `https://mac.example.ts.net`.
    pub address: String,
    /// The network address it came from, as far as a proxy told. Everything on this computer is
    /// one place.
    pub place: String,
    /// It came through the socket that only the owner can open.
    pub owner: bool,
    /// It came from the local network, over plain HTTP: anyone there could read and change it.
    pub plain: bool,
}

/// The place of what a proxy passed on without saying where from.
const ELSEWHERE: &str = "elsewhere";

/// What a proxy adds to a request that it passes on.
const PASSED_ON: [&str; 6] = [
    "forwarded",
    "via",
    "x-forwarded-for",
    "x-forwarded-host",
    "x-forwarded-proto",
    "x-real-ip",
];

/// For what comes over the network.
pub async fn check(State(keys): State<Arc<Keys>>, mut request: Request, next: Next) -> Response {
    let via = match look(&keys, request.uri().path(), request.headers()) {
        Ok(via) => via,
        Err(error) => return error.into_response(),
    };
    let is_safe = via.address.starts_with("https://");
    request.extensions_mut().insert(via);
    let mut response = next.run(request).await;
    if is_safe {
        // A browser that was here once never tries without HTTPS again.
        let always = HeaderValue::from_static("max-age=31536000");
        response
            .headers_mut()
            .insert(STRICT_TRANSPORT_SECURITY, always);
    }
    response
}

/// For what comes through the owner's socket. Whoever can open that is the owner, so nothing may
/// stand in front of it and pass on what others say.
pub async fn owner(State(keys): State<Arc<Keys>>, mut request: Request, next: Next) -> Response {
    let headers = request.headers();
    if PASSED_ON.iter().any(|name| headers.contains_key(*name)) {
        let message = "The owner's socket takes nothing that was passed on.";
        return Error::forbidden(message).into_response();
    }
    request.extensions_mut().insert(Via {
        address: keys.here().to_owned(),
        place: LOCAL.to_owned(),
        owner: true,
        plain: false,
    });
    next.run(request).await
}

/// For what comes from the local network, over plain HTTP. Nothing listens there unless the owner
/// let that network in, and this looks once more whether it's still the same one.
pub async fn plain(
    State(network): State<Arc<Network>>,
    mut request: Request,
    next: Next,
) -> Response {
    let ends = request.extensions().get::<ConnectInfo<Ends>>();
    let Some(ends) = ends.map(|ends| ends.0) else {
        let error = anyhow::anyhow!("a request came from the local network without its ends");
        return Error::from(error).into_response();
    };
    let address = network.lets_in(ends.here).await;
    let via = address.ok_or_else(closed);
    let via = via.and_then(|address| near(address, ends, request.uri().path(), request.headers()));
    match via {
        Ok(via) => {
            request.extensions_mut().insert(via);
            next.run(request).await
        }
        Err(error) => error.into_response(),
    }
}

fn closed() -> Error {
    Error::forbidden("This computer doesn't answer on this network.")
}

/// What came in at the address that the server has on the local network: only from that network,
/// only for the address itself, and from a browser only Starfen's own page.
fn near(address: String, ends: Ends, path: &str, headers: &HeaderMap) -> Result<Via, Error> {
    // A router that passes a port on from the internet brings addresses from elsewhere.
    let there = ends.there.ip();
    let is_near = there == ends.here.ip() || matches!(there, IpAddr::V4(it) if it.is_private());
    if !is_near {
        return Err(closed());
    }
    let is_passed_on = PASSED_ON.iter().any(|name| headers.contains_key(*name));
    if is_passed_on || headers.contains_key("tailscale-funnel-request") {
        let message = "On the local network, devices ask Starfen themselves. It takes nothing \
                       there that was passed on.";
        return Err(Error::forbidden(message));
    }
    let text = |name: &str| headers.get(name).and_then(|value| value.to_str().ok());
    // Only the address itself, never a name: a page from elsewhere can give any address a name
    // of its own, and would then be let through by the browser.
    let host = text(HOST.as_str()).unwrap_or_default().trim();
    if address.strip_prefix("http://") != Some(host) {
        let message = format!("On this network, Starfen is at {address} and nowhere else.");
        return Err(Error::misdirected(message));
    }
    let page = text(ORIGIN.as_str());
    if page.is_some_and(|page| page != address) && !path.starts_with(files::LINKS) {
        let message = "From a browser, only Starfen's own page can ask.";
        return Err(Error::forbidden(message));
    }
    Ok(Via {
        address,
        place: there.to_string(),
        owner: false,
        plain: true,
    })
}

fn look(keys: &Keys, path: &str, headers: &HeaderMap) -> Result<Via, Error> {
    let text = |name: &str| headers.get(name).and_then(|value| value.to_str().ok());
    // What the nearest proxy says comes last, after anything that the sender wrote itself.
    let last = |name: &str| {
        let all = headers.get_all(name).iter().next_back();
        all.and_then(|value| value.to_str().ok())
    };
    // Tailscale marks what its Funnel brings in from the public internet.
    if headers.contains_key("tailscale-funnel-request") {
        let message = "Starfen doesn't answer the public internet. Turn off Tailscale Funnel \
                       for it: your own devices reach it inside your tailnet.";
        return Err(Error::forbidden(message));
    }
    let host = text(HOST.as_str())
        .unwrap_or_default()
        .trim()
        .to_ascii_lowercase();
    if host.is_empty() {
        return Err(Error::misdirected("A request says which host it's for."));
    }
    let name = match host.rsplit_once(':') {
        Some((name, port)) if port.bytes().all(|digit| digit.is_ascii_digit()) => name,
        _ => &host,
    };
    let here = keys.here();
    let is_here = ["127.0.0.1", "localhost"].contains(&name);
    let address = if is_here {
        // Whoever is on this computer asks by themselves. What something passed on comes from
        // elsewhere, whatever name it asks for.
        if PASSED_ON.iter().any(|name| headers.contains_key(*name)) {
            let message = "This was passed on from elsewhere, so it has to ask for the address \
                           that other devices use, and not for this computer's own.";
            return Err(Error::forbidden(message));
        }
        format!("http://{host}")
    } else {
        // Whatever passed this on says how it came. Without that, it wasn't over HTTPS.
        let is_safe =
            last("x-forwarded-proto").is_some_and(|how| how.trim().eq_ignore_ascii_case("https"));
        if !is_safe {
            let message = format!(
                "Other devices reach Starfen over HTTPS only. With Tailscale, on the computer \
                 that runs Starfen: starfen tailscale on. Or set it yourself: tailscale serve \
                 --bg --https=443 {here}"
            );
            return Err(Error::forbidden(message));
        }
        let address = format!("https://{}", host.strip_suffix(":443").unwrap_or(&host));
        if !keys.knows(&address) {
            let message = format!(
                "No device was paired at this address. On the computer that runs Starfen: \
                 starfen pair --at {address}"
            );
            return Err(Error::misdirected(message));
        }
        address
    };
    // A browser says which page asks. Pages that agents wrote are at `localhost`, and are never
    // the app. They load what's theirs to show, and that's all.
    let page = text(ORIGIN.as_str());
    let is_own = |page: &str| name != "localhost" && page == address;
    if page.is_some_and(|page| !is_own(page)) && !path.starts_with(files::LINKS) {
        let message = "From a browser, only Starfen's own page can ask.";
        return Err(Error::forbidden(message));
    }
    let place = if is_here {
        LOCAL.to_owned()
    } else {
        place(last("x-forwarded-for"))
    };
    Ok(Via {
        address,
        place,
        owner: false,
        plain: false,
    })
}

/// The address a proxy says a request came from: the last one, if it names more. Anything but an
/// address counts as no place, so nobody gets new tries by making one up.
fn place(named: Option<&str>) -> String {
    let last = named.and_then(|all| all.rsplit(',').next());
    let last = last.map(str::trim).unwrap_or_default();
    let with_port = || last.parse().ok().map(|one: SocketAddr| one.ip());
    let address = last.parse::<IpAddr>().ok().or_else(with_port);
    address.map_or_else(|| ELSEWHERE.to_owned(), |address| address.to_string())
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;

    use super::*;

    #[test]
    fn a_place_is_a_network_address_and_nothing_else() {
        assert_eq!(place(Some("100.64.0.7")), "100.64.0.7");
        // The last one is what the nearest proxy saw. Those before it are only what it was told.
        assert_eq!(place(Some("203.0.113.9, 100.64.0.7 ")), "100.64.0.7");
        assert_eq!(place(Some("100.64.0.7:52114")), "100.64.0.7");
        assert_eq!(place(Some("[fd7a:115c:a1e0::1]:443")), "fd7a:115c:a1e0::1");
        assert_eq!(place(Some("FD7A:115C:A1E0:0::1")), "fd7a:115c:a1e0::1");
        // Whatever else it says is all one place, however long or new.
        for made_up in ["", "somewhere", "100.64.0.7 or so", &"9".repeat(100_000)] {
            assert_eq!(
                place(Some(made_up)),
                ELSEWHERE,
                "{}",
                &made_up[..made_up.len().min(20)]
            );
        }
        assert_eq!(place(None), ELSEWHERE);
    }

    const NEAR: &str = "http://192.168.1.23:7827";

    fn ends(there: &str) -> Ends {
        Ends {
            here: "192.168.1.23:7827".parse().unwrap(),
            there: there.parse().unwrap(),
        }
    }

    fn asked(all: &[(&'static str, &str)]) -> HeaderMap {
        let mut headers = HeaderMap::new();
        for (name, value) in all {
            headers.append(*name, value.parse().unwrap());
        }
        headers
    }

    fn refused(ends: Ends, path: &str, headers: &HeaderMap) -> String {
        let error = near(NEAR.to_owned(), ends, path, headers).unwrap_err();
        error.said().to_owned()
    }

    #[test]
    fn the_local_network_only_brings_what_is_on_it_and_asks_for_the_address_itself() {
        let host = [("host", "192.168.1.23:7827")];
        let via = near(
            NEAR.to_owned(),
            ends("192.168.1.40:52114"),
            "/v1/models",
            &asked(&host),
        );
        let via = via.unwrap();
        assert_eq!((&*via.address, &*via.place), (NEAR, "192.168.1.40"));
        assert!(via.plain && !via.owner);
        // This computer itself, at its own address there.
        assert!(
            near(
                NEAR.to_owned(),
                ends("192.168.1.23:52114"),
                "/",
                &asked(&host)
            )
            .is_ok()
        );

        // From the internet, through a port that the router passes on.
        let closed = "This computer doesn't answer on this network.";
        for elsewhere in ["203.0.113.9:443", "100.64.0.7:52114", "[2001:db8::1]:52114"] {
            let said = refused(ends(elsewhere), "/v1/models", &asked(&host));
            assert!(said.contains(closed), "{elsewhere}: {said}");
        }
        // A page from elsewhere that gave this address a name of its own, and something in front.
        let evil = &scenario()["hosts.evil"];
        let named = asked(&[("host", &format!("{evil}:7827"))]);
        let said = refused(ends("192.168.1.40:52114"), "/v1/models", &named);
        assert!(said.contains("is at http://192.168.1.23:7827"), "{said}");
        let other = asked(&[("host", "192.168.1.23")]);
        assert!(near(NEAR.to_owned(), ends("192.168.1.40:1"), "/", &other).is_err());
        for passed_on in PASSED_ON {
            let headers = asked(&[host[0], (passed_on, "https")]);
            let said = refused(ends("192.168.1.40:52114"), "/v1/models", &headers);
            assert!(said.contains("passed on"), "{passed_on}: {said}");
        }

        // From a browser, the page at the address itself, and nothing else but links to files.
        let own = asked(&[host[0], ("origin", NEAR)]);
        assert!(near(NEAR.to_owned(), ends("192.168.1.40:1"), "/v1/models", &own).is_ok());
        let elsewhere = format!("http://{evil}");
        for page in [
            &*elsewhere,
            "https://192.168.1.23:7827",
            "http://localhost:7827",
        ] {
            let headers = asked(&[host[0], ("origin", page)]);
            let said = refused(ends("192.168.1.40:52114"), "/v1/models", &headers);
            assert!(said.contains("only Starfen's own page"), "{page}: {said}");
            let link = format!("{}abc/{}", files::LINKS, &scenario()["files.plan"]);
            assert!(near(NEAR.to_owned(), ends("192.168.1.40:1"), &link, &headers).is_ok());
        }
    }
}
