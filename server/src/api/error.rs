//! Errors, in the shape OpenAI's SDKs expect.

use axum::{
    Json,
    extract::rejection::{JsonRejection, PathRejection, QueryRejection},
    http::{
        HeaderName, HeaderValue, StatusCode,
        header::{RETRY_AFTER, WWW_AUTHENTICATE},
    },
    response::{IntoResponse, Response},
};
use percent_encoding::{AsciiSet, CONTROLS, utf8_percent_encode};
use serde_json::json;
use tracing::error;

use crate::{
    keys::{Beyond, Refusal},
    objects::{Changed, Invalid},
};

#[derive(Debug)]
pub struct Error {
    status: StatusCode,
    kind: &'static str,
    code: Option<&'static str>,
    param: Option<&'static str>,
    message: String,
    /// What the client can do about it, the way HTTP says such things.
    header: Option<Box<(HeaderName, String)>>,
}

impl Error {
    fn new(status: StatusCode, message: impl Into<String>) -> Self {
        Self {
            status,
            kind: "invalid_request_error",
            code: None,
            param: None,
            message: message.into(),
            header: None,
        }
    }

    pub fn not_found(message: impl Into<String>) -> Self {
        Self::new(StatusCode::NOT_FOUND, message)
    }

    pub fn forbidden(message: impl Into<String>) -> Self {
        Self::new(StatusCode::FORBIDDEN, message)
    }

    pub fn conflict(message: impl Into<String>) -> Self {
        Self::new(StatusCode::CONFLICT, message)
    }

    /// The key is good, but it may not do this. `needed` is a scope that would allow it, in the
    /// words of RFC 6750.
    pub fn scope(needed: &str) -> Self {
        let message = format!("This key may not do that. It takes the scope '{needed}'.");
        Self::beyond(needed, message)
    }

