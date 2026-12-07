//! Integrationstest gegen eine echte PostgreSQL-Datenbank.
//! Startet den fertig gebauten Relay als eigenen Prozess und spielt die Abläufe aus docs/API.md durch.
//!
//! Läuft nur, wenn `TEST_DATABASE_URL` gesetzt ist (sonst wird übersprungen), z. B.:
//!   TEST_DATABASE_URL=postgres://postgres@127.0.0.1:5432/kp_test cargo test
//! Die Datenbank darf Daten früherer Läufe enthalten: alle IDs sind zufällig.

use base64::{engine::general_purpose::STANDARD as B64, Engine};
use ed25519_dalek::{Signer, SigningKey};
use futures_util::StreamExt;
use rand::{rngs::OsRng, RngCore};
use reqwest::{Client, StatusCode};
use serde_json::{json, Value};
use std::{
    net::TcpListener,
    process::{Child, Command, Stdio},
    time::Duration,
};
use uuid::Uuid;

struct Relay {
    child: Child,
    base: String,
    ws: String,
}

impl Drop for Relay {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn free_port() -> u16 {
    TcpListener::bind("127.0.0.1:0").unwrap().local_addr().unwrap().port()
}

async fn start(db: &str) -> Relay {
    let port = free_port();
    let blobs = std::env::temp_dir().join(format!("kp-blobs-{}", Uuid::new_v4()));
    let child = Command::new(env!("CARGO_BIN_EXE_kissenpost-relay"))
        .env("DATABASE_URL", db)
        .env("BIND", format!("127.0.0.1:{port}"))
        .env("BLOB_DIR", &blobs)
        .env("RUST_LOG", "warn")
        .env("PUBLIC_HOST", "relay.test.example")
        .env_remove("APNS_KEY_FILE")
        .env_remove("FCM_SERVICE_ACCOUNT_FILE")
        .stdout(Stdio::null())
        .spawn()
        .expect("Relay startet nicht");
    let relay = Relay { child, base: format!("http://127.0.0.1:{port}/v1"), ws: format!("ws://127.0.0.1:{port}/v1/stream") };
    let http = Client::new();
    for _ in 0..100 {
        if let Ok(r) = http.get(format!("{}/health", relay.base)).send().await {
            if r.status() == StatusCode::OK {
                return relay;
            }
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    panic!("Relay wurde nicht bereit");
}

struct Device {
    id: Uuid,
    key: SigningKey,
    token: String,
}

/// Jede Anfrage bekommt eine eigene (vorgetäuschte) Client-IP, damit die IP-Limits den Test nicht bremsen.
fn ip() -> String {
    format!("10.{}.{}.{}", OsRng.next_u32() % 250, OsRng.next_u32() % 250, OsRng.next_u32() % 250)
}

struct T {
    http: Client,
    base: String,
}

impl T {
    async fn call(&self, method: reqwest::Method, path: &str, token: Option<&str>, body: Option<Value>) -> (StatusCode, Value) {
        let mut req = self.http.request(method, format!("{}{}", self.base, path)).header("x-forwarded-for", ip());
        if let Some(t) = token {
            req = req.bearer_auth(t);
        }
        if let Some(b) = body {
            req = req.json(&b);
        }
        let res = req.send().await.unwrap();
        let status = res.status();
        let text = res.text().await.unwrap();
        (status, serde_json::from_str(&text).unwrap_or(Value::Null))
    }

    async fn post(&self, path: &str, token: Option<&str>, body: Value) -> (StatusCode, Value) {
        self.call(reqwest::Method::POST, path, token, Some(body)).await
    }
    async fn put(&self, path: &str, token: Option<&str>, body: Value) -> (StatusCode, Value) {
        self.call(reqwest::Method::PUT, path, token, Some(body)).await
    }
    async fn get(&self, path: &str, token: Option<&str>) -> (StatusCode, Value) {
        self.call(reqwest::Method::GET, path, token, None).await
    }
    async fn delete(&self, path: &str, token: Option<&str>) -> (StatusCode, Value) {
        self.call(reqwest::Method::DELETE, path, token, None).await
    }

    async fn register(&self, platform: &str) -> Device {
        let mut seed = [0u8; 32];
        OsRng.fill_bytes(&mut seed);
        let key = SigningKey::from_bytes(&seed);
        let id = Uuid::new_v4();
        let (s, _) = self
            .post(
                "/devices",
                None,
                json!({ "device_id": id, "identity_key": B64.encode(key.verifying_key().as_bytes()), "platform": platform }),
            )
            .await;
        assert_eq!(s, StatusCode::CREATED);
        let token = self.login(id, &key).await;
        Device { id, key, token }
    }

    async fn login(&self, id: Uuid, key: &SigningKey) -> String {
        let (s, v) = self.post("/auth/challenge", None, json!({ "device_id": id })).await;
        assert_eq!(s, StatusCode::OK);
        let nonce = B64.decode(v["nonce"].as_str().unwrap()).unwrap();
        let mut msg = b"kissenpost-auth-v1".to_vec();
        msg.extend_from_slice(&nonce);
        let sig = key.sign(&msg);
        let (s, v) = self.post("/auth/verify", None, json!({ "device_id": id, "signature": B64.encode(sig.to_bytes()) })).await;
        assert_eq!(s, StatusCode::OK, "{v}");
        assert_eq!(v["expires_in"], 900);
        v["token"].as_str().unwrap().to_string()
    }
}

fn rand_b64(n: usize) -> String {
    let mut b = vec![0u8; n];
    OsRng.fill_bytes(&mut b);
    B64.encode(b)
}

#[tokio::test]
async fn relay_end_to_end() {
    let Ok(db) = std::env::var("TEST_DATABASE_URL") else {
        eprintln!("TEST_DATABASE_URL nicht gesetzt: Integrationstest übersprungen");
        return;
    };
    let relay = start(&db).await;
    let t = T { http: Client::new(), base: relay.base.clone() };

    // ---------- Geräte & Anmeldung ----------
    let (s, _) = t.post("/devices", None, json!({ "device_id": Uuid::new_v4(), "identity_key": rand_b64(5), "platform": "ios" })).await;
    assert_eq!(s, StatusCode::BAD_REQUEST, "kaputter Schlüssel");
    let (s, _) = t
        .post("/devices", None, json!({ "device_id": Uuid::new_v4(), "identity_key": B64.encode(SigningKey::from_bytes(&[7; 32]).verifying_key().as_bytes()), "platform": "linux" }))
        .await;
    assert_eq!(s, StatusCode::BAD_REQUEST, "unbekannte Plattform");

    let a = t.register("ios").await; // gepflegte Person (Admin)
    let b = t.register("android").await; // Pflegeperson
    let c = t.register("android").await; // temporärer Gast
    let x = t.register("macos").await; // Außenstehende

    let (s, _) = t
        .post("/devices", None, json!({ "device_id": a.id, "identity_key": B64.encode(a.key.verifying_key().as_bytes()), "platform": "ios" }))
        .await;
    assert_eq!(s, StatusCode::CONFLICT, "Gerät doppelt");

    // Falsche Signatur verbraucht die Challenge nicht, Signatur ohne Zweck-Vorsatz gilt nicht
    let (_, v) = t.post("/auth/challenge", None, json!({ "device_id": b.id })).await;
    let nonce = B64.decode(v["nonce"].as_str().unwrap()).unwrap();
    let wrong = x.key.sign(&nonce);
    let (s, _) = t.post("/auth/verify", None, json!({ "device_id": b.id, "signature": B64.encode(wrong.to_bytes()) })).await;
    assert_eq!(s, StatusCode::UNAUTHORIZED);
    let bare = b.key.sign(&nonce);
    let (s, _) = t.post("/auth/verify", None, json!({ "device_id": b.id, "signature": B64.encode(bare.to_bytes()) })).await;
    assert_eq!(s, StatusCode::UNAUTHORIZED, "ohne kissenpost-auth-v1");
    let mut msg = b"kissenpost-auth-v1".to_vec();
    msg.extend_from_slice(&nonce);
    let (s, _) = t.post("/auth/verify", None, json!({ "device_id": b.id, "signature": B64.encode(b.key.sign(&msg).to_bytes()) })).await;
    assert_eq!(s, StatusCode::OK, "Challenge nach Fehlversuchen noch gültig");
    let (s, _) = t.post("/auth/verify", None, json!({ "device_id": b.id, "signature": B64.encode(b.key.sign(&msg).to_bytes()) })).await;
    assert_eq!(s, StatusCode::UNAUTHORIZED, "Replay");

    // ---------- Gruppe ----------
    let g = Uuid::new_v4();
    let (s, _) = t.get(&format!("/groups/{g}/messages"), None).await;
    assert_eq!(s, StatusCode::UNAUTHORIZED);
    let (s, _) = t.get(&format!("/groups/{g}/messages"), Some("falsch")).await;
    assert_eq!(s, StatusCode::UNAUTHORIZED);
    let (s, _) = t.post("/groups", Some(&a.token), json!({ "group_id": g })).await;
    assert_eq!(s, StatusCode::CREATED);
    let (s, _) = t.post("/groups", Some(&x.token), json!({ "group_id": g })).await;
    assert_eq!(s, StatusCode::CONFLICT);

    // ---------- Einladung mit Commit-Reveal ----------
    let invite = Uuid::new_v4();
    let tag = rand_b64(32);
    let expires = time::OffsetDateTime::now_utc() + time::Duration::hours(1);
    let expires = expires.format(&time::format_description::well_known::Rfc3339).unwrap();
    let (s, _) = t.post("/invites", Some(&b.token), json!({ "invite_id": Uuid::new_v4(), "tag": rand_b64(32), "group_id": g, "expires_at": expires })).await;
    assert_eq!(s, StatusCode::FORBIDDEN, "nur Admin lädt ein");
    let too_long = (time::OffsetDateTime::now_utc() + time::Duration::hours(25)).format(&time::format_description::well_known::Rfc3339).unwrap();
    let (s, _) = t.post("/invites", Some(&a.token), json!({ "invite_id": Uuid::new_v4(), "tag": rand_b64(32), "group_id": g, "expires_at": too_long })).await;
    assert_eq!(s, StatusCode::BAD_REQUEST, "höchstens 24 h");
    let (s, _) = t.post("/invites", Some(&a.token), json!({ "invite_id": invite, "tag": tag, "group_id": g, "expires_at": expires })).await;
    assert_eq!(s, StatusCode::CREATED);
    let (s, _) = t.post("/invites", Some(&a.token), json!({ "invite_id": invite, "tag": rand_b64(32), "group_id": g, "expires_at": expires })).await;
    assert_eq!(s, StatusCode::CONFLICT);

    let (s, v) = t.post("/invites/redeem", None, json!({ "tag": rand_b64(32), "payload": rand_b64(40) })).await;
    assert_eq!((s, v["error"].as_str()), (StatusCode::NOT_FOUND, Some("invite_invalid")));
    let (s, _) = t.post("/invites/reveal", None, json!({ "tag": tag, "payload": rand_b64(40) })).await;
    assert_eq!(s, StatusCode::NOT_FOUND, "Offenlegung vor dem Einlösen");
    let (s, _) = t.post("/invites/redeem", None, json!({ "tag": tag, "payload": rand_b64(40) })).await;
    assert_eq!(s, StatusCode::ACCEPTED);
    let (s, v) = t.post("/invites/redeem", None, json!({ "tag": tag, "payload": rand_b64(40) })).await;
    assert_eq!((s, v["error"].as_str()), (StatusCode::NOT_FOUND, Some("invite_invalid")), "nur einmal");

    let (s, v) = t.get(&format!("/invites/{invite}/requests"), Some(&b.token)).await;
    assert_eq!(s, StatusCode::OK);
    assert_eq!(v["requests"].as_array().unwrap().len(), 0, "fremde Einladung unsichtbar");
    let (_, v) = t.get(&format!("/invites/{invite}/requests"), Some(&a.token)).await;
    assert_eq!(v["requests"].as_array().unwrap().len(), 1);

    let (s, _) = t.post("/invites/reply", None, json!({ "tag": tag })).await;
    assert_eq!(s, StatusCode::NO_CONTENT, "noch keine Antwort");
    let (s, _) = t.post("/invites/reveal", None, json!({ "tag": tag, "payload": rand_b64(40) })).await;
    assert_eq!(s, StatusCode::NOT_FOUND, "Offenlegung erst nach Antwort");
    let reply = rand_b64(48);
    let (s, _) = t.put(&format!("/invites/{invite}/reply"), Some(&a.token), json!({ "payload": reply })).await;
    assert_eq!(s, StatusCode::NO_CONTENT);
    let (s, _) = t.put(&format!("/invites/{invite}/reply"), Some(&a.token), json!({ "payload": rand_b64(48) })).await;
    assert_eq!(s, StatusCode::NOT_FOUND, "Antwort nur einmal");
    let (s, v) = t.post("/invites/reply", None, json!({ "tag": tag })).await;
    assert_eq!((s, v["payload"].as_str()), (StatusCode::OK, Some(reply.as_str())));
    let (s, _) = t.post("/invites/reveal", None, json!({ "tag": tag, "payload": rand_b64(40) })).await;
    assert_eq!(s, StatusCode::ACCEPTED);
    let (s, _) = t.post("/invites/reveal", None, json!({ "tag": tag, "payload": rand_b64(40) })).await;
    assert_eq!(s, StatusCode::NOT_FOUND, "Offenlegung nur einmal");
    let (_, v) = t.get(&format!("/invites/{invite}/requests"), Some(&a.token)).await;
    assert_eq!(v["reveals"].as_array().unwrap().len(), 1);

    // Zurückziehen
    let invite2 = Uuid::new_v4();
    let tag2 = rand_b64(32);
    t.post("/invites", Some(&a.token), json!({ "invite_id": invite2, "tag": tag2, "group_id": g, "expires_at": expires })).await;
    let (s, _) = t.delete(&format!("/invites/{invite2}"), Some(&b.token)).await;
    assert_eq!(s, StatusCode::NOT_FOUND);
    let (s, _) = t.delete(&format!("/invites/{invite2}"), Some(&a.token)).await;
    assert_eq!(s, StatusCode::NO_CONTENT);
    let (s, _) = t.post("/invites/redeem", None, json!({ "tag": tag2, "payload": rand_b64(40) })).await;
    assert_eq!(s, StatusCode::NOT_FOUND, "zurückgezogen");

    // ---------- Mitglieder ----------
    let (s, _) = t.put(&format!("/groups/{g}/members/{}", b.id), Some(&b.token), json!({})).await;
    assert_eq!(s, StatusCode::FORBIDDEN, "Nicht-Mitglied nimmt sich nicht selbst auf");
    let (s, _) = t.put(&format!("/groups/{g}/members/{}", Uuid::new_v4()), Some(&a.token), json!({})).await;
    assert_eq!(s, StatusCode::NOT_FOUND, "unbekanntes Gerät");
    let (s, _) = t.put(&format!("/groups/{g}/members/{}", b.id), Some(&a.token), json!({})).await;
    assert_eq!(s, StatusCode::NO_CONTENT);
    let guest_until = (time::OffsetDateTime::now_utc() + time::Duration::seconds(4)).format(&time::format_description::well_known::Rfc3339).unwrap();
    let (s, _) = t.put(&format!("/groups/{g}/members/{}", c.id), Some(&a.token), json!({ "expires_at": guest_until, "admin": true })).await;
    assert_eq!(s, StatusCode::BAD_REQUEST, "temporäre Admins gibt es nicht");
    let (s, _) = t.put(&format!("/groups/{g}/members/{}", c.id), Some(&a.token), json!({ "expires_at": guest_until })).await;
    assert_eq!(s, StatusCode::NO_CONTENT);
    let (s, v) = t.put(&format!("/groups/{g}/members/{}", a.id), Some(&a.token), json!({ "admin": false })).await;
    assert_eq!((s, v["error"].as_str()), (StatusCode::CONFLICT, Some("last_admin")), "letzter Admin stuft sich nicht herab");

    // ---------- Echtzeit und Nachrichten ----------
    let mut req = tokio_tungstenite::tungstenite::client::IntoClientRequest::into_client_request(relay.ws.as_str()).unwrap();
    req.headers_mut().insert("authorization", format!("Bearer {}", a.token).parse().unwrap());
    let (mut ws, _) = tokio_tungstenite::connect_async(req).await.expect("WebSocket");

    let (s, _) = t.post(&format!("/groups/{g}/messages"), Some(&x.token), json!({ "epoch": 0, "ciphertext": rand_b64(30), "priority": "normal", "kind": "app" })).await;
    assert_eq!(s, StatusCode::FORBIDDEN, "Außenstehende");
    let (s, _) = t.post(&format!("/groups/{g}/messages"), Some(&b.token), json!({ "epoch": 0, "ciphertext": rand_b64(30), "priority": "laut", "kind": "app" })).await;
    assert_eq!(s, StatusCode::BAD_REQUEST);
    let (s, _) = t.post(&format!("/groups/{g}/messages"), Some(&b.token), json!({ "epoch": 0, "ciphertext": B64.encode(vec![1u8; 64 * 1024 + 1]), "priority": "normal", "kind": "app" })).await;
    assert_eq!(s, StatusCode::PAYLOAD_TOO_LARGE);

    let ct = rand_b64(100);
    let (s, v) = t.post(&format!("/groups/{g}/messages"), Some(&b.token), json!({ "epoch": 0, "ciphertext": ct, "priority": "urgent", "kind": "app" })).await;
    assert_eq!(s, StatusCode::OK);
    let seq1 = v["seq"].as_i64().unwrap();

    let ev = tokio::time::timeout(Duration::from_secs(5), async {
        loop {
            match ws.next().await {
                Some(Ok(tokio_tungstenite::tungstenite::Message::Text(t))) => return serde_json::from_str::<Value>(&t).unwrap(),
                Some(Ok(_)) => continue,
                other => panic!("WebSocket beendet: {other:?}"),
            }
        }
    })
    .await
    .expect("kein Ereignis über WebSocket");
    assert_eq!(ev["type"], "new");
    assert_eq!(ev["group_id"], g.to_string());
    assert_eq!(ev["seq"], seq1);
    assert_eq!(ev["priority"], "urgent");
    assert!(ev.get("sender").is_none(), "Absender wird nicht verraten");

    // Commits: nicht von Gästen, nur mit passender Epoche
    let (s, _) = t.post(&format!("/groups/{g}/messages"), Some(&c.token), json!({ "epoch": 0, "ciphertext": rand_b64(30), "priority": "normal", "kind": "commit" })).await;
    assert_eq!(s, StatusCode::FORBIDDEN, "Gast-Commit");
    let (s, v) = t.post(&format!("/groups/{g}/messages"), Some(&b.token), json!({ "epoch": 5, "ciphertext": rand_b64(30), "priority": "normal", "kind": "commit" })).await;
    assert_eq!((s, v["error"].as_str()), (StatusCode::CONFLICT, Some("epoch_conflict")));
    let (s, _) = t.post(&format!("/groups/{g}/messages"), Some(&b.token), json!({ "epoch": 0, "ciphertext": rand_b64(30), "priority": "normal", "kind": "commit" })).await;
    assert_eq!(s, StatusCode::OK);
    let (s, _) = t.post(&format!("/groups/{g}/messages"), Some(&a.token), json!({ "epoch": 0, "ciphertext": rand_b64(30), "priority": "normal", "kind": "commit" })).await;
    assert_eq!(s, StatusCode::CONFLICT, "Epoche ist weitergezählt");

    // Welcome nur für den Empfänger
    let (s, _) = t.post(&format!("/groups/{g}/messages"), Some(&a.token), json!({ "epoch": 1, "ciphertext": rand_b64(30), "priority": "normal", "kind": "welcome" })).await;
    assert_eq!(s, StatusCode::BAD_REQUEST, "Welcome ohne Empfänger");
    let (s, _) = t.post(&format!("/groups/{g}/messages"), Some(&a.token), json!({ "epoch": 1, "ciphertext": rand_b64(30), "priority": "normal", "kind": "welcome", "to": x.id })).await;
    assert_eq!(s, StatusCode::BAD_REQUEST, "Welcome an Nicht-Mitglied");
    let (s, v) = t.post(&format!("/groups/{g}/messages"), Some(&a.token), json!({ "epoch": 1, "ciphertext": rand_b64(30), "priority": "normal", "kind": "welcome", "to": c.id, "notify": false })).await;
    assert_eq!(s, StatusCode::OK);
    let welcome_seq = v["seq"].as_i64().unwrap();

    let (_, v) = t.get(&format!("/groups/{g}/messages?after=0"), Some(&b.token)).await;
    let seqs: Vec<i64> = v["messages"].as_array().unwrap().iter().map(|m| m["seq"].as_i64().unwrap()).collect();
    assert!(seqs.contains(&seq1) && !seqs.contains(&welcome_seq), "B sieht das Welcome für C nicht: {seqs:?}");
    assert_eq!(v["messages"][0]["ciphertext"], ct, "Chiffretext unverändert");
    let (_, v) = t.get(&format!("/groups/{g}/messages?after={seq1}"), Some(&c.token)).await;
    let seqs: Vec<i64> = v["messages"].as_array().unwrap().iter().map(|m| m["seq"].as_i64().unwrap()).collect();
    assert!(seqs.contains(&welcome_seq) && !seqs.contains(&seq1), "after filtert, C sieht sein Welcome: {seqs:?}");
    let (_, v) = t.get(&format!("/groups/{g}/messages?after=0&limit=1"), Some(&a.token)).await;
    assert_eq!(v["messages"].as_array().unwrap().len(), 1);
    drop(ws);

    // ---------- KeyPackages ----------
    let (s, _) = t.post("/keypackages", Some(&b.token), json!({ "packages": [] })).await;
    assert_eq!(s, StatusCode::BAD_REQUEST);
    let (k1, k2) = (rand_b64(200), rand_b64(200));
    let (s, _) = t.post("/keypackages", Some(&b.token), json!({ "packages": [k1, k2] })).await;
    assert_eq!(s, StatusCode::CREATED);
    let (_, v) = t.get(&format!("/keypackages/{}", b.id), Some(&x.token)).await;
    assert_eq!(v["keypackage"], k1, "ältestes zuerst und verbraucht");
    let (_, v) = t.get(&format!("/keypackages/{}", b.id), Some(&x.token)).await;
    assert_eq!(v["keypackage"], k2);
    let (_, v) = t.get(&format!("/keypackages/{}", b.id), Some(&x.token)).await;
    assert_eq!(v["keypackage"], k2, "letztes bleibt liegen (last resort)");
    let (s, _) = t.get(&format!("/keypackages/{}", c.id), Some(&x.token)).await;
    assert_eq!(s, StatusCode::NOT_FOUND);

    // ---------- Blobs ----------
    let blob = vec![42u8; 3000];
    let up = |dev: &Device| {
        t.http
            .post(format!("{}/groups/{g}/blobs", relay.base))
            .bearer_auth(dev.token.clone())
            .body(blob.clone())
            .send()
    };
    assert_eq!(up(&x).await.unwrap().status(), StatusCode::FORBIDDEN);
    let res = up(&b).await.unwrap();
    assert_eq!(res.status(), StatusCode::OK);
    let blob_id = res.json::<Value>().await.unwrap()["blob_id"].as_str().unwrap().to_string();
    let get_blob = |dev: &Device| t.http.get(format!("{}/blobs/{blob_id}", relay.base)).bearer_auth(dev.token.clone()).send();
    assert_eq!(get_blob(&x).await.unwrap().status(), StatusCode::FORBIDDEN);
    let res = get_blob(&a).await.unwrap();
    assert_eq!(res.status(), StatusCode::OK);
    assert_eq!(res.bytes().await.unwrap().to_vec(), blob);
    let (s, _) = t.post(&format!("/blobs/{blob_id}/ack"), Some(&a.token), json!({})).await;
    assert_eq!(s, StatusCode::NO_CONTENT);
    assert_eq!(get_blob(&c).await.unwrap().status(), StatusCode::OK, "C hat noch nicht bestätigt");
    let (s, _) = t.post(&format!("/blobs/{blob_id}/ack"), Some(&c.token), json!({})).await;
    assert_eq!(s, StatusCode::NO_CONTENT);
    assert_eq!(get_blob(&a).await.unwrap().status(), StatusCode::NOT_FOUND, "nach allen Bestätigungen gelöscht");

    // Löschen: nur hochladendes Gerät oder Admin
    let id2 = up(&b).await.unwrap().json::<Value>().await.unwrap()["blob_id"].as_str().unwrap().to_string();
    let (s, _) = t.delete(&format!("/blobs/{id2}"), Some(&c.token)).await;
    assert_eq!(s, StatusCode::FORBIDDEN);
    let (s, _) = t.delete(&format!("/blobs/{id2}"), Some(&a.token)).await;
    assert_eq!(s, StatusCode::NO_CONTENT);

    // ---------- Backups ----------
    let bid = "ab".repeat(32);
    let (s, _) = t.get("/backups/zz", None).await;
    assert_eq!(s, StatusCode::BAD_REQUEST);
    let res = t.http.put(format!("{}/backups/{bid}", relay.base)).bearer_auth(&b.token).body(vec![9u8; 100]).send().await.unwrap();
    assert_eq!(res.status(), StatusCode::NO_CONTENT);
    let res = t.http.get(format!("{}/backups/{bid}", relay.base)).header("x-forwarded-for", ip()).send().await.unwrap();
    assert_eq!(res.status(), StatusCode::OK);
    assert_eq!(res.bytes().await.unwrap().to_vec(), vec![9u8; 100]);

    // ---------- Push-Token ----------
    let (s, _) = t.put("/devices/me/push", Some(&b.token), json!({ "push_token": "abc def" })).await;
    assert_eq!(s, StatusCode::BAD_REQUEST);
    let (s, _) = t.put("/devices/me/push", Some(&b.token), json!({ "push_token": "fcm:Token_ok-1" })).await;
    assert_eq!(s, StatusCode::NO_CONTENT);
    let (s, _) = t.put("/devices/me/push", Some(&b.token), json!({ "push_token": null })).await;
    assert_eq!(s, StatusCode::NO_CONTENT);

    // ---------- Ablauf temporärer Zugänge ----------
    tokio::time::sleep(Duration::from_secs(5)).await;
    let (s, v) = t.get(&format!("/groups/{g}/messages"), Some(&c.token)).await;
    assert_eq!((s, v["error"].as_str()), (StatusCode::GONE, Some("membership_expired")));
    let (s, _) = t.post(&format!("/groups/{g}/messages"), Some(&c.token), json!({ "epoch": 1, "ciphertext": rand_b64(30), "priority": "urgent", "kind": "app" })).await;
    assert_eq!(s, StatusCode::GONE);

    // ---------- Entfernen und Austritt ----------
    let (s, _) = t.delete(&format!("/groups/{g}/members/{}", a.id), Some(&b.token)).await;
    assert_eq!(s, StatusCode::FORBIDDEN, "Pflegeperson entfernt niemanden");
    let (s, v) = t.delete(&format!("/groups/{g}/members/{}", a.id), Some(&a.token)).await;
    assert_eq!((s, v["error"].as_str()), (StatusCode::CONFLICT, Some("last_admin")));
    let (s, _) = t.delete(&format!("/groups/{g}/members/{}", b.id), Some(&b.token)).await;
    assert_eq!(s, StatusCode::NO_CONTENT, "Austritt");
    let (s, _) = t.get(&format!("/groups/{g}/messages"), Some(&b.token)).await;
    assert_eq!(s, StatusCode::FORBIDDEN, "nach Austritt kein Zugriff");

    // ---------- Gerät abmelden ----------
    let (s, v) = t.delete("/devices/me", Some(&a.token)).await;
    assert_eq!((s, v["error"].as_str()), (StatusCode::CONFLICT, Some("last_admin")), "Gast ist noch im Kreis");
    let (s, _) = t.delete("/devices/me?dissolve=true", Some(&a.token)).await;
    assert_eq!(s, StatusCode::NO_CONTENT);
    let (s, _) = t.get(&format!("/groups/{g}/messages"), Some(&a.token)).await;
    assert_eq!(s, StatusCode::UNAUTHORIZED, "Sitzung beendet");
    let (s, _) = t.post("/groups", Some(&x.token), json!({ "group_id": g })).await;
    assert_eq!(s, StatusCode::CREATED, "Kreis ist aufgelöst, ID wieder frei");
}

#[tokio::test]
async fn redeem_rate_limit_per_ip() {
    let Ok(db) = std::env::var("TEST_DATABASE_URL") else { return };
    let relay = start(&db).await;
    let http = Client::new();
    let mut codes = Vec::new();
    for _ in 0..6 {
        let r = http
            .post(format!("{}/invites/redeem", relay.base))
            .header("x-forwarded-for", "203.0.113.9")
            .json(&json!({ "tag": rand_b64(32), "payload": rand_b64(10) }))
            .send()
            .await
            .unwrap();
        codes.push(r.status().as_u16());
    }
    assert_eq!(codes, vec![404, 404, 404, 404, 404, 429], "5 Versuche je Stunde und IP");

    // IPv6: das ganze /64 zählt als ein Anschluss
    let mut last = 0;
    for i in 0..6 {
        let r = http
            .post(format!("{}/invites/redeem", relay.base))
            .header("x-forwarded-for", format!("2001:db8:1:2::{i:x}"))
            .json(&json!({ "tag": rand_b64(32), "payload": rand_b64(10) }))
            .send()
            .await
            .unwrap();
        last = r.status().as_u16();
    }
    assert_eq!(last, 429);
}

/// Geräte-ID eines iPhones ohne Mac: Profil holen, Antwort des iPhones, Anzeige.
#[tokio::test]
async fn iphone_geraete_id() {
    let Ok(db) = std::env::var("TEST_DATABASE_URL") else {
        eprintln!("TEST_DATABASE_URL nicht gesetzt: Test übersprungen");
        return;
    };
    let relay = start(&db).await;
    let http = Client::builder().redirect(reqwest::redirect::Policy::none()).build().unwrap();
    let url = format!("{}/install/device-id", relay.base);

    let r = http.get(&url).send().await.unwrap();
    assert_eq!(r.status(), StatusCode::OK);
    assert_eq!(r.headers()["content-type"], "application/x-apple-aspen-config");
    let profile = r.text().await.unwrap();
    assert!(profile.contains("<string>Profile Service</string>"));
    assert!(profile.contains("<string>https://relay.test.example/v1/install/device-id</string>"));
    assert!(profile.contains("<string>UDID</string>"));
    assert!(!profile.contains("IMEI") && !profile.contains("SERIAL"), "nur die Geräte-ID wird abgefragt");

    // Das iPhone antwortet mit einer signierten Hülle, in der die Liste lesbar steckt
    let mut body = vec![0x30u8, 0x82, 0x0b, 0x9f];
    body.extend_from_slice(b"<plist><dict><key>UDID</key><string>00008110-001A2B3C4D5E801E</string></dict></plist>");
    body.extend_from_slice(&[0xa0, 0xff, 0x00]);
    let r = http.post(&url).body(body).send().await.unwrap();
    assert_eq!(r.status(), StatusCode::MOVED_PERMANENTLY);
    assert_eq!(r.headers()["location"], "https://relay.test.example/v1/install/device-id/show?u=00008110-001A2B3C4D5E801E");

    let r = http.post(&url).body("kein profil").send().await.unwrap();
    assert_eq!(r.status(), StatusCode::BAD_REQUEST);
    let r = http.post(&url).body(vec![b'x'; 70 * 1024]).send().await.unwrap();
    assert_eq!(r.status(), StatusCode::PAYLOAD_TOO_LARGE);

    let show = format!("{}/install/device-id/show", relay.base);
    let r = http.get(format!("{show}?u=00008110-001A2B3C4D5E801E")).send().await.unwrap();
    assert_eq!(r.status(), StatusCode::OK);
    assert!(r.headers()["content-security-policy"].to_str().unwrap().contains("default-src 'none'"));
    assert!(r.text().await.unwrap().contains(">00008110-001A2B3C4D5E801E</div>"));
    // Nichts Fremdes landet in der Seite
    let r = http.get(format!("{show}?u=%3Cscript%3Ealert(1)%3C/script%3E")).send().await.unwrap();
    assert_eq!(r.status(), StatusCode::BAD_REQUEST);
    assert!(!r.text().await.unwrap().contains("alert"));
    let r = http.get(&show).send().await.unwrap();
    assert_eq!(r.status(), StatusCode::BAD_REQUEST);
}
