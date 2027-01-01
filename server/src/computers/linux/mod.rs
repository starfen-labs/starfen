//! What runs inside a Linux computer: its own scripts, as text that Starfen sends in there.
//! Another system would get a folder of its own.

mod hold;
mod parts;
mod setup;
mod shape;

pub use hold::HOLD;
pub use parts::PARTS;
pub use setup::SETUP;
pub use shape::SHAPE;

/// How wide and how high a screen is. Agents know that, and so do the scripts in here.
pub const SIZE: (u16, u16) = (1280, 800);

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_of_them_know_how_large_a_screen_is() {
        let (width, height) = SIZE;
        assert!(SETUP.contains(&format!(" -geometry {width}x{height} ")));
        assert!(PARTS.contains(&format!("SCREEN = (0, 0, {width}, {height})")));
    }
}
