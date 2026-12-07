//! Die Maschine hinter der App: Geräte-Identität, verschlüsselter Speicher, MLS-Gruppe des Kreises,
//! Einladung mit Sicherheitsnummer, Abgleich über den Relay.
//!
//! Ohne eigenes Netzwerk ("sans IO"): `poll()` liefert die nächste HTTP-Anfrage an den Relay,
//! die App führt sie aus und meldet das Ergebnis mit `complete()`. Dadurch liegt die gesamte
//! Protokoll-Logik hier und lässt sich ohne App gegen einen echten Relay testen.
//!
//! Kryptografie: ausschließlich OpenMLS (RFC 9420) und RustCrypto. Der Relay sieht nur Chiffretext.

use crate::{doc, invite, safety, CoreError};
use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use chacha20poly1305::{
    aead::{Aead, KeyInit, Payload},
    XChaCha20Poly1305, XNonce,
};
use hkdf::Hkdf;
use openmls::prelude::{tls_codec::Deserialize as _, tls_codec::Serialize as _, *};
use openmls_basic_credential::SignatureKeyPair;
use openmls_rust_crypto::OpenMlsRustCrypto;
use rand::{rngs::OsRng, RngCore};
use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use sha2::Sha256;
use std::{
    collections::{BTreeMap, VecDeque},
    path::PathBuf,
    time::{SystemTime, UNIX_EPOCH},
};
use zeroize::Zeroize;

const CIPHERSUITE: Ciphersuite = Ciphersuite::MLS_128_DHKEMX25519_CHACHA20POLY1305_SHA256_Ed25519;
const FILE_MAGIC: &[u8; 4] = b"KPS1";
/// Kennung einer Sicherung (.kissenpost)
const BACKUP_MAGIC: &[u8; 4] = b"KPB1";
const AUTH_CONTEXT: &[u8] = b"kissenpost-auth-v1";
/// Alte Epochen nur für Nachzügler aufheben. Wenig = starke Forward Secrecy.
const MAX_PAST_EPOCHS: usize = 3;
const ROTATE_AFTER_MS: i64 = 24 * 3600 * 1000;
const INVITE_TTL_MS: i64 = 24 * 3600 * 1000;
const TOKEN_MARGIN_MS: i64 = 60_000;
/// Nachrichten an den Relay dürfen 64 KB groß sein. Mit Reserve für Base64 und MLS-Rahmen.
const MAX_PLAINTEXT: usize = 30_000;

// ---------------------------------------------------------------------------------------------
// Gespeicherter Zustand (liegt nur verschlüsselt auf dem Gerät)
// ---------------------------------------------------------------------------------------------

#[derive(Serialize, Deserialize, Default)]
struct Persist {
    v: u32,
    device_id: String,
    /// Ed25519-Seed: Anmeldung am Relay und MLS-Credential
    seed: Vec<u8>,
    relay: Option<String>,
    platform: String,
    registered: bool,
    /// Einstellungen nur für dieses Gerät (Darstellung, Name, Rolle)
    local: Map<String, Value>,
    circle: Option<Circle>,
    join: Option<Join>,
    invites: Vec<InviteState>,
    tasks: VecDeque<Task>,
    push_token: Option<String>,
    push_dirty: bool,
    /// App-Sperre (PIN als Argon2id-Hash)
    #[serde(default)]
    lock: Option<Lock>,
    /// Aus einer Sicherung eingespielt. Dann kann der Stand im Kreis schon weiter sein, als dieses
    /// Gerät je einholen kann (siehe `ingest`).
    #[serde(default)]
    restored: bool,
    /// Schlüsselmaterial von OpenMLS
    mls: Vec<(String, String)>,
}

impl Drop for Persist {
    fn drop(&mut self) {
        self.seed.zeroize();
    }
}

#[derive(Serialize, Deserialize, Clone)]
struct Lock {
    salt: Vec<u8>,
    hash: Vec<u8>,
    fails: u32,
    /// Nächster Versuch frühestens (Millisekunden)
    until: i64,
}

fn pin_hash(pin: &str, salt: &[u8]) -> Result<Vec<u8>, CoreError> {
    use argon2::{Algorithm, Argon2, Params, Version};
    // 19 MiB, 2 Durchläufe (OWASP-Empfehlung für Argon2id). Eine PIN ist kurz: Der eigentliche Schutz
    // gegen Durchprobieren sind die Wartezeiten und dass der Hash nur verschlüsselt auf dem Gerät liegt.
    let params = Params::new(19 * 1024, 2, 1, Some(32)).map_err(|_| CoreError::Crypto)?;
    let mut out = vec![0u8; 32];
    Argon2::new(Algorithm::Argon2id, Version::V0x13, params).hash_password_into(pin.as_bytes(), salt, &mut out).map_err(|_| CoreError::Crypto)?;
    Ok(out)
}

fn valid_pin(pin: &str) -> bool {
    (4..=8).contains(&pin.len()) && pin.chars().all(|c| c.is_ascii_digit())
}

#[derive(Serialize, Deserialize, Default)]
struct Circle {
    group_id: String,
    last_seq: i64,
    doc: doc::Doc,
    outbox: Vec<Out>,
    /// Eigene, schon gesendete Änderungen: werden an ihrer Stelle in der Reihenfolge des Servers angewendet
    sent: BTreeMap<i64, Vec<doc::Op>>,
    last_rotation: i64,
    /// Neu beigetreten: wartet auf den Stand des Kreises
    fresh: bool,
    removed: bool,
    /// Entschlüsselungsfehler seit dem Start (ohne Inhalte)
    errors: u32,
}

#[derive(Serialize, Deserialize, Clone)]
struct Out {
    id: String,
    ops: Vec<doc::Op>,
    urgent: bool,
    notify: bool,
    /// Schon verschlüsselt (für Wiederholungen ohne neuen Schlüsselschritt)
    ct: Option<(u64, String)>,
}

#[derive(Serialize, Deserialize, Clone, PartialEq, Debug)]
enum JoinState {
    Requested,
    WaitingReply,
    WaitingAdmit,
    Failed(String),
}

#[derive(Serialize, Deserialize, Clone)]
struct Join {
    code: Vec<u8>,
    secret: Option<Vec<u8>>,
    nonce_b: Vec<u8>,
    state: JoinState,
    group_id: Option<String>,
    key_a: Option<Vec<u8>>,
    safety: Option<String>,
    circle_name: Option<String>,
    request: String,
    /// Die eingeladene Person hat bestätigt, dass die Sicherheitsnummer auf beiden Geräten gleich ist
    /// (beim QR-Weg nicht nötig: dort beweist das Geheimnis aus dem Code, wer antwortet)
    #[serde(default)]
    confirmed: bool,
}

#[derive(Serialize, Deserialize, Clone, PartialEq, Debug)]
enum InvState {
    Open,
    Replied,
    Ready,
    Admitting,
    Done,
    Failed(String),
}

#[derive(Serialize, Deserialize, Clone)]
struct InviteState {
    id: String,
    code: Vec<u8>,
    secret: Vec<u8>,
    role: String,
    expires_at: i64,
    posted: bool,
    state: InvState,
    nonce_a: Vec<u8>,
    req: Option<JoinRequest>,
    safety: Option<String>,
    /// QR-Weg mit gültigem Nachweis: Vergleich der Sicherheitsnummer ist freiwillig
    qr_ok: bool,
    /// Die Anfrage war mit dem QR-Geheimnis verschlüsselt
    #[serde(default)]
    with_secret: bool,
}

