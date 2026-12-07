//! Kissenpost Relay. Sieht nie Inhalte: nur Chiffretext, zufällige IDs, Sequenznummern.
//! Keine Namen, keine Telefonnummern, keine IP-Adressen in der Datenbank.
//! Schnittstelle: docs/API.md (Abschnitt "Umgesetzt im Server").

mod push;
mod udid;

use axum::{
    body::Bytes,
    extract::{
        ws::{Message, WebSocket, WebSocketUpgrade},
        DefaultBodyLimit, Path, Query, State,
    },
    http::{header, HeaderMap, StatusCode},
    response::IntoResponse,
    routing::{delete, get, post, put},
    Json, Router,
};
use base64::{engine::general_purpose::STANDARD as B64, Engine};
use ed25519_dalek::{Signature, Verifier, VerifyingKey};
use rand::{rngs::OsRng, RngCore};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use sqlx::{postgres::PgPoolOptions, PgPool, Row};
use std::{
    collections::HashMap,
    path::PathBuf,
    sync::Arc,
    time::{Duration, Instant},
};
use time::OffsetDateTime;
use tokio::sync::{broadcast, Mutex};
use uuid::Uuid;

const MAX_MESSAGE: usize = 64 * 1024;
const MAX_KEYPACKAGE: usize = 16 * 1024;
const MAX_BLOB: usize = 25 * 1024 * 1024;
/// Backups enthalten nur Dokumente, keine Bilder oder Dateien.
const MAX_BACKUP: usize = 8 * 1024 * 1024;
const SESSION_TTL: Duration = Duration::from_secs(15 * 60);
const CHALLENGE_TTL: Duration = Duration::from_secs(60);
const LIMIT_WINDOW: Duration = Duration::from_secs(3600);
const MEMBER_CACHE: Duration = Duration::from_secs(60);
const MAX_PENDING_CHALLENGES: usize = 100_000;
/// Speicher je Kreis für Fotos, Sprachnachrichten und Dokumente.
const MAX_GROUP_BLOBS: i64 = 5 * 1024 * 1024 * 1024;
/// Danach muss sich der Client neu anmelden und neu verbinden.
const WS_MAX_AGE: Duration = Duration::from_secs(12 * 3600);
/// Trennt Anmelde-Signaturen von allen anderen Signaturen desselben Schlüssels.
const AUTH_CONTEXT: &[u8] = b"kissenpost-auth-v1";

