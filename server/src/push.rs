//! Push über APNs (iOS) und FCM (Android). Nie mit Inhalt: nur Gruppe und Sequenznummer.
//! Die App holt und entschlüsselt selbst (iOS: Notification Service Extension).
//! Desktop-Apps halten eine WebSocket-Verbindung und brauchen keinen Push.

use jsonwebtoken::{encode, Algorithm, EncodingKey, Header};
use serde::Deserialize;
use serde_json::json;
use sqlx::{PgPool, Row};
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};
use tokio::sync::Mutex;
use uuid::Uuid;

const TOKEN_REFRESH: Duration = Duration::from_secs(45 * 60);

pub struct Push {
    http: reqwest::Client,
    apns: Option<Apns>,
    fcm: Option<Fcm>,
}

struct Apns {
    key: EncodingKey,
    key_id: String,
    team_id: String,
    topic: String,
    host: &'static str,
    critical: bool,
    jwt: Mutex<Option<(String, Instant)>>,
}

struct Fcm {
    key: EncodingKey,
    email: String,
    project: String,
    token_uri: String,
    access: Mutex<Option<(String, Instant)>>,
}

#[derive(Deserialize)]
struct ServiceAccount {
    project_id: String,
    client_email: String,
    private_key: String,
    token_uri: String,
}

pub struct Job {
    pub group: Uuid,
    pub seq: i64,
    pub sender: Uuid,
    pub to: Option<Uuid>,
    pub urgent: bool,
    pub notify: bool,
}

enum Outcome {
    Delivered,
    Gone,
    Failed,
}

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

fn env(k: &str) -> Option<String> {
    std::env::var(k).ok().filter(|v| !v.trim().is_empty())
}

impl Push {
    pub fn from_env() -> Option<Self> {
        let apns = apns_from_env();
        let fcm = fcm_from_env();
        tracing::info!(apns = apns.is_some(), fcm = fcm.is_some(), "Push eingerichtet");
        if apns.is_none() && fcm.is_none() {
            tracing::warn!("Push ist aus: weder APNs noch FCM eingerichtet (siehe deploy/SERVER_EINRICHTEN.md)");
            return None;
        }
        let http = reqwest::Client::builder().timeout(Duration::from_secs(15)).build().ok()?;
        Some(Self { http, apns, fcm })
    }

    async fn send_one(&self, platform: &str, token: &str, j: &Job) -> Outcome {
        match (platform, &self.apns, &self.fcm) {
            ("ios", Some(a), _) => self.apns_send(a, token, j).await,
            ("android", _, Some(f)) => self.fcm_send(f, token, j).await,
            _ => Outcome::Failed,
        }
    }

    async fn apns_send(&self, a: &Apns, token: &str, j: &Job) -> Outcome {
        let Some(jwt) = apns_jwt(a).await else { return Outcome::Failed };
        let (body, push_type, prio) = if j.notify {
            let text = if j.urgent { "Notruf im Pflegekreis" } else { "Neue Nachricht im Pflegekreis" };
            let mut aps = json!({
                "alert": { "title": "Kissenpost", "body": text },
                "mutable-content": 1,
                "thread-id": j.group.to_string(),
                "sound": "default"
            });
            if j.urgent {
                aps["interruption-level"] = json!(if a.critical { "critical" } else { "time-sensitive" });
                if a.critical {
                    aps["sound"] = json!({ "critical": 1, "name": "default", "volume": 1.0 });
                }
            }
            (json!({ "aps": aps, "g": j.group, "s": j.seq }), "alert", "10")
        } else {
            (json!({ "aps": { "content-available": 1 }, "g": j.group, "s": j.seq }), "background", "5")
        };
        let res = self
            .http
            .post(format!("https://{}/3/device/{}", a.host, token))
            .bearer_auth(jwt)
            .header("apns-topic", a.topic.as_str())
            .header("apns-push-type", push_type)
            .header("apns-priority", prio)
            .header("apns-expiration", (now() + 3600).to_string())
            .json(&body)
            .send()
            .await;
        match res {
            Ok(r) if r.status().is_success() => Outcome::Delivered,
            Ok(r) if r.status().as_u16() == 410 => Outcome::Gone,
            Ok(r) => {
                let status = r.status();
                let text = r.text().await.unwrap_or_default();
                if text.contains("BadDeviceToken") || text.contains("Unregistered") {
                    Outcome::Gone
                } else {
                    tracing::warn!(%status, reason = %text, "APNs hat abgelehnt");
                    Outcome::Failed
                }
            }
            Err(e) => {
                tracing::warn!(error = %e, "APNs nicht erreichbar");
                Outcome::Failed
            }
        }
    }

    async fn fcm_send(&self, f: &Fcm, token: &str, j: &Job) -> Outcome {
        let Some(access) = self.fcm_token(f).await else { return Outcome::Failed };
        let urgent = if j.urgent { "1" } else { "0" };
        let notify = if j.notify { "1" } else { "0" };
        let priority = if j.notify { "HIGH" } else { "NORMAL" };
        let body = json!({
            "message": {
                "token": token,
                "data": { "g": j.group.to_string(), "s": j.seq.to_string(), "u": urgent, "n": notify },
                "android": { "priority": priority, "ttl": "3600s" }
            }
        });
        let res = self
            .http
            .post(format!("https://fcm.googleapis.com/v1/projects/{}/messages:send", f.project))
            .bearer_auth(access)
            .json(&body)
            .send()
            .await;
        match res {
            Ok(r) if r.status().is_success() => Outcome::Delivered,
            Ok(r) if r.status().as_u16() == 404 => Outcome::Gone,
            Ok(r) => {
                tracing::warn!(status = %r.status(), "FCM hat abgelehnt");
                Outcome::Failed
            }
            Err(e) => {
                tracing::warn!(error = %e, "FCM nicht erreichbar");
                Outcome::Failed
            }
        }
    }