#[derive(Serialize, Deserialize, Clone)]
struct JoinRequest {
    device_id: String,
    name: String,
    key_b: Vec<u8>,
    key_package: Vec<u8>,
    commit: Vec<u8>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
enum CommitKind {
    Add { invite_id: String },
    Remove { device_id: String },
    Update,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
struct CommitOut {
    epoch: u64,
    commit: String,
    welcome: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
enum Task {
    CreateGroup,
    PostInvite { id: String },
    DeleteInvite { id: String },
    PollRequests { id: String },
    PutReply { id: String, payload: String },
    Redeem,
    PollReply,
    Reveal { payload: String },
    FetchWelcome,
    PutMember { device_id: String },
    PutAdmin { device_id: String },
    Commit { kind: CommitKind, out: Option<CommitOut> },
    PostWelcome { to: String, welcome: String, epoch: u64 },
    DeleteMember { device_id: String },
    Fetch,
    Leave,
}

/// Was gerade unterwegs ist (nicht gespeichert: nach einem Neustart wird neu entschieden)
enum Inflight {
    Register,
    Challenge,
    Verify,
    Push,
    Task(Task),
    Send { out_id: String },
}

#[derive(Serialize, Debug, Clone, PartialEq)]
pub struct HttpRequest {
    pub id: u64,
    pub method: &'static str,
    pub path: String,
    pub body: Option<Value>,
    pub auth: Option<String>,
}

pub struct Engine {
    path: PathBuf,
    key: [u8; 32],
    p: Persist,
    provider: OpenMlsRustCrypto,
    signer: SignatureKeyPair,
    group: Option<MlsGroup>,
    token: Option<(String, i64)>,
    nonce: Option<Vec<u8>>,
    inflight: Option<(u64, Inflight)>,
    next_id: u64,
    /// Seit dem letzten `take_events` angewendete fremde Änderungen (für Mitteilungen)
    events: Vec<Value>,
    clock_offset_ms: i64,
    dirty: bool,
}

impl Drop for Engine {
    fn drop(&mut self) {
        self.key.zeroize();
    }
}

fn b64(data: &[u8]) -> String {
    B64.encode(data)
}

fn unb64(s: &str) -> Result<Vec<u8>, CoreError> {
    B64.decode(s).map_err(|_| CoreError::InvalidFormat)
}

fn random<const N: usize>() -> [u8; N] {
    let mut b = [0u8; N];
    OsRng.fill_bytes(&mut b);
    b
}

/// Zufällige UUID (Version 4) ohne zusätzliche Bibliothek.
pub fn new_uuid() -> String {
    let mut b: [u8; 16] = random();
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    let h: String = b.iter().map(|x| format!("{x:02x}")).collect();
    format!("{}-{}-{}-{}-{}", &h[0..8], &h[8..12], &h[12..16], &h[16..20], &h[20..32])
}

fn rfc3339(ms: i64) -> String {
    // Tage seit 1970 nach Howard Hinnant, ohne Zeitbibliothek
    let secs = ms.div_euclid(1000);
    let (days, rem) = (secs.div_euclid(86_400), secs.rem_euclid(86_400));
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = yoe + era * 400 + i64::from(m <= 2);
    format!("{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z", rem / 3600, rem % 3600 / 60, rem % 60)
}

// ---------------------------------------------------------------------------------------------
// Verschlüsselung der Einladungs-Nachrichten (Anfrage, Antwort, Offenlegung)
// ---------------------------------------------------------------------------------------------

/// Schlüssel aus Kurzcode und (beim QR-Weg) Geheimnis. Der Kurzcode allein schützt nur vor
/// beiläufigem Mitlesen: Sicherheit entsteht durch die Sicherheitsnummer bzw. das QR-Geheimnis.
fn invite_key(code: &[u8], secret: Option<&[u8]>) -> [u8; 32] {
    let mut ikm = code.to_vec();
    if let Some(s) = secret {
        ikm.extend_from_slice(s);
    }
    let hk = Hkdf::<Sha256>::new(Some(b"kissenpost-invite-payload-v1"), &ikm);
    let mut key = [0u8; 32];
    hk.expand(b"key", &mut key).expect("32 Byte sind eine gültige Länge");
    ikm.zeroize();
    key
}

fn seal(key: &[u8; 32], aad: &[u8], plain: &[u8]) -> Result<Vec<u8>, CoreError> {
    let nonce: [u8; 24] = random();
    let cipher = XChaCha20Poly1305::new(key.into());
    let ct = cipher.encrypt(XNonce::from_slice(&nonce), Payload { msg: plain, aad }).map_err(|_| CoreError::Crypto)?;
    let mut out = nonce.to_vec();
    out.extend_from_slice(&ct);
    Ok(out)
}

fn unseal(key: &[u8; 32], aad: &[u8], data: &[u8]) -> Result<Vec<u8>, CoreError> {
    if data.len() < 24 + 16 {
        return Err(CoreError::Decrypt);
    }
    let (nonce, ct) = data.split_at(24);
    let cipher = XChaCha20Poly1305::new(key.into());
    cipher.decrypt(XNonce::from_slice(nonce), Payload { msg: ct, aad }).map_err(|_| CoreError::Decrypt)
}

/// Neuer zufälliger Schlüssel für den Gerätespeicher. Die App legt ihn im Schlüsselspeicher
/// des Betriebssystems ab (Keychain, Android Keystore).
pub fn new_storage_key() -> [u8; 32] {
    random()
}

// ---------------------------------------------------------------------------------------------

impl Engine {
    /// Öffnet den Speicher oder legt ihn an (neue Geräte-Identität).
    pub fn open(path: impl Into<PathBuf>, key: [u8; 32], platform: &str) -> Result<Self, CoreError> {
        let path = path.into();
        let (p, is_new) = match std::fs::read(&path) {
            Ok(data) => {
                if data.len() < 4 || &data[..4] != FILE_MAGIC {
                    return Err(CoreError::InvalidFormat);
                }
                let plain = unseal(&key, FILE_MAGIC, &data[4..])?;
                (serde_json::from_slice::<Persist>(&plain).map_err(|_| CoreError::InvalidFormat)?, false)
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => {
                let seed: [u8; 32] = random();
                let mut p = Persist::default();
                p.v = 1;
                p.device_id = new_uuid();
                p.seed = seed.to_vec();
                p.platform = platform.to_string();
                (p, true)
            }
            Err(_) => return Err(CoreError::Storage),
        };
        let provider = OpenMlsRustCrypto::default();
        {
            let mut values = provider.storage().values.write().map_err(|_| CoreError::Storage)?;
            for (k, v) in &p.mls {
                values.insert(unb64(k)?, unb64(v)?);
            }
        }
        let sk = ed25519_dalek::SigningKey::from_bytes(p.seed.as_slice().try_into().map_err(|_| CoreError::InvalidFormat)?);
        let signer = SignatureKeyPair::from_raw(SignatureScheme::ED25519, p.seed.clone(), sk.verifying_key().as_bytes().to_vec());
        let group = match &p.circle {
            Some(c) => MlsGroup::load(provider.storage(), &GroupId::from_slice(c.group_id.as_bytes())).map_err(|_| CoreError::Storage)?,
            None => None,
        };
        let mut e = Engine {
            path,
            key,
            p,
            provider,
            signer,
            group,
            token: None,
            nonce: None,
            inflight: None,
            next_id: 1,
            events: Vec::new(),
            clock_offset_ms: 0,
            dirty: is_new,
        };
        e.save()?;
        Ok(e)
    }

    fn now(&self) -> i64 {
        let ms = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_millis() as i64).unwrap_or(0);
        ms + self.clock_offset_ms
    }

    /// Nur für Tests: Uhr verstellen.
    pub fn advance_clock(&mut self, ms: i64) {
        self.clock_offset_ms += ms;
    }

    fn touch(&mut self) {
        self.dirty = true;
    }

    /// Schreibt den Zustand verschlüsselt und atomar auf das Gerät.
    pub fn save(&mut self) -> Result<(), CoreError> {
        if !self.dirty {
            return Ok(());
        }
        {
            let values = self.provider.storage().values.read().map_err(|_| CoreError::Storage)?;
            self.p.mls = values.iter().map(|(k, v)| (b64(k), b64(v))).collect();
        }
        let mut plain = serde_json::to_vec(&self.p).map_err(|_| CoreError::Storage)?;
        let sealed = seal(&self.key, FILE_MAGIC, &plain);
        plain.zeroize();
        let mut data = FILE_MAGIC.to_vec();
        data.extend_from_slice(&sealed?);
        let tmp = self.path.with_extension("tmp");
        std::fs::write(&tmp, &data).map_err(|_| CoreError::Storage)?;
        std::fs::rename(&tmp, &self.path).map_err(|_| CoreError::Storage)?;
        self.dirty = false;
        Ok(())
    }

    /// Zwölf neue Wörter für eine Sicherung.
    pub fn backup_words() -> Vec<String> {
        let entropy = crate::recovery::new_entropy();
        crate::recovery::to_words(&entropy, &crate::recovery::Wordlist::german())
    }

    /// Prüft zwölf Wörter (unbekanntes Wort, Tippfehler in der Prüfsumme).
    pub fn backup_check(words: &[&str]) -> Result<(), CoreError> {
        crate::recovery::from_words(words, &crate::recovery::Wordlist::german()).map(|_| ())
    }

    /// Sicherung dieses Speichers: der ganze Zustand (Identität, Kreis, Einstellungen, alles nur
    /// auf diesem Gerät Gespeicherte), verschlüsselt mit einem Schlüssel aus den zwölf Wörtern.
    /// Ohne die Wörter ist die Sicherung nicht lesbar.
    pub fn backup(&mut self, words: &[&str]) -> Result<Vec<u8>, CoreError> {
        let entropy = crate::recovery::from_words(words, &crate::recovery::Wordlist::german())?;
        let key = crate::recovery::backup_key(&entropy);
        self.dirty = true;
        self.save()?;
        let mut plain = serde_json::to_vec(&self.p).map_err(|_| CoreError::Storage)?;
        let sealed = seal(&key, BACKUP_MAGIC, &plain);
        plain.zeroize();
        let mut out = BACKUP_MAGIC.to_vec();
        out.extend_from_slice(&sealed?);
        Ok(out)
    }

    /// Spielt eine Sicherung auf diesem Gerät ein und öffnet sie. Ersetzt den Speicher unter `path`.
    /// Erst wird alles geprüft, dann geschrieben: Bei falschen Wörtern bleibt der Speicher unberührt.
    pub fn restore(path: impl Into<PathBuf>, key: [u8; 32], platform: &str, data: &[u8], words: &[&str]) -> Result<Self, CoreError> {
        let path = path.into();
        let entropy = crate::recovery::from_words(words, &crate::recovery::Wordlist::german())?;
        let backup_key = crate::recovery::backup_key(&entropy);
        if data.len() < 4 || &data[..4] != BACKUP_MAGIC {
            return Err(CoreError::InvalidFormat);
        }
        let mut plain = unseal(&backup_key, BACKUP_MAGIC, &data[4..])?;
        let parsed = serde_json::from_slice::<Persist>(&plain);
        plain.zeroize();
        let mut p = parsed.map_err(|_| CoreError::InvalidFormat)?;
        if p.v != 1 || p.device_id.len() != 36 || p.seed.len() != 32 {
            return Err(CoreError::InvalidFormat);
        }
        p.platform = platform.to_string();
        // Das Push-Token gehört zum alten Gerät, offene Einladungen und Beitritte ebenso
        p.push_token = None;
        p.push_dirty = true;
        p.restored = true;
        let mut plain = serde_json::to_vec(&p).map_err(|_| CoreError::Storage)?;
        let sealed = seal(&key, FILE_MAGIC, &plain);
        plain.zeroize();
        let mut file = FILE_MAGIC.to_vec();
        file.extend_from_slice(&sealed?);
        let tmp = path.with_extension("tmp");
        std::fs::write(&tmp, &file).map_err(|_| CoreError::Storage)?;
        std::fs::rename(&tmp, &path).map_err(|_| CoreError::Storage)?;
        Self::open(path, key, platform)
    }

    pub fn has_circle(&self) -> bool {
        self.p.circle.is_some() || self.p.join.is_some()
    }

    /// Löscht alles auf diesem Gerät (Schlüssel, Kreis, Einstellungen).
    pub fn wipe(self) -> Result<(), CoreError> {
        let _ = std::fs::remove_file(self.path.with_extension("tmp"));
        match std::fs::remove_file(&self.path) {
            Ok(()) => Ok(()),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(()),
            Err(_) => Err(CoreError::Storage),
        }
    }

    pub fn path(&self) -> &std::path::Path {
        &self.path
    }

    pub fn device_id(&self) -> &str {
        &self.p.device_id
    }

    fn public_key(&self) -> Vec<u8> {
        self.signer.public().to_vec()
    }

    fn credential(&self) -> CredentialWithKey {
        CredentialWithKey {
            credential: BasicCredential::new(self.p.device_id.as_bytes().to_vec()).into(),
            signature_key: self.signer.public().into(),
        }
    }

    fn join_config() -> MlsGroupJoinConfig {
        MlsGroupJoinConfig::builder()
            .wire_format_policy(PURE_CIPHERTEXT_WIRE_FORMAT_POLICY)
            .padding_size(64)
            .max_past_epochs(MAX_PAST_EPOCHS)
            .use_ratchet_tree_extension(true)
            .build()
    }

    fn create_config() -> MlsGroupCreateConfig {
        MlsGroupCreateConfig::builder()
            .ciphersuite(CIPHERSUITE)
            .wire_format_policy(PURE_CIPHERTEXT_WIRE_FORMAT_POLICY)
            .padding_size(64)
            .max_past_epochs(MAX_PAST_EPOCHS)
            .use_ratchet_tree_extension(true)
            .build()
    }