type Limits = HashMap<(&'static str, [u8; 32]), (u32, Instant)>;
/// Offene Anmelde-Challenges: Gerät → (Nonce, ausgestellt).
type Challenges = HashMap<Uuid, ([u8; 32], Instant)>;

#[derive(Clone)]
struct AppState {
    db: PgPool,
    challenges: Arc<Mutex<Challenges>>,
    sessions: Arc<Mutex<HashMap<String, (Uuid, Instant)>>>,
    limits: Arc<Mutex<Limits>>,
    ip_salt: [u8; 32],
    events: broadcast::Sender<Event>,
    push: Option<Arc<push::Push>>,
    blob_dir: PathBuf,
}

#[derive(Clone, Serialize)]
struct Event {
    #[serde(rename = "type")]
    kind: &'static str,
    group_id: Uuid,
    seq: i64,
    priority: String,
    #[serde(skip)]
    sender: Uuid,
    #[serde(skip)]
    to: Option<Uuid>,
}

type ApiError = (StatusCode, Json<serde_json::Value>);
type ApiResult<T> = Result<T, ApiError>;

fn fail(code: StatusCode, msg: &str) -> ApiError {
    (code, Json(serde_json::json!({ "error": msg })))
}

fn bad() -> ApiError {
    fail(StatusCode::BAD_REQUEST, "bad_request")
}

fn b64(s: &str) -> ApiResult<Vec<u8>> {
    B64.decode(s).map_err(|_| bad())
}

fn db_err(e: sqlx::Error) -> ApiError {
    tracing::error!(error = %e, "Datenbankfehler");
    fail(StatusCode::INTERNAL_SERVER_ERROR, "internal")
}

fn io_err(e: std::io::Error) -> ApiError {
    tracing::error!(error = %e, "Dateifehler");
    fail(StatusCode::INTERNAL_SERVER_ERROR, "internal")
}

fn is_unique_violation(e: &sqlx::Error) -> bool {
    e.as_database_error().and_then(|d| d.code()).is_some_and(|c| c == "23505")
}

fn is_fk_violation(e: &sqlx::Error) -> bool {
    e.as_database_error().and_then(|d| d.code()).is_some_and(|c| c == "23503")
}

/// Push-Tokens von Apple (hex) und Google (Base64url mit Doppelpunkt) passen in diesen Zeichensatz.
fn valid_push_token(t: &str) -> bool {
    !t.is_empty() && t.len() <= 4096 && t.bytes().all(|c| c.is_ascii_alphanumeric() || b":_-".contains(&c))
}

fn env_or(key: &str, default: &str) -> String {
    std::env::var(key).ok().filter(|v| !v.trim().is_empty()).unwrap_or_else(|| default.to_string())
}

#[tokio::main]
async fn main() {
    tracing_subscriber::fmt().with_env_filter(tracing_subscriber::EnvFilter::from_default_env()).init();
    let url = std::env::var("DATABASE_URL").expect("DATABASE_URL fehlt");
    let db = PgPoolOptions::new()
        .max_connections(env_or("DB_MAX_CONNECTIONS", "20").parse().unwrap_or(20))
        .connect(&url)
        .await
        .expect("Datenbank nicht erreichbar");
    sqlx::migrate!("./migrations").run(&db).await.expect("Migration fehlgeschlagen");

    let blob_dir = PathBuf::from(env_or("BLOB_DIR", "/data/blobs"));
    std::fs::create_dir_all(&blob_dir).expect("BLOB_DIR nicht anlegbar");

    let mut ip_salt = [0u8; 32];
    OsRng.fill_bytes(&mut ip_salt); // wechselt bei jedem Neustart, IPs sind nie rückrechenbar
    let (events, _) = broadcast::channel(1024);
    let state = AppState {
        db,
        challenges: Default::default(),
        sessions: Default::default(),
        limits: Default::default(),
        ip_salt,
        events,
        push: push::Push::from_env().map(Arc::new),
        blob_dir,
    };
    tokio::spawn(housekeeping(state.clone()));

    let app = Router::new()
        .route("/v1/health", get(health))
        .route("/v1/devices", post(register_device))
        .route("/v1/devices/me", delete(delete_device))
        .route("/v1/devices/me/push", put(set_push))
        .route("/v1/auth/challenge", post(challenge))
        .route("/v1/auth/verify", post(verify))
        .route("/v1/keypackages", post(upload_keypackages).layer(DefaultBodyLimit::max(4 * 1024 * 1024)))
        .route("/v1/keypackages/:device", get(take_keypackage))
        .route("/v1/groups", post(create_group))
        .route("/v1/groups/:id/members/:device", put(add_member).delete(remove_member))
        .route("/v1/groups/:id/messages", post(post_message).get(get_messages))
        .route("/v1/groups/:id/blobs", post(upload_blob).layer(DefaultBodyLimit::max(MAX_BLOB + 1024)))
        .route("/v1/blobs/:id", get(get_blob).delete(delete_blob))
        .route("/v1/blobs/:id/ack", post(ack_blob))
        .route("/v1/backups/:id", put(put_backup).get(get_backup).layer(DefaultBodyLimit::max(MAX_BACKUP + 1024)))
        .route("/v1/invites", post(create_invite))
        .route("/v1/invites/redeem", post(redeem_invite))
        .route("/v1/invites/reply", post(fetch_invite_reply))
        .route("/v1/invites/reveal", post(reveal_invite))
        .route("/v1/invites/:id/reply", put(put_invite_reply))
        .route("/v1/invites/:id", delete(revoke_invite))
        .route("/v1/invites/:id/requests", get(invite_requests))
        .route("/v1/install/device-id", get(udid::profile).post(udid::receive).layer(DefaultBodyLimit::max(64 * 1024)))
        .route("/v1/install/device-id/show", get(udid::show))
        .route("/v1/stream", get(stream))
        .layer(DefaultBodyLimit::max(MAX_MESSAGE * 2))
        .with_state(state);

    let addr = env_or("BIND", "0.0.0.0:8080");
    let listener = tokio::net::TcpListener::bind(&addr).await.expect("Port belegt");
    tracing::info!("Kissenpost Relay auf {addr}");
    axum::serve(listener, app).with_graceful_shutdown(shutdown()).await.expect("Server beendet");
}

async fn shutdown() {
    let ctrl_c = async {
        let _ = tokio::signal::ctrl_c().await;
    };
    #[cfg(unix)]
    let term = async {
        if let Ok(mut s) = tokio::signal::unix::signal(tokio::signal::unix::SignalKind::terminate()) {
            s.recv().await;
        }
    };
    #[cfg(not(unix))]
    let term = std::future::pending::<()>();
    tokio::select! {
        _ = ctrl_c => {},
        _ = term => {},
    }
}

/// Stündlich: abgelaufene Einladungen, alte Beitrittsanfragen, lange abgelaufene Mitgliedschaften
/// und Nachrichten jenseits der Aufbewahrungsfrist löschen. Speicher-Tabellen aufräumen.
async fn housekeeping(s: AppState) {
    let retention: i32 = env_or("MESSAGE_RETENTION_DAYS", "90").parse().unwrap_or(90).max(7);
    let blob_days: i32 = env_or("BLOB_RETENTION_DAYS", "30").parse().unwrap_or(30).clamp(1, 90);
    let mut tick = tokio::time::interval(Duration::from_secs(3600));
    loop {
        tick.tick().await;
        for sql in [
            "delete from invites where expires_at < now() - interval '1 day'",
            "delete from invite_requests where created_at < now() - interval '2 days'",
            "delete from group_members where expires_at < now() - interval '30 days'",
            // Die App erneuert ihr Backup mindestens monatlich. Was so lange unberührt blieb, gehört zu keinem aktiven Gerät mehr.
            "delete from backups where updated_at < now() - interval '400 days'",
        ] {
            if let Err(e) = sqlx::query(sql).execute(&s.db).await {
                tracing::warn!(error = %e, "Aufräumen fehlgeschlagen");
            }
        }
        if let Err(e) = sqlx::query("delete from messages where created_at < now() - make_interval(days => $1)")
            .bind(retention)
            .execute(&s.db)
            .await
        {
            tracing::warn!(error = %e, "Aufräumen fehlgeschlagen");
        }
        // Dateien sind nur auf der Durchreise: was nach der Frist nicht abgeholt wurde, verschwindet
        match sqlx::query_scalar::<_, Uuid>("delete from blobs where created_at < now() - make_interval(days => $1) returning id")
            .bind(blob_days)
            .fetch_all(&s.db)
            .await
        {
            Ok(ids) => {
                for id in ids {
                    let _ = tokio::fs::remove_file(s.blob_dir.join(id.to_string())).await;
                }
            }
            Err(e) => tracing::warn!(error = %e, "Aufräumen fehlgeschlagen"),
        }
        // Kreise ohne Mitglieder samt ihren Dateien entfernen
        match sqlx::query_scalar::<_, Uuid>(
            "select b.id from blobs b where not exists (select 1 from group_members m where m.group_id = b.group_id)",
        )
        .fetch_all(&s.db)
        .await
        {
            Ok(ids) => {
                for id in ids {
                    let _ = tokio::fs::remove_file(s.blob_dir.join(id.to_string())).await;
                }
            }
            Err(e) => tracing::warn!(error = %e, "Aufräumen fehlgeschlagen"),
        }
        if let Err(e) = sqlx::query(
            "delete from groups g where g.created_at < now() - interval '1 hour' \
             and not exists (select 1 from group_members m where m.group_id = g.id)",
        )
        .execute(&s.db)
        .await
        {
            tracing::warn!(error = %e, "Aufräumen fehlgeschlagen");
        }
        s.challenges.lock().await.retain(|_, (_, at)| at.elapsed() < CHALLENGE_TTL);
        s.sessions.lock().await.retain(|_, (_, at)| at.elapsed() < SESSION_TTL);
        s.limits.lock().await.retain(|_, (_, at)| at.elapsed() < LIMIT_WINDOW);
    }
}

fn ip_key(s: &AppState, headers: &HeaderMap) -> [u8; 32] {
    // Der letzte Eintrag stammt immer von Caddy selbst, auch wenn ein Client eigene Werte mitschickt.
    let raw = headers
        .get("x-forwarded-for")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.rsplit(',').next())
        .unwrap_or("unknown")
        .trim();
    // IPv6: ein Anschluss hat ein ganzes /64-Netz, sonst wären die Limits wirkungslos
    let ip = match raw.parse::<std::net::IpAddr>() {
        Ok(std::net::IpAddr::V6(v6)) => {
            let p = v6.segments();
            format!("{:x}:{:x}:{:x}:{:x}::/64", p[0], p[1], p[2], p[3])
        }
        _ => raw.to_string(),
    };
    let mut h = Sha256::new();
    h.update(s.ip_salt);
    h.update(ip.as_bytes());
    h.finalize().into()
}

