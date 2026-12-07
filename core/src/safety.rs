//! Sicherheitsnummer zum persönlichen Vergleichen, als Commit-Reveal-Verfahren
//! (Short Authentication String, wie bei ZRTP und der Matrix-Geräteprüfung).
//!
//! Eine feste Nummer aus beiden Schlüsseln wäre mit 12 Ziffern zu kurz: Ein
//! böswilliger Server könnte Schlüssel durchprobieren, bis beide Seiten dieselbe
//! Nummer sehen. Deshalb fließt auf beiden Seiten ein frischer Zufallswert ein,
//! und die erste Seite legt sich fest, bevor sie den Wert der zweiten kennt:
//!
//! 1. Gerät B (tritt bei oder lässt sich prüfen) wählt `nonce_b` und sendet
//!    `commit(key_b, nonce_b)`.
//! 2. Gerät A antwortet mit `key_a` und `nonce_a`.
//! 3. Gerät B legt `key_b` und `nonce_b` offen. A prüft mit `opens`.
//! 4. Beide zeigen `safety_number(...)`. Die Menschen vergleichen die Zahl.
//!
//! Ein Angreifer in der Mitte hat damit genau einen Versuch mit der
//! Trefferchance 1 zu 10^12, egal wie viel er rechnet. Die Nummer gilt nur für
//! diesen einen Vergleich. Bei jeder neuen Prüfung entsteht eine neue.

use rand::{rngs::OsRng, RngCore};
use sha2::{Digest, Sha256};

pub fn new_nonce() -> [u8; 32] {
    let mut n = [0u8; 32];
    OsRng.fill_bytes(&mut n);
    n
}

fn put(h: &mut Sha256, field: &[u8]) {
    h.update((field.len() as u32).to_be_bytes());
    h.update(field);
}

/// Schritt 1: Festlegung auf Schlüssel und Zufallswert, ohne sie zu zeigen.
pub fn commit(key: &[u8], nonce: &[u8; 32]) -> [u8; 32] {
    let mut h = Sha256::new();
    h.update(b"kissenpost-sas-commit-v1");
    put(&mut h, key);
    put(&mut h, nonce);
    h.finalize().into()
}

/// Schritt 3: Passt die Offenlegung zur Festlegung? Bei `false` sofort abbrechen.
pub fn opens(commitment: &[u8; 32], key: &[u8], nonce: &[u8; 32]) -> bool {
    let c = commit(key, nonce);
    c.iter().zip(commitment).fold(0u8, |acc, (x, y)| acc | (x ^ y)) == 0
}

/// 12 Ziffern in vier Dreiergruppen, z. B. "482 913 075 266".
/// `context` bindet die Nummer an den Vorgang (Einladungs-Tag oder Gruppen-ID).
/// Reihenfolge fest: erst das Gerät, das sich festgelegt hat (B), dann das antwortende (A).
pub fn safety_number(context: &[u8], key_b: &[u8], nonce_b: &[u8; 32], key_a: &[u8], nonce_a: &[u8; 32]) -> String {
    let mut h = Sha256::new();
    h.update(b"kissenpost-sas-v1");
    put(&mut h, context);
    put(&mut h, key_b);
    put(&mut h, nonce_b);
    put(&mut h, key_a);
    put(&mut h, nonce_a);
    let d = h.finalize();
    let n = u64::from_be_bytes(d[..8].try_into().expect("8 Byte")) % 1_000_000_000_000;
    let s = format!("{n:012}");
    format!("{} {} {} {}", &s[0..3], &s[3..6], &s[6..9], &s[9..12])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn same_on_both_devices() {
        let (nb, na) = (new_nonce(), new_nonce());
        let c = commit(b"mira", &nb);
        assert!(opens(&c, b"mira", &nb));
        assert_eq!(safety_number(b"inv", b"mira", &nb, b"anke", &na), safety_number(b"inv", b"mira", &nb, b"anke", &na));
    }

    #[test]
    fn commitment_binds_key_and_nonce() {
        let nb = new_nonce();
        let c = commit(b"mira", &nb);
        assert!(!opens(&c, b"tom", &nb));
        assert!(!opens(&c, b"mira", &new_nonce()));
    }

    #[test]
    fn differs_for_other_input() {
        let (nb, na) = (new_nonce(), new_nonce());
        let base = safety_number(b"inv", b"mira", &nb, b"anke", &na);
        assert_ne!(base, safety_number(b"inv", b"mira", &nb, b"tom", &na));
        assert_ne!(base, safety_number(b"inv", b"mira", &nb, b"anke", &new_nonce()));
        assert_ne!(base, safety_number(b"other", b"mira", &nb, b"anke", &na));
    }

    #[test]
    fn fields_cannot_shift() {
        let n = [1u8; 32];
        assert_ne!(safety_number(b"ab", b"c", &n, b"d", &n), safety_number(b"a", b"bc", &n, b"d", &n));
    }

    #[test]
    fn format() {
        let s = safety_number(b"x", b"a", &[0u8; 32], b"b", &[1u8; 32]);
        assert_eq!(s.len(), 15);
        assert!(s.split(' ').all(|g| g.len() == 3 && g.bytes().all(|c| c.is_ascii_digit())));
    }
}