    // -----------------------------------------------------------------------------------------
    // Einstellungen
    // -----------------------------------------------------------------------------------------

    pub fn set_relay(&mut self, url: &str) -> Result<(), CoreError> {
        let url = url.trim().trim_end_matches('/');
        let ok = url.starts_with("https://") || url.starts_with("http://127.0.0.1") || url.starts_with("http://localhost") || url.starts_with("http://10.0.2.2");
        if !ok || url.len() > 200 || url.contains(char::is_whitespace) {
            return Err(CoreError::InvalidFormat);
        }
        if self.p.relay.as_deref() != Some(url) {
            if self.p.circle.is_some() {
                // Ein Kreis lebt auf genau einem Relay
                return Err(CoreError::State);
            }
            self.p.relay = Some(url.to_string());
            self.p.registered = false;
            self.token = None;
            self.touch();
        }
        Ok(())
    }

    pub fn set_local(&mut self, key: &str, value: Value) {
        if value.is_null() {
            self.p.local.remove(key);
        } else {
            self.p.local.insert(key.to_string(), value);
        }
        self.touch();
    }

    pub fn set_push_token(&mut self, token: Option<String>) {
        if self.p.push_token != token {
            self.p.push_token = token;
            self.p.push_dirty = true;
            self.touch();
        }
    }

    // -----------------------------------------------------------------------------------------
    // Kreis anlegen
    // -----------------------------------------------------------------------------------------

    /// Neuer Kreis. Dieses Gerät gehört der gepflegten Person und verwaltet den Kreis.
    pub fn create_circle(&mut self, circle_name: &str, my_name: &str) -> Result<(), CoreError> {
        if self.p.circle.is_some() || self.p.join.is_some() {
            return Err(CoreError::State);
        }
        let group_id = new_uuid();
        let group = MlsGroup::new_with_group_id(
            &self.provider,
            &self.signer,
            &Self::create_config(),
            GroupId::from_slice(group_id.as_bytes()),
            self.credential(),
        )
        .map_err(|_| CoreError::Crypto)?;
        self.group = Some(group);
        let now = self.now();
        let mut c = Circle { group_id, last_rotation: now, ..Default::default() };
        c.doc.admins.push(self.p.device_id.clone());
        let me = self.p.device_id.clone();
        c.doc.apply(&doc::Op::put("circle", "info", json!({ "name": circle_name }), now), &me, 0);
        c.doc.apply(&doc::Op::put("members", &me, json!({ "name": my_name, "role": "patient" }), now), &me, 0);
        self.p.circle = Some(c);
        self.p.tasks.push_back(Task::CreateGroup);
        self.touch();
        Ok(())
    }

    fn is_admin(&self) -> bool {
        self.p.circle.as_ref().is_some_and(|c| c.doc.admins.contains(&self.p.device_id))
    }

    // -----------------------------------------------------------------------------------------
    // Änderungen an den Daten des Kreises
    // -----------------------------------------------------------------------------------------

    /// Reiht Änderungen ein. Sie erscheinen sofort in `view()` und gehen verschlüsselt an den Kreis.
    pub fn submit(&mut self, mut ops: Vec<doc::Op>, urgent: bool, notify: bool) -> Result<(), CoreError> {
        let now = self.now();
        let c = self.p.circle.as_mut().ok_or(CoreError::State)?;
        if c.removed {
            return Err(CoreError::State);
        }
        for op in &mut ops {
            if op.id.is_empty() {
                op.id = new_uuid();
            }
            if op.t == 0 {
                op.t = now;
            }
            if serde_json::to_vec(op).map_err(|_| CoreError::InvalidFormat)?.len() > MAX_PLAINTEXT {
                return Err(CoreError::TooLarge);
            }
        }
        let out = Out { id: new_uuid(), ops, urgent, notify: notify || urgent, ct: None };
        if urgent {
            // Notrufe überholen alles, was noch wartet
            let pos = c.outbox.iter().position(|o| !o.urgent).unwrap_or(c.outbox.len());
            c.outbox.insert(pos, out);
        } else {
            c.outbox.push(out);
        }
        self.touch();
        Ok(())
    }

    // -----------------------------------------------------------------------------------------
    // Einladen (Gerät der gepflegten Person)
    // -----------------------------------------------------------------------------------------

    /// Neue Einladung. Rückgabe: Kennung, Kurzcode und Link für den QR-Code.
    pub fn invite_new(&mut self, role: &str) -> Result<Value, CoreError> {
        if !self.is_admin() {
            return Err(CoreError::Forbidden);
        }
        if !matches!(role, "carer" | "family" | "patient") {
            return Err(CoreError::InvalidFormat);
        }
        let inv = invite::new_invite();
        let st = InviteState {
            id: new_uuid(),
            code: inv.code_bytes.to_vec(),
            secret: inv.secret.to_vec(),
            role: role.to_string(),
            expires_at: self.now() + INVITE_TTL_MS,
            posted: false,
            state: InvState::Open,
            nonce_a: safety::new_nonce().to_vec(),
            req: None,
            safety: None,
            qr_ok: false,
            with_secret: false,
        };
        let out = Self::invite_json(&st);
        self.p.tasks.push_back(Task::PostInvite { id: st.id.clone() });
        self.p.invites.push(st);
        self.touch();
        Ok(out)
    }

    fn invite_json(i: &InviteState) -> Value {
        let code: [u8; 5] = i.code.as_slice().try_into().unwrap_or([0; 5]);
        let code = invite::encode_code(&code);
        json!({
            "id": i.id,
            "code": code,
            "link": format!("kissenpost://invite?c={}&s={}", code, base64::engine::general_purpose::URL_SAFE_NO_PAD.encode(&i.secret)),
            "role": i.role,
            "expires_at": i.expires_at,
            "posted": i.posted,
            "state": match &i.state {
                InvState::Open => "open",
                InvState::Replied => "replied",
                InvState::Ready => "ready",
                InvState::Admitting => "admitting",
                InvState::Done => "done",
                InvState::Failed(_) => "failed",
            },
            "error": if let InvState::Failed(e) = &i.state { Some(e.clone()) } else { None },
            "name": i.req.as_ref().map(|r| r.name.clone()),
            // Wer anfragt: Gerät und öffentlicher Schlüssel (für Bereiche, die automatisch zulassen)
            "device_id": i.req.as_ref().map(|r| r.device_id.clone()),
            "key": i.req.as_ref().map(|r| b64(&r.key_b)),
            "safety_number": i.safety,
            "qr_verified": i.qr_ok,
        })
    }

    /// Einladung zurückziehen oder Anfrage ablehnen.
    pub fn invite_cancel(&mut self, id: &str) -> Result<(), CoreError> {
        let pos = self.p.invites.iter().position(|i| i.id == id).ok_or(CoreError::NotFound)?;
        if self.p.invites[pos].state == InvState::Admitting {
            return Err(CoreError::State);
        }
        let inv = self.p.invites.remove(pos);
        self.p.tasks.retain(|t| !matches!(t, Task::PostInvite { id: i } | Task::PollRequests { id: i } | Task::PutReply { id: i, .. } if *i == inv.id));
        if inv.posted {
            self.p.tasks.push_back(Task::DeleteInvite { id: inv.id });
        }
        self.touch();
        Ok(())
    }

    /// Beitritt ohne Vergleich von Hand zulassen: nur wenn die Anfrage das Geheimnis aus dem Link
    /// kennt und genau von dem erwarteten Gerät mit dem erwarteten Schlüssel stammt. So lässt ein
    /// getrennter Bereich nur Geräte zu, die ein Mitglied im Pflegekreis selbst genannt hat.
    pub fn invite_admit_bound(&mut self, id: &str, device_id: &str, key_b64: &str) -> Result<(), CoreError> {
        let inv = self.p.invites.iter().find(|i| i.id == id).ok_or(CoreError::NotFound)?;
        let req = inv.req.as_ref().ok_or(CoreError::State)?;
        let key = unb64(key_b64)?;
        if !inv.qr_ok || req.device_id != device_id || key.len() != 32 || req.key_b != key {
            return Err(CoreError::Forbidden);
        }
        self.invite_admit(id)
    }

    /// Beitritt zulassen, nachdem die Sicherheitsnummer verglichen wurde.
    pub fn invite_admit(&mut self, id: &str) -> Result<(), CoreError> {
        if !self.is_admin() {
            return Err(CoreError::Forbidden);
        }
        let inv = self.p.invites.iter_mut().find(|i| i.id == id).ok_or(CoreError::NotFound)?;
        if inv.state != InvState::Ready {
            return Err(CoreError::State);
        }
        let device_id = inv.req.as_ref().ok_or(CoreError::State)?.device_id.clone();
        inv.state = InvState::Admitting;
        self.p.tasks.push_back(Task::PutMember { device_id });
        self.p.tasks.push_back(Task::Commit { kind: CommitKind::Add { invite_id: id.to_string() }, out: None });
        self.touch();
        Ok(())
    }

    /// Einem Mitglied die Mitverwaltung geben (einladen, zulassen, entfernen). So bleibt der Kreis
    /// verwaltbar, wenn das Gerät der gepflegten Person verloren geht. Lässt sich nicht zurücknehmen,
    /// außer durch Entfernen des Mitglieds.
    pub fn grant_admin(&mut self, device_id: &str) -> Result<(), CoreError> {
        if !self.is_admin() || device_id == self.p.device_id {
            return Err(CoreError::Forbidden);
        }
        self.leaf_of(device_id).ok_or(CoreError::NotFound)?;
        let c = self.p.circle.as_ref().ok_or(CoreError::State)?;
        if c.doc.admins.iter().any(|a| a == device_id) {
            return Ok(());
        }
        if !self.p.tasks.iter().any(|t| matches!(t, Task::PutAdmin { device_id: d } if d == device_id)) {
            self.p.tasks.push_back(Task::PutAdmin { device_id: device_id.to_string() });
            self.touch();
        }
        Ok(())
    }

    // -----------------------------------------------------------------------------------------
    // App-Sperre
    // -----------------------------------------------------------------------------------------

    /// PIN setzen oder ändern (4 bis 8 Ziffern). Ist schon eine gesetzt, muss die alte stimmen.
    pub fn lock_set(&mut self, old: Option<&str>, pin: &str) -> Result<(), CoreError> {
        if !valid_pin(pin) {
            return Err(CoreError::InvalidFormat);
        }
        if self.p.lock.is_some() && !self.lock_check(old.unwrap_or(""))? {
            return Err(CoreError::Forbidden);
        }
        let salt: [u8; 16] = random();
        self.p.lock = Some(Lock { hash: pin_hash(pin, &salt)?, salt: salt.to_vec(), fails: 0, until: 0 });
        self.touch();
        Ok(())
    }