fn dev_key(d: Uuid) -> [u8; 32] {
    let mut k = [0u8; 32];
    k[..16].copy_from_slice(d.as_bytes());
    k
}

/// Höchstens `max` Aufrufe pro Stunde je Schlüssel und Bereich.
async fn limit(s: &AppState, bucket: &'static str, key: [u8; 32], max: u32) -> ApiResult<()> {
    let mut m = s.limits.lock().await;
    let e = m.entry((bucket, key)).or_insert((0, Instant::now()));
    if e.1.elapsed() >= LIMIT_WINDOW {
        *e = (0, Instant::now());
    }
    e.0 += 1;
    if e.0 > max {
        return Err(fail(StatusCode::TOO_MANY_REQUESTS, "rate_limited"));
    }
    Ok(())
}

async fn auth(s: &AppState, headers: &HeaderMap) -> ApiResult<Uuid> {
    let token = headers
        .get("authorization")
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.strip_prefix("Bearer "))
        .ok_or_else(|| fail(StatusCode::UNAUTHORIZED, "unauthorized"))?;
    let mut sessions = s.sessions.lock().await;
    match sessions.get(token) {
        Some((dev, at)) if at.elapsed() < SESSION_TTL => Ok(*dev),
        _ => {
            sessions.remove(token);
            Err(fail(StatusCode::UNAUTHORIZED, "unauthorized"))
        }
    }
}

/// Mitglied und nicht abgelaufen. Abgelaufene temporäre Zugänge bekommen 410.
async fn require_member(s: &AppState, group: Uuid, device: Uuid) -> ApiResult<()> {
    let row = sqlx::query("select expires_at from group_members where group_id = $1 and device_id = $2")
        .bind(group)
        .bind(device)
        .fetch_optional(&s.db)
        .await
        .map_err(db_err)?;
    match row {
        None => Err(fail(StatusCode::FORBIDDEN, "forbidden")),
        Some(r) => {
            let exp: Option<OffsetDateTime> = r.get("expires_at");
            if exp.is_some_and(|e| e <= OffsetDateTime::now_utc()) {
                Err(fail(StatusCode::GONE, "membership_expired"))
            } else {
                Ok(())
            }
        }
    }
}

/// Verwaltung (Mitglieder, Einladungen) nur durch Geräte der gepflegten Person.
async fn require_admin(s: &AppState, group: Uuid, device: Uuid) -> ApiResult<()> {
    let admin: Option<bool> = sqlx::query_scalar(
        "select admin from group_members where group_id = $1 and device_id = $2 and (expires_at is null or expires_at > now())",
    )
    .bind(group)
    .bind(device)
    .fetch_optional(&s.db)
    .await
    .map_err(db_err)?;
    if admin == Some(true) {
        Ok(())
    } else {
        Err(fail(StatusCode::FORBIDDEN, "forbidden"))
    }
}

async fn health(State(s): State<AppState>) -> StatusCode {
    match sqlx::query("select 1").execute(&s.db).await {
        Ok(_) => StatusCode::OK,
        Err(_) => StatusCode::SERVICE_UNAVAILABLE,
    }
}

// ---------- Geräte & Anmeldung ----------

#[derive(Deserialize)]
struct DeviceReq {
    device_id: Uuid,
    identity_key: String,
    platform: String,
    push_token: Option<String>,
}

async fn register_device(State(s): State<AppState>, headers: HeaderMap, Json(r): Json<DeviceReq>) -> ApiResult<StatusCode> {
    limit(&s, "register", ip_key(&s, &headers), 10).await?;
    let key = b64(&r.identity_key)?;
    let valid_key = <[u8; 32]>::try_from(key.as_slice()).ok().is_some_and(|k| VerifyingKey::from_bytes(&k).is_ok());
    if !valid_key || !["ios", "android", "macos", "windows"].contains(&r.platform.as_str()) {
        return Err(bad());
    }
    if r.push_token.as_deref().is_some_and(|t| !valid_push_token(t)) {
        return Err(bad());
    }
    let res = sqlx::query("insert into devices (id, identity_key, platform, push_token) values ($1, $2, $3, $4) on conflict (id) do nothing")
        .bind(r.device_id)
        .bind(key)
        .bind(r.platform)
        .bind(r.push_token)
        .execute(&s.db)
        .await
        .map_err(db_err)?;
    Ok(if res.rows_affected() == 1 { StatusCode::CREATED } else { StatusCode::CONFLICT })
}

#[derive(Deserialize)]
struct PushReq {
    push_token: Option<String>,
}

async fn set_push(State(s): State<AppState>, headers: HeaderMap, Json(r): Json<PushReq>) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    if r.push_token.as_deref().is_some_and(|t| !valid_push_token(t)) {
        return Err(bad());
    }
    sqlx::query("update devices set push_token = $2 where id = $1")
        .bind(dev)
        .bind(r.push_token)
        .execute(&s.db)
        .await
        .map_err(db_err)?;
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
struct DeleteDeviceQuery {
    #[serde(default)]
    dissolve: bool,
}

/// Gerät abmelden: Mitgliedschaften, KeyPackages und Sitzungen verschwinden.
/// Ist das Gerät der letzte Admin eines Kreises mit weiteren Mitgliedern, braucht es `?dissolve=true`:
/// Der Kreis wird dann samt Nachrichten und Dateien gelöscht, statt unverwaltbar zurückzubleiben.
async fn delete_device(State(s): State<AppState>, headers: HeaderMap, Query(q): Query<DeleteDeviceQuery>) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    let orphaned: Vec<Uuid> = sqlx::query_scalar(
        "select m.group_id from group_members m where m.device_id = $1 and m.admin \
         and not exists (select 1 from group_members o where o.group_id = m.group_id and o.admin and o.device_id <> $1)",
    )
    .bind(dev)
    .fetch_all(&s.db)
    .await
    .map_err(db_err)?;
    if !q.dissolve {
        for g in &orphaned {
            let others: i64 = sqlx::query_scalar("select count(*) from group_members where group_id = $1 and device_id <> $2")
                .bind(g)
                .bind(dev)
                .fetch_one(&s.db)
                .await
                .map_err(db_err)?;
            if others > 0 {
                return Err(fail(StatusCode::CONFLICT, "last_admin"));
            }
        }
    }
    for g in &orphaned {
        let blobs: Vec<Uuid> = sqlx::query_scalar("select id from blobs where group_id = $1")
            .bind(g)
            .fetch_all(&s.db)
            .await
            .map_err(db_err)?;
        sqlx::query("delete from groups where id = $1").bind(g).execute(&s.db).await.map_err(db_err)?;
        for b in blobs {
            let _ = tokio::fs::remove_file(s.blob_dir.join(b.to_string())).await;
        }
    }
    sqlx::query("delete from devices where id = $1").bind(dev).execute(&s.db).await.map_err(db_err)?;
    s.sessions.lock().await.retain(|_, (d, _)| *d != dev);
    Ok(StatusCode::NO_CONTENT)
}

