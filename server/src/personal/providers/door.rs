//! One place with models, and how to reach it. What's said there is up to its [`Format`].

use std::time::Duration;

use jiff::fmt::rfc2822;
use reqwest::{Client, RequestBuilder, Response, header::RETRY_AFTER};
use serde_json::Value;
use tokio::time::{sleep, timeout};

use super::{
    Model, Trouble,
    format::{Event, Format, Post, Reader, Request},
};
use crate::objects::now;

/// For how many seconds a place is left alone after it was silent for too long, before it began
/// to answer. That's more than any pause, so nobody waits for it once more right away.
const SILENT: i64 = 60;

/// How many seconds to wait before each new try, if nobody was there. Those that are shorter than
/// the place wants don't count. If another model can take over, there's only the first one.
const PAUSES: [u64; 2] = [1, 4];

#[derive(Clone)]
pub struct Door {
    pub client: Client,
    /// What every address starts with, such as `https://api.openai.com/v1`.
    pub url: String,
    pub key: Option<String>,
    pub format: &'static dyn Format,
}

/// An answer on its way. Dropping it stops the model.
pub struct Answer {
    response: Response,
    text: Vec<u8>,
    read: Reader,
    /// How long it may be silent between two parts.
    patience: Duration,
}

/// It doesn't answer.
pub struct Refusal {
    pub trouble: Trouble,
    /// For how many seconds it wants to be left alone, if it said that.
    pub wait: Option<i64>,
}

impl From<Trouble> for Refusal {
    fn from(trouble: Trouble) -> Self {
        let wait = None;
        Self { trouble, wait }
    }
}

impl Door {
    pub async fn models(&self) -> Result<Vec<Model>, Trouble> {
        let list = format!("{}{}", self.url, self.format.list());
        let request = self.client.get(list);
        let answer = self.send(request.timeout(Duration::from_secs(30))).await;
        let answer = answer.map_err(|no| no.trouble)?;
        let list = answer.json().await.map_err(away)?;
        self.format
            .models(&list)
            .ok_or_else(|| Trouble::Lasting("It has no list of models at this address.".into()))
    }

    /// Returns once the model begins to answer. The last one that can is worth more tries. It may
    /// be silent for `patience`: before it begins, and between two parts of its answer.
    pub async fn ask(
        &self,
        request: &Request<'_>,
        is_last: bool,
        patience: Duration,
    ) -> Result<Answer, Refusal> {
        let mut post = self.format.write(request);
        let pauses = if is_last { &PAUSES[..] } else { &PAUSES[..1] };
        let answer = self.post(&post, pauses, patience).await;
        let is_lasting = |no: &Refusal| matches!(no.trouble, Trouble::Lasting(_));
        if answer.as_ref().is_err_and(is_lasting) && self.format.simplify(&mut post) {
            return self.post(&post, pauses, patience).await.or(answer);
        }
        answer
    }

    async fn post(
        &self,
        post: &Post,
        pauses: &[u64],
        patience: Duration,
    ) -> Result<Answer, Refusal> {
        let mut pauses = pauses.iter();
        loop {
            let mut request = self.client.post(format!("{}{}", self.url, post.path));
            for (name, value) in &post.headers {
                request = request.header(*name, value);
            }
            // A place can take the request and then say nothing, such as a server that hangs while it
            // loads a model. It has as long for that as later between two parts of its answer.
            let sent = timeout(patience, self.send(request.json(&post.body))).await;
            let sent = sent.unwrap_or_else(|_silence| {
                Err(Refusal {
                    trouble: Trouble::Passing("The model didn't begin to answer.".into()),
                    wait: Some(SILENT),
                })
            });
            match sent {
                Ok(response) => {
                    return Ok(Answer {
                        response,
                        text: Vec::new(),
                        read: self.format.reader(post),
                        patience,
                    });
                }
                Err(no) => {
                    let wait = no.wait.unwrap_or(0);
                    let pause = pauses.find(|pause| wait <= pause.cast_signed());
                    match pause {
                        Some(pause) if matches!(no.trouble, Trouble::Passing(_)) => {
                            sleep(Duration::from_secs(*pause)).await;
                        }
                        _ => return Err(no),
                    }
                }
            }
        }
    }

    async fn send(&self, request: RequestBuilder) -> Result<Response, Refusal> {
        let mut request = match &self.key {
            Some(key) => request.bearer_auth(key),
            None => request,
        };
        for (name, value) in self.format.headers() {
            request = request.header(*name, *value);
        }
        let answer = request.send().await.map_err(away)?;
        let status = answer.status();
        if status.is_success() {
            return Ok(answer);
        }
        let wait = wait(&answer);
        let body = answer.bytes().await.unwrap_or_default();
        let body = serde_json::from_slice(&body).unwrap_or_default();
        let trouble = self.format.refused(status, &body);
        Err(Refusal { trouble, wait })
    }
}

