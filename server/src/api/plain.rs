//! The way in from the local network: plain HTTP at this computer's own address there. It only
//! listens while the owner lets that network in, and what came through ends when it closes.

use std::{
    future::{Future, pending},
    io,
    net::{SocketAddr, SocketAddrV4},
    pin::Pin,
    sync::Arc,
    task::{Context, Poll},
    time::Duration,
};

use axum::{
    extract::connect_info::Connected,
    serve::{IncomingStream, Listener},
};
use tokio::{
    io::{AsyncRead, AsyncWrite, ReadBuf},
    net::{TcpListener, TcpStream},
    sync::watch,
    time::sleep,
};
use tracing::warn;

use crate::network::Network;

pub struct Plain {
    network: Arc<Network>,
    /// Where to listen, as the owner and the network have it.
    door: watch::Receiver<Option<SocketAddrV4>>,
    listener: Option<(SocketAddrV4, TcpListener)>,
    /// Counts up when it stops listening somewhere. What came in before that ends.
    round: watch::Sender<u64>,
}

/// The two ends of a connection from the local network.
#[derive(Clone, Copy, Debug)]
pub struct Ends {
    /// This computer's address, where it came in.
    pub here: SocketAddr,
    pub there: SocketAddr,
}

impl Connected<IncomingStream<'_, Plain>> for Ends {
    fn connect_info(stream: IncomingStream<'_, Plain>) -> Self {
        *stream.remote_addr()
    }
}

impl Plain {
    pub fn new(network: Arc<Network>) -> Self {
        Self {
            door: network.door(),
            network,
            listener: None,
            round: watch::Sender::new(0),
        }
    }

    /// Listen where it's wanted now, and nowhere else. The network hears how that went.
    async fn follow(&mut self) {
        let wanted = *self.door.borrow_and_update();
        let at = self.listener.as_ref().map(|(at, _)| *at);
        if at == wanted {
            return;
        }
        if self.listener.take().is_some() {
            self.round.send_modify(|round| *round += 1);
        }
        let Some(at) = wanted else {
            return;
        };
        match TcpListener::bind(at).await {
            Ok(listener) => {
                self.listener = Some((at, listener));
                self.network.listening(at, Ok(()));
            }
            Err(error) if error.kind() == io::ErrorKind::AddrInUse => {
                let port = at.port();
                let why = format!("Another program has port {port} at this computer's address.");
                self.network.listening(at, Err(why));
            }
            Err(error) => {
                let why = format!("Starfen can't listen at {at}: {error}.");
                self.network.listening(at, Err(why));
            }
        }
    }
}

impl Listener for Plain {
    type Io = Held;
    type Addr = Ends;

    async fn accept(&mut self) -> (Self::Io, Self::Addr) {
        loop {
            self.follow().await;
            let Some((_, listener)) = &self.listener else {
                // Nothing to listen at, until that changes. Without a network, it never does.
                if self.door.changed().await.is_err() {
                    pending::<()>().await;
                }
                continue;
            };
            let accepted = tokio::select! {
                changed = self.door.changed() => {
                    if changed.is_err() {
                        pending::<()>().await;
                    }
                    continue;
                }
                accepted = listener.accept() => accepted,
            };
            let ends = accepted.and_then(|(stream, there)| {
                let here = stream.local_addr()?;
                Ok((stream, Ends { here, there }))
            });
            match ends {
                Ok((stream, ends)) => {
                    let _ = stream.set_nodelay(true);
                    return (Held::new(stream, self.round.subscribe()), ends);
                }
                Err(error) => {
                    warn!("the local network's way in can't take a connection: {error}");
                    sleep(Duration::from_secs(1)).await;
                }
            }
        }
    }

    fn local_addr(&self) -> io::Result<Self::Addr> {
        Err(io::Error::other("it has no address of its own"))
    }
}

/// A connection that ends as soon as its way in closes, whatever goes on in it: a stream, a
/// socket, or a client that just keeps it open.
pub struct Held {
    stream: TcpStream,
    /// Ends when the way in closed. `None` once it did.
    open: Option<Pin<Box<dyn Future<Output = ()> + Send>>>,
}

impl Held {
    fn new(stream: TcpStream, mut round: watch::Receiver<u64>) -> Self {
        let open = async move {
            let _ = round.changed().await;
        };
        Self {
            stream,
            open: Some(Box::pin(open)),
        }
    }

    /// Whether the way in closed. Whoever waits on this connection is woken when it does.
    fn is_cut(&mut self, context: &mut Context<'_>) -> bool {
        let Some(open) = &mut self.open else {
            return true;
        };
        if open.as_mut().poll(context).is_pending() {
            return false;
        }
        self.open = None;
        true
    }
}

fn cut<T>() -> Poll<io::Result<T>> {
    let closed = "the local network's way in closed";
    Poll::Ready(Err(io::Error::new(
        io::ErrorKind::ConnectionAborted,
        closed,
    )))
}