#[derive(Deserialize)]
struct ChallengeReq {
    device_id: Uuid,
}

async fn challenge(State(s): State<AppState>, headers: HeaderMap, Json(r): Json<ChallengeReq>) -> ApiResult<Json<serde_json::Value>> {
    limit(&s, "challenge", ip_key(&s, &headers), 120).await?;
    let mut nonce = [0u8; 32];
    OsRng.fill_bytes(&mut nonce);
    let mut ch = s.challenges.lock().await;
    // Eine frische Anfrage nicht überschreiben: sonst könnte jeder, der eine Geräte-ID kennt, deren Anmeldung stören
    if let Some((n, at)) = ch.get(&r.device_id) {
        if at.elapsed() < CHALLENGE_TTL / 2 {
            return Ok(Json(serde_json::json!({ "nonce": B64.encode(n) })));
        }
    }
    if ch.len() >= MAX_PENDING_CHALLENGES {
        ch.retain(|_, (_, at)| at.elapsed() < CHALLENGE_TTL);
        if ch.len() >= MAX_PENDING_CHALLENGES {
            return Err(fail(StatusCode::SERVICE_UNAVAILABLE, "busy"));
        }
    }
    ch.insert(r.device_id, (nonce, Instant::now()));
    Ok(Json(serde_json::json!({ "nonce": B64.encode(nonce) })))
}

#[derive(Deserialize)]
struct VerifyReq {
    device_id: Uuid,
    signature: String,
}

async fn verify(State(s): State<AppState>, headers: HeaderMap, Json(r): Json<VerifyReq>) -> ApiResult<Json<serde_json::Value>> {
    limit(&s, "verify", ip_key(&s, &headers), 300).await?;
    let unauthorized = || fail(StatusCode::UNAUTHORIZED, "unauthorized");
    // Erst nach gültiger Signatur verbrauchen: falsche Versuche Dritter dürfen die Anmeldung nicht abbrechen
    let (nonce, at) = s.challenges.lock().await.get(&r.device_id).copied().ok_or_else(unauthorized)?;
    if at.elapsed() > CHALLENGE_TTL {
        return Err(unauthorized());
    }
    let key: Vec<u8> = sqlx::query_scalar("select identity_key from devices where id = $1")
        .bind(r.device_id)
        .fetch_optional(&s.db)
        .await
        .map_err(db_err)?
        .ok_or_else(unauthorized)?;
    let key: [u8; 32] = key.try_into().map_err(|_| unauthorized())?;
    let key = VerifyingKey::from_bytes(&key).map_err(|_| unauthorized())?;
    let sig = Signature::from_slice(&b64(&r.signature)?).map_err(|_| unauthorized())?;
    let mut signed = Vec::with_capacity(AUTH_CONTEXT.len() + nonce.len());
    signed.extend_from_slice(AUTH_CONTEXT);
    signed.extend_from_slice(&nonce);
    key.verify(&signed, &sig).map_err(|_| unauthorized())?;
    if s.challenges.lock().await.remove(&r.device_id).is_none() {
        return Err(unauthorized()); // gleichzeitig schon eingelöst
    }

    let mut raw = [0u8; 32];
    OsRng.fill_bytes(&mut raw);
    let token = B64.encode(raw);
    let mut sessions = s.sessions.lock().await;
    sessions.retain(|_, (_, at)| at.elapsed() < SESSION_TTL);
    sessions.insert(token.clone(), (r.device_id, Instant::now()));
    Ok(Json(serde_json::json!({ "token": token, "expires_in": SESSION_TTL.as_secs() })))
}

// ---------- MLS KeyPackages ----------

#[derive(Deserialize)]
struct KeyPackagesReq {
    packages: Vec<String>,
}

async fn upload_keypackages(State(s): State<AppState>, headers: HeaderMap, Json(r): Json<KeyPackagesReq>) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    if r.packages.is_empty() || r.packages.len() > 100 {
        return Err(bad());
    }
    let mut tx = s.db.begin().await.map_err(db_err)?;
    let have: i64 = sqlx::query_scalar("select count(*) from keypackages where device_id = $1")
        .bind(dev)
        .fetch_one(&mut *tx)
        .await
        .map_err(db_err)?;
    if have + r.packages.len() as i64 > 200 {
        return Err(fail(StatusCode::CONFLICT, "limit"));
    }
    for p in &r.packages {
        let kp = b64(p)?;
        if kp.is_empty() || kp.len() > MAX_KEYPACKAGE {
            return Err(bad());
        }
        sqlx::query("insert into keypackages (device_id, kp) values ($1, $2)")
            .bind(dev)
            .bind(kp)
            .execute(&mut *tx)
            .await
            .map_err(db_err)?;
    }
    tx.commit().await.map_err(db_err)?;
    Ok(StatusCode::CREATED)
}

/// Gibt ein KeyPackage heraus und verbraucht es (jedes nur einmal).
/// Das letzte bleibt liegen und wird mehrfach ausgegeben (MLS "last resort"),
/// damit niemand ein Gerät durch Leerräumen des Vorrats unerreichbar machen kann.
async fn take_keypackage(State(s): State<AppState>, headers: HeaderMap, Path(device): Path<Uuid>) -> ApiResult<Json<serde_json::Value>> {
    let dev = auth(&s, &headers).await?;
    limit(&s, "keypackage", dev_key(dev), 60).await?;
    let taken: Option<Vec<u8>> = sqlx::query_scalar(
        "delete from keypackages where id = (select id from keypackages where device_id = $1 order by id limit 1 for update skip locked) \
         and (select count(*) from keypackages where device_id = $1) > 1 returning kp",
    )
    .bind(device)
    .fetch_optional(&s.db)
    .await
    .map_err(db_err)?;
    let kp: Vec<u8> = match taken {
        Some(kp) => kp,
        None => sqlx::query_scalar("select kp from keypackages where device_id = $1 order by id desc limit 1")
            .bind(device)
            .fetch_optional(&s.db)
            .await
            .map_err(db_err)?
            .ok_or_else(|| fail(StatusCode::NOT_FOUND, "none"))?,
    };
    Ok(Json(serde_json::json!({ "keypackage": B64.encode(kp) })))
}

