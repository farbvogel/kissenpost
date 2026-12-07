//! Einladungscodes im Format KP-XXXX-XXXX (Crockford-Base32, 40 bit).
//!
//! Der Kurzcode ist nur ein Treffpunkt, kein Geheimnis: Mit 40 bit lässt er sich
//! aus dem gespeicherten Tag errechnen (Server, Datenbank-Leck). Er bewirkt deshalb
//! nie mehr als eine Beitrittsanfrage. Zugang gibt es erst, wenn die gepflegte
//! Person die Sicherheitsnummer verglichen und bestätigt hat (safety.rs, docs/SECURITY.md).
//! Der Server begrenzt Versuche, jeder Code gilt einmal und 24 Stunden.
//!
//! Der QR-Code trägt zusätzlich ein 256-bit-Geheimnis. Damit weist das beitretende
//! Gerät nach, dass es den QR-Code wirklich gesehen hat (`qr_proof`). Der Server kennt
//! das Geheimnis nicht und kann die Anfrage nicht fälschen.

use crate::CoreError;
use hmac::{Hmac, Mac};
use rand::{rngs::OsRng, RngCore};
use sha2::Sha256;

const ALPHABET: &[u8; 32] = b"0123456789ABCDEFGHJKMNPQRSTVWXYZ";

pub struct Invite {
    pub code: String,
    pub code_bytes: [u8; 5],
    pub secret: [u8; 32],
}

pub fn new_invite() -> Invite {
    let mut code_bytes = [0u8; 5];
    OsRng.fill_bytes(&mut code_bytes);
    let mut secret = [0u8; 32];
    OsRng.fill_bytes(&mut secret);
    Invite { code: encode_code(&code_bytes), code_bytes, secret }
}

pub fn encode_code(bytes: &[u8; 5]) -> String {
    let mut v: u64 = bytes.iter().fold(0, |acc, b| (acc << 8) | u64::from(*b));
    let mut chars = [0u8; 8];
    for c in chars.iter_mut().rev() {
        *c = ALPHABET[(v & 31) as usize];
        v >>= 5;
    }
    let s = std::str::from_utf8(&chars).expect("Alphabet ist ASCII");
    format!("KP-{}-{}", &s[..4], &s[4..])
}

/// Nimmt auch "kp 7k4q 92xm" an. Crockford: O wird 0, I und L werden 1.
pub fn parse_code(input: &str) -> Result<[u8; 5], CoreError> {
    let cleaned: String = input
        .chars()
        .filter(char::is_ascii_alphanumeric)
        .map(|c| c.to_ascii_uppercase())
        .collect();
    let body = cleaned.strip_prefix("KP").ok_or(CoreError::InvalidFormat)?;
    if body.len() != 8 {
        return Err(CoreError::InvalidFormat);
    }
    let mut v: u64 = 0;
    for c in body.bytes() {
        let c = match c {
            b'O' => b'0',
            b'I' | b'L' => b'1',
            x => x,
        };
        let idx = ALPHABET.iter().position(|&a| a == c).ok_or(CoreError::InvalidFormat)?;
        v = (v << 5) | idx as u64;
    }
    let mut out = [0u8; 5];
    for b in out.iter_mut().rev() {
        *b = (v & 0xff) as u8;
        v >>= 8;
    }
    Ok(out)
}

/// Kennung, die der Server speichert. Beide Seiten berechnen sie allein aus dem Code.
pub fn server_tag(code_bytes: &[u8; 5]) -> [u8; 32] {
    let mut mac = <Hmac<Sha256> as Mac>::new_from_slice(code_bytes).expect("HMAC nimmt jede Schlüssellänge");
    mac.update(b"kissenpost-invite-v1");
    mac.finalize().into_bytes().into()
}

fn qr_mac(secret: &[u8; 32], request: &[u8]) -> Hmac<Sha256> {
    let mut mac = <Hmac<Sha256> as Mac>::new_from_slice(secret).expect("HMAC nimmt jede Schlüssellänge");
    mac.update(b"kissenpost-invite-qr-v1");
    mac.update(request);
    mac
}

/// Nachweis für den QR-Weg über die gesamte Beitrittsanfrage (Schlüssel, Festlegung, Name).
pub fn qr_proof(secret: &[u8; 32], request: &[u8]) -> [u8; 32] {
    qr_mac(secret, request).finalize().into_bytes().into()
}

/// Prüfung auf dem Gerät der gepflegten Person, in konstanter Zeit.
pub fn qr_proof_ok(secret: &[u8; 32], request: &[u8], proof: &[u8]) -> bool {
    qr_mac(secret, request).verify_slice(proof).is_ok()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip() {
        for _ in 0..200 {
            let i = new_invite();
            assert_eq!(parse_code(&i.code).unwrap(), i.code_bytes);
        }
    }

    #[test]
    fn accepts_messy_input() {
        let i = new_invite();
        let messy = i.code.to_lowercase().replace('-', " ");
        assert_eq!(parse_code(&messy).unwrap(), i.code_bytes);
    }

    #[test]
    fn rejects_wrong_input() {
        assert_eq!(parse_code("KP-1234"), Err(CoreError::InvalidFormat));
        assert_eq!(parse_code("XX-1234-5678"), Err(CoreError::InvalidFormat));
        assert_eq!(parse_code("KP-1234-567U"), Err(CoreError::InvalidFormat));
    }

    #[test]
    fn tag_from_code_alone() {
        let i = new_invite();
        assert_eq!(server_tag(&i.code_bytes), server_tag(&parse_code(&i.code).unwrap()));
        assert_ne!(server_tag(&i.code_bytes), server_tag(&new_invite().code_bytes));
    }

    #[test]
    fn qr_proof_needs_secret_and_request() {
        let i = new_invite();
        let p = qr_proof(&i.secret, b"anfrage");
        assert!(qr_proof_ok(&i.secret, b"anfrage", &p));
        assert!(!qr_proof_ok(&i.secret, b"andere", &p));
        assert!(!qr_proof_ok(&new_invite().secret, b"anfrage", &p));
        assert!(!qr_proof_ok(&i.secret, b"anfrage", &p[..31]));
    }
}
