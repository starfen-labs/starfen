//! The screen of a computer, with its mouse and keyboard. They speak VNC (RFC 6143), so any client
//! for that can show a screen too. What such a client sends goes through a [`Gate`].

use std::{
    io::{self, Write},
    path::Path,
    time::Duration,
};

use anyhow::{Context, Result, ensure};
use flate2::{Compression, write::ZlibEncoder};
use serde::Deserialize;
use tokio::{
    io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader},
    net::{
        UnixStream,
        unix::{OwnedReadHalf, OwnedWriteHalf},
    },
    time::{Instant, sleep, timeout},
};

/// How long a screen may take to answer.
const PATIENCE: Duration = Duration::from_secs(10);

/// How long nothing may move until something counts as done. A browser says only twice a second where
/// its parts are, so by then that's right too.
const QUIET: Duration = Duration::from_millis(550);

/// How long a finger stays on a key or a button. Some programs miss what's faster.
const TOUCH: Duration = Duration::from_millis(12);

/// How far one notch of the mouse wheel goes in a browser, in pixels.
const NOTCH: f64 = 53.0;

/// A line that's longer is pasted, because pressing every key takes a while.
const LONG_LINE: usize = 120;

/// Says that text can be pasted in any language. Without it, VNC only knows Latin letters.
const CLIPBOARD: i32 = 0xC0A1_E5CE_u32 as i32;

/// Says that the screen may become larger or smaller. Without it, the connection would end then.
const SHAPE: i32 = -308;

const ENTER: u32 = 0xff0d;

pub struct Screen {
    read: BufReader<OwnedReadHalf>,
    write: OwnedWriteHalf,
    pub width: u16,
    pub height: u16,
    /// Red, green, and blue, for one pixel after the other.
    pixels: Vec<u8>,
    mouse: (u16, u16),
    /// The buttons of the mouse that are down, one bit for each.
    buttons: u8,
    /// What the screen calls itself. Without that, it always stays as large as it is.
    id: Option<u32>,
}

/// What a hand can do. The words are the same as in OpenAI's own tool for computers, because models
/// know them best.
#[derive(Clone, Debug, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Act {
    Click {
        x: f64,
        y: f64,
        #[serde(default)]
        button: Button,
        #[serde(default)]
        keys: Vec<String>,
    },
    DoubleClick {
        x: f64,
        y: f64,
        #[serde(default)]
        keys: Vec<String>,
    },
    Move {
        x: f64,
        y: f64,
    },
    Drag {
        path: Vec<Point>,
    },
    Scroll {
        x: f64,
        y: f64,
        #[serde(default)]
        scroll_x: f64,
        #[serde(default)]
        scroll_y: f64,
    },
    Type {
        text: String,
    },
    Keypress {
        keys: Vec<String>,
    },
    Wait {
        #[serde(default)]
        ms: Option<u64>,
    },
}

#[derive(Clone, Copy, Debug, Deserialize)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

#[derive(Clone, Copy, Debug, Default, Deserialize, PartialEq)]
#[serde(rename_all = "snake_case")]
pub enum Button {
    #[default]
    Left,
    Right,
    #[serde(alias = "wheel")]
    Middle,
}

impl Button {
    fn mask(self) -> u8 {
        match self {
            Self::Left => 1,
            Self::Middle => 1 << 1,
            Self::Right => 1 << 2,
        }
    }
}

impl Act {
    /// Whether it can be for a part of the screen.
    pub fn has_place(&self) -> bool {
        match self {
            Self::Click { .. } | Self::DoubleClick { .. } | Self::Move { .. } => true,
            Self::Scroll { .. } | Self::Type { .. } => true,
            Self::Drag { .. } | Self::Keypress { .. } | Self::Wait { .. } => false,
        }
    }

    /// Whether everything else stays where it is when this is done. `is_field` says whether it's done
    /// where someone types.
    pub fn is_calm(&self, is_field: bool) -> bool {
        match self {
            Self::Click { button, .. } => is_field && *button == Button::Left,
            Self::DoubleClick { .. } => is_field,
            Self::Type { text } => !text.contains('\n'),
            Self::Move { .. } | Self::Wait { .. } => true,
            Self::Drag { .. } | Self::Scroll { .. } | Self::Keypress { .. } => false,
        }
    }
}