// ---------- Gruppen & Mitglieder ----------

#[derive(Deserialize)]
struct GroupReq {
    group_id: Uuid,
}

async fn create_group(State(s): State<AppState>, headers: HeaderMap, Json(r): Json<GroupReq>) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    limit(&s, "group", dev_key(dev), 50).await?;
    let mut tx = s.db.begin().await.map_err(db_err)?;
    let res = sqlx::query("insert into groups (id) values ($1) on conflict do nothing")
        .bind(r.group_id)
        .execute(&mut *tx)
        .await
        .map_err(db_err)?;
    if res.rows_affected() == 0 {
        return Err(fail(StatusCode::CONFLICT, "exists"));
    }
    sqlx::query("insert into group_members (group_id, device_id, admin) values ($1, $2, true)")
        .bind(r.group_id)
        .bind(dev)
        .execute(&mut *tx)
        .await
        .map_err(db_err)?;
    tx.commit().await.map_err(db_err)?;
    Ok(StatusCode::CREATED)
}

#[derive(Deserialize)]
struct MemberReq {
    #[serde(default, with = "time::serde::rfc3339::option")]
    expires_at: Option<OffsetDateTime>,
    #[serde(default)]
    admin: bool,
}

/// Gerät aufnehmen (nach bestätigter Beitrittsanfrage). Temporäre Zugänge mit Ablaufzeit.
async fn add_member(
    State(s): State<AppState>,
    headers: HeaderMap,
    Path((group, device)): Path<(Uuid, Uuid)>,
    Json(r): Json<MemberReq>,
) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    require_admin(&s, group, dev).await?;
    if r.admin && r.expires_at.is_some() {
        return Err(bad());
    }
    if !r.admin {
        // Der letzte Admin darf sich nicht selbst herabstufen, sonst ist der Kreis unverwaltbar
        let other_admins: i64 = sqlx::query_scalar("select count(*) from group_members where group_id = $1 and admin and device_id <> $2")
            .bind(group)
            .bind(device)
            .fetch_one(&s.db)
            .await
            .map_err(db_err)?;
        if other_admins == 0 {
            return Err(fail(StatusCode::CONFLICT, "last_admin"));
        }
    }
    sqlx::query(
        "insert into group_members (group_id, device_id, expires_at, admin) values ($1, $2, $3, $4) \
         on conflict (group_id, device_id) do update set expires_at = excluded.expires_at, admin = excluded.admin",
    )
    .bind(group)
    .bind(device)
    .bind(r.expires_at)
    .bind(r.admin)
    .execute(&s.db)
    .await
    .map_err(|e| if is_fk_violation(&e) { fail(StatusCode::NOT_FOUND, "unknown_device") } else { db_err(e) })?;
    Ok(StatusCode::NO_CONTENT)
}

/// Entfernen durch die gepflegte Person oder Austritt durch das Gerät selbst.
async fn remove_member(State(s): State<AppState>, headers: HeaderMap, Path((group, device)): Path<(Uuid, Uuid)>) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    if dev != device {
        require_admin(&s, group, dev).await?;
    }
    let mut tx = s.db.begin().await.map_err(db_err)?;
    let was_admin: bool = sqlx::query_scalar("delete from group_members where group_id = $1 and device_id = $2 returning admin")
        .bind(group)
        .bind(device)
        .fetch_optional(&mut *tx)
        .await
        .map_err(db_err)?
        .ok_or_else(|| fail(StatusCode::NOT_FOUND, "not_member"))?;
    if was_admin {
        let left: i64 = sqlx::query_scalar("select count(*) from group_members where group_id = $1 and admin")
            .bind(group)
            .fetch_one(&mut *tx)
            .await
            .map_err(db_err)?;
        if left == 0 {
            return Err(fail(StatusCode::CONFLICT, "last_admin"));
        }
    }
    tx.commit().await.map_err(db_err)?;
    Ok(StatusCode::NO_CONTENT)
}

// ---------- Nachrichten ----------

fn yes() -> bool {
    true
}

#[derive(Deserialize)]
struct MessageReq {
    epoch: i64,
    ciphertext: String,
    priority: String,
    kind: String,
    /// Nur für ein Gerät bestimmt (MLS-Welcome).
    #[serde(default)]
    to: Option<Uuid>,
    /// false: stille Synchronisation ohne sichtbare Mitteilung.
    #[serde(default = "yes")]
    notify: bool,
}

async fn post_message(
    State(s): State<AppState>,
    headers: HeaderMap,
    Path(group): Path<Uuid>,
    Json(r): Json<MessageReq>,
) -> ApiResult<Json<serde_json::Value>> {
    let dev = auth(&s, &headers).await?;
    require_member(&s, group, dev).await?;
    let ct = b64(&r.ciphertext)?;
    if ct.is_empty() || ct.len() > MAX_MESSAGE {
        return Err(fail(StatusCode::PAYLOAD_TOO_LARGE, "too_large"));
    }
    if !["urgent", "normal"].contains(&r.priority.as_str()) || !["app", "commit", "welcome"].contains(&r.kind.as_str()) {
        return Err(bad());
    }
    if r.kind == "welcome" && r.to.is_none() {
        return Err(bad());
    }
    // Commits ändern den Kreisschlüssel und zählen die Reihenfolge weiter: nicht für temporäre Gäste
    if r.kind == "commit" {
        let permanent: Option<bool> = sqlx::query_scalar("select expires_at is null from group_members where group_id = $1 and device_id = $2")
            .bind(group)
            .bind(dev)
            .fetch_optional(&s.db)
            .await
            .map_err(db_err)?;
        if permanent != Some(true) {
            return Err(fail(StatusCode::FORBIDDEN, "forbidden"));
        }
    }
    // Notrufe haben ein eigenes Kontingent, damit normale Nachrichten sie nie blockieren
    if r.priority == "urgent" {
        limit(&s, "urgent", dev_key(dev), 300).await?;
    } else {
        limit(&s, "message", dev_key(dev), 3000).await?;
    }
    if let Some(to) = r.to {
        require_member(&s, group, to).await.map_err(|_| bad())?;
    }
    let mut tx = s.db.begin().await.map_err(db_err)?;
    let epoch: i64 = sqlx::query_scalar("select epoch from groups where id = $1 for update")
        .bind(group)
        .fetch_one(&mut *tx)
        .await
        .map_err(db_err)?;
    // Commits nur in linearer Reihenfolge, sonst holt der Client nach und versucht es erneut
    if r.kind == "commit" && r.epoch != epoch {
        return Err(fail(StatusCode::CONFLICT, "epoch_conflict"));
    }
    let seq: i64 = sqlx::query_scalar(
        "insert into messages (group_id, epoch, kind, priority, ciphertext, sender, recipient) values ($1, $2, $3, $4, $5, $6, $7) returning seq",
    )
    .bind(group)
    .bind(r.epoch)
    .bind(&r.kind)
    .bind(&r.priority)
    .bind(ct)
    .bind(dev)
    .bind(r.to)
    .fetch_one(&mut *tx)
    .await
    .map_err(db_err)?;
    if r.kind == "commit" {
        sqlx::query("update groups set epoch = epoch + 1 where id = $1")
            .bind(group)
            .execute(&mut *tx)
            .await
            .map_err(db_err)?;
    }
    tx.commit().await.map_err(db_err)?;

    let urgent = r.priority == "urgent";
    let _ = s.events.send(Event { kind: "new", group_id: group, seq, priority: r.priority, sender: dev, to: r.to });
    if r.kind != "commit" {
        if let Some(p) = s.push.clone() {
            let db = s.db.clone();
            let job = push::Job { group, seq, sender: dev, to: r.to, urgent, notify: r.notify || urgent };
            tokio::spawn(async move { push::fan_out(&p, &db, job).await });
        }
    }
    Ok(Json(serde_json::json!({ "seq": seq })))
}

