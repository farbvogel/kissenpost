//! Kissenpost Kern. Alles, was auf allen Plattformen gleich sein muss,
//! lebt hier und wird über flutter_rust_bridge an die App gereicht.
//! Regel: keine eigene Kryptografie, nur geprüfte Bibliotheken.

pub mod error;
pub mod export;
pub mod invite;
pub mod recovery;
pub mod safety;

pub use error::CoreError;

pub fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}