    /// Sperre ausschalten. Die PIN muss stimmen.
    pub fn lock_clear(&mut self, pin: &str) -> Result<(), CoreError> {
        if self.p.lock.is_some() && !self.lock_check(pin)? {
            return Err(CoreError::Forbidden);
        }
        self.p.lock = None;
        self.touch();
        Ok(())
    }

    /// Prüft die PIN. Nach 5 Fehlversuchen wachsen die Wartezeiten (30 s, 1 min, 2 min ... höchstens 15 min).
    /// Während einer Wartezeit wird gar nicht geprüft.
    pub fn lock_check(&mut self, pin: &str) -> Result<bool, CoreError> {
        let now = self.now();
        let Some(lock) = self.p.lock.as_mut() else { return Ok(true) };
        if now < lock.until {
            return Ok(false);
        }
        let hash = pin_hash(pin, &lock.salt)?;
        // Vergleich ohne frühen Abbruch
        let same = hash.len() == lock.hash.len() && hash.iter().zip(&lock.hash).fold(0u8, |acc, (a, b)| acc | (a ^ b)) == 0;
        if same {
            lock.fails = 0;
            lock.until = 0;
        } else {
            lock.fails += 1;
            if lock.fails >= 5 {
                let wait = (30_000i64 << (lock.fails - 5).min(5)).min(15 * 60_000);
                lock.until = now + wait;
            }
        }
        self.touch();
        Ok(same)
    }

    /// Mitglied entfernen: neuer Kreisschlüssel ohne dieses Gerät, danach beim Relay austragen.
    pub fn remove_member(&mut self, device_id: &str) -> Result<(), CoreError> {
        if !self.is_admin() || device_id == self.p.device_id {
            return Err(CoreError::Forbidden);
        }
        self.leaf_of(device_id).ok_or(CoreError::NotFound)?;
        let dup = self.p.tasks.iter().any(|t| matches!(t, Task::Commit { kind: CommitKind::Remove { device_id: d }, .. } if d == device_id));
        if !dup {
            self.p.tasks.push_back(Task::Commit { kind: CommitKind::Remove { device_id: device_id.to_string() }, out: None });
            self.touch();
        }
        Ok(())
    }

    fn leaf_of(&self, device_id: &str) -> Option<LeafNodeIndex> {
        let g = self.group.as_ref()?;
        g.members().find(|m| member_id(&m.credential).as_deref() == Some(device_id)).map(|m| m.index)
    }

    // -----------------------------------------------------------------------------------------
    // Beitreten (Gerät der eingeladenen Person)
    // -----------------------------------------------------------------------------------------

    /// Beitrittsanfrage mit Kurzcode (oder Link aus dem QR-Code).
    pub fn join_begin(&mut self, code_or_link: &str, my_name: &str) -> Result<(), CoreError> {
        if self.p.circle.is_some() {
            return Err(CoreError::State);
        }
        let (code, secret) = parse_invite(code_or_link)?;
        let name = my_name.trim();
        if name.is_empty() || name.len() > 80 {
            return Err(CoreError::InvalidFormat);
        }
        // Alte, unbenutzte KeyPackages einer früheren Anfrage bleiben ungenutzt liegen
        let kp = KeyPackage::builder().build(CIPHERSUITE, &self.provider, &self.signer, self.credential()).map_err(|_| CoreError::Crypto)?;
        let kp_bytes = kp.key_package().tls_serialize_detached().map_err(|_| CoreError::Crypto)?;
        let nonce_b = safety::new_nonce();
        let key_b = self.public_key();
        let commit = safety::commit(&key_b, &nonce_b);
        let mut request = json!({
            "v": 1,
            "device_id": self.p.device_id,
            "name": name,
            "key_b": b64(&key_b),
            "key_package": b64(&kp_bytes),
            "commit": b64(&commit),
        });
        if let Some(s) = &secret {
            let body = serde_json::to_vec(&request).map_err(|_| CoreError::InvalidFormat)?;
            let s: [u8; 32] = s.as_slice().try_into().map_err(|_| CoreError::InvalidFormat)?;
            request["qr_proof"] = json!(b64(&invite::qr_proof(&s, &body)));
        }
        let tag = invite::server_tag(&code);
        let key = invite_key(&code, secret.as_deref());
        let sealed = seal(&key, &tag, &serde_json::to_vec(&request).map_err(|_| CoreError::InvalidFormat)?)?;
        self.p.join = Some(Join {
            code: code.to_vec(),
            secret,
            nonce_b: nonce_b.to_vec(),
            state: JoinState::Requested,
            group_id: None,
            key_a: None,
            safety: None,
            circle_name: None,
            request: b64(&sealed),
            confirmed: false,
        });
        self.p.tasks.retain(|t| !matches!(t, Task::Redeem | Task::PollReply | Task::Reveal { .. } | Task::FetchWelcome));
        self.p.tasks.push_back(Task::Redeem);
        self.touch();
        Ok(())
    }

    /// Die eingeladene Person bestätigt: Die Sicherheitsnummer ist auf beiden Geräten gleich.
    /// Erst danach nimmt dieses Gerät ein Welcome an. Ohne diesen Schritt könnte ein böswilliger
    /// Relay das Gerät in einen nachgebauten Kreis locken.
    pub fn join_confirm(&mut self) -> Result<(), CoreError> {
        let j = self.p.join.as_mut().ok_or(CoreError::State)?;
        if j.safety.is_none() {
            return Err(CoreError::State);
        }
        j.confirmed = true;
        self.touch();
        Ok(())
    }

    pub fn join_cancel(&mut self) {
        self.p.join = None;
        self.p.tasks.retain(|t| !matches!(t, Task::Redeem | Task::PollReply | Task::Reveal { .. } | Task::FetchWelcome));
        self.touch();
    }

    /// Kreis verlassen: den anderen Bescheid geben, beim Relay austragen, lokal löschen.
    pub fn leave(&mut self) -> Result<(), CoreError> {
        if self.p.circle.is_none() {
            return Err(CoreError::State);
        }
        if self.is_admin() {
            // Die gepflegte Person löst den Kreis über "Gerät zurücksetzen" auf
            return Err(CoreError::Forbidden);
        }
        let me = self.p.device_id.clone();
        self.submit(vec![doc::Op::patch("members", &me, json!({ "left": true }), 0)], false, false)?;
        self.p.tasks.push_back(Task::Leave);
        self.touch();
        Ok(())
    }

    // -----------------------------------------------------------------------------------------
    // Abgleich anstoßen
    // -----------------------------------------------------------------------------------------

    /// Reiht ein, was regelmäßig zu tun ist: Neues holen, Einladungen prüfen, Schlüssel erneuern.
    pub fn sync(&mut self) {
        let now = self.now();
        let has = |tasks: &VecDeque<Task>, f: &dyn Fn(&Task) -> bool| tasks.iter().any(f);
        if let Some(c) = &self.p.circle {
            if !c.removed && !has(&self.p.tasks, &|t| matches!(t, Task::Fetch | Task::CreateGroup)) {
                self.p.tasks.push_back(Task::Fetch);
            }
        }
        // Abgelaufene Einladungen verschwinden
        let before = self.p.invites.len();
        self.p.invites.retain(|i| i.expires_at > now || i.state == InvState::Admitting);
        if self.p.invites.len() != before {
            self.touch();
        }
        let polls: Vec<String> = self
            .p
            .invites
            .iter()
            .filter(|i| i.posted && matches!(i.state, InvState::Open | InvState::Replied))
            .map(|i| i.id.clone())
            .collect();
        for id in polls {
            if !has(&self.p.tasks, &|t| matches!(t, Task::PollRequests { id: i } | Task::PutReply { id: i, .. } if *i == id)) {
                self.p.tasks.push_back(Task::PollRequests { id });
            }
        }
        if let Some(j) = &self.p.join {
            let t = match j.state {
                JoinState::WaitingReply => Some(Task::PollReply),
                JoinState::WaitingAdmit if j.confirmed || j.secret.is_some() => Some(Task::FetchWelcome),
                _ => None,
            };
            if let Some(t) = t {
                if !has(&self.p.tasks, &|x| matches!(x, Task::PollReply | Task::FetchWelcome | Task::Reveal { .. })) {
                    self.p.tasks.push_back(t);
                }
            }
        }
        // Mindestens alle 24 Stunden ein neuer Kreisschlüssel. Die gepflegte Person zuerst,
        // nach 48 Stunden jedes Mitglied.
        if let (Some(c), Some(_)) = (&self.p.circle, &self.group) {
            let age = now - c.last_rotation;
            let due = if self.is_admin() { age > ROTATE_AFTER_MS } else { age > 2 * ROTATE_AFTER_MS };
            if due && !c.removed && !c.fresh && !has(&self.p.tasks, &|t| matches!(t, Task::Commit { .. } | Task::CreateGroup)) {
                self.p.tasks.push_back(Task::Commit { kind: CommitKind::Update, out: None });
                self.touch();
            }
        }
    }

    // -----------------------------------------------------------------------------------------
    // Die nächste Anfrage an den Relay
    // -----------------------------------------------------------------------------------------

    fn request(&mut self, what: Inflight, method: &'static str, path: String, body: Option<Value>, auth: bool) -> HttpRequest {
        let id = self.next_id;
        self.next_id += 1;
        self.inflight = Some((id, what));
        let auth = if auth { self.token.as_ref().map(|t| t.0.clone()) } else { None };
        HttpRequest { id, method, path, body, auth }
    }