#[derive(Deserialize)]
struct After {
    after: Option<i64>,
    limit: Option<i64>,
}

async fn get_messages(
    State(s): State<AppState>,
    headers: HeaderMap,
    Path(group): Path<Uuid>,
    Query(q): Query<After>,
) -> ApiResult<Json<serde_json::Value>> {
    let dev = auth(&s, &headers).await?;
    require_member(&s, group, dev).await?;
    let rows = sqlx::query(
        "select seq, epoch, kind, priority, ciphertext from messages \
         where group_id = $1 and seq > $2 and (recipient is null or recipient = $4) order by seq limit $3",
    )
    .bind(group)
    .bind(q.after.unwrap_or(0))
    .bind(q.limit.unwrap_or(500).clamp(1, 500))
    .bind(dev)
    .fetch_all(&s.db)
    .await
    .map_err(db_err)?;
    let list: Vec<_> = rows
        .iter()
        .map(|r| {
            serde_json::json!({
                "seq": r.get::<i64, _>("seq"),
                "epoch": r.get::<i64, _>("epoch"),
                "kind": r.get::<String, _>("kind"),
                "priority": r.get::<String, _>("priority"),
                "ciphertext": B64.encode(r.get::<Vec<u8>, _>("ciphertext")),
            })
        })
        .collect();
    Ok(Json(serde_json::json!({ "messages": list })))
}

// ---------- Blobs (Fotos, Sprachnachrichten, Dokumente, Snapshots; clientseitig verschlüsselt) ----------

async fn upload_blob(State(s): State<AppState>, headers: HeaderMap, Path(group): Path<Uuid>, body: Bytes) -> ApiResult<Json<serde_json::Value>> {
    let dev = auth(&s, &headers).await?;
    require_member(&s, group, dev).await?;
    limit(&s, "blob", dev_key(dev), 200).await?;
    if body.is_empty() || body.len() > MAX_BLOB {
        return Err(fail(StatusCode::PAYLOAD_TOO_LARGE, "too_large"));
    }
    let stored: i64 = sqlx::query_scalar("select coalesce(sum(size), 0)::bigint from blobs where group_id = $1")
        .bind(group)
        .fetch_one(&s.db)
        .await
        .map_err(db_err)?;
    if stored + body.len() as i64 > MAX_GROUP_BLOBS {
        return Err(fail(StatusCode::INSUFFICIENT_STORAGE, "quota"));
    }
    let id = Uuid::new_v4();
    let path = s.blob_dir.join(id.to_string());
    tokio::fs::write(&path, &body).await.map_err(io_err)?;
    if let Err(e) = sqlx::query("insert into blobs (id, group_id, size, uploader) values ($1, $2, $3, $4)")
        .bind(id)
        .bind(group)
        .bind(body.len() as i64)
        .bind(dev)
        .execute(&s.db)
        .await
    {
        let _ = tokio::fs::remove_file(&path).await;
        return Err(db_err(e));
    }
    Ok(Json(serde_json::json!({ "blob_id": id })))
}

async fn blob_group(s: &AppState, id: Uuid) -> ApiResult<Uuid> {
    sqlx::query_scalar("select group_id from blobs where id = $1")
        .bind(id)
        .fetch_optional(&s.db)
        .await
        .map_err(db_err)?
        .ok_or_else(|| fail(StatusCode::NOT_FOUND, "not_found"))
}

async fn get_blob(State(s): State<AppState>, headers: HeaderMap, Path(id): Path<Uuid>) -> ApiResult<impl IntoResponse> {
    let dev = auth(&s, &headers).await?;
    require_member(&s, blob_group(&s, id).await?, dev).await?;
    let data = tokio::fs::read(s.blob_dir.join(id.to_string()))
        .await
        .map_err(|_| fail(StatusCode::NOT_FOUND, "not_found"))?;
    Ok(([(header::CONTENT_TYPE, "application/octet-stream")], data))
}

/// Empfang bestätigen (erst nach dem Entschlüsseln und Speichern auf dem Gerät).
/// Haben alle aktiven Geräte des Kreises bestätigt, löscht der Server die Datei sofort.
async fn ack_blob(State(s): State<AppState>, headers: HeaderMap, Path(id): Path<Uuid>) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    let group = blob_group(&s, id).await?;
    require_member(&s, group, dev).await?;
    sqlx::query("insert into blob_receipts (blob_id, device_id) values ($1, $2) on conflict do nothing")
        .bind(id)
        .bind(dev)
        .execute(&s.db)
        .await
        .map_err(db_err)?;
    let waiting: i64 = sqlx::query_scalar(
        "select count(*) from blobs b join group_members m on m.group_id = b.group_id \
         where b.id = $1 and (m.expires_at is null or m.expires_at > now()) and m.device_id is distinct from b.uploader \
         and not exists (select 1 from blob_receipts r where r.blob_id = b.id and r.device_id = m.device_id)",
    )
    .bind(id)
    .fetch_one(&s.db)
    .await
    .map_err(db_err)?;
    if waiting == 0 {
        sqlx::query("delete from blobs where id = $1").bind(id).execute(&s.db).await.map_err(db_err)?;
        let _ = tokio::fs::remove_file(s.blob_dir.join(id.to_string())).await;
    }
    Ok(StatusCode::NO_CONTENT)
}

