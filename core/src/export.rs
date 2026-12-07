//! Verschlüsselter Export (.kissenpost): Argon2id + XChaCha20-Poly1305.
//! Aufbau: MAGIC(8) | m_kib(4) | t(4) | p(4) | salt(16) | nonce(24) | Chiffretext
//! Der Kopf ist als zusätzliche Daten authentifiziert.

use crate::CoreError;
use argon2::{Algorithm, Argon2, Params, Version};
use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    XChaCha20Poly1305, XNonce,
};
use rand::{rngs::OsRng, RngCore};
use zeroize::Zeroizing;

const MAGIC: &[u8; 8] = b"KISSEN01";
const HEADER: usize = 60;

pub fn seal(plaintext: &[u8], password: &str) -> Result<Vec<u8>, CoreError> {
    let (m, t, p) = (64 * 1024u32, 3u32, 1u32);
    let mut salt = [0u8; 16];
    OsRng.fill_bytes(&mut salt);
    let mut nonce = [0u8; 24];
    OsRng.fill_bytes(&mut nonce);
    let key = derive(password, &salt, m, t, p)?;

    let mut out = Vec::with_capacity(HEADER + plaintext.len() + 16);
    out.extend_from_slice(MAGIC);
    out.extend_from_slice(&m.to_be_bytes());
    out.extend_from_slice(&t.to_be_bytes());
    out.extend_from_slice(&p.to_be_bytes());
    out.extend_from_slice(&salt);
    out.extend_from_slice(&nonce);

    let cipher = XChaCha20Poly1305::new_from_slice(&key[..]).map_err(|_| CoreError::Crypto)?;
    let ct = cipher
        .encrypt(XNonce::from_slice(&nonce), Payload { msg: plaintext, aad: &out[..HEADER] })
        .map_err(|_| CoreError::Crypto)?;
    out.extend_from_slice(&ct);
    Ok(out)
}

pub fn open(data: &[u8], password: &str) -> Result<Vec<u8>, CoreError> {
    if data.len() < HEADER + 16 || &data[..8] != MAGIC {
        return Err(CoreError::InvalidFormat);
    }
    let rd = |i: usize| u32::from_be_bytes([data[i], data[i + 1], data[i + 2], data[i + 3]]);
    let (m, t, p) = (rd(8), rd(12), rd(16));
    // Schutz vor manipulierten Köpfen, die das Gerät lahmlegen würden
    if m > 1024 * 1024 || t > 10 || p > 4 {
        return Err(CoreError::InvalidFormat);
    }
    let key = derive(password, &data[20..36], m, t, p)?;
    let cipher = XChaCha20Poly1305::new_from_slice(&key[..]).map_err(|_| CoreError::Crypto)?;
    cipher
        .decrypt(XNonce::from_slice(&data[36..60]), Payload { msg: &data[HEADER..], aad: &data[..HEADER] })
        .map_err(|_| CoreError::Decrypt)
}

fn derive(password: &str, salt: &[u8], m: u32, t: u32, p: u32) -> Result<Zeroizing<[u8; 32]>, CoreError> {
    let params = Params::new(m, t, p, Some(32)).map_err(|_| CoreError::InvalidFormat)?;
    let mut key = Zeroizing::new([0u8; 32]);
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params)
        .hash_password_into(password.as_bytes(), salt, &mut key[..])
        .map_err(|_| CoreError::Crypto)?;
    Ok(key)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn roundtrip() {
        let data = b"{\"status\":\"ruhe\"}";
        let sealed = seal(data, "Kissen Post 2026!").unwrap();
        assert_eq!(open(&sealed, "Kissen Post 2026!").unwrap(), data);
    }

    #[test]
    fn wrong_password_fails() {
        let sealed = seal(b"geheim", "richtig").unwrap();
        assert_eq!(open(&sealed, "falsch"), Err(CoreError::Decrypt));
    }

    #[test]
    fn tampering_fails() {
        let mut sealed = seal(b"geheim", "pw").unwrap();
        let last = sealed.len() - 1;
        sealed[last] ^= 1;
        assert_eq!(open(&sealed, "pw"), Err(CoreError::Decrypt));
    }

    #[test]
    fn hostile_header_rejected() {
        let mut sealed = seal(b"x", "pw").unwrap();
        sealed[8..12].copy_from_slice(&u32::MAX.to_be_bytes());
        assert_eq!(open(&sealed, "pw"), Err(CoreError::InvalidFormat));
    }
}