    /// Nächste Anfrage oder `None`, wenn gerade nichts zu tun ist. Immer nur eine zur Zeit:
    /// erst `complete()` aufrufen, dann wieder `poll()`.
    pub fn poll(&mut self) -> Option<HttpRequest> {
        if self.inflight.is_some() {
            return None;
        }
        self.p.relay.as_ref()?;
        if !self.p.registered {
            let body = json!({ "device_id": self.p.device_id, "identity_key": b64(&self.public_key()), "platform": self.p.platform });
            return Some(self.request(Inflight::Register, "POST", "/v1/devices".into(), Some(body), false));
        }
        // Aufgaben ohne Anmeldung zuerst (Beitritt)
        if let Some(pos) = self.p.tasks.iter().position(|t| matches!(t, Task::Redeem | Task::PollReply | Task::Reveal { .. })) {
            if let Some(req) = self.poll_join(pos) {
                return Some(req);
            }
        }
        let needs_auth = !self.p.tasks.is_empty() || self.p.push_dirty || self.p.circle.as_ref().is_some_and(|c| !c.outbox.is_empty() && !c.removed);
        if !needs_auth {
            return None;
        }
        let now = self.now();
        if self.token.as_ref().is_none_or(|t| t.1 - TOKEN_MARGIN_MS < now) {
            self.token = None;
            return Some(match self.nonce.take() {
                Some(nonce) => {
                    let mut msg = AUTH_CONTEXT.to_vec();
                    msg.extend_from_slice(&nonce);
                    let sig = openmls_traits::signatures::Signer::sign(&self.signer, &msg).unwrap_or_default();
                    let body = json!({ "device_id": self.p.device_id, "signature": b64(&sig) });
                    self.request(Inflight::Verify, "POST", "/v1/auth/verify".into(), Some(body), false)
                }
                None => {
                    let body = json!({ "device_id": self.p.device_id });
                    self.request(Inflight::Challenge, "POST", "/v1/auth/challenge".into(), Some(body), false)
                }
            });
        }
        if self.p.push_dirty {
            let body = json!({ "push_token": self.p.push_token });
            return Some(self.request(Inflight::Push, "PUT", "/v1/devices/me/push".into(), Some(body), true));
        }
        // Notrufe gehen vor allen Verwaltungsaufgaben, außer ein Schlüsselwechsel ist gerade unterwegs
        let urgent_waiting = self.p.circle.as_ref().is_some_and(|c| c.outbox.first().is_some_and(|o| o.urgent));
        let commit_pending = self.group.as_ref().is_some_and(|g| g.pending_commit().is_some());
        if urgent_waiting && !commit_pending && !matches!(self.p.tasks.front(), Some(Task::CreateGroup)) {
            if let Some(req) = self.poll_send() {
                return Some(req);
            }
        }
        while let Some(task) = self.p.tasks.front().cloned() {
            match self.poll_task(task) {
                Some(req) => return Some(req),
                None => {
                    // Aufgabe hat sich erledigt
                    self.p.tasks.pop_front();
                    self.touch();
                }
            }
        }
        self.poll_send()
    }

    fn poll_join(&mut self, pos: usize) -> Option<HttpRequest> {
        let task = self.p.tasks[pos].clone();
        let Some(j) = &self.p.join else {
            self.p.tasks.remove(pos);
            return None;
        };
        let code: [u8; 5] = j.code.as_slice().try_into().ok()?;
        let tag = b64(&invite::server_tag(&code));
        match &task {
            Task::Redeem => {
                let body = json!({ "tag": tag, "payload": j.request });
                Some(self.request(Inflight::Task(task), "POST", "/v1/invites/redeem".into(), Some(body), false))
            }
            Task::PollReply => Some(self.request(Inflight::Task(task), "POST", "/v1/invites/reply".into(), Some(json!({ "tag": tag })), false)),
            Task::Reveal { payload } => {
                let body = json!({ "tag": tag, "payload": payload });
                Some(self.request(Inflight::Task(task), "POST", "/v1/invites/reveal".into(), Some(body), false))
            }
            _ => None,
        }
    }

    fn poll_task(&mut self, task: Task) -> Option<HttpRequest> {
        let gid = self.p.circle.as_ref().map(|c| c.group_id.clone());
        match &task {
            Task::Redeem | Task::PollReply | Task::Reveal { .. } => {
                // Wird in poll_join behandelt, hier nur zur Sicherheit
                let pos = 0;
                self.poll_join(pos)
            }
            Task::CreateGroup => {
                let body = json!({ "group_id": gid? });
                Some(self.request(Inflight::Task(task), "POST", "/v1/groups".into(), Some(body), true))
            }
            Task::PostInvite { id } => {
                let inv = self.p.invites.iter().find(|i| i.id == *id)?;
                let code: [u8; 5] = inv.code.as_slice().try_into().ok()?;
                let body = json!({
                    "invite_id": inv.id,
                    "tag": b64(&invite::server_tag(&code)),
                    "group_id": gid?,
                    // Eine Minute Luft, damit die Uhr des Servers die 24 Stunden nicht überschritten sieht
                    "expires_at": rfc3339(inv.expires_at - 60_000),
                });
                Some(self.request(Inflight::Task(task), "POST", "/v1/invites".into(), Some(body), true))
            }
            Task::DeleteInvite { id } => Some(self.request(Inflight::Task(task.clone()), "DELETE", format!("/v1/invites/{id}"), None, true)),
            Task::PollRequests { id } => {
                self.p.invites.iter().find(|i| i.id == *id)?;
                Some(self.request(Inflight::Task(task.clone()), "GET", format!("/v1/invites/{id}/requests"), None, true))
            }
            Task::PutReply { id, payload } => {
                self.p.invites.iter().find(|i| i.id == *id)?;
                let body = json!({ "payload": payload });
                Some(self.request(Inflight::Task(task.clone()), "PUT", format!("/v1/invites/{id}/reply"), Some(body), true))
            }
            Task::FetchWelcome => {
                let g = self.p.join.as_ref()?.group_id.clone()?;
                Some(self.request(Inflight::Task(task), "GET", format!("/v1/groups/{g}/messages?after=0&limit=500"), None, true))
            }
            Task::PutMember { device_id } => {
                Some(self.request(Inflight::Task(task.clone()), "PUT", format!("/v1/groups/{}/members/{device_id}", gid?), Some(json!({})), true))
            }
            Task::PutAdmin { device_id } => {
                let body = json!({ "admin": true });
                Some(self.request(Inflight::Task(task.clone()), "PUT", format!("/v1/groups/{}/members/{device_id}", gid?), Some(body), true))
            }
            Task::DeleteMember { device_id } => {
                Some(self.request(Inflight::Task(task.clone()), "DELETE", format!("/v1/groups/{}/members/{device_id}", gid?), None, true))
            }
            Task::Leave => {
                // Erst die Abschiedsnachricht senden
                if self.p.circle.as_ref().is_some_and(|c| !c.outbox.is_empty() && !c.removed) {
                    return self.poll_send().or_else(|| {
                        // Senden nicht möglich: trotzdem gehen
                        let me = self.p.device_id.clone();
                        Some(self.request(Inflight::Task(Task::Leave), "DELETE", format!("/v1/groups/{}/members/{me}", gid.clone()?), None, true))
                    });
                }
                let me = self.p.device_id.clone();
                Some(self.request(Inflight::Task(task), "DELETE", format!("/v1/groups/{}/members/{me}", gid?), None, true))
            }
            Task::Fetch => {
                let c = self.p.circle.as_ref()?;
                if c.removed {
                    return None;
                }
                let path = format!("/v1/groups/{}/messages?after={}&limit=500", c.group_id, c.last_seq);
                Some(self.request(Inflight::Task(task), "GET", path, None, true))
            }
            Task::PostWelcome { to, welcome, epoch } => {
                let body = json!({ "epoch": epoch, "ciphertext": welcome, "priority": "normal", "kind": "welcome", "to": to, "notify": true });
                Some(self.request(Inflight::Task(task.clone()), "POST", format!("/v1/groups/{}/messages", gid?), Some(body), true))
            }
            Task::Commit { kind, out } => {
                let gid = gid?;
                let epoch = self.group.as_ref()?.epoch().as_u64();
                let reuse = out.as_ref().filter(|o| o.epoch == epoch && self.group.as_ref().is_some_and(|g| g.pending_commit().is_some())).cloned();
                let out = match reuse {
                    Some(o) => o,
                    None => {
                        if let Some(g) = self.group.as_mut() {
                            let _ = g.clear_pending_commit(self.provider.storage());
                        }
                        match self.build_commit(kind) {
                            Ok(Some(o)) => {
                                if let Some(Task::Commit { out, .. }) = self.p.tasks.front_mut() {
                                    *out = Some(o.clone());
                                }
                                self.touch();
                                o
                            }
                            Ok(None) => return None,
                            Err(e) => {
                                if let CommitKind::Add { invite_id } = kind {
                                    if let Some(i) = self.p.invites.iter_mut().find(|i| i.id == *invite_id) {
                                        i.state = InvState::Failed(e.to_string());
                                    }
                                }
                                return None;
                            }
                        }
                    }
                };
                let body = json!({ "epoch": out.epoch, "ciphertext": out.commit, "priority": "normal", "kind": "commit", "notify": false });
                let task = Task::Commit { kind: kind.clone(), out: Some(out) };
                Some(self.request(Inflight::Task(task), "POST", format!("/v1/groups/{gid}/messages"), Some(body), true))
            }
        }
    }

    fn build_commit(&mut self, kind: &CommitKind) -> Result<Option<CommitOut>, CoreError> {
        let Some(group) = self.group.as_mut() else { return Ok(None) };
        let epoch = group.epoch().as_u64();
        let ser = |m: MlsMessageOut| m.tls_serialize_detached().map(|b| b64(&b)).map_err(|_| CoreError::Crypto);
        match kind {
            CommitKind::Add { invite_id } => {
                let Some(inv) = self.p.invites.iter().find(|i| i.id == *invite_id) else { return Ok(None) };
                let req = inv.req.as_ref().ok_or(CoreError::State)?;
                let kp = KeyPackageIn::tls_deserialize(&mut req.key_package.as_slice())
                    .map_err(|_| CoreError::InvalidFormat)?
                    .validate(self.provider.crypto(), ProtocolVersion::Mls10)
                    .map_err(|_| CoreError::Crypto)?;
                let (commit, welcome, _) = group.add_members(&self.provider, &self.signer, &[kp]).map_err(|_| CoreError::Crypto)?;
                Ok(Some(CommitOut { epoch, commit: ser(commit)?, welcome: Some(ser(welcome)?) }))
            }
            CommitKind::Remove { device_id } => {
                let Some(leaf) = group.members().find(|m| member_id(&m.credential).as_deref() == Some(device_id.as_str())).map(|m| m.index) else {
                    return Ok(None);
                };
                let (commit, _, _) = group.remove_members(&self.provider, &self.signer, &[leaf]).map_err(|_| CoreError::Crypto)?;
                Ok(Some(CommitOut { epoch, commit: ser(commit)?, welcome: None }))
            }
            CommitKind::Update => {
                let bundle = group.self_update(&self.provider, &self.signer, LeafNodeParameters::default()).map_err(|_| CoreError::Crypto)?;
                Ok(Some(CommitOut { epoch, commit: ser(bundle.into_commit())?, welcome: None }))
            }
        }
    }