/// Löschen darf, wer die Datei hochgeladen hat, oder ein Gerät der gepflegten Person.
async fn delete_blob(State(s): State<AppState>, headers: HeaderMap, Path(id): Path<Uuid>) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    let group = blob_group(&s, id).await?;
    require_member(&s, group, dev).await?;
    let uploader: Option<Uuid> = sqlx::query_scalar("select uploader from blobs where id = $1")
        .bind(id)
        .fetch_optional(&s.db)
        .await
        .map_err(db_err)?
        .flatten();
    if uploader != Some(dev) {
        require_admin(&s, group, dev).await?;
    }
    sqlx::query("delete from blobs where id = $1").bind(id).execute(&s.db).await.map_err(db_err)?;
    let _ = tokio::fs::remove_file(s.blob_dir.join(id.to_string())).await;
    Ok(StatusCode::NO_CONTENT)
}

// ---------- Backups (ID aus dem Wiederherstellungsschlüssel abgeleitet, Inhalt verschlüsselt) ----------

fn backup_id(s: &str) -> ApiResult<Vec<u8>> {
    if s.len() != 64 || !s.bytes().all(|c| c.is_ascii_hexdigit()) {
        return Err(bad());
    }
    (0..32).map(|i| u8::from_str_radix(&s[2 * i..2 * i + 2], 16).map_err(|_| bad())).collect()
}

async fn put_backup(State(s): State<AppState>, headers: HeaderMap, Path(id): Path<String>, body: Bytes) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    limit(&s, "backup_put", dev_key(dev), 6).await?;
    let id = backup_id(&id)?;
    if body.is_empty() || body.len() > MAX_BACKUP {
        return Err(fail(StatusCode::PAYLOAD_TOO_LARGE, "too_large"));
    }
    sqlx::query("insert into backups (id, data) values ($1, $2) on conflict (id) do update set data = excluded.data, updated_at = now()")
        .bind(id)
        .bind(body.to_vec())
        .execute(&s.db)
        .await
        .map_err(db_err)?;
    Ok(StatusCode::NO_CONTENT)
}

/// Ohne Anmeldung abrufbar (neues Gerät bei der Wiederherstellung). Nur wer die 12 Wörter kennt, kennt die ID.
async fn get_backup(State(s): State<AppState>, headers: HeaderMap, Path(id): Path<String>) -> ApiResult<impl IntoResponse> {
    limit(&s, "backup_get", ip_key(&s, &headers), 20).await?;
    let id = backup_id(&id)?;
    let data: Vec<u8> = sqlx::query_scalar("select data from backups where id = $1")
        .bind(id)
        .fetch_optional(&s.db)
        .await
        .map_err(db_err)?
        .ok_or_else(|| fail(StatusCode::NOT_FOUND, "not_found"))?;
    Ok(([(header::CONTENT_TYPE, "application/octet-stream")], data))
}

// ---------- Einladungen ----------

#[derive(Deserialize)]
struct InviteReq {
    invite_id: Uuid,
    tag: String,
    group_id: Uuid,
    #[serde(with = "time::serde::rfc3339")]
    expires_at: OffsetDateTime,
}

async fn create_invite(State(s): State<AppState>, headers: HeaderMap, Json(r): Json<InviteReq>) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    require_admin(&s, r.group_id, dev).await?;
    let tag = b64(&r.tag)?;
    let now = OffsetDateTime::now_utc();
    if tag.len() != 32 || r.expires_at <= now || r.expires_at > now + time::Duration::hours(24) {
        return Err(bad());
    }
    sqlx::query("insert into invites (id, group_id, created_by, tag, expires_at) values ($1, $2, $3, $4, $5)")
        .bind(r.invite_id)
        .bind(r.group_id)
        .bind(dev)
        .bind(tag)
        .bind(r.expires_at)
        .execute(&s.db)
        .await
        .map_err(|e| if is_unique_violation(&e) { fail(StatusCode::CONFLICT, "exists") } else { db_err(e) })?;
    Ok(StatusCode::CREATED)
}

#[derive(Deserialize)]
struct RedeemReq {
    tag: String,
    payload: String,
}

/// Einheitliche Antwort für falsch, benutzt, zurückgezogen, abgelaufen: invite_invalid.
/// Jede Einladung funktioniert genau einmal. Zugang gibt es erst nach Bestätigung durch die gepflegte Person.
async fn redeem_invite(State(s): State<AppState>, headers: HeaderMap, Json(r): Json<RedeemReq>) -> ApiResult<StatusCode> {
    limit(&s, "redeem", ip_key(&s, &headers), 5).await?;
    limit(&s, "redeem_all", [0u8; 32], 10_000).await?;
    let invalid = || fail(StatusCode::NOT_FOUND, "invite_invalid");
    let tag = b64(&r.tag).map_err(|_| invalid())?;
    let payload = b64(&r.payload).map_err(|_| invalid())?;
    if payload.is_empty() || payload.len() > MAX_MESSAGE {
        return Err(invalid());
    }
    let mut tx = s.db.begin().await.map_err(db_err)?;
    let id: Uuid = sqlx::query_scalar(
        "update invites set used = true where tag = $1 and not used and not revoked and expires_at > now() returning id",
    )
    .bind(tag)
    .fetch_optional(&mut *tx)
    .await
    .map_err(db_err)?
    .ok_or_else(invalid)?;
    sqlx::query("insert into invite_requests (invite_id, payload) values ($1, $2)")
        .bind(id)
        .bind(payload)
        .execute(&mut *tx)
        .await
        .map_err(db_err)?;
    tx.commit().await.map_err(db_err)?;
    Ok(StatusCode::ACCEPTED)
}

/// Die gepflegte Person holt Beitrittsanfragen ab und bestätigt oder lehnt ab.
async fn invite_requests(State(s): State<AppState>, headers: HeaderMap, Path(id): Path<Uuid>) -> ApiResult<Json<serde_json::Value>> {
    let dev = auth(&s, &headers).await?;
    let rows = sqlx::query(
        "select r.kind, r.payload from invite_requests r join invites i on i.id = r.invite_id \
         where i.id = $1 and i.created_by = $2 order by r.created_at",
    )
    .bind(id)
    .bind(dev)
    .fetch_all(&s.db)
    .await
    .map_err(db_err)?;
    let of = |kind: &str| -> Vec<String> {
        rows.iter()
            .filter(|r| r.get::<String, _>("kind") == kind)
            .map(|r| B64.encode(r.get::<Vec<u8>, _>("payload")))
            .collect()
    };
    Ok(Json(serde_json::json!({ "requests": of("join"), "reveals": of("reveal") })))
}

