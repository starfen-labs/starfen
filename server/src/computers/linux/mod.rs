//! What runs inside a Linux computer: its own scripts, as text that Starfen sends in there.
//! Another system would get a folder of its own.

mod hold;
mod parts;
mod setup;

pub use hold::HOLD;
pub use parts::PARTS;
pub use setup::SETUP;