impl Screen {
    /// Look at a screen. Returns once all of it is there.
    pub async fn open(socket: &Path) -> Result<Self> {
        let opened = timeout(PATIENCE, Self::greet(socket)).await;
        opened.unwrap_or_else(|_| Err(io::Error::from(io::ErrorKind::TimedOut).into()))
    }

    async fn greet(socket: &Path) -> Result<Self> {
        let stream = UnixStream::connect(socket).await?;
        let (read, mut write) = stream.into_split();
        let mut read = BufReader::with_capacity(1 << 18, read);

        // Both say which version they speak, and then that there's no password. Only this user can
        // open the socket.
        let mut version = [0; 12];
        read.read_exact(&mut version).await?;
        ensure!(version.starts_with(b"RFB "), "it isn't a screen");
        write.write_all(b"RFB 003.008\n").await?;
        let mut kinds = vec![0; read.read_u8().await?.into()];
        read.read_exact(&mut kinds).await?;
        ensure!(kinds.contains(&1), "the screen wants a password");
        write.write_all(&[1]).await?;
        ensure!(read.read_u32().await? == 0, "the screen refused");

        // Others can look too.
        write.write_all(&[1]).await?;
        let (width, height) = (read.read_u16().await?, read.read_u16().await?);
        let mut format = [0; 16];
        read.read_exact(&mut format).await?;
        let mut name = vec![0; read.read_u32().await? as usize];
        read.read_exact(&mut name).await?;

        // Four bytes for each pixel: blue, green, red, and nothing. Then only plain pixels.
        let mut wishes = vec![0, 0, 0, 0];
        wishes.extend([32, 24, 0, 1, 0, 255, 0, 255, 0, 255, 16, 8, 0, 0, 0, 0]);
        wishes.extend([2, 0, 0, 3, 0, 0, 0, 0]);
        wishes.extend(CLIPBOARD.to_be_bytes());
        wishes.extend(SHAPE.to_be_bytes());
        write.write_all(&wishes).await?;

        let mut screen = Self {
            read,
            write,
            width,
            height,
            pixels: vec![0; usize::from(width) * usize::from(height) * 3],
            mouse: (width / 2, height / 2),
            buttons: 0,
            id: None,
        };
        screen.ask(false).await?;
        while !screen.hear().await? {}
        Ok(screen)
    }

    /// What's on it now, as a PNG.
    pub fn picture(&self) -> Result<Vec<u8>> {
        let mut picture = Vec::new();
        let mut encoder = png::Encoder::new(&mut picture, self.width.into(), self.height.into());
        encoder.set_color(png::ColorType::Rgb);
        encoder.set_depth(png::BitDepth::Eight);
        encoder.set_compression(png::Compression::Fast);
        let mut writer = encoder.write_header()?;
        writer.write_image_data(&self.pixels)?;
        writer.finish()?;
        Ok(picture)
    }

    /// Do one thing. It's sent, but the screen may need a moment to show it. See [`Self::settle`].
    pub async fn act(&mut self, act: &Act) -> Result<()> {
        match act {
            Act::Click { x, y, button, keys } => {
                self.click(self.place(*x, *y), button.mask(), 1, keys).await
            }
            Act::DoubleClick { x, y, keys } => {
                let left = Button::Left.mask();
                self.click(self.place(*x, *y), left, 2, keys).await
            }
            Act::Move { x, y } => {
                self.mouse = self.place(*x, *y);
                self.point(0).await
            }
            Act::Drag { path } => self.drag(path).await,
            Act::Scroll {
                x,
                y,
                scroll_x,
                scroll_y,
            } => {
                self.mouse = self.place(*x, *y);
                self.point(0).await?;
                self.turn(*scroll_y, 1 << 3, 1 << 4).await?;
                self.turn(*scroll_x, 1 << 5, 1 << 6).await
            }
            Act::Type { text } => self.write(text).await,
            Act::Keypress { keys } => self.press(&chord(keys)?).await,
            Act::Wait { ms } => {
                sleep(Duration::from_millis(ms.unwrap_or(1_000).min(10_000))).await;
                Ok(())
            }
        }
    }

    /// Let go of the mouse, but don't move it. Keys that are still down come up when this connection
    /// ends.
    pub async fn let_go(&mut self) -> Result<()> {
        match self.buttons {
            0 => Ok(()),
            _ => self.point(0).await,
        }
    }

