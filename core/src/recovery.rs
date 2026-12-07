//! Wiederherstellungsschlüssel: 12 Wörter aus einer deutschen Liste mit
//! genau 2048 Wörtern. 128 bit Zufall plus 4 bit Prüfsumme (wie BIP-39).
//! Die Liste liegt in core/assets/wordlist_de.txt und muss die Regeln
//! in Wordlist::parse erfüllen (siehe docs/SECURITY.md).

use crate::CoreError;
use hkdf::Hkdf;
use rand::{rngs::OsRng, RngCore};
use sha2::{Digest, Sha256};
use std::collections::HashSet;
use zeroize::Zeroizing;

pub struct Wordlist {
    words: Vec<String>,
}

impl Wordlist {
    /// Genau 2048 Wörter, 4 bis 8 Kleinbuchstaben ohne Umlaute,
    /// die ersten 4 Buchstaben jedes Worts sind eindeutig.
    pub fn parse(text: &str) -> Result<Self, CoreError> {
        let words: Vec<String> = text
            .lines()
            .map(|l| l.trim().to_lowercase())
            .filter(|l| !l.is_empty())
            .collect();
        if words.len() != 2048 {
            return Err(CoreError::BadWordlist);
        }
        let mut prefixes = HashSet::new();
        for w in &words {
            if !(4..=8).contains(&w.len()) || !w.bytes().all(|c| c.is_ascii_lowercase()) {
                return Err(CoreError::BadWordlist);
            }
            if !prefixes.insert(w[..4].to_string()) {
                return Err(CoreError::BadWordlist);
            }
        }
        Ok(Self { words })
    }

    /// Die mitgelieferte deutsche Liste. Sie ist Teil des Formats: Wörter nie ändern oder umsortieren,
    /// sonst lassen sich bestehende Schlüssel nicht mehr eingeben.
    pub fn german() -> Self {
        Self::parse(include_str!("../assets/wordlist_de.txt")).expect("assets/wordlist_de.txt erfüllt die Regeln nicht")
    }

    /// Die ersten 4 Buchstaben reichen zum Erkennen.
    fn index(&self, word: &str) -> Option<usize> {
        let w = word.trim().to_lowercase();
        if w.len() < 4 || !w.is_ascii() {
            return None;
        }
        self.words.iter().position(|x| x[..4] == w[..4])
    }
}

pub fn new_entropy() -> Zeroizing<[u8; 16]> {
    let mut e = Zeroizing::new([0u8; 16]);
    OsRng.fill_bytes(&mut e[..]);
    e
}

fn bit(bytes: &[u8], i: usize) -> u16 {
    u16::from((bytes[i / 8] >> (7 - i % 8)) & 1)
}

pub fn to_words(entropy: &[u8; 16], list: &Wordlist) -> Vec<String> {
    let mut buf = Zeroizing::new([0u8; 17]);
    buf[..16].copy_from_slice(entropy);
    buf[16] = Sha256::digest(entropy)[0] & 0xF0;
    (0..12)
        .map(|w| {
            let idx = (0..11).fold(0u16, |acc, b| (acc << 1) | bit(&buf[..], w * 11 + b));
            list.words[idx as usize].clone()
        })
        .collect()
}

pub fn from_words(words: &[&str], list: &Wordlist) -> Result<Zeroizing<[u8; 16]>, CoreError> {
    if words.len() != 12 {
        return Err(CoreError::InvalidFormat);
    }
    let mut buf = Zeroizing::new([0u8; 17]);
    for (w, word) in words.iter().enumerate() {
        let idx = list.index(word).ok_or(CoreError::UnknownWord)? as u16;
        for b in 0..11 {
            if (idx >> (10 - b)) & 1 == 1 {
                let i = w * 11 + b;
                buf[i / 8] |= 1 << (7 - i % 8);
            }
        }
    }
    let mut e = Zeroizing::new([0u8; 16]);
    e.copy_from_slice(&buf[..16]);
    if Sha256::digest(&e[..])[0] & 0xF0 != buf[16] & 0xF0 {
        return Err(CoreError::BadChecksum);
    }
    Ok(e)
}

fn derive(entropy: &[u8; 16], info: &[u8]) -> Zeroizing<[u8; 32]> {
    let hk = Hkdf::<Sha256>::new(Some(b"kissenpost-backup-v1"), entropy);
    let mut k = Zeroizing::new([0u8; 32]);
    hk.expand(info, &mut k[..]).expect("32 Byte sind gültig");
    k
}

/// Schlüssel für das verschlüsselte Backup.
pub fn backup_key(entropy: &[u8; 16]) -> Zeroizing<[u8; 32]> {
    derive(entropy, b"backup-key")
}

/// Ablage-Kennung des Backups auf dem Server. Der Server kann sie keiner Person zuordnen.
pub fn backup_id(entropy: &[u8; 16]) -> [u8; 32] {
    *derive(entropy, b"backup-id")
}

#[cfg(test)]
mod tests {
    use super::*;

    fn test_list() -> Wordlist {
        let text: String = (0..2048u32)
            .map(|i| {
                let mut n = i;
                let mut s = String::new();
                for _ in 0..4 {
                    s.insert(0, (b'a' + (n % 26) as u8) as char);
                    n /= 26;
                }
                s + "en\n"
            })
            .collect();
        Wordlist::parse(&text).unwrap()
    }

    #[test]
    fn roundtrip() {
        let l = test_list();
        for _ in 0..50 {
            let e = new_entropy();
            let w = to_words(&e, &l);
            let refs: Vec<&str> = w.iter().map(String::as_str).collect();
            assert_eq!(*from_words(&refs, &l).unwrap(), *e);
        }
    }

    #[test]
    fn prefix_is_enough() {
        let l = test_list();
        let e = new_entropy();
        let w = to_words(&e, &l);
        let short: Vec<String> = w.iter().map(|x| x[..4].to_uppercase()).collect();
        let refs: Vec<&str> = short.iter().map(String::as_str).collect();
        assert_eq!(*from_words(&refs, &l).unwrap(), *e);
    }

    #[test]
    fn checksum_detects_error() {
        let l = test_list();
        let e = [7u8; 16];
        let mut w = to_words(&e, &l);
        let last = l.index(&w[11]).unwrap() ^ 1; // kippt ein Prüfsummen-Bit
        w[11] = l.words[last].clone();
        let refs: Vec<&str> = w.iter().map(String::as_str).collect();
        assert_eq!(from_words(&refs, &l).unwrap_err(), CoreError::BadChecksum);
    }

    #[test]
    fn rejects_bad_lists() {
        assert!(Wordlist::parse("haus\nmaus\n").is_err());
    }

    #[test]
    fn real_list_roundtrip() {
        let l = Wordlist::german();
        let e = new_entropy();
        let w = to_words(&e, &l);
        let refs: Vec<&str> = w.iter().map(String::as_str).collect();
        assert_eq!(*from_words(&refs, &l).unwrap(), *e);
    }
}