    fn poll_send(&mut self) -> Option<HttpRequest> {
        let group = self.group.as_mut()?;
        let c = self.p.circle.as_mut()?;
        if c.removed || group.pending_commit().is_some() || !group.is_active() {
            return None;
        }
        let epoch = group.epoch().as_u64();
        let out = c.outbox.first_mut()?;
        let ct = match &out.ct {
            Some((e, ct)) if *e == epoch => ct.clone(),
            _ => {
                let plain = serde_json::to_vec(&json!({ "ops": out.ops })).ok()?;
                let msg = group.create_message(&self.provider, &self.signer, &plain).ok()?;
                let ct = b64(&msg.tls_serialize_detached().ok()?);
                out.ct = Some((epoch, ct.clone()));
                self.dirty = true;
                ct
            }
        };
        let body = json!({
            "epoch": epoch,
            "ciphertext": ct,
            "priority": if out.urgent { "urgent" } else { "normal" },
            "kind": "app",
            "notify": out.notify,
        });
        let out_id = out.id.clone();
        let path = format!("/v1/groups/{}/messages", c.group_id);
        Some(self.request(Inflight::Send { out_id }, "POST", path, Some(body), true))
    }

    // -----------------------------------------------------------------------------------------
    // Antworten des Relays
    // -----------------------------------------------------------------------------------------

    /// Ergebnis der Anfrage `id`. `status` 0 bedeutet: keine Verbindung.
    pub fn complete(&mut self, id: u64, status: u16, body: &Value) -> Result<(), CoreError> {
        let Some((inflight_id, what)) = self.inflight.take() else { return Err(CoreError::State) };
        if inflight_id != id {
            self.inflight = Some((inflight_id, what));
            return Err(CoreError::State);
        }
        if status == 0 || status >= 500 {
            // Später noch einmal. Nichts geht verloren.
            return Ok(());
        }
        if status == 401 && !matches!(what, Inflight::Verify | Inflight::Challenge) {
            self.token = None;
            return Ok(());
        }
        if status == 429 {
            // Tempolimit des Relays: die App wartet und versucht es erneut. Beitritt meldet es der Person.
            if let Inflight::Task(Task::Redeem) = what {
                self.fail_join("rate_limited");
            }
            return Ok(());
        }
        match what {
            Inflight::Register => {
                // 409: Gerät ist schon bekannt (z. B. Antwort ging verloren)
                if status == 201 || status == 409 {
                    self.p.registered = true;
                    self.touch();
                }
            }
            Inflight::Challenge => {
                if status == 200 {
                    self.nonce = body["nonce"].as_str().and_then(|s| unb64(s).ok());
                } else if status == 404 {
                    // Relay kennt das Gerät nicht (mehr): neu anmelden
                    self.p.registered = false;
                    self.touch();
                }
            }
            Inflight::Verify => {
                if status == 200 {
                    if let Some(t) = body["token"].as_str() {
                        let ttl = body["expires_in"].as_i64().unwrap_or(900);
                        self.token = Some((t.to_string(), self.now() + ttl * 1000));
                    }
                }
            }
            Inflight::Push => {
                if status == 204 {
                    self.p.push_dirty = false;
                    self.touch();
                }
            }
            Inflight::Send { out_id } => self.done_send(&out_id, status, body),
            Inflight::Task(task) => self.done_task(task, status, body)?,
        }
        self.save()
    }

    fn pop_task(&mut self, matches: impl Fn(&Task) -> bool) {
        if let Some(pos) = self.p.tasks.iter().position(matches) {
            self.p.tasks.remove(pos);
        }
        self.touch();
    }

    fn fail_join(&mut self, why: &str) {
        if let Some(j) = self.p.join.as_mut() {
            j.state = JoinState::Failed(why.to_string());
        }
        self.p.tasks.retain(|t| !matches!(t, Task::Redeem | Task::PollReply | Task::Reveal { .. } | Task::FetchWelcome));
        self.touch();
    }

    fn mark_removed(&mut self) {
        if let Some(c) = self.p.circle.as_mut() {
            c.removed = true;
            c.outbox.clear();
        }
        self.p.tasks.retain(|t| !matches!(t, Task::Fetch | Task::Commit { .. } | Task::PutMember { .. } | Task::PutAdmin { .. } | Task::PostWelcome { .. } | Task::DeleteMember { .. }));
        self.touch();
    }

    fn done_send(&mut self, out_id: &str, status: u16, body: &Value) {
        let me = self.p.device_id.clone();
        let Some(c) = self.p.circle.as_mut() else { return };
        match status {
            200 => {
                let Some(pos) = c.outbox.iter().position(|o| o.id == out_id) else { return };
                let out = c.outbox.remove(pos);
                let seq = body["seq"].as_i64().unwrap_or(0);
                if seq > c.last_seq {
                    c.sent.insert(seq, out.ops);
                } else {
                    // Der Abruf war schneller als die Antwort: jetzt anwenden
                    for op in &out.ops {
                        c.doc.apply(op, &me, seq);
                    }
                }
                self.touch();
            }
            403 | 404 | 410 => self.mark_removed(),
            413 | 400 => {
                // Diese Nachricht nimmt der Relay nie an: verwerfen, damit die Schlange nicht hängt
                c.outbox.retain(|o| o.id != out_id);
                self.touch();
            }
            _ => {}
        }
    }

    fn done_task(&mut self, task: Task, status: u16, body: &Value) -> Result<(), CoreError> {
        match task {
            Task::CreateGroup => {
                if status == 201 || status == 409 {
                    self.pop_task(|t| matches!(t, Task::CreateGroup));
                }
            }
            Task::PostInvite { id } => {
                if status == 201 || status == 409 {
                    if let Some(i) = self.p.invites.iter_mut().find(|i| i.id == id) {
                        i.posted = true;
                    }
                } else if let Some(i) = self.p.invites.iter_mut().find(|i| i.id == id) {
                    i.state = InvState::Failed(format!("relay_{status}"));
                }
                self.pop_task(|t| matches!(t, Task::PostInvite { id: i } if *i == id));
            }
            Task::DeleteInvite { id } => self.pop_task(|t| matches!(t, Task::DeleteInvite { id: i } if *i == id)),
            Task::PollRequests { id } => {
                self.pop_task(|t| matches!(t, Task::PollRequests { id: i } if *i == id));
                if status == 200 {
                    self.on_requests(&id, body);
                }
            }
            Task::PutReply { id, .. } => {
                self.pop_task(|t| matches!(t, Task::PutReply { id: i, .. } if *i == id));
                if let Some(i) = self.p.invites.iter_mut().find(|i| i.id == id) {
                    if status == 204 {
                        i.state = InvState::Replied;
                    } else {
                        i.state = InvState::Failed("invite_invalid".into());
                    }
                }
            }
            Task::Redeem => {
                self.pop_task(|t| matches!(t, Task::Redeem));
                match status {
                    202 => {
                        if let Some(j) = self.p.join.as_mut() {
                            j.state = JoinState::WaitingReply;
                        }
                    }
                    _ => self.fail_join("invite_invalid"),
                }
            }
            Task::PollReply => {
                self.pop_task(|t| matches!(t, Task::PollReply));
                match status {
                    200 => {
                        if let Err(e) = self.on_reply(body) {
                            self.fail_join(&format!("reply_{e}"));
                        }
                    }
                    204 => {}
                    _ => self.fail_join("invite_invalid"),
                }
            }
            Task::Reveal { .. } => {
                self.pop_task(|t| matches!(t, Task::Reveal { .. }));
                match status {
                    202 => {
                        if let Some(j) = self.p.join.as_mut() {
                            j.state = JoinState::WaitingAdmit;
                        }
                    }
                    _ => self.fail_join("invite_invalid"),
                }
            }
            Task::FetchWelcome => {
                self.pop_task(|t| matches!(t, Task::FetchWelcome));
                // 403: noch nicht zugelassen. Weiter warten.
                if status == 200 {
                    if let Err(e) = self.on_welcome(body) {
                        if e != CoreError::NotFound {
                            self.fail_join(&format!("welcome_{e}"));
                        }
                    }
                }
            }
            Task::PutMember { device_id } => {
                if status == 204 {
                    self.pop_task(|t| matches!(t, Task::PutMember { device_id: d } if *d == device_id));
                } else {
                    // Gerät unbekannt oder keine Rechte: Beitritt abbrechen
                    self.pop_task(|t| matches!(t, Task::PutMember { device_id: d } if *d == device_id));
                    let failed: Vec<String> = self
                        .p
                        .invites
                        .iter_mut()
                        .filter(|i| i.state == InvState::Admitting && i.req.as_ref().is_some_and(|r| r.device_id == device_id))
                        .map(|i| {
                            i.state = InvState::Failed(format!("relay_{status}"));
                            i.id.clone()
                        })
                        .collect();
                    self.p.tasks.retain(|t| !matches!(t, Task::Commit { kind: CommitKind::Add { invite_id }, .. } if failed.contains(invite_id)));
                }
            }
            Task::PutAdmin { device_id } => {
                self.pop_task(|t| matches!(t, Task::PutAdmin { device_id: d } if *d == device_id));
                if status == 204 {
                    // Der Relay kennt die neue Verwaltung: jetzt erfährt es der Kreis
                    let op = doc::Op { k: "admin".into(), c: "members".into(), i: device_id, ..Default::default() };
                    self.submit(vec![op], false, false)?;
                }
            }
            Task::DeleteMember { device_id } => self.pop_task(|t| matches!(t, Task::DeleteMember { device_id: d } if *d == device_id)),
            Task::PostWelcome { to, .. } => {
                if status == 200 || status == 400 {
                    self.pop_task(|t| matches!(t, Task::PostWelcome { to: d, .. } if *d == to));
                }
            }
            Task::Leave => {
                self.pop_task(|t| matches!(t, Task::Leave));
                self.drop_circle();
            }
            Task::Fetch => {
                self.pop_task(|t| matches!(t, Task::Fetch));
                match status {
                    200 => {
                        let n = self.ingest(body)?;
                        if n >= 500 {
                            self.p.tasks.push_front(Task::Fetch);
                        }
                    }
                    403 | 404 | 410 => self.mark_removed(),
                    _ => {}
                }
            }
            Task::Commit { kind, out } => self.done_commit(kind, out, status)?,
        }
        Ok(())
    }