    /// Make it this large, if it isn't, and wait until it is.
    pub async fn resize(&mut self, (width, height): (u16, u16)) -> Result<()> {
        let Some(id) = self.id else {
            return Ok(());
        };
        let there = async {
            if (self.width, self.height) != (width, height) {
                let size = [width.to_be_bytes(), height.to_be_bytes()].concat();
                let screen = [&id.to_be_bytes()[..], &[0; 4], &size, &[0; 4]].concat();
                let wish = [&[251, 0], &size[..], &[1, 0], &screen].concat();
                self.write.write_all(&wish).await?;
            }
            while (self.width, self.height) != (width, height) {
                self.ask(true).await?;
                self.hear().await?;
            }
            Ok(())
        };
        timeout(PATIENCE, there).await?
    }

    /// Do it here, whatever place it names. For a text, that's clicked first.
    pub async fn act_at(&mut self, act: &Act, (left, top): (f64, f64)) -> Result<()> {
        let mut act = act.clone();
        match &mut act {
            Act::Click { x, y, .. }
            | Act::DoubleClick { x, y, .. }
            | Act::Move { x, y }
            | Act::Scroll { x, y, .. } => (*x, *y) = (left, top),
            _ => {
                let place = self.place(left, top);
                self.click(place, Button::Left.mask(), 1, &[]).await?;
            }
        }
        self.act(&act).await
    }

    /// Wait until nothing moves any longer, but not longer than this.
    pub async fn settle(&mut self, longest: Duration) -> Result<()> {
        let end = Instant::now() + longest;
        self.ask(true).await?;
        while Instant::now() < end {
            // Only the wait for something new can be cut short. Once it begins, it has to be read.
            match timeout(QUIET, self.read.fill_buf()).await {
                Ok(there) => ensure!(!there?.is_empty(), "the screen is gone"),
                Err(_quiet) => return Ok(()),
            }
            if timeout(PATIENCE, self.hear()).await?? {
                self.ask(true).await?;
            }
        }
        Ok(())
    }

    async fn click(
        &mut self,
        place: (u16, u16),
        button: u8,
        times: usize,
        keys: &[String],
    ) -> Result<()> {
        let keys = chord(keys)?;
        self.mouse = place;
        self.point(0).await?;
        sleep(TOUCH).await;
        self.hold(&keys, true).await?;
        for _ in 0..times {
            self.point(button).await?;
            sleep(TOUCH).await;
            self.point(0).await?;
            sleep(TOUCH).await;
        }
        self.hold(&keys, false).await
    }

    /// Programs only notice that something is dragged if the mouse also passes the places between.
    async fn drag(&mut self, path: &[Point]) -> Result<()> {
        let mut path = path.iter().map(|at| (at.x, at.y));
        let (x, y) = path.next().context("a path needs two places or more")?;
        self.mouse = self.place(x, y);
        self.point(0).await?;
        sleep(TOUCH).await;
        self.point(1).await?;
        sleep(TOUCH * 4).await;
        for (x, y) in path {
            let from = (f64::from(self.mouse.0), f64::from(self.mouse.1));
            for step in 1..=12 {
                let part = f64::from(step) / 12.0;
                let between = |from: f64, to: f64| from + (to - from) * part;
                self.mouse = self.place(between(from.0, x), between(from.1, y));
                self.point(1).await?;
                sleep(TOUCH).await;
            }
        }
        sleep(TOUCH * 4).await;
        self.point(0).await
    }

    /// Turn the wheel. The two buttons stand for one notch back, and one forward.
    async fn turn(&mut self, pixels: f64, back: u8, forward: u8) -> Result<()> {
        if pixels == 0.0 || !pixels.is_finite() {
            return Ok(());
        }
        let notches = (pixels.abs() / NOTCH).round().clamp(1.0, 60.0) as usize;
        let button = if pixels < 0.0 { back } else { forward };
        for _ in 0..notches {
            self.point(button).await?;
            self.point(0).await?;
            sleep(TOUCH).await;
        }
        Ok(())
    }

    /// Press the keys for a text. Other letters than those on a keyboard get lost that way, so lines
    /// with them are pasted.
    async fn write(&mut self, text: &str) -> Result<()> {
        for (place, line) in text.split('\n').enumerate() {
            if place > 0 {
                self.press(&[ENTER]).await?;
            }
            let line = line.trim_end_matches('\r');
            let is_on_keyboard = |letter| matches!(letter, '\t' | ' '..='~');
            if line.len() > LONG_LINE || !line.chars().all(is_on_keyboard) {
                self.paste(line).await?;
                continue;
            }
            for letter in line.chars() {
                self.press(&[keysym(letter)]).await?;
            }
        }
        Ok(())
    }

