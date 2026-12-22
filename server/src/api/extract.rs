//! The parts of a request. They work like axum's own, but failures use our error format.

use axum::{
    Json,
    extract::{self, FromRequest, FromRequestParts},
};

use super::error::Error;

/// A JSON body.
#[derive(FromRequest)]
#[from_request(via(Json), rejection(Error))]
pub struct Body<T>(pub T);

/// The IDs in an address.
#[derive(FromRequestParts)]
#[from_request(via(extract::Path), rejection(Error))]
pub struct Path<T>(pub T);

/// The options after `?` in an address.
#[derive(FromRequestParts)]
#[from_request(via(extract::Query), rejection(Error))]
pub struct Query<T>(pub T);