    fn done_commit(&mut self, kind: CommitKind, out: Option<CommitOut>, status: u16) -> Result<(), CoreError> {
        let is_this = |t: &Task| matches!(t, Task::Commit { .. });
        match status {
            200 => {
                let now = self.now();
                let me = self.p.device_id.clone();
                let Some(group) = self.group.as_mut() else { return Ok(()) };
                group.merge_pending_commit(&self.provider).map_err(|_| CoreError::Crypto)?;
                let new_epoch = group.epoch().as_u64();
                self.pop_task(is_this);
                if let Some(c) = self.p.circle.as_mut() {
                    c.last_rotation = now;
                }
                match kind {
                    CommitKind::Add { invite_id } => {
                        let Some(inv) = self.p.invites.iter_mut().find(|i| i.id == invite_id) else { return Ok(()) };
                        inv.state = InvState::Done;
                        let (role, req) = (inv.role.clone(), inv.req.clone());
                        let Some(req) = req else { return Ok(()) };
                        if let Some(w) = out.and_then(|o| o.welcome) {
                            self.p.tasks.push_front(Task::PostWelcome { to: req.device_id.clone(), welcome: w, epoch: new_epoch });
                        }
                        // Die neue Person eintragen und ihr den Stand des Kreises schicken
                        let member = doc::Op::put("members", &req.device_id, json!({ "name": req.name, "role": role }), 0);
                        self.submit(vec![member], false, false)?;
                        let c = self.p.circle.as_ref().ok_or(CoreError::State)?;
                        let mut snapshot = c.doc.clone();
                        for o in &c.outbox {
                            for op in &o.ops {
                                snapshot.apply(op, &me, 0);
                            }
                        }
                        for part in snapshot.snapshot_ops(MAX_PLAINTEXT / 2) {
                            self.submit(vec![part], false, false)?;
                        }
                        self.p.invites.retain(|i| i.id != invite_id);
                    }
                    CommitKind::Remove { device_id } => {
                        self.p.tasks.push_front(Task::DeleteMember { device_id: device_id.clone() });
                        self.submit(vec![doc::Op::del("members", &device_id, 0)], false, false)?;
                    }
                    CommitKind::Update => {}
                }
            }
            409 => {
                // Jemand anderes war schneller: Neues holen, dann neu versuchen
                if let Some(g) = self.group.as_mut() {
                    let _ = g.clear_pending_commit(self.provider.storage());
                }
                if let Some(Task::Commit { out, .. }) = self.p.tasks.iter_mut().find(|t| is_this(t)) {
                    *out = None;
                }
                self.p.tasks.push_front(Task::Fetch);
                self.touch();
            }
            403 | 404 | 410 => self.mark_removed(),
            _ => {
                if let Some(g) = self.group.as_mut() {
                    let _ = g.clear_pending_commit(self.provider.storage());
                }
                self.pop_task(is_this);
            }
        }
        Ok(())
    }

    fn drop_circle(&mut self) {
        if let Some(mut g) = self.group.take() {
            let _ = g.delete(self.provider.storage());
        }
        self.p.circle = None;
        self.p.invites.clear();
        self.p.tasks.clear();
        self.touch();
    }

    /// Entfernt den Kreis von diesem Gerät, nachdem der Zugang entzogen wurde.
    pub fn forget_circle(&mut self) -> Result<(), CoreError> {
        if self.p.circle.as_ref().is_some_and(|c| !c.removed) {
            return Err(CoreError::State);
        }
        self.drop_circle();
        Ok(())
    }

    // ---- Einladung: Seite der gepflegten Person ----

    fn on_requests(&mut self, id: &str, body: &Value) {
        let key_a = self.public_key();
        let (group_id, circle_name) = match &self.p.circle {
            Some(c) => (c.group_id.clone(), c.doc.get("circle", "info").and_then(|v| v["name"].as_str().map(String::from)).unwrap_or_default()),
            None => return,
        };
        let my_name = self.p.circle.as_ref().and_then(|c| c.doc.get("members", &self.p.device_id)).and_then(|v| v["name"].as_str().map(String::from)).unwrap_or_default();
        let Some(inv) = self.p.invites.iter_mut().find(|i| i.id == id) else { return };
        let Ok(code) = <[u8; 5]>::try_from(inv.code.as_slice()) else { return };
        let tag = invite::server_tag(&code);
        // QR-Weg: mit dem Geheimnis verschlüsselt. Kurzcode-Weg: nur mit dem Code.
        let key_qr = invite_key(&code, Some(&inv.secret));
        let key_code = invite_key(&code, None);
        let mut key = if inv.with_secret { key_qr } else { key_code };
        let first = |name: &str| body[name].as_array().and_then(|a| a.first()).and_then(|v| v.as_str()).and_then(|s| unb64(s).ok());

        if inv.state == InvState::Open {
            let Some(sealed) = first("requests") else { return };
            let plain = match unseal(&key_qr, &tag, &sealed) {
                Ok(p) => {
                    inv.with_secret = true;
                    key = key_qr;
                    Some(p)
                }
                Err(_) => unseal(&key_code, &tag, &sealed).ok(),
            };
            let parsed = plain.and_then(|p| serde_json::from_slice::<Value>(&p).ok());
            let Some(mut v) = parsed else {
                inv.state = InvState::Failed("bad_request".into());
                self.touch();
                return;
            };
            let field = |v: &Value, k: &str| v[k].as_str().and_then(|s| unb64(s).ok());
            let (Some(key_b), Some(kp), Some(commit)) = (field(&v, "key_b"), field(&v, "key_package"), field(&v, "commit")) else {
                inv.state = InvState::Failed("bad_request".into());
                self.touch();
                return;
            };
            // QR-Nachweis: über die Anfrage ohne das Nachweis-Feld
            let proof = field(&v, "qr_proof");
            if let Some(obj) = v.as_object_mut() {
                obj.remove("qr_proof");
            }
            let secret: Option<[u8; 32]> = inv.secret.as_slice().try_into().ok();
            inv.qr_ok = inv.with_secret
                && match (proof, secret, serde_json::to_vec(&v)) {
                    (Some(p), Some(s), Ok(bytes)) => invite::qr_proof_ok(&s, &bytes, &p),
                    _ => false,
                };
            let name: String = v["name"].as_str().unwrap_or("").chars().filter(|c| !c.is_control()).take(80).collect();
            let device_id = v["device_id"].as_str().unwrap_or("").to_string();
            if name.is_empty() || device_id.len() != 36 || commit.len() != 32 || key_b.len() != 32 {
                inv.state = InvState::Failed("bad_request".into());
                self.touch();
                return;
            }
            inv.req = Some(JoinRequest { device_id, name, key_b, key_package: kp, commit });
            let reply = json!({ "v": 1, "key_a": b64(&key_a), "nonce_a": b64(&inv.nonce_a), "group_id": group_id, "circle": circle_name, "name": my_name });
            let Ok(sealed) = seal(&key, &tag, reply.to_string().as_bytes()) else { return };
            let id = inv.id.clone();
            self.p.tasks.push_front(Task::PutReply { id, payload: b64(&sealed) });
            self.touch();
            return;
        }

        if inv.state == InvState::Replied {
            let Some(sealed) = first("reveals") else { return };
            let Some(req) = inv.req.clone() else { return };
            let check = || -> Result<String, CoreError> {
                let v: Value = serde_json::from_slice(&unseal(&key, &tag, &sealed)?).map_err(|_| CoreError::InvalidFormat)?;
                let key_b = v["key_b"].as_str().map(unb64).transpose()?.ok_or(CoreError::InvalidFormat)?;
                let nonce_b: [u8; 32] = v["nonce_b"].as_str().map(unb64).transpose()?.and_then(|n| n.try_into().ok()).ok_or(CoreError::InvalidFormat)?;
                let commit: [u8; 32] = req.commit.as_slice().try_into().map_err(|_| CoreError::InvalidFormat)?;
                // 1. Offenlegung passt zur Festlegung, 2. derselbe Schlüssel wie in der Anfrage
                if key_b != req.key_b || !safety::opens(&commit, &key_b, &nonce_b) {
                    return Err(CoreError::Crypto);
                }
                // 3. Das KeyPackage gehört genau diesem Schlüssel und diesem Gerät
                let kp = KeyPackageIn::tls_deserialize(&mut req.key_package.as_slice())
                    .map_err(|_| CoreError::InvalidFormat)?
                    .validate(&openmls_rust_crypto::RustCrypto::default(), ProtocolVersion::Mls10)
                    .map_err(|_| CoreError::Crypto)?;
                let leaf = kp.leaf_node();
                if leaf.signature_key().as_slice() != key_b.as_slice() || member_id(leaf.credential()).as_deref() != Some(req.device_id.as_str()) {
                    return Err(CoreError::Crypto);
                }
                if kp.ciphersuite() != CIPHERSUITE {
                    return Err(CoreError::Crypto);
                }
                let nonce_a: [u8; 32] = inv.nonce_a.as_slice().try_into().map_err(|_| CoreError::InvalidFormat)?;
                Ok(safety::safety_number(&tag, &key_b, &nonce_b, &key_a, &nonce_a))
            };
            match check() {
                Ok(sn) => {
                    inv.safety = Some(sn);
                    inv.state = InvState::Ready;
                }
                Err(_) => inv.state = InvState::Failed("verification_failed".into()),
            }
            self.touch();
        }
    }

    // ---- Einladung: Seite der eingeladenen Person ----

    fn on_reply(&mut self, body: &Value) -> Result<(), CoreError> {
        let key_b = self.public_key();
        let j = self.p.join.as_mut().ok_or(CoreError::State)?;
        let code: [u8; 5] = j.code.as_slice().try_into().map_err(|_| CoreError::InvalidFormat)?;
        let tag = invite::server_tag(&code);
        let key = invite_key(&code, j.secret.as_deref());
        let sealed = body["payload"].as_str().map(unb64).transpose()?.ok_or(CoreError::InvalidFormat)?;
        let v: Value = serde_json::from_slice(&unseal(&key, &tag, &sealed)?).map_err(|_| CoreError::InvalidFormat)?;
        let key_a = v["key_a"].as_str().map(unb64).transpose()?.ok_or(CoreError::InvalidFormat)?;
        let nonce_a: [u8; 32] = v["nonce_a"].as_str().map(unb64).transpose()?.and_then(|n| n.try_into().ok()).ok_or(CoreError::InvalidFormat)?;
        let group_id = v["group_id"].as_str().filter(|g| g.len() == 36 && g.chars().all(|c| c.is_ascii_hexdigit() || c == '-')).ok_or(CoreError::InvalidFormat)?;
        let nonce_b: [u8; 32] = j.nonce_b.as_slice().try_into().map_err(|_| CoreError::InvalidFormat)?;
        if key_a.len() != 32 {
            return Err(CoreError::InvalidFormat);
        }
        j.safety = Some(safety::safety_number(&tag, &key_b, &nonce_b, &key_a, &nonce_a));
        j.key_a = Some(key_a);
        j.group_id = Some(group_id.to_string());
        j.circle_name = v["circle"].as_str().map(|s| s.chars().filter(|c| !c.is_control()).take(80).collect());
        let reveal = json!({ "v": 1, "key_b": b64(&key_b), "nonce_b": b64(&nonce_b) });
        let sealed = seal(&key, &tag, reveal.to_string().as_bytes())?;
        self.p.tasks.push_front(Task::Reveal { payload: b64(&sealed) });
        self.touch();
        Ok(())
    }