    async fn fcm_token(&self, f: &Fcm) -> Option<String> {
        let mut cached = f.access.lock().await;
        if let Some((t, at)) = cached.as_ref() {
            if at.elapsed() < TOKEN_REFRESH {
                return Some(t.clone());
            }
        }
        let iat = now();
        let claims = json!({
            "iss": f.email,
            "scope": "https://www.googleapis.com/auth/firebase.messaging",
            "aud": f.token_uri,
            "iat": iat,
            "exp": iat + 3600
        });
        let assertion = encode(&Header::new(Algorithm::RS256), &claims, &f.key)
            .map_err(|e| tracing::warn!(error = %e, "FCM-Anmeldung"))
            .ok()?;
        #[derive(Deserialize)]
        struct Token {
            access_token: String,
        }
        let res = self
            .http
            .post(&f.token_uri)
            .form(&[("grant_type", "urn:ietf:params:oauth:grant-type:jwt-bearer"), ("assertion", assertion.as_str())])
            .send()
            .await
            .map_err(|e| tracing::warn!(error = %e, "FCM-Anmeldung"))
            .ok()?;
        let tok: Token = res
            .error_for_status()
            .map_err(|e| tracing::warn!(error = %e, "FCM-Anmeldung abgelehnt"))
            .ok()?
            .json()
            .await
            .ok()?;
        *cached = Some((tok.access_token.clone(), Instant::now()));
        Some(tok.access_token)
    }
}

async fn apns_jwt(a: &Apns) -> Option<String> {
    let mut cached = a.jwt.lock().await;
    if let Some((t, at)) = cached.as_ref() {
        if at.elapsed() < TOKEN_REFRESH {
            return Some(t.clone());
        }
    }
    let mut header = Header::new(Algorithm::ES256);
    header.kid = Some(a.key_id.clone());
    let t = encode(&header, &json!({ "iss": a.team_id, "iat": now() }), &a.key)
        .map_err(|e| tracing::warn!(error = %e, "APNs-Anmeldung"))
        .ok()?;
    *cached = Some((t.clone(), Instant::now()));
    Some(t)
}

fn apns_from_env() -> Option<Apns> {
    let file = env("APNS_KEY_FILE")?;
    let pem = std::fs::read(&file).map_err(|e| tracing::warn!(error = %e, file = %file, "APNs-Schlüssel nicht lesbar")).ok()?;
    let key = EncodingKey::from_ec_pem(&pem).map_err(|e| tracing::warn!(error = %e, "APNs-Schlüssel ungültig")).ok()?;
    let (Some(key_id), Some(team_id), Some(topic)) = (env("APNS_KEY_ID"), env("APNS_TEAM_ID"), env("APNS_TOPIC")) else {
        tracing::warn!("APNS_KEY_ID, APNS_TEAM_ID oder APNS_TOPIC fehlt");
        return None;
    };
    Some(Apns {
        key,
        key_id,
        team_id,
        topic,
        host: if env("APNS_SANDBOX").as_deref() == Some("1") { "api.sandbox.push.apple.com" } else { "api.push.apple.com" },
        critical: env("APNS_CRITICAL").as_deref() == Some("1"),
        jwt: Mutex::new(None),
    })
}

fn fcm_from_env() -> Option<Fcm> {
    let file = env("FCM_SERVICE_ACCOUNT_FILE")?;
    let raw = std::fs::read(&file).map_err(|e| tracing::warn!(error = %e, file = %file, "FCM-Dienstkonto nicht lesbar")).ok()?;
    let sa: ServiceAccount = serde_json::from_slice(&raw).map_err(|e| tracing::warn!(error = %e, "FCM-Dienstkonto ungültig")).ok()?;
    let key = EncodingKey::from_rsa_pem(sa.private_key.as_bytes())
        .map_err(|e| tracing::warn!(error = %e, "FCM-Schlüssel ungültig"))
        .ok()?;
    Some(Fcm { key, email: sa.client_email, project: sa.project_id, token_uri: sa.token_uri, access: Mutex::new(None) })
}

/// An alle anderen aktiven Geräte der Gruppe (oder nur an `to`). Ungültige Tokens werden entfernt.
pub async fn fan_out(push: &Push, db: &PgPool, j: Job) {
    let rows = match sqlx::query(
        "select d.id, d.platform, d.push_token from group_members m join devices d on d.id = m.device_id \
         where m.group_id = $1 and d.id <> $2 and d.push_token is not null and d.platform in ('ios', 'android') \
         and (m.expires_at is null or m.expires_at > now()) and ($3::uuid is null or d.id = $3)",
    )
    .bind(j.group)
    .bind(j.sender)
    .bind(j.to)
    .fetch_all(db)
    .await
    {
        Ok(r) => r,
        Err(e) => {
            tracing::warn!(error = %e, "Push-Empfänger nicht lesbar");
            return;
        }
    };
    for r in rows {
        let id: Uuid = r.get("id");
        let platform: String = r.get("platform");
        let token: String = r.get("push_token");
        if matches!(push.send_one(&platform, &token, &j).await, Outcome::Gone) {
            let _ = sqlx::query("update devices set push_token = null where id = $1").bind(id).execute(db).await;
        }
    }
}