impl AsyncRead for Held {
    fn poll_read(
        mut self: Pin<&mut Self>,
        context: &mut Context<'_>,
        room: &mut ReadBuf<'_>,
    ) -> Poll<io::Result<()>> {
        if self.is_cut(context) {
            return cut();
        }
        Pin::new(&mut self.stream).poll_read(context, room)
    }
}

impl AsyncWrite for Held {
    fn poll_write(
        mut self: Pin<&mut Self>,
        context: &mut Context<'_>,
        data: &[u8],
    ) -> Poll<io::Result<usize>> {
        if self.is_cut(context) {
            return cut();
        }
        Pin::new(&mut self.stream).poll_write(context, data)
    }

    fn poll_write_vectored(
        mut self: Pin<&mut Self>,
        context: &mut Context<'_>,
        data: &[io::IoSlice<'_>],
    ) -> Poll<io::Result<usize>> {
        if self.is_cut(context) {
            return cut();
        }
        Pin::new(&mut self.stream).poll_write_vectored(context, data)
    }

    fn is_write_vectored(&self) -> bool {
        self.stream.is_write_vectored()
    }

    fn poll_flush(mut self: Pin<&mut Self>, context: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_flush(context)
    }

    fn poll_shutdown(mut self: Pin<&mut Self>, context: &mut Context<'_>) -> Poll<io::Result<()>> {
        Pin::new(&mut self.stream).poll_shutdown(context)
    }
}

#[cfg(test)]
mod tests {
    use std::{fs, path::Path};

    use tokio::{
        io::{AsyncReadExt, AsyncWriteExt},
        time::timeout,
    };

    use super::*;
    use crate::network::probe;

    /// A port on this computer that nothing has right now.
    fn free() -> SocketAddr {
        let taken = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        taken.local_addr().unwrap()
    }

    /// A network that a file tells about, at this computer's own address: nothing leaves it.
    fn network(dir: &Path, at: SocketAddr) -> Arc<Network> {
        let file = dir.join("where");
        fs::write(&file, format!("{at} home")).unwrap();
        Network::open(dir, probe(0, Some(file.into()))).unwrap()
    }

    #[tokio::test]
    async fn it_listens_while_the_network_is_let_in_and_ends_what_came_in_when_it_closes() {
        let dir = tempfile::tempdir().unwrap();
        let at = free();
        let network = network(dir.path(), at);
        let mut plain = Plain::new(network.clone());
        let (taken, mut passed) = tokio::sync::mpsc::unbounded_channel();
        tokio::spawn(async move {
            loop {
                let _ = taken.send(plain.accept().await);
            }
        });
        // Off: nobody listens there.
        sleep(Duration::from_millis(50)).await;
        assert!(TcpStream::connect(at).await.is_err());

        network.turn(true).await.unwrap();
        assert_eq!(network.address().unwrap(), format!("http://{at}"));
        let mut client = TcpStream::connect(at).await.unwrap();
        let (mut server, ends) = passed.recv().await.unwrap();
        assert_eq!((ends.here, ends.there), (at, client.local_addr().unwrap()));
        client.write_all(b"hello").await.unwrap();
        let mut heard = [0; 5];
        server.read_exact(&mut heard).await.unwrap();
        assert_eq!(&heard, b"hello");

        // Off again: the connection that waits for more is cut at once, and no new one comes.
        let waiting = tokio::spawn(async move { server.read(&mut [0; 5]).await });
        sleep(Duration::from_millis(50)).await;
        network.turn(false).await.unwrap();
        let ended = timeout(Duration::from_secs(5), waiting).await.unwrap();
        assert_eq!(
            ended.unwrap().unwrap_err().kind(),
            io::ErrorKind::ConnectionAborted
        );
        // The other end hears that it's over.
        let over = timeout(Duration::from_secs(5), client.read(&mut [0; 5])).await;
        assert!(matches!(over.unwrap(), Ok(0) | Err(_)));
        assert!(TcpStream::connect(at).await.is_err());

        // And on once more, at the same address.
        network.turn(true).await.unwrap();
        assert_eq!(network.address().unwrap(), format!("http://{at}"));
        let _client = TcpStream::connect(at).await.unwrap();
        let (mut server, _) = passed.recv().await.unwrap();
        assert!(server.write_all(b"again").await.is_ok());
    }

    #[tokio::test]
    async fn it_says_when_the_port_is_taken() {
        let dir = tempfile::tempdir().unwrap();
        let taken = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let at = taken.local_addr().unwrap();
        let network = network(dir.path(), at);
        let mut plain = Plain::new(network.clone());
        tokio::spawn(async move {
            loop {
                plain.accept().await;
            }
        });
        network.turn(true).await.unwrap();
        let shown = network.show();
        assert_eq!(shown["on"], true);
        assert!(shown["address"].is_null(), "{shown}");
        let port = at.port();
        assert_eq!(
            shown["problem"],
            format!("Another program has port {port} at this computer's address.")
        );
    }
}