    fn on_welcome(&mut self, body: &Value) -> Result<(), CoreError> {
        let j = self.p.join.clone().ok_or(CoreError::State)?;
        if !j.confirmed && j.secret.is_none() {
            return Err(CoreError::NotFound);
        }
        let (group_id, key_a) = (j.group_id.ok_or(CoreError::State)?, j.key_a.ok_or(CoreError::State)?);
        let list = body["messages"].as_array().ok_or(CoreError::InvalidFormat)?;
        // Das neueste Welcome gilt
        let Some(m) = list.iter().rev().find(|m| m["kind"] == "welcome") else { return Err(CoreError::NotFound) };
        let seq = m["seq"].as_i64().ok_or(CoreError::InvalidFormat)?;
        let bytes = m["ciphertext"].as_str().map(unb64).transpose()?.ok_or(CoreError::InvalidFormat)?;
        let msg = MlsMessageIn::tls_deserialize(&mut bytes.as_slice()).map_err(|_| CoreError::InvalidFormat)?;
        let MlsMessageBodyIn::Welcome(welcome) = msg.extract() else { return Err(CoreError::InvalidFormat) };
        let staged = StagedWelcome::new_from_welcome(&self.provider, &Self::join_config(), welcome, None).map_err(|_| CoreError::Crypto)?;
        // Kern der Prüfung: Das Welcome kommt von genau dem Schlüssel, der in der Sicherheitsnummer steckt.
        let sender = staged.welcome_sender().map_err(|_| CoreError::Crypto)?;
        if sender.signature_key().as_slice() != key_a.as_slice() {
            return Err(CoreError::Crypto);
        }
        let admin_id = member_id(sender.credential()).ok_or(CoreError::Crypto)?;
        let group = staged.into_group(&self.provider).map_err(|_| CoreError::Crypto)?;
        if group.group_id().as_slice() != group_id.as_bytes() {
            let mut g = group;
            let _ = g.delete(self.provider.storage());
            return Err(CoreError::Crypto);
        }
        self.group = Some(group);
        let mut c = Circle { group_id, last_seq: seq, last_rotation: self.now(), fresh: true, ..Default::default() };
        c.doc.admins.push(admin_id);
        self.p.circle = Some(c);
        self.p.join = None;
        self.p.tasks.retain(|t| !matches!(t, Task::Redeem | Task::PollReply | Task::Reveal { .. } | Task::FetchWelcome));
        self.p.tasks.push_back(Task::Fetch);
        self.touch();
        Ok(())
    }

    // ---- Eingehende Nachrichten ----

    fn ingest(&mut self, body: &Value) -> Result<usize, CoreError> {
        let list = body["messages"].as_array().ok_or(CoreError::InvalidFormat)?;
        let me = self.p.device_id.clone();
        let now = self.now();
        let mut removed_self = false;
        let mut stale = false;
        let restored = self.p.restored;
        let mut left: Vec<String> = Vec::new();
        for m in list {
            let Some(seq) = m["seq"].as_i64() else { continue };
            let Some(c) = self.p.circle.as_mut() else { break };
            if seq <= c.last_seq {
                continue;
            }
            c.last_seq = seq;
            if let Some(ops) = c.sent.remove(&seq) {
                for op in &ops {
                    c.doc.apply(op, &me, seq);
                }
                continue;
            }
            if m["kind"] == "welcome" {
                continue;
            }
            let Some(group) = self.group.as_mut() else { break };
            let parsed = m["ciphertext"]
                .as_str()
                .and_then(|s| unb64(s).ok())
                .and_then(|b| MlsMessageIn::tls_deserialize(&mut b.as_slice()).ok())
                .and_then(|msg| msg.try_into_protocol_message().ok());
            let Some(protocol) = parsed else {
                c.errors += 1;
                continue;
            };
            let ahead = protocol.epoch().as_u64() > group.epoch().as_u64();
            let processed = match group.process_message(&self.provider, protocol) {
                Ok(p) => p,
                Err(_) => {
                    // Nach dem Einspielen einer Sicherung: Der Kreis hat inzwischen neue Schlüssel, zu
                    // denen diesem Stand der Übergang fehlt. Das holt das Gerät nie mehr ein.
                    if restored && ahead {
                        stale = true;
                    }
                    // Eigene Nachricht (schon angewendet), alte Epoche oder beschädigt: überspringen.
                    // Die Reihenfolge bleibt erhalten, weil nur der Relay sie vergibt.
                    c.errors += 1;
                    continue;
                }
            };
            let sender = member_id(processed.credential());
            match processed.into_content() {
                ProcessedMessageContent::ApplicationMessage(app) => {
                    let Some(sender) = sender else { continue };
                    let Ok(v) = serde_json::from_slice::<Value>(&app.into_bytes()) else { continue };
                    let Ok(ops) = serde_json::from_value::<Vec<doc::Op>>(v["ops"].clone()) else { continue };
                    for op in &ops {
                        if op.k == "snap" {
                            // Nur von der Verwaltung: sonst könnte sich ein Mitglied bei Neuen
                            // selbst zur Verwaltung erklären
                            if c.fresh && c.doc.admins.contains(&sender) {
                                c.doc.merge_snapshot(op);
                                if op.v["last"] == true {
                                    c.fresh = false;
                                }
                            }
                            continue;
                        }
                        if c.doc.apply(op, &sender, seq) {
                            if op.c == "members" && op.v["left"] == true && op.i == sender {
                                left.push(sender.clone());
                            }
                            self.events.push(json!({ "c": op.c, "i": op.i, "k": op.k, "by": sender, "seq": seq, "urgent": m["priority"] == "urgent" }));
                        }
                    }
                }
                ProcessedMessageContent::StagedCommitMessage(staged) => {
                    if staged.self_removed() {
                        removed_self = true;
                    }
                    if group.merge_staged_commit(&self.provider, *staged).is_err() {
                        c.errors += 1;
                    }
                    c.last_rotation = now;
                }
                ProcessedMessageContent::ProposalMessage(p) => {
                    let _ = group.store_pending_proposal(self.provider.storage(), *p);
                }
                _ => {}
            }
        }
        if stale {
            removed_self = true;
        }
        if removed_self {
            self.mark_removed();
        }
        if self.is_admin() {
            for d in left {
                let _ = self.remove_member(&d);
            }
        }
        self.touch();
        Ok(list.len())
    }

    /// Fremde Änderungen seit dem letzten Aufruf (für Mitteilungen). Ohne Inhalte.
    pub fn take_events(&mut self) -> Vec<Value> {
        std::mem::take(&mut self.events)
    }

    // -----------------------------------------------------------------------------------------
    // Sicht für die Oberfläche
    // -----------------------------------------------------------------------------------------

    pub fn view(&self) -> Value {
        let circle = self.p.circle.as_ref().map(|c| {
            // Eigene, noch nicht bestätigte Änderungen sofort zeigen
            let mut doc = c.doc.clone();
            // Vom Relay angenommen (mit Platz in der Reihenfolge), aber noch nicht abgeholt
            for (seq, ops) in &c.sent {
                for op in ops {
                    doc.apply(op, &self.p.device_id, *seq);
                }
            }
            for o in &c.outbox {
                for op in &o.ops {
                    doc.apply(op, &self.p.device_id, 0);
                }
            }
            let devices: Vec<String> = self.group.as_ref().map(|g| g.members().filter_map(|m| member_id(&m.credential)).collect()).unwrap_or_default();
            json!({
                "group_id": c.group_id,
                "admin": doc.admins.contains(&self.p.device_id),
                "admins": doc.admins,
                "devices": devices,
                "epoch": self.group.as_ref().map(|g| g.epoch().as_u64()),
                "data": doc.colls,
                "pending": c.outbox.len(),
                "fresh": c.fresh,
                "removed": c.removed,
                "created": !self.p.tasks.iter().any(|t| matches!(t, Task::CreateGroup)),
            })
        });
        let join = self.p.join.as_ref().map(|j| {
            json!({
                "state": match &j.state {
                    JoinState::Requested => "requested",
                    JoinState::WaitingReply => "waiting_reply",
                    JoinState::WaitingAdmit => "waiting_admit",
                    JoinState::Failed(_) => "failed",
                },
                "error": if let JoinState::Failed(e) = &j.state { Some(e.clone()) } else { None },
                "safety_number": j.safety,
                "circle": j.circle_name,
                "qr": j.secret.is_some(),
                "confirmed": j.confirmed || j.secret.is_some(),
            })
        });
        json!({
            "device_id": self.p.device_id,
            "identity_key": b64(&self.public_key()),
            "relay": self.p.relay,
            "registered": self.p.registered,
            "local": self.p.local,
            "circle": circle,
            "join": join,
            "invites": self.p.invites.iter().map(Self::invite_json).collect::<Vec<_>>(),
            "busy": !self.p.tasks.is_empty(),
            "lock": self.p.lock.as_ref().map(|l| json!({ "wait_ms": (l.until - self.now()).max(0), "fails": l.fails })),
        })
    }
}

fn member_id(credential: &Credential) -> Option<String> {
    let basic = BasicCredential::try_from(credential.clone()).ok()?;
    let id = String::from_utf8(basic.identity().to_vec()).ok()?;
    (id.len() == 36).then_some(id)
}

/// Kurzcode "KP-XXXX-XXXX" oder Link "kissenpost://invite?c=KP-...&s=..."
fn parse_invite(input: &str) -> Result<([u8; 5], Option<Vec<u8>>), CoreError> {
    let input = input.trim();
    if let Some(query) = input.strip_prefix("kissenpost://invite?") {
        let mut code = None;
        let mut secret = None;
        for part in query.split('&') {
            match part.split_once('=') {
                Some(("c", v)) => code = Some(invite::parse_code(v)?),
                Some(("s", v)) => {
                    let s = base64::engine::general_purpose::URL_SAFE_NO_PAD.decode(v).map_err(|_| CoreError::InvalidFormat)?;
                    if s.len() != 32 {
                        return Err(CoreError::InvalidFormat);
                    }
                    secret = Some(s);
                }
                _ => {}
            }
        }
        return Ok((code.ok_or(CoreError::InvalidFormat)?, secret));
    }
    Ok((invite::parse_code(input)?, None))
}
