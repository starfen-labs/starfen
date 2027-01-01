//! A stand-in for the screen of a computer. It's small, all of it has one color, and it speaks VNC.
//! And a client that watches one through Starfen, over a WebSocket.

use std::{
    io,
    path::Path,
    sync::{Arc, Mutex},
};

use serde_json::json;
use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{TcpListener, TcpStream, UnixListener, UnixStream},
};

use super::server::Server;

/// How wide and how high it is at first.
const SIZE: (u16, u16) = (40, 30);

/// Blue, green, red, and nothing.
const COLOR: [u8; 4] = [200, 100, 50, 0];

pub struct Screen {
    did: Arc<Mutex<Vec<String>>>,
}

type Size = Mutex<(u16, u16)>;

impl Screen {
    pub fn at(socket: &Path) -> Self {
        let listener = UnixListener::bind(socket).unwrap();
        let did = Arc::new(Mutex::new(Vec::new()));
        let size = Arc::new(Mutex::new(SIZE));
        tokio::spawn({
            let did = did.clone();
            async move {
                while let Ok((client, _)) = listener.accept().await {
                    let (did, size) = (did.clone(), size.clone());
                    tokio::spawn(async move { serve(client, &did, &size).await });
                }
            }
        });
        Self { did }
    }

    /// What was done with the mouse and the keyboard since the last time, such as `mouse 1 at 5 6`,
    /// and `500 by 820` if it became another size.
    pub fn did(&self) -> Vec<String> {
        std::mem::take(&mut self.did.lock().unwrap())
    }
}

async fn serve(mut client: UnixStream, did: &Mutex<Vec<String>>, all: &Size) -> io::Result<()> {
    client.write_all(b"RFB 003.008\n").await?;
    client.read_exact(&mut [0; 12]).await?;
    client.write_all(&[1, 1]).await?;
    client.read_u8().await?;
    client.write_all(&[0; 4]).await?;
    client.read_u8().await?;
    let mut size = *all.lock().unwrap();
    let (mut can_change, mut is_new) = (false, false);
    client
        .write_all(&[&wide(size)[..], &[0; 20]].concat())
        .await?;
    loop {
        match client.read_u8().await? {
            0 => drop(client.read_exact(&mut [0; 19]).await?),
            2 => {
                client.read_u8().await?;
                for _ in 0..client.read_u16().await? {
                    can_change |= client.read_i32().await? == -308;
                }
            }
            3 => {
                let only_new = client.read_u8().await? != 0;
                client.read_exact(&mut [0; 8]).await?;
                let now = *all.lock().unwrap();
                is_new |= !only_new;
                // As the real one does, it first tells only how large it is, and waits to be asked again.
                if can_change && (now != size || !only_new) {
                    (size, is_new) = (now, true);
                    let head = [&[0, 0, 0, 1, 0, 0, 0, 0], &wide(size)[..]].concat();
                    let screen = [&[0, 0, 0, 7, 0, 0, 0, 0], &wide(size)[..], &[0; 4]].concat();
                    let way = (-308_i32).to_be_bytes();
                    let all = [&head[..], &way, &[1, 0, 0, 0], &screen].concat();
                    client.write_all(&all).await?;
                } else if is_new {
                    is_new = false;
                    let pixels = COLOR.repeat(usize::from(size.0) * usize::from(size.1));
                    let place = [&[0, 0, 0, 1, 0, 0, 0, 0], &wide(size)[..], &[0; 4]].concat();
                    client.write_all(&[place, pixels].concat()).await?;
                }
            }
            4 => {
                let is_down = client.read_u8().await? != 0;
                client.read_u16().await?;
                let key = client.read_u32().await?;
                if is_down {
                    did.lock().unwrap().push(format!("key {key:x}"));
                }
            }
            5 => {
                let button = client.read_u8().await?;
                let (x, y) = (client.read_u16().await?, client.read_u16().await?);
                did.lock()
                    .unwrap()
                    .push(format!("mouse {button} at {x} {y}"));
            }
            251 => {
                client.read_u8().await?;
                let wish = (client.read_u16().await?, client.read_u16().await?);
                client.read_exact(&mut [0; 18]).await?;
                *all.lock().unwrap() = wish;
                did.lock()
                    .unwrap()
                    .push(format!("{} by {}", wish.0, wish.1));
            }
            other => panic!("the screen was told something unknown: {other}"),
        }
    }
}

fn wide((width, height): (u16, u16)) -> Vec<u8> {
    [width.to_be_bytes(), height.to_be_bytes()].concat()
}

/// Watches the screen of a computer for as long as it's kept, as a page in a browser does.
pub struct Viewer(TcpStream);

impl Viewer {
    /// `path` is the one of the computer.
    pub async fn of(server: &Server, path: &str) -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let router = server.network();
        tokio::spawn(async move { axum::serve(listener, router).await });
        let mut stream = TcpStream::connect(address).await.unwrap();
        let (_, key) = server.auth();
        let hello = format!(
            "GET {path}/screen HTTP/1.1\r\nHost: {address}\r\nConnection: Upgrade\r\n\
             Upgrade: websocket\r\nSec-WebSocket-Version: 13\r\n\
             Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nAuthorization: {key}\r\n\r\n"
        );
        stream.write_all(hello.as_bytes()).await.unwrap();
        let mut answer = vec![0; 4096];
        let read = stream.read(&mut answer).await.unwrap();
        let answer = String::from_utf8_lossy(&answer[..read]);
        assert!(answer.starts_with("HTTP/1.1 101"), "{answer}");
        let mut viewer = Self(stream);
        viewer.say(0x82, b"RFB 003.008\n\x01\x01").await;
        viewer
    }

    /// Ask for a screen of this size, drawn twice as fine.
    pub async fn shape(&mut self, width: u16, height: u16) {
        let wish = json!({ "width": width, "height": height, "scale": 2 });
        self.say(0x81, wish.to_string().as_bytes()).await;
    }

    /// One whole message, with a mask that changes nothing. `kind` is 0x81 for text, and 0x82 for bytes.
    pub async fn say(&mut self, kind: u8, bytes: &[u8]) {
        let size = 0x80 | u8::try_from(bytes.len()).unwrap();
        let message = [&[kind, size, 0, 0, 0, 0], bytes].concat();
        self.0.write_all(&message).await.unwrap();
    }
}
