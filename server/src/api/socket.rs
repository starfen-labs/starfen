//! The owner's socket: a way in without a key, which only programs of the same user can open. It
//! pairs the first device, also on a server without a screen.

use std::{
    fs, io,
    os::unix::{
        fs::{FileTypeExt, PermissionsExt},
        net,
    },
    path::Path,
    time::Duration,
};

use anyhow::{Context, Result, ensure};
use axum::serve::Listener;
use rustix::net::sockopt::set_socket_send_buffer_size;
use tokio::{
    net::{UnixListener, UnixStream, unix::SocketAddr},
    time::sleep,
};
use tracing::warn;

/// How much of an answer the system takes at once. By itself a Mac only takes 8 KB, and of a longer
/// one the client has to read each part before the next one can go out.
const ROOM: usize = 1 << 20;

pub struct Owners {
    listener: UnixListener,
    /// Who runs the server.
    user: u32,
}

impl Owners {
    /// Listen at this path. A socket that an earlier server left behind makes way.
    pub fn listen(path: &Path) -> Result<Self> {
        let shown = path.display();
        ensure!(
            net::UnixStream::connect(path).is_err(),
            "Starfen is already running with {shown}"
        );
        // Only a socket that nobody listens at anymore is cleared away, never another file.
        let is_left = fs::symlink_metadata(path).is_ok_and(|file| file.file_type().is_socket());
        if is_left {
            fs::remove_file(path).with_context(|| format!("can't replace {shown}"))?;
        }
        let listener = UnixListener::bind(path).with_context(|| {
            format!("can't listen at {shown}; if that's too long a path, set STARFEN_HOME to a shorter one")
        })?;
        fs::set_permissions(path, fs::Permissions::from_mode(0o600))?;
        Ok(Self {
            listener,
            user: rustix::process::getuid().as_raw(),
        })
    }
}

impl Listener for Owners {
    type Io = UnixStream;
    type Addr = SocketAddr;

    async fn accept(&mut self) -> (Self::Io, Self::Addr) {
        loop {
            match self.listener.accept().await {
                Ok((stream, address)) => {
                    // The folder and the file keep others out already. This is for the day that
                    // someone changes those.
                    match stream.peer_cred().map(|peer| peer.uid()) {
                        Ok(user) if user == self.user => {
                            // Without that, it's only slower.
                            let _ = set_socket_send_buffer_size(&stream, ROOM);
                            return (stream, address);
                        }
                        Ok(_) => warn!("another user tried the owner's socket"),
                        // Someone who only looked whether a server is here, and left again: a
                        // second `starfen serve`. Nobody is let in without being known.
                        Err(_) => {}
                    }
                }
                Err(error) => {
                    warn!("the owner's socket can't take a connection: {error}");
                    sleep(Duration::from_secs(1)).await;
                }
            }
        }
    }

    fn local_addr(&self) -> io::Result<Self::Addr> {
        self.listener.local_addr()
    }
}

#[cfg(test)]
mod tests {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    use super::*;

    #[tokio::test]
    async fn only_the_owner_gets_to_the_socket_and_one_server_has_it() {
        let dir = tempfile::tempdir().unwrap();
        let path = dir.path().join("starfen.sock");
        let mut owners = Owners::listen(&path).unwrap();
        let mode = fs::metadata(&path).unwrap().permissions().mode();
        assert_eq!(mode & 0o777, 0o600);

        // The same user gets through.
        let mut client = UnixStream::connect(&path).await.unwrap();
        let (mut server, _) = owners.accept().await;
        client.write_all(b"hello").await.unwrap();
        let mut heard = [0; 5];
        server.read_exact(&mut heard).await.unwrap();
        assert_eq!(&heard, b"hello");

        // A second server would take the first one's place without anyone noticing. On Linux, its
        // look counts as a connection of the owner, so it comes after the one above.
        let error = Owners::listen(&path).err().unwrap().to_string();
        assert!(error.contains("already running"), "{error}");

        // What a server left behind when it ended makes way for the next one.
        drop((owners, server, client));
        assert!(path.exists());
        Owners::listen(&path).unwrap();
        // Nothing else is ever cleared away for it.
        let other = dir.path().join("notes.sock");
        fs::write(&other, "notes").unwrap();
        assert!(Owners::listen(&other).is_err());
        assert_eq!(fs::read_to_string(&other).unwrap(), "notes");
    }
}