    /// The same in other words. `needed` can be what someone wrote: in the header it has only
    /// what RFC 6750 allows a scope to have.
    fn beyond(needed: &str, message: String) -> Self {
        const OTHER: &AsciiSet = &CONTROLS.add(b'"').add(b'\\');
        let needed = utf8_percent_encode(needed, OTHER);
        let asks = format!(r#"DPoP error="insufficient_scope", scope="{needed}", algs="ES256""#);
        Self {
            code: Some("insufficient_scope"),
            header: Some(Box::new((WWW_AUTHENTICATE, asks))),
            ..Self::forbidden(message)
        }
    }

    /// It isn't what the client thought it was.
    pub fn changed() -> Self {
        let message = "Something else changed this file, or there is one already.";
        Self::new(StatusCode::PRECONDITION_FAILED, message)
    }

    pub fn method_not_allowed() -> Self {
        let message = "This address doesn't support that method.";
        Self::new(StatusCode::METHOD_NOT_ALLOWED, message)
    }

    /// axum couldn't make sense of the request. OpenAI answers 400 where axum would say 422.
    fn unreadable(status: StatusCode, message: String) -> Self {
        match status {
            StatusCode::UNPROCESSABLE_ENTITY => Self::new(StatusCode::BAD_REQUEST, message),
            _ => Self::new(status, message),
        }
    }

    /// The client asked for a name that this server doesn't go by.
    pub fn misdirected(message: impl Into<String>) -> Self {
        Self::new(StatusCode::MISDIRECTED_REQUEST, message)
    }

    #[cfg(test)]
    pub fn said(&self) -> &str {
        &self.message
    }

    /// No key, or none that's good. `flaw` is what's wrong, in the words of RFC 6750 and 9449.
    fn unauthorized(code: &'static str, flaw: Option<&str>, message: impl Into<String>) -> Self {
        let flaw = flaw.map(|flaw| format!(r#"error="{flaw}", "#));
        let asks = format!(r#"DPoP {}algs="ES256""#, flaw.unwrap_or_default());
        Self {
            code: Some(code),
            header: Some(Box::new((WWW_AUTHENTICATE, asks))),
            ..Self::new(StatusCode::UNAUTHORIZED, message)
        }
    }
}

/// Why someone isn't let in, as an answer. What's wrong with a key is never told in detail.
impl From<Refusal> for Error {
    fn from(refusal: Refusal) -> Self {
        const PAIR: &str = "On the computer that runs Starfen: 'starfen open' for a browser \
                            there, 'starfen pair' for another device.";
        match refusal {
            Refusal::NoKey => {
                let message = format!("This needs the key of a paired device. {PAIR}");
                Self::unauthorized("invalid_api_key", None, message)
            }
            Refusal::WrongKey => {
                let message = format!(
                    "This key isn't good here. It was removed, or wasn't used for 30 days, or \
                     never was one. To pair again: {PAIR}"
                );
                Self::unauthorized("invalid_api_key", Some("invalid_token"), message)
            }
            Refusal::OldKey => {
                let message = format!(
                    "The one token from before no longer works. Now each device has a key of \
                     its own. {PAIR}"
                );
                Self::unauthorized("invalid_api_key", Some("invalid_token"), message)
            }
            Refusal::Proof(flaw) => {
                Self::unauthorized("invalid_dpop_proof", Some("invalid_dpop_proof"), flaw)
            }
            // The key is a good one, so it's told plainly: only pairing again helps.
            Refusal::Way(flaw) => Self::unauthorized("invalid_api_key", None, flaw),
            Refusal::WrongCode => Self {
                code: Some("invalid_pairing_code"),
                ..Self::forbidden("This code isn't good: it's wrong, used already, or too old.")
            },
            Refusal::Denied => Self {
                code: Some("pairing_denied"),
                ..Self::forbidden("This device wasn't allowed.")
            },
            Refusal::Gone => Self {
                code: Some("pairing_expired"),
                ..Self::new(
                    StatusCode::GONE,
                    "This pairing is over. Start again with a new code.",
                )
            },
            Refusal::Wait(seconds) => Self {
                code: Some("rate_limit_exceeded"),
                header: Some(Box::new((RETRY_AFTER, seconds.to_string()))),
                ..Self::new(
                    StatusCode::TOO_MANY_REQUESTS,
                    format!("Too many wrong tries. Wait {seconds} seconds."),
                )
            },
            Refusal::Failed(error) => error.into(),
        }
    }
}

impl IntoResponse for Error {
    fn into_response(self) -> Response {
        let body = json!({ "error": {
            "message": self.message,
            "type": self.kind,
            "param": self.param,
            "code": self.code,
        }});
        let mut response = (self.status, Json(body)).into_response();
        let header = self.header.and_then(|header| {
            let (name, value) = *header;
            Some((name, HeaderValue::from_str(&value).ok()?))
        });
        if let Some((name, value)) = header {
            response.headers_mut().insert(name, value);
        }
        response
    }
}

impl From<Invalid> for Error {
    fn from(invalid: Invalid) -> Self {
        Self {
            param: Some(invalid.param),
            code: invalid.code,
            ..Self::new(StatusCode::BAD_REQUEST, invalid.message)
        }
    }
}

/// Either the client broke a rule, or something unexpected happened. The details of that go to the
/// log, not to the client.
impl From<anyhow::Error> for Error {
    fn from(error: anyhow::Error) -> Self {
        let error = match error.downcast::<Invalid>() {
            Ok(invalid) => return invalid.into(),
            Err(error) => error,
        };
        let error = match error.downcast::<Beyond>() {
            Ok(beyond) => return Self::beyond(&beyond.0.to_string(), beyond.to_string()),
            Err(error) => error,
        };
        let error = match error.downcast::<Changed>() {
            Ok(changed) => return Self::conflict(changed.to_string()),
            Err(error) => error,
        };
        error!("{error:#}");
        let message = "Something went wrong on the server. Its log has the details.";
        Self {
            kind: "server_error",
            ..Self::new(StatusCode::INTERNAL_SERVER_ERROR, message)
        }
    }
}

impl From<JsonRejection> for Error {
    fn from(rejection: JsonRejection) -> Self {
        Self::unreadable(rejection.status(), rejection.body_text())
    }
}

impl From<PathRejection> for Error {
    fn from(rejection: PathRejection) -> Self {
        Self::unreadable(rejection.status(), rejection.body_text())
    }
}

impl From<QueryRejection> for Error {
    fn from(rejection: QueryRejection) -> Self {
        Self::unreadable(rejection.status(), rejection.body_text())
    }
}