/// When to come back, as in RFC 9110: after some seconds, or at a certain time.
fn wait(answer: &Response) -> Option<i64> {
    let text = answer.headers().get(RETRY_AFTER)?.to_str().ok()?.trim();
    let until = || rfc2822::parse(text).map(|time| time.timestamp().as_second() - now());
    text.parse().ok().or_else(|| until().ok())
}

impl Answer {
    /// What happens next. Only [`Event::End`] means that all went well.
    pub async fn next(&mut self) -> Result<Event, Trouble> {
        loop {
            while let Some(end) = self.text.iter().position(|byte| *byte == b'\n') {
                let line: Vec<_> = self.text.drain(..=end).collect();
                let data = line.strip_prefix(b"data:");
                let data = data.and_then(|data| serde_json::from_slice::<Value>(data).ok());
                if let Some(event) = data.map(&mut self.read).transpose()?.flatten() {
                    return Ok(event);
                }
            }
            match timeout(self.patience, self.response.chunk()).await {
                Ok(Ok(Some(chunk))) => self.text.extend_from_slice(&chunk),
                Ok(Ok(None) | Err(_)) => return Err(Trouble::BrokeOff),
                Err(_silence) => {
                    return Err(Trouble::Passing("The model stopped answering.".into()));
                }
            }
        }
    }
}

/// It can't be reached, or no longer.
fn away(error: reqwest::Error) -> Trouble {
    let mut reason: &dyn std::error::Error = &error;
    while let Some(deeper) = reason.source() {
        reason = deeper;
    }
    let reason = reason.to_string();
    // The number that the system has for it says nothing to people.
    let reason = reason.split(" (os error").next().unwrap_or(&reason);
    // Two places can be on the same computer, so the port tells which one it is.
    let address = error
        .url()
        .and_then(|url| match (url.host_str()?, url.port()) {
            (host, Some(port)) => Some(format!("{host}:{port}")),
            (host, None) => Some(host.into()),
        });
    let address = address.as_deref().unwrap_or("It");
    Trouble::Passing(format!("{address} can't be reached: {reason}."))
}

#[cfg(test)]
mod tests {
    use scenarios::scenario;
    use tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        net::TcpListener,
        time::Instant,
    };

    use super::*;
    use crate::personal::providers::openai::Responses;

    /// A place that takes every request, and says only this.
    async fn place(says: &'static str) -> Door {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        tokio::spawn(async move {
            let mut taken = Vec::new();
            while let Ok((mut request, _)) = listener.accept().await {
                if !says.is_empty() {
                    let _ = request.read(&mut [0; 1024]).await;
                    let _ = request.write_all(says.as_bytes()).await;
                }
                taken.push(request);
            }
        });
        Door {
            client: Client::new(),
            url: format!("http://{address}"),
            key: None,
            format: &Responses::Others,
        }
    }

    fn request() -> Request<'static> {
        Request {
            conversation: "conv_1",
            model: "some",
            effort: None,
            head: &scenario()["agent.soul"],
            items: Vec::new(),
            tools: Vec::new(),
        }
    }

    #[tokio::test]
    async fn where_nobody_listens_it_says_which_place_that_is() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        drop(listener);
        let door = Door {
            client: Client::new(),
            url: format!("http://{address}/v1"),
            key: None,
            format: &Responses::Others,
        };
        let message = format!("{address} can't be reached: Connection refused.");
        assert_eq!(door.models().await.err(), Some(Trouble::Passing(message)));
    }

    #[tokio::test(start_paused = true)]
    async fn a_place_that_says_nothing_is_left_alone() {
        let door = place("").await;
        let patience = Duration::from_secs(3 * 60);
        let begun = Instant::now();
        // Even if nobody else can answer, it isn't worth as long a wait again.
        let Err(no) = door.ask(&request(), true, patience).await else {
            panic!("it answered");
        };
        let message = "The model didn't begin to answer.";
        assert_eq!(no.trouble, Trouble::Passing(message.into()));
        assert_eq!(no.wait, Some(SILENT));
        assert!(SILENT.cast_unsigned() > *PAUSES.iter().max().unwrap());
        // It waited for as long as it was told, and only once.
        let waited = begun.elapsed();
        assert!(patience <= waited && waited < patience * 2, "{waited:?}");
    }

    #[tokio::test]
    async fn an_answer_that_stops_has_the_same_time() {
        let door = place("HTTP/1.1 200 OK\r\ncontent-type: text/event-stream\r\n\r\n").await;
        let patience = Duration::from_secs(1);
        let Ok(mut answer) = door.ask(&request(), true, patience).await else {
            panic!("it didn't begin to answer");
        };
        let begun = Instant::now();
        let message = "The model stopped answering.";
        let trouble = answer.next().await.err();
        assert_eq!(trouble, Some(Trouble::Passing(message.into())));
        assert!(begun.elapsed() >= patience, "{:?}", begun.elapsed());
    }
}
