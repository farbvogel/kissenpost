//! Kissenpost Kern. Alles, was auf allen Plattformen gleich sein muss,
//! lebt hier und wird über eine kleine C-Schnittstelle (ffi.rs) an die App gereicht.
//! Regel: keine eigene Kryptografie, nur geprüfte Bibliotheken.

pub mod doc;
pub mod engine;
pub mod error;
pub mod export;
pub mod ffi;
pub mod invite;
pub mod recovery;
pub mod safety;

pub use error::CoreError;

pub fn version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}