    /// Offer a text as what was copied last, and insert it with the keys that do so everywhere. The
    /// offer ends with this connection.
    async fn paste(&mut self, text: &str) -> Result<()> {
        self.write.write_all(&copied(text)?).await?;
        self.press(&chord(&["shift".into(), "insert".into()])?)
            .await?;
        sleep(TOUCH * 8).await;
        Ok(())
    }

    async fn press(&mut self, keys: &[u32]) -> Result<()> {
        self.hold(keys, true).await?;
        sleep(TOUCH).await;
        self.hold(keys, false).await
    }

    async fn hold(&mut self, keys: &[u32], is_down: bool) -> Result<()> {
        let mut keys = keys.to_vec();
        if !is_down {
            keys.reverse();
        }
        for key in keys {
            self.write.write_all(&key_event(key, is_down)).await?;
        }
        Ok(())
    }

    async fn point(&mut self, buttons: u8) -> Result<()> {
        self.buttons = buttons;
        let event = pointer_event(buttons, self.mouse);
        Ok(self.write.write_all(&event).await?)
    }

    /// The closest place that's on the screen.
    fn place(&self, x: f64, y: f64) -> (u16, u16) {
        let fit = |at: f64, size: u16| at.round().clamp(0.0, f64::from(size.max(1) - 1)) as u16;
        (fit(x, self.width), fit(y, self.height))
    }

    /// Ask for all of the screen, or only for what's new.
    async fn ask(&mut self, only_new: bool) -> Result<()> {
        let mut request = vec![3, only_new.into(), 0, 0, 0, 0];
        request.extend(self.width.to_be_bytes());
        request.extend(self.height.to_be_bytes());
        Ok(self.write.write_all(&request).await?)
    }

    /// Read one message. Returns whether it was about what's on the screen.
    async fn hear(&mut self) -> Result<bool> {
        let read = &mut self.read;
        match read.read_u8().await? {
            0 => {
                read.read_u8().await?;
                let mut is_picture = false;
                for _ in 0..read.read_u16().await? {
                    is_picture |= self.paint().await?;
                }
                // When all of it is asked for, it only tells how large it is, and gives it the next time.
                if !is_picture {
                    self.ask(true).await?;
                }
                return Ok(is_picture);
            }
            // Colors, which it doesn't have to know. Then a bell. Then something was copied.
            1 => {
                read.read_exact(&mut [0; 3]).await?;
                let size = usize::from(read.read_u16().await?) * 6;
                read.read_exact(&mut vec![0; size]).await?;
            }
            2 => {}
            3 => {
                read.read_exact(&mut [0; 3]).await?;
                let size = read.read_i32().await?.unsigned_abs() as usize;
                ensure!(size < 64 << 20, "the screen makes no sense");
                read.read_exact(&mut vec![0; size]).await?;
            }
            other => anyhow::bail!("the screen said something unknown: {other}"),
        }
        Ok(false)
    }

    /// Take in a part of the screen that's different now. Returns `false` if it was only about how
    /// large the screen is.
    async fn paint(&mut self) -> Result<bool> {
        let read = &mut self.read;
        let (x, y) = (read.read_u16().await?, read.read_u16().await?);
        let (width, height) = (read.read_u16().await?, read.read_u16().await?);
        let way = read.read_i32().await?;
        if way == SHAPE {
            // `x` says who wanted that, and `y` why it didn't work.
            ensure!(x != 1 || y == 0, "the screen can't be that large");
            let mut screens = vec![0; usize::from(read.read_u32().await?.to_be_bytes()[0]) * 16];
            read.read_exact(&mut screens).await?;
            self.id = screens.first_chunk().map(|id| u32::from_be_bytes(*id));
            if (self.width, self.height) != (width, height) {
                (self.width, self.height) = (width, height);
                self.pixels = vec![0; usize::from(width) * usize::from(height) * 3];
            }
            return Ok(false);
        }
        ensure!(way == 0, "the screen sent no plain pixels");
        let [x, y, width, height] = [x, y, width, height].map(usize::from);
        let all = usize::from(self.width);
        ensure!(
            x + width <= all && y + height <= self.height.into(),
            "the screen is larger than it said"
        );
        let mut row = vec![0; width * 4];
        for line in y..y + height {
            read.read_exact(&mut row).await?;
            let begin = (line * all + x) * 3;
            let (places, _) = self.pixels[begin..begin + width * 3].as_chunks_mut::<3>();
            for (place, pixel) in places.iter_mut().zip(row.as_chunks::<4>().0) {
                place.copy_from_slice(&[pixel[2], pixel[1], pixel[0]]);
            }
        }
        Ok(true)
    }
}

