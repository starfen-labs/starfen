//! The HTTP API. It follows OpenAI's, so any OpenAI SDK can be a client. Every address is in
//! [`routers`], and each kind of object has its own file.

mod auth;
mod computers;
mod connections;
mod conversations;
mod error;
mod extract;
mod files;
mod gate;
mod items;
mod keys;
mod log;
mod machine;
mod models;
mod needs;
mod paging;
mod pairings;
mod playground;
mod providers;
mod responses;
mod search;
mod socket;
mod uploads;
mod work;

pub use socket::Owners;

use std::sync::Arc;

use axum::{
    Router,
    extract::{DefaultBodyLimit, FromRef},
    middleware,
    routing::{any, delete, get, post},
};

use crate::{
    computers::Computers, keys::Keys, personal::Personal, store::Store, tailscale::Tailscale,
    working::Working,
};
use error::Error;

type Result<T, E = Error> = std::result::Result<T, E>;

/// What handlers can ask for, each by its own type.
#[derive(Clone, FromRef)]
struct App {
    store: Arc<Store>,
    working: Arc<Working>,
    personal: Arc<Personal>,
    computers: Arc<Computers>,
    keys: Arc<Keys>,
    tailscale: Arc<Tailscale>,
}

/// How large a message can be, with all its pictures.
const MESSAGE: usize = 64 << 20;
/// How large a file can be, as at OpenAI.
const FILE: usize = 512 << 20;

/// The same API, by two ways in.
pub struct Api {
    /// For everyone, over the network. Each request needs a key.
    pub network: Router,
    /// For the owner, through the socket that only they can open. That needs no key.
    pub owner: Router,
}

/// A request passes `log`, `gate`, and `auth`, then its handler. An address that takes a key also
/// needs a line in `needs.rs`, which says what a key must be allowed to do there.
pub fn routers(
    store: Arc<Store>,
    working: Arc<Working>,
    personal: Arc<Personal>,
    computers: Arc<Computers>,
    keys: Arc<Keys>,
    tailscale: Arc<Tailscale>,
) -> Api {
    let app = App {
        store,
        working,
        personal,
        computers,
        keys: keys.clone(),
        tailscale,
    };
    let routes = Router::new()
        .route("/v1/models", get(models::list))
        .route(
            "/v1/models/{model}",
            get(models::retrieve).post(models::update),
        )
        .route(
            "/v1/providers",
            get(providers::list).post(providers::create),
        )
        .route(
            "/v1/providers/{provider}",
            delete(providers::delete).patch(providers::update),
        )
        .route("/v1/providers/{provider}/sign-in", post(providers::sign_in))
        .route(
            "/v1/connections",
            get(connections::list).post(connections::create),
        )
        .route("/v1/connections/{connection}", delete(connections::delete))
        .route("/v1/machine", get(machine::retrieve).post(machine::update))
        .route("/v1/images", get(computers::images))
        .route(
            "/v1/computers",
            get(computers::list).post(computers::create),
        )
        .route(
            "/v1/computers/{computer}",
            get(computers::retrieve)
                .post(computers::update)
                .delete(computers::delete),
        )
        .route("/v1/computers/{computer}/start", post(computers::start))
        .route("/v1/computers/{computer}/stop", post(computers::stop))
        .route("/v1/computers/{computer}/restore", post(computers::restore))
        .route("/v1/computers/{computer}/control", post(computers::control))
        .route("/v1/computers/{computer}/actions", post(computers::act))
        .route("/v1/computers/{computer}/picture", get(computers::picture))
        .route("/v1/computers/{computer}/screen", any(computers::screen))
        .route(
            "/v1/responses",
            post(responses::create).layer(DefaultBodyLimit::max(MESSAGE)),
        )
        .route(
            "/v1/responses/{response}",
            get(responses::retrieve).delete(responses::delete),
        )
        .route("/v1/responses/{response}/cancel", post(responses::cancel))
        .route(
            "/v1/conversations",
            get(conversations::list).post(conversations::create),
        )
        .route(
            "/v1/conversations/{conversation}",
            get(conversations::retrieve)
                .post(conversations::update)
                .delete(conversations::delete),
        )
        .route(
            "/v1/conversations/{conversation}/items",
            get(items::list).post(items::create),
        )
        .route(
            "/v1/conversations/{conversation}/items/{item}",
            get(items::retrieve).delete(items::delete),
        )
        .route(
            "/v1/conversations/{conversation}/items/{item}/changes",
            get(work::changes).delete(work::undo),
        )
        .route(
            "/v1/conversations/{conversation}/background/{task}",
            post(work::let_go).delete(work::stop),
        )
        .route("/v1/search", get(search::search))
        .route(
            "/v1/files",
            get(uploads::list)
                .post(uploads::create)
                .layer(DefaultBodyLimit::max(FILE)),
        )
        .route(
            "/v1/files/{file}",
            get(uploads::retrieve).delete(uploads::delete),
        )
        .route("/v1/files/{file}/content", get(uploads::content))
        .route("/v1/links", post(files::link))
        .route("/v1/keys", get(keys::list).post(keys::create))
        .route("/v1/keys/{key}", get(keys::retrieve).delete(keys::delete))
        .route("/v1/pairings", post(pairings::create))
        .route(
            "/v1/pairings/{pairing}",
            get(pairings::retrieve).delete(pairings::delete),
        )
        .route("/v1/pairings/{pairing}/approve", post(pairings::approve))
        .fallback(async || Error::not_found("There is nothing at this address."))
        .method_not_allowed_fallback(async || Error::method_not_allowed())
        .layer(middleware::from_fn_with_state(keys.clone(), auth::check))
        // A new device has no key yet. The code is what it has, and then what it got for it.
        .route("/v1/pairings/claim", post(pairings::claim))
        .route("/v1/pairings/claim/key", post(pairings::collect))
        // Files look for the key themselves, because without it, a browser gets the page.
        .route("/host", any(files::handle))
        .route("/host/", any(files::handle))
        .route("/host/{*path}", any(files::handle))
        .route("/shared", any(files::handle))
        .route("/shared/", any(files::handle))
        .route("/shared/{*path}", any(files::handle))
        // These take no key. The one in a link is enough, and the page has nothing to hide. Coming
        // back from OpenAI takes a secret that only OpenAI knows.
        .route("/links/{key}/{*path}", get(files::linked))
        .route(providers::CALLBACK, get(providers::signed_in))
        .route("/", get(playground::show))
        .route(playground::ASSET_PATHS[0], get(playground::asset))
        .route(playground::ASSET_PATHS[1], get(playground::asset))
        .route(playground::ASSET_PATHS[2], get(playground::asset))
        .route(playground::ASSET_PATHS[3], get(playground::asset))
        .with_state(app);
    let network = middleware::from_fn_with_state(keys.clone(), gate::check);
    let owner = middleware::from_fn_with_state(keys, gate::owner);
    Api {
        network: routes
            .clone()
            .layer(network)
            .layer(middleware::from_fn(log::record)),
        owner: routes.layer(owner).layer(middleware::from_fn(log::record)),
    }
}
