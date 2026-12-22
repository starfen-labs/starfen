//! A stand-in for the screen of a computer. It's small, all of it has one color, and it speaks VNC.

use std::{
    io,
    path::Path,
    sync::{Arc, Mutex},
};

use tokio::{
    io::{AsyncReadExt, AsyncWriteExt},
    net::{UnixListener, UnixStream},
};

const WIDTH: u16 = 40;
const HEIGHT: u16 = 30;

/// Blue, green, red, and nothing.
const COLOR: [u8; 4] = [200, 100, 50, 0];

pub struct Screen {
    did: Arc<Mutex<Vec<String>>>,
}

impl Screen {
    pub fn at(socket: &Path) -> Self {
        let listener = UnixListener::bind(socket).unwrap();
        let did = Arc::new(Mutex::new(Vec::new()));
        tokio::spawn({
            let did = did.clone();
            async move {
                while let Ok((client, _)) = listener.accept().await {
                    let did = did.clone();
                    tokio::spawn(async move { serve(client, &did).await });
                }
            }
        });
        Self { did }
    }

    /// What was done with the mouse and the keyboard since the last time, such as `mouse 1 at 5 6`.
    pub fn did(&self) -> Vec<String> {
        std::mem::take(&mut self.did.lock().unwrap())
    }
}

async fn serve(mut client: UnixStream, did: &Mutex<Vec<String>>) -> io::Result<()> {
    client.write_all(b"RFB 003.008\n").await?;
    client.read_exact(&mut [0; 12]).await?;
    client.write_all(&[1, 1]).await?;
    client.read_u8().await?;
    client.write_all(&[0; 4]).await?;
    client.read_u8().await?;
    let size = [WIDTH.to_be_bytes(), HEIGHT.to_be_bytes()].concat();
    client.write_all(&[&size[..], &[0; 20]].concat()).await?;
    loop {
        match client.read_u8().await? {
            0 => drop(client.read_exact(&mut [0; 19]).await?),
            2 => {
                client.read_u8().await?;
                for _ in 0..client.read_u16().await? {
                    client.read_i32().await?;
                }
            }
            3 => {
                let only_new = client.read_u8().await? != 0;
                client.read_exact(&mut [0; 8]).await?;
                if !only_new {
                    let pixels = COLOR.repeat(usize::from(WIDTH) * usize::from(HEIGHT));
                    let place = [&[0, 0, 0, 1, 0, 0, 0, 0], &size[..], &[0; 4]].concat();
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
            other => panic!("the screen was told something unknown: {other}"),
        }
    }
}