#[derive(Deserialize)]
struct PayloadReq {
    payload: String,
}

/// Sicherheitsnummer, Schritt 2: Die gepflegte Person antwortet auf eine Beitrittsanfrage
/// mit ihrem Schlüssel und Zufallswert. Der Server reicht nur durch.
async fn put_invite_reply(
    State(s): State<AppState>,
    headers: HeaderMap,
    Path(id): Path<Uuid>,
    Json(r): Json<PayloadReq>,
) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    let payload = b64(&r.payload)?;
    if payload.is_empty() || payload.len() > MAX_MESSAGE {
        return Err(fail(StatusCode::PAYLOAD_TOO_LARGE, "too_large"));
    }
    // Nur einmal: eine nachträglich geänderte Antwort würde das Verfahren aushebeln
    let res = sqlx::query(
        "update invites set reply = $3 where id = $1 and created_by = $2 and used and not revoked and reply is null and expires_at > now()",
    )
    .bind(id)
    .bind(dev)
    .bind(payload)
    .execute(&s.db)
    .await
    .map_err(db_err)?;
    Ok(if res.rows_affected() == 1 { StatusCode::NO_CONTENT } else { StatusCode::NOT_FOUND })
}

#[derive(Deserialize)]
struct TagReq {
    tag: String,
}

/// Das beitretende Gerät fragt nach der Antwort. 204, solange noch keine da ist.
async fn fetch_invite_reply(State(s): State<AppState>, headers: HeaderMap, Json(r): Json<TagReq>) -> ApiResult<impl IntoResponse> {
    limit(&s, "invite_reply", ip_key(&s, &headers), 240).await?;
    let invalid = || fail(StatusCode::NOT_FOUND, "invite_invalid");
    let tag = b64(&r.tag).map_err(|_| invalid())?;
    let reply: Option<Vec<u8>> = sqlx::query_scalar("select reply from invites where tag = $1 and used and not revoked and expires_at > now()")
        .bind(tag)
        .fetch_optional(&s.db)
        .await
        .map_err(db_err)?
        .ok_or_else(invalid)?;
    Ok(match reply {
        Some(p) => Json(serde_json::json!({ "payload": B64.encode(p) })).into_response(),
        None => StatusCode::NO_CONTENT.into_response(),
    })
}

/// Sicherheitsnummer, Schritt 3: Das beitretende Gerät legt Schlüssel und Zufallswert offen.
/// Genau einmal und erst, wenn die Antwort der gepflegten Person vorliegt.
async fn reveal_invite(State(s): State<AppState>, headers: HeaderMap, Json(r): Json<RedeemReq>) -> ApiResult<StatusCode> {
    limit(&s, "reveal", ip_key(&s, &headers), 20).await?;
    let invalid = || fail(StatusCode::NOT_FOUND, "invite_invalid");
    let tag = b64(&r.tag).map_err(|_| invalid())?;
    let payload = b64(&r.payload).map_err(|_| invalid())?;
    if payload.is_empty() || payload.len() > MAX_MESSAGE {
        return Err(invalid());
    }
    let mut tx = s.db.begin().await.map_err(db_err)?;
    let id: Uuid = sqlx::query_scalar(
        "select id from invites where tag = $1 and used and not revoked and reply is not null and expires_at > now() for update",
    )
    .bind(tag)
    .fetch_optional(&mut *tx)
    .await
    .map_err(db_err)?
    .ok_or_else(invalid)?;
    let done: i64 = sqlx::query_scalar("select count(*) from invite_requests where invite_id = $1 and kind = 'reveal'")
        .bind(id)
        .fetch_one(&mut *tx)
        .await
        .map_err(db_err)?;
    if done > 0 {
        return Err(invalid());
    }
    sqlx::query("insert into invite_requests (invite_id, kind, payload) values ($1, 'reveal', $2)")
        .bind(id)
        .bind(payload)
        .execute(&mut *tx)
        .await
        .map_err(db_err)?;
    tx.commit().await.map_err(db_err)?;
    Ok(StatusCode::ACCEPTED)
}

async fn revoke_invite(State(s): State<AppState>, headers: HeaderMap, Path(id): Path<Uuid>) -> ApiResult<StatusCode> {
    let dev = auth(&s, &headers).await?;
    let res = sqlx::query("update invites set revoked = true where id = $1 and created_by = $2")
        .bind(id)
        .bind(dev)
        .execute(&s.db)
        .await
        .map_err(db_err)?;
    Ok(if res.rows_affected() == 1 { StatusCode::NO_CONTENT } else { StatusCode::NOT_FOUND })
}

// ---------- Echtzeit ----------

async fn stream(State(s): State<AppState>, headers: HeaderMap, ws: WebSocketUpgrade) -> ApiResult<impl IntoResponse> {
    let dev = auth(&s, &headers).await?;
    Ok(ws.on_upgrade(move |socket| pump(s, dev, socket)))
}

async fn pump(s: AppState, dev: Uuid, mut socket: WebSocket) {
    let mut rx = s.events.subscribe();
    let mut beat = tokio::time::interval(Duration::from_secs(30));
    let mut member: HashMap<Uuid, (bool, Instant)> = HashMap::new();
    let started = Instant::now();
    loop {
        tokio::select! {
            ev = rx.recv() => match ev {
                Ok(ev) => {
                    if ev.sender == dev || ev.to.is_some_and(|t| t != dev) { continue; }
                    let cached = member.get(&ev.group_id).filter(|(_, at)| at.elapsed() < MEMBER_CACHE).map(|(ok, _)| *ok);
                    let ok = match cached {
                        Some(ok) => ok,
                        None => {
                            let ok = require_member(&s, ev.group_id, dev).await.is_ok();
                            member.insert(ev.group_id, (ok, Instant::now()));
                            ok
                        }
                    };
                    if !ok { continue; }
                    let text = serde_json::to_string(&ev).unwrap_or_default();
                    if socket.send(Message::Text(text)).await.is_err() { break; }
                }
                Err(broadcast::error::RecvError::Lagged(_)) => {
                    // Client holt per REST nach, ab der letzten bekannten Sequenz
                    if socket.send(Message::Text("{\"type\":\"resync\"}".into())).await.is_err() { break; }
                }
                Err(_) => break,
            },
            _ = beat.tick() => {
                // Sitzungen laufen ab, offene Verbindungen sonst nie: nach WS_MAX_AGE neu anmelden
                if started.elapsed() > WS_MAX_AGE { break; }
                if socket.send(Message::Ping(Vec::new())).await.is_err() { break; }
            }
            msg = socket.recv() => if !matches!(msg, Some(Ok(_))) { break; },
        }
    }
}