/// Two messages: there's a text to paste, and this is it. See "Extended Clipboard" in the protocol.
fn copied(text: &str) -> Result<Vec<u8>> {
    const TEXT: u32 = 1;
    const THERE_IS: u32 = 1 << 27;
    const HERE_IT_IS: u32 = 1 << 28;

    let mut packed = ZlibEncoder::new(Vec::new(), Compression::fast());
    packed.write_all(&u32::try_from(text.len() + 1)?.to_be_bytes())?;
    packed.write_all(text.as_bytes())?;
    packed.write_all(&[0])?;

    let mut both = Vec::new();
    for (flags, content) in [(THERE_IS, vec![]), (HERE_IT_IS, packed.finish()?)] {
        both.extend([6, 0, 0, 0]);
        both.extend((-i32::try_from(content.len() + 4)?).to_be_bytes());
        both.extend((flags | TEXT).to_be_bytes());
        both.extend(content);
    }
    Ok(both)
}

fn key_event(key: u32, is_down: bool) -> [u8; 8] {
    let [a, b, c, d] = key.to_be_bytes();
    [4, is_down.into(), 0, 0, a, b, c, d]
}

fn pointer_event(buttons: u8, (x, y): (u16, u16)) -> [u8; 6] {
    let ([a, b], [c, d]) = (x.to_be_bytes(), y.to_be_bytes());
    [5, buttons, a, b, c, d]
}

/// What X11 calls a letter.
fn keysym(letter: char) -> u32 {
    match letter {
        '\n' => ENTER,
        '\t' => 0xff09,
        '\u{20}'..='\u{7e}' | '\u{a0}'..='\u{ff}' => letter.into(),
        _ => 1 << 24 | u32::from(letter),
    }
}

/// Keys that are pressed together, such as `CTRL` and `L`. Some write them as `ctrl+l`.
fn chord(names: &[String]) -> Result<Vec<u32>> {
    let names = names.iter().flat_map(|name| match name.len() > 1 {
        true => name.split('+').collect(),
        false => vec![name.as_str()],
    });
    let names: Vec<_> = names
        .map(str::trim)
        .filter(|name| !name.is_empty())
        .collect();
    let is_alone = names.len() == 1;
    let keys = names.iter().map(|name| {
        let mut letters = name.chars();
        if let (Some(letter), None) = (letters.next(), letters.next()) {
            // With other keys, a large letter only means the key.
            let letter = if is_alone {
                letter
            } else {
                letter.to_ascii_lowercase()
            };
            return Ok(keysym(letter));
        }
        key(&name.to_lowercase()).with_context(|| format!("there's no key called '{name}'"))
    });
    keys.collect()
}

fn key(name: &str) -> Option<u32> {
    if let Some(number) = name
        .strip_prefix('f')
        .and_then(|rest| rest.parse::<u32>().ok())
    {
        return (1..=12).contains(&number).then(|| 0xffbd + number);
    }
    Some(match name {
        "enter" | "return" => ENTER,
        "tab" => 0xff09,
        "space" => 0x20,
        "backspace" => 0xff08,
        "delete" | "del" => 0xffff,
        "insert" => 0xff63,
        "esc" | "escape" => 0xff1b,
        "home" => 0xff50,
        "left" | "arrowleft" => 0xff51,
        "up" | "arrowup" => 0xff52,
        "right" | "arrowright" => 0xff53,
        "down" | "arrowdown" => 0xff54,
        "pageup" | "page_up" | "prior" => 0xff55,
        "pagedown" | "page_down" | "next" => 0xff56,
        "end" => 0xff57,
        "shift" => 0xffe1,
        "ctrl" | "control" => 0xffe3,
        "alt" | "option" => 0xffe9,
        "super" | "meta" | "cmd" | "command" | "win" | "windows" => 0xffeb,
        "menu" => 0xff67,
        "capslock" | "caps_lock" => 0xffe5,
        "plus" => 0x2b,
        "minus" => 0x2d,
        "printscreen" | "print" => 0xff61,
        _ => return None,
    })
}
