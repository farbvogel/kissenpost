use thiserror::Error;

#[derive(Debug, Error, PartialEq, Eq)]
pub enum CoreError {
    #[error("ungültiges Format")]
    InvalidFormat,
    #[error("Prüfsumme stimmt nicht")]
    BadChecksum,
    #[error("unbekanntes Wort")]
    UnknownWord,
    #[error("Wortliste ungültig")]
    BadWordlist,
    #[error("Entschlüsselung fehlgeschlagen")]
    Decrypt,
    #[error("Kryptofehler")]
    Crypto,
}
