//! The Starfen server, in layers. Each one only uses those below it, and `README.md` follows a
//! request through all of them.

pub mod api;
pub mod computers;
pub mod config;
pub mod keys;
pub mod network;
pub mod objects;
pub mod personal;
mod random;
pub mod store;
pub mod tailscale;
pub mod version;
pub mod working;
