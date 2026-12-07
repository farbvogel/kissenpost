//! Ende-zu-Ende-Test des Kerns gegen einen echten Relay.
//!
//! Läuft nur mit `RELAY_URL` (sonst übersprungen), z. B. in zwei Fenstern:
//!   cd server && DATABASE_URL=postgres://... BIND=127.0.0.1:8088 BLOB_DIR=/tmp/kp cargo run
//!   cd core   && RELAY_URL=http://127.0.0.1:8088 cargo test --test e2e
//! Der Test spielt die App: Er führt die Anfragen aus, die der Kern mit `poll()` verlangt.

use kissenpost_core::{
    doc::Op,
    engine::{new_storage_key, new_uuid, Engine, HttpRequest},
    CoreError,
};
use serde_json::{json, Value};
use std::path::PathBuf;

struct Dev {
    e: Engine,
    path: PathBuf,
    key: [u8; 32],
    base: String,
    /// Protokoll aller Anfragen: Methode, Pfad, Status
    log: Vec<(String, String, u16)>,
}

fn http(base: &str, req: &HttpRequest) -> (u16, Value) {
    // Eigene IP je Anfrage, damit die IP-Limits des Relays den Test nicht bremsen
    let ip = format!("10.{}.{}.{}", rand_byte(), rand_byte(), rand_byte());
    let mut r = ureq::request(req.method, &format!("{base}{}", req.path)).set("x-forwarded-for", &ip);
    if let Some(t) = &req.auth {
        r = r.set("authorization", &format!("Bearer {t}"));
    }
    let res = match &req.body {
        Some(b) => r.send_json(b.clone()),
        None => r.call(),
    };
    match res {
        Ok(resp) => {
            let status = resp.status();
            (status, resp.into_json().unwrap_or(Value::Null))
        }
        Err(ureq::Error::Status(code, resp)) => (code, resp.into_json().unwrap_or(Value::Null)),
        Err(_) => (0, Value::Null),
    }
}

fn rand_byte() -> u8 {
    new_storage_key()[0] % 250
}

impl Dev {
    fn new(base: &str, platform: &str) -> Dev {
        let path = std::env::temp_dir().join(format!("kp-test-{}.kps", new_uuid()));
        let key = new_storage_key();
        let mut e = Engine::open(&path, key, platform).unwrap();
        e.set_relay(base).unwrap();
        Dev { e, path, key, base: base.to_string(), log: Vec::new() }
    }

    fn pump(&mut self) {
        for _ in 0..200 {
            let Some(req) = self.e.poll() else { return };
            let (status, body) = http(&self.base, &req);
            self.log.push((req.method.to_string(), req.path.clone(), status));
            self.e.complete(req.id, status, &body).unwrap();
        }
        panic!("Kern kommt nicht zur Ruhe: {:?}", &self.log[self.log.len() - 10..]);
    }

    fn sync(&mut self) {
        self.e.sync();
        self.pump();
    }

    /// App beenden und neu starten: alles kommt aus dem verschlüsselten Speicher.
    fn reopen(&mut self) {
        self.e = Engine::open(&self.path, self.key, "android").unwrap();
    }

    fn data(&self, c: &str, i: &str) -> Value {
        self.e.view()["circle"]["data"][c][i].clone()
    }
}

impl Drop for Dev {
    fn drop(&mut self) {
        let _ = std::fs::remove_file(&self.path);
    }
}

/// Lädt `who` ein und lässt `admin` nach Vergleich der Sicherheitsnummer zu.
fn join(admin: &mut Dev, who: &mut Dev, name: &str, qr: bool) {
    let inv = admin.e.invite_new("carer").unwrap();
    admin.pump();
    let code = if qr { inv["link"].as_str().unwrap() } else { inv["code"].as_str().unwrap() };
    who.e.join_begin(code, name).unwrap();
    who.pump();
    assert_eq!(who.e.view()["join"]["state"], "waiting_reply");
    admin.sync(); // Anfrage sehen, antworten
    who.sync(); // Antwort holen, offenlegen
    assert_eq!(who.e.view()["join"]["state"], "waiting_admit");
    who.sync(); // noch nicht zugelassen: weiter warten
    assert_eq!(who.e.view()["join"]["state"], "waiting_admit");
    admin.sync(); // Offenlegung prüfen
    let v = admin.e.view();
    let i = &v["invites"][0];
    assert_eq!(i["state"], "ready", "{i}");
    assert_eq!(i["name"], name);
    assert_eq!(i["qr_verified"], qr);
    let sn = i["safety_number"].as_str().unwrap().to_string();
    assert_eq!(sn.len(), 15, "12 Ziffern in Dreiergruppen: {sn}");
    assert_eq!(who.e.view()["join"]["safety_number"], sn, "beide Seiten sehen dieselbe Nummer");
    admin.e.invite_admit(i["id"].as_str().unwrap()).unwrap();
    admin.pump();
    assert_eq!(admin.e.view()["invites"].as_array().unwrap().len(), 0);
    if !qr {
        // Ohne eigene Bestätigung nimmt das Gerät kein Welcome an (Schutz vor nachgebautem Kreis)
        who.sync();
        assert!(who.e.view()["circle"].is_null());
        assert_eq!(who.e.view()["join"]["confirmed"], false);
        who.e.join_confirm().unwrap();
    }
    who.sync(); // Welcome und Stand des Kreises
    who.sync();
    let v = who.e.view();
    assert!(v["join"].is_null());
    assert_eq!(v["circle"]["fresh"], false, "Stand ist angekommen");
    assert_eq!(v["circle"]["admin"], false);
    assert_eq!(v["circle"]["data"]["members"][who.e.device_id()]["name"], name);
    assert_eq!(v["circle"]["data"]["members"][who.e.device_id()]["role"], "carer");
}

#[test]
fn kreis_von_anfang_bis_ende() {
    let Ok(base) = std::env::var("RELAY_URL") else {
        eprintln!("RELAY_URL nicht gesetzt: Test übersprungen");
        return;
    };

    // ---------- Kreis anlegen ----------
    let mut a = Dev::new(&base, "ios");
    a.e.set_local("theme", json!("dark"));
    a.e.create_circle("Mias Kreis", "Mia").unwrap();
    a.pump();
    let v = a.e.view();
    assert_eq!(v["registered"], true);
    assert_eq!(v["circle"]["admin"], true);
    assert_eq!(v["circle"]["created"], true);
    assert_eq!(v["circle"]["data"]["circle"]["info"]["name"], "Mias Kreis");
    a.e.submit(vec![Op::put("status", "current", json!({ "level": "ok", "battery": 6 }), 0)], false, false).unwrap();
    a.e.submit(vec![Op::put("chat", "c0", json!({ "text": "Vor dem Beitritt geschrieben" }), 0)], false, false).unwrap();
    a.pump();

    // ---------- Beitritt mit Kurzcode ----------
    let mut b = Dev::new(&base, "android");
    join(&mut a, &mut b, "Ben", false);
    assert_eq!(b.data("status", "current")["battery"], 6, "Stand von vor dem Beitritt");
    assert_eq!(b.data("chat", "c0")["text"], "Vor dem Beitritt geschrieben");
    assert_eq!(b.data("circle", "info")["name"], "Mias Kreis");

    // ---------- Hin und her ----------
    b.e.submit(vec![Op::put("chat", "c1", json!({ "text": "Hallo Mia" }), 0)], false, true).unwrap();
    assert_eq!(b.data("chat", "c1")["text"], "Hallo Mia", "eigene Änderung sofort sichtbar");
    b.pump();
    a.sync();
    assert_eq!(a.data("chat", "c1")["text"], "Hallo Mia");
    assert_eq!(a.data("chat", "c1")["_by"], b.e.device_id());
    let ev = a.e.take_events();
    assert!(ev.iter().any(|e| e["c"] == "chat" && e["i"] == "c1" && e["by"] == b.e.device_id()), "{ev:?}");
    assert!(a.e.take_events().is_empty());

    // Notruf: dringend, überholt Wartendes
    a.e.submit(vec![Op::put("chat", "c2", json!({ "text": "normal" }), 0)], false, false).unwrap();
    a.e.submit(vec![Op::put("sos", "s1", json!({ "kind": "sos" }), 0)], true, true).unwrap();
    a.pump();
    let urgent: Vec<_> = a.log.iter().rev().take(2).collect();
    assert!(urgent.iter().all(|l| l.2 == 200));
    b.sync();
    assert_eq!(b.data("sos", "s1")["kind"], "sos");
    assert!(b.e.take_events().iter().any(|e| e["c"] == "sos" && e["urgent"] == true));
    let (sos_seq, chat_seq) = (b.data("sos", "s1")["_seq"].as_i64().unwrap(), b.data("chat", "c2")["_seq"].as_i64().unwrap());
    assert!(sos_seq < chat_seq, "Notruf zuerst gesendet");

    // ---------- Gleichzeitiges "Übernehme ich": genau eine Person gewinnt ----------
    a.e.submit(vec![Op::put("requests", "r1", json!({ "text": "Wasser bitte" }), 0)], false, true).unwrap();
    a.pump();
    b.sync();
    let mut c = Dev::new(&base, "android");
    join(&mut a, &mut c, "Cem", true);
    b.sync();
    assert_eq!(c.data("requests", "r1")["text"], "Wasser bitte");
    b.e.submit(vec![Op::claim("requests", "r1", "taken", json!(true), 0)], false, false).unwrap();
    c.e.submit(vec![Op::claim("requests", "r1", "taken", json!(true), 0)], false, false).unwrap();
    // Beide glauben zunächst, sie hätten gewonnen
    assert_eq!(b.data("requests", "r1")["taken_by"], b.e.device_id());
    assert_eq!(c.data("requests", "r1")["taken_by"], c.e.device_id());
    c.pump();
    b.pump();
    for d in [&mut a, &mut b, &mut c] {
        d.sync();
    }
    let winner = a.data("requests", "r1")["taken_by"].clone();
    assert_eq!(winner, c.e.device_id(), "wer zuerst beim Relay ankommt");
    assert_eq!(b.data("requests", "r1")["taken_by"], winner);
    assert_eq!(c.data("requests", "r1")["taken_by"], winner);

    // ---------- Neustart: nichts geht verloren ----------
    b.e.submit(vec![Op::put("chat", "c3", json!({ "text": "noch nicht gesendet" }), 0)], false, false).unwrap();
    b.e.save().unwrap();
    b.reopen();
    assert_eq!(b.data("chat", "c1")["text"], "Hallo Mia");
    assert_eq!(b.e.view()["circle"]["pending"], 1);
    assert_eq!(b.e.view()["local"], json!({}));
    b.pump();
    a.sync();
    assert_eq!(a.data("chat", "c3")["text"], "noch nicht gesendet");
    a.reopen();
    assert_eq!(a.e.view()["local"]["theme"], "dark");
    assert_eq!(a.e.view()["circle"]["admin"], true);

    // Falscher Schlüssel öffnet den Speicher nicht
    assert!(matches!(Engine::open(&b.path, new_storage_key(), "android"), Err(CoreError::Decrypt)));

    // ---------- Schlüsselwechsel nach 24 Stunden ----------
    let epoch = a.e.view()["circle"]["epoch"].as_u64().unwrap();
    a.sync();
    assert_eq!(a.e.view()["circle"]["epoch"], epoch, "noch nicht fällig");
    a.e.advance_clock(25 * 3600 * 1000);
    a.sync();
    assert_eq!(a.e.view()["circle"]["epoch"], epoch + 1);
    a.e.submit(vec![Op::put("chat", "c4", json!({ "text": "nach dem Wechsel" }), 0)], false, false).unwrap();
    a.pump();
    b.sync();
    c.sync();
    assert_eq!(b.e.view()["circle"]["epoch"], epoch + 1);
    assert_eq!(b.data("chat", "c4")["text"], "nach dem Wechsel");
    assert_eq!(c.data("chat", "c4")["text"], "nach dem Wechsel");

    // Gleichzeitiger Schlüsselwechsel: einer gewinnt, der andere holt nach und versucht es erneut
    b.e.advance_clock(49 * 3600 * 1000);
    c.e.advance_clock(49 * 3600 * 1000);
    b.e.sync();
    c.e.sync();
    // Beide bauen ihren Commit für dieselbe Epoche, bevor einer gesendet hat
    let (rb, rc) = (step_until_commit(&mut b), step_until_commit(&mut c));
    let (sb, bb) = http(&base, &rb);
    let (sc, bc) = http(&base, &rc);
    assert_eq!((sb, sc), (200, 409), "nur der erste Commit je Epoche wird angenommen");
    b.e.complete(rb.id, sb, &bb).unwrap();
    c.e.complete(rc.id, sc, &bc).unwrap();
    b.pump();
    c.pump();
    a.sync();
    b.sync();
    c.sync();
    let e3 = a.e.view()["circle"]["epoch"].as_u64().unwrap();
    assert_eq!(e3, epoch + 3, "beide Wechsel nacheinander");
    assert_eq!(b.e.view()["circle"]["epoch"], e3);
    assert_eq!(c.e.view()["circle"]["epoch"], e3);

    // ---------- Entfernen: neuer Schlüssel, alter Zugang endet ----------
    let b_id = b.e.device_id().to_string();
    assert!(matches!(b.e.remove_member(a.e.device_id()), Err(CoreError::Forbidden)), "Pflegende entfernen niemanden");
    a.e.remove_member(&b_id).unwrap();
    a.pump();
    assert!(!a.e.view()["circle"]["devices"].as_array().unwrap().iter().any(|d| d == b_id.as_str()));
    assert!(a.data("members", &b_id).is_null());
    a.e.submit(vec![Op::put("chat", "c5", json!({ "text": "ohne Ben" }), 0)], false, false).unwrap();
    a.pump();
    c.sync();
    assert_eq!(c.data("chat", "c5")["text"], "ohne Ben");
    assert!(c.data("members", &b_id).is_null());
    b.sync();
    assert_eq!(b.e.view()["circle"]["removed"], true);
    assert!(b.data("chat", "c5").is_null(), "Entfernte lesen nichts Neues");
    assert!(matches!(b.e.submit(vec![Op::put("chat", "x", json!({}), 0)], false, false), Err(CoreError::State)));
    b.e.forget_circle().unwrap();
    assert!(b.e.view()["circle"].is_null());

    // ---------- Verbrauchte Einladung ----------
    let inv = a.e.invite_new("family").unwrap();
    a.pump();
    let code = inv["code"].as_str().unwrap().to_string();
    let mut d = Dev::new(&base, "ios");
    d.e.join_begin(&code, "Dana").unwrap();
    d.pump();
    b.e.join_begin(&code, "Ben wieder").unwrap();
    b.pump();
    let v = b.e.view();
    assert_eq!((v["join"]["state"].as_str(), v["join"]["error"].as_str()), (Some("failed"), Some("invite_invalid")));
    b.e.join_cancel();
    // Zurückgezogene Einladung
    a.e.invite_cancel(inv["id"].as_str().unwrap()).unwrap();
    a.pump();
    d.sync();
    assert_eq!(d.e.view()["join"]["state"], "failed");

    // ---------- Austritt ----------
    c.e.leave().unwrap();
    c.pump();
    assert!(c.e.view()["circle"].is_null());
    a.sync(); // sieht den Abschied und wechselt den Schlüssel
    a.pump();
    assert_eq!(a.e.view()["circle"]["devices"].as_array().unwrap().len(), 1);
    assert!(a.e.view()["circle"]["epoch"].as_u64().unwrap() > e3);

    // ---------- Der Relay hat nie Klartext gesehen ----------
    for dev in [&a, &b, &c, &d] {
        for (_, path, _) in &dev.log {
            assert!(!path.contains("Mia") && !path.contains("Wasser"));
        }
    }
}

/// Führt Anfragen aus, bis der Kern einen Commit senden will, und gibt diesen zurück (ungesendet).
fn step_until_commit(d: &mut Dev) -> HttpRequest {
    for _ in 0..50 {
        let req = d.e.poll().expect("Commit erwartet");
        if req.body.as_ref().is_some_and(|b| b["kind"] == "commit") {
            return req;
        }
        let (status, body) = http(&d.base, &req);
        d.e.complete(req.id, status, &body).unwrap();
    }
    panic!("kein Commit");
}

/// Ein Angreifer auf dem Relay tauscht die Anfrage aus: Die Sicherheitsnummern unterscheiden sich.
#[test]
fn vertauschte_anfrage_faellt_auf() {
    let Ok(base) = std::env::var("RELAY_URL") else { return };
    let mut a = Dev::new(&base, "ios");
    a.e.create_circle("Kreis", "Mia").unwrap();
    a.pump();
    let inv = a.e.invite_new("carer").unwrap();
    a.pump();
    let code = inv["code"].as_str().unwrap();

    // Die echte Eingeladene baut ihre Anfrage, der Angreifer fängt sie ab und sendet seine eigene.
    let mut victim = Dev::new(&base, "android");
    victim.e.join_begin(code, "Ben").unwrap();
    let intercepted = loop {
        let req = victim.e.poll().unwrap();
        if req.path.ends_with("/invites/redeem") {
            break req;
        }
        let (s, b) = http(&base, &req);
        victim.e.complete(req.id, s, &b).unwrap();
    };
    let mut attacker = Dev::new(&base, "android");
    attacker.e.join_begin(code, "Ben").unwrap();
    attacker.pump();
    // Dem Opfer wird Erfolg vorgespielt
    victim.e.complete(intercepted.id, 202, &Value::Null).unwrap();

    a.sync();
    // Der Angreifer reicht die Antwort der gepflegten Person an das Opfer durch
    attacker.sync();
    victim.sync();
    a.sync();
    let sn_admin = a.e.view()["invites"][0]["safety_number"].as_str().unwrap().to_string();
    let sn_victim = victim.e.view()["join"]["safety_number"].as_str().unwrap().to_string();
    assert_ne!(sn_admin, sn_victim, "Vergleich am Telefon deckt den Angriff auf");

    // Der Angreifer lockt das Opfer in einen nachgebauten Kreis: Ohne Bestätigung der Nummer
    // nimmt das Gerät des Opfers kein Welcome an und fragt nicht einmal danach.
    victim.sync();
    victim.sync();
    assert!(victim.e.view()["circle"].is_null());
    assert!(!victim.log.iter().any(|(_, path, _)| path.contains("/messages")), "kein Abruf vor der Bestätigung");
}

/// Ein Mitglied ohne Verwaltungsrechte schickt einem neuen Mitglied einen gefälschten Stand,
/// in dem es sich selbst zur Verwaltung erklärt.
#[test]
fn gefaelschter_stand_wird_ignoriert() {
    let Ok(base) = std::env::var("RELAY_URL") else { return };
    let mut a = Dev::new(&base, "ios");
    a.e.create_circle("Kreis", "Mia").unwrap();
    a.pump();
    let mut b = Dev::new(&base, "android");
    join(&mut a, &mut b, "Ben", false);
    let b_id = b.e.device_id().to_string();

    // Neues Mitglied C tritt bei, hat den echten Stand aber noch nicht abgeholt
    let mut c = Dev::new(&base, "android");
    let inv = a.e.invite_new("carer").unwrap();
    a.pump();
    c.e.join_begin(inv["link"].as_str().unwrap(), "Cem").unwrap();
    c.pump();
    a.sync();
    c.sync();
    a.sync();
    let id = a.e.view()["invites"][0]["id"].as_str().unwrap().to_string();
    a.e.invite_admit(&id).unwrap();
    // Mia kommt nur bis zum Welcome: Ihr echter Stand ist noch nicht unterwegs
    loop {
        let req = a.e.poll().expect("Welcome erwartet");
        let welcome = req.body.as_ref().is_some_and(|b| b["kind"] == "welcome");
        let (status, body) = http(&base, &req);
        a.e.complete(req.id, status, &body).unwrap();
        if welcome {
            break;
        }
    }
    // Ben ist schneller und schickt einen gefälschten Stand samt Umbenennung des Kreises
    let forged = Op { k: "snap".into(), v: json!({ "items": [["circle", "info", { "name": "Bens Kreis" }]], "admins": [b_id], "last": true }), ..Default::default() };
    b.sync();
    b.e.submit(vec![forged], false, false).unwrap();
    b.e.submit(vec![Op::put("circle", "info", json!({ "name": "Bens Kreis" }), 0)], false, false).unwrap();
    b.pump();
    c.sync();
    c.sync();
    let v = c.e.view();
    assert_eq!(v["circle"]["admins"], json!([a.e.device_id()]), "nur Mia verwaltet");
    assert_eq!(v["circle"]["fresh"], true, "wartet weiter auf den echten Stand");
    assert!(v["circle"]["data"]["circle"]["info"].is_null(), "gefälschter Stand nicht übernommen");
    // Jetzt kommt der echte Stand
    a.pump();
    c.sync();
    let v = c.e.view();
    assert_eq!(v["circle"]["fresh"], false);
    assert_eq!(v["circle"]["admins"], json!([a.e.device_id()]));
    assert_eq!(v["circle"]["data"]["circle"]["info"]["name"], "Kreis");
    a.sync();
    assert_eq!(a.e.view()["circle"]["data"]["circle"]["info"]["name"], "Kreis");
}

/// Mitverwaltung: Der Kreis bleibt verwaltbar, wenn das Gerät der gepflegten Person verloren geht.
#[test]
fn mitverwaltung_rettet_den_kreis() {
    let Ok(base) = std::env::var("RELAY_URL") else { return };
    let mut a = Dev::new(&base, "ios");
    a.e.create_circle("Kreis", "Mia").unwrap();
    a.pump();
    let mut b = Dev::new(&base, "android");
    join(&mut a, &mut b, "Ben", false);
    let (a_id, b_id) = (a.e.device_id().to_string(), b.e.device_id().to_string());

    assert!(matches!(b.e.invite_new("carer"), Err(CoreError::Forbidden)));
    assert!(matches!(b.e.grant_admin(&a_id), Err(CoreError::Forbidden)), "Mitglieder vergeben keine Verwaltung");
    a.e.grant_admin(&b_id).unwrap();
    a.pump();
    b.sync();
    assert_eq!(b.e.view()["circle"]["admin"], true);
    assert_eq!(b.e.view()["circle"]["admins"], json!([a_id, b_id]));

    // Mias Handy ist weg. Ben lädt ihr neues Gerät ein und entfernt das alte.
    let mut a2 = Dev::new(&base, "ios");
    let inv = b.e.invite_new("patient").unwrap();
    b.pump();
    a2.e.join_begin(inv["code"].as_str().unwrap(), "Mia").unwrap();
    a2.pump();
    b.sync();
    a2.sync();
    b.sync();
    let id = b.e.view()["invites"][0]["id"].as_str().unwrap().to_string();
    b.e.invite_admit(&id).unwrap();
    b.pump();
    a2.e.join_confirm().unwrap();
    a2.sync();
    a2.sync();
    let v = a2.e.view();
    assert_eq!(v["circle"]["data"]["members"][a2.e.device_id()]["role"], "patient");
    assert_eq!(v["circle"]["data"]["circle"]["info"]["name"], "Kreis", "Stand kommt von Ben");
    b.e.remove_member(&a_id).unwrap();
    b.pump();
    a2.sync();
    assert_eq!(a2.e.view()["circle"]["devices"].as_array().unwrap().len(), 2);
    a.sync();
    assert_eq!(a.e.view()["circle"]["removed"], true, "das alte Gerät ist draußen");
    // Ben gibt Mias neuem Gerät die Verwaltung zurück
    b.e.grant_admin(a2.e.device_id()).unwrap();
    b.pump();
    a2.sync();
    assert_eq!(a2.e.view()["circle"]["admin"], true);
    a2.e.invite_new("carer").unwrap();
    a2.pump();
    assert_eq!(a2.e.view()["invites"][0]["posted"], true);
}

#[test]
fn app_sperre_mit_wartezeit() {
    let path = std::env::temp_dir().join(format!("kp-lock-{}.kps", new_uuid()));
    let key = new_storage_key();
    let mut e = Engine::open(&path, key, "android").unwrap();
    assert!(e.view()["lock"].is_null());
    assert!(e.lock_check("0000").unwrap(), "ohne Sperre immer offen");
    assert!(matches!(e.lock_set(None, "12"), Err(CoreError::InvalidFormat)));
    assert!(matches!(e.lock_set(None, "12ab"), Err(CoreError::InvalidFormat)));
    e.lock_set(None, "4711").unwrap();
    assert!(!e.lock_check("0000").unwrap());
    assert!(e.lock_check("4711").unwrap());
    assert!(matches!(e.lock_set(Some("0000"), "1234"), Err(CoreError::Forbidden)), "Ändern nur mit alter PIN");
    assert!(matches!(e.lock_clear("0000"), Err(CoreError::Forbidden)));
    assert!(e.lock_check("4711").unwrap(), "zwei Fehlversuche sperren noch nicht");
    for _ in 0..5 {
        assert!(!e.lock_check("9999").unwrap());
    }
    assert!(e.view()["lock"]["wait_ms"].as_i64().unwrap() > 25_000);
    assert!(!e.lock_check("4711").unwrap(), "in der Wartezeit hilft auch die richtige PIN nicht");
    // Die Sperre übersteht einen Neustart, samt Wartezeit
    e.save().unwrap();
    drop(e);
    let mut e = Engine::open(&path, key, "android").unwrap();
    assert!(!e.lock_check("4711").unwrap());
    e.advance_clock(31_000);
    assert!(e.lock_check("4711").unwrap());
    e.lock_set(Some("4711"), "123456").unwrap();
    e.lock_clear("123456").unwrap();
    assert!(e.view()["lock"].is_null());
    let _ = std::fs::remove_file(&path);
}

/// Getrennter Bereich für Vertraute: eigene Gruppe, eigene Schlüssel. Wer nicht dazugehört,
/// bekommt die Inhalte nie, auch nicht als Mitglied des Pflegekreises.
#[test]
fn bereich_fuer_vertraute() {
    let Ok(base) = std::env::var("RELAY_URL") else {
        eprintln!("RELAY_URL nicht gesetzt: Test übersprungen");
        return;
    };
    let mut a = Dev::new(&base, "ios");
    a.e.create_circle("Kreis", "Mara").unwrap();
    a.pump();
    let mut b = Dev::new(&base, "android");
    let mut c = Dev::new(&base, "android");
    join(&mut a, &mut b, "Anna", true);
    join(&mut a, &mut c, "Ben", false);

    // Zweiter Speicher je Person
    let mut av = Dev::new(&base, "ios");
    av.e.create_circle("Vertraute", "Mara").unwrap();
    av.pump();
    let mut bv = Dev::new(&base, "android");
    let mut cv = Dev::new(&base, "android");
    let key_of = |d: &Dev| d.e.view()["identity_key"].as_str().unwrap().to_string();

    // Anna nennt ihr Gerät selbst, die Verwaltung erklärt sie für vertraut
    let (b_id, c_id) = (b.e.device_id().to_string(), c.e.device_id().to_string());
    b.e.submit(vec![Op::patch("members", &b_id, json!({ "vault_dev": bv.e.device_id(), "vault_key": key_of(&bv) }), 0)], false, false).unwrap();
    b.pump();
    a.sync();
    a.e.submit(vec![Op::patch("members", &b_id, json!({ "trusted": true }), 0)], false, false).unwrap();
    a.pump();
    // Ben erklärt sich selbst für vertraut und legt eine Einladung ab: beides wirkungslos
    c.e.submit(vec![Op::patch("members", &c_id, json!({ "trusted": true }), 0)], false, false).unwrap();
    c.e.submit(vec![Op::put("vaultinv", &b_id, json!({ "link": "kissenpost://falsch" }), 0)], false, false).unwrap();
    c.pump();
    a.sync();
    assert!(a.data("members", &c_id)["trusted"].is_null());
    assert!(a.data("vaultinv", &b_id).is_null());

    // Einladung in den Bereich, abgelegt im Pflegekreis
    let inv = av.e.invite_new("carer").unwrap();
    av.pump();
    a.e.submit(vec![Op::put("vaultinv", &b_id, json!({ "link": inv["link"] }), 0)], false, false).unwrap();
    a.pump();
    b.sync();
    let link = b.data("vaultinv", &b_id)["link"].as_str().unwrap().to_string();

    // Ben liest im Pflegekreis mit und versucht es mit dem Link selbst
    cv.e.join_begin(&link, "Anna").unwrap();
    cv.pump();
    av.sync();
    cv.sync();
    av.sync();
    let m = a.data("members", &b_id);
    let id = av.e.view()["invites"][0]["id"].as_str().unwrap().to_string();
    assert_eq!(av.e.view()["invites"][0]["state"], "ready");
    let r = av.e.invite_admit_bound(&id, m["vault_dev"].as_str().unwrap(), m["vault_key"].as_str().unwrap());
    assert!(matches!(r, Err(CoreError::Forbidden)), "fremdes Gerät wird nicht zugelassen");
    av.e.invite_cancel(&id).unwrap();
    av.pump();

    // Neue Einladung, diesmal kommt Anna
    let inv = av.e.invite_new("carer").unwrap();
    av.pump();
    bv.e.join_begin(inv["link"].as_str().unwrap(), "Anna").unwrap();
    bv.pump();
    av.sync();
    bv.sync();
    av.sync();
    let id = av.e.view()["invites"][0]["id"].as_str().unwrap().to_string();
    av.e.invite_admit_bound(&id, m["vault_dev"].as_str().unwrap(), m["vault_key"].as_str().unwrap()).unwrap();
    av.pump();
    bv.sync();
    bv.sync();
    assert_eq!(bv.e.view()["circle"]["fresh"], false);

    av.e.submit(vec![Op::put("meds", "m1", json!({ "name": "Beispielmittel" }), 0)], false, false).unwrap();
    av.pump();
    bv.sync();
    assert_eq!(bv.data("meds", "m1")["name"], "Beispielmittel");
    assert!(b.data("meds", "m1").is_null(), "der Pflegekreis sieht nichts davon");
    assert!(c.data("meds", "m1").is_null());

    // Vertrauen entziehen: Anna ist draußen und liest nichts Neues mehr
    let bv_id = bv.e.device_id().to_string();
    av.e.remove_member(&bv_id).unwrap();
    av.pump();
    av.e.submit(vec![Op::put("meds", "m2", json!({ "name": "Später" }), 0)], false, false).unwrap();
    av.pump();
    bv.sync();
    assert!(bv.data("meds", "m2").is_null());
    assert_eq!(bv.e.view()["circle"]["removed"], true);
}

/// Sicherung mit zwölf Wörtern: neues Handy, gleiche Identität, alles wieder da.
#[test]
fn sicherung_einspielen() {
    let Ok(base) = std::env::var("RELAY_URL") else {
        eprintln!("RELAY_URL nicht gesetzt: Test übersprungen");
        return;
    };
    let mut a = Dev::new(&base, "ios");
    a.e.create_circle("Kreis", "Mara").unwrap();
    a.pump();
    let mut b = Dev::new(&base, "android");
    join(&mut a, &mut b, "Anna", true);
    b.e.set_local("diary", json!({ "2026-12-01": { "note": "nur auf dem Gerät" } }));

    let words = Engine::backup_words();
    let words: Vec<&str> = words.iter().map(String::as_str).collect();
    let backup_b = b.e.backup(&words).unwrap();
    let backup_a = a.e.backup(&words).unwrap();
    assert!(!backup_b.windows(4).any(|w| w == b"Anna"), "Sicherung ist verschlüsselt");

    // Nach der Sicherung geht es im Kreis weiter
    a.e.submit(vec![Op::put("chat", "c1", json!({ "text": "nach der Sicherung" }), 0)], false, false).unwrap();
    a.pump();

    // Falsche Wörter: nichts wird geschrieben
    let other = Engine::backup_words();
    let other: Vec<&str> = other.iter().map(String::as_str).collect();
    let path = std::env::temp_dir().join(format!("kp-test-{}.kps", new_uuid()));
    assert!(matches!(Engine::restore(&path, new_storage_key(), "ios", &backup_b, &other), Err(CoreError::Decrypt)));
    assert!(matches!(Engine::restore(&path, new_storage_key(), "ios", &backup_b[..40], &words), Err(CoreError::Decrypt)));
    assert!(!path.exists());

    // Annas neues Handy
    let key = new_storage_key();
    let e = Engine::restore(&path, key, "ios", &backup_b, &words).unwrap();
    let mut b2 = Dev { e, path: path.clone(), key, base: base.clone(), log: Vec::new() };
    assert_eq!(b2.e.device_id(), b.e.device_id());
    assert_eq!(b2.e.view()["local"]["diary"]["2026-12-01"]["note"], "nur auf dem Gerät");
    b2.sync();
    assert_eq!(b2.data("chat", "c1")["text"], "nach der Sicherung");
    assert_eq!(b2.e.view()["circle"]["removed"], false);
    b2.e.submit(vec![Op::put("chat", "c2", json!({ "text": "vom neuen Handy" }), 0)], false, false).unwrap();
    b2.pump();
    a.sync();
    assert_eq!(a.data("chat", "c2")["text"], "vom neuen Handy");

    // Zu alte Sicherung: Mara hat danach selbst die Schlüssel erneuert. Das neue Gerät merkt,
    // dass es nicht mehr mitkommt, statt still nichts mehr zu empfangen. Eigenes bleibt erhalten.
    let b_id = b.e.device_id().to_string();
    a.e.set_local("name", json!("Mara"));
    a.e.remove_member(&b_id).unwrap();
    a.pump();
    a.e.submit(vec![Op::put("chat", "c3", json!({ "text": "neue Epoche" }), 0)], false, false).unwrap();
    a.pump();
    let path_a = std::env::temp_dir().join(format!("kp-test-{}.kps", new_uuid()));
    let key_a = new_storage_key();
    let e = Engine::restore(&path_a, key_a, "ios", &backup_a, &words).unwrap();
    let mut a2 = Dev { e, path: path_a, key: key_a, base: base.clone(), log: Vec::new() };
    a2.sync();
    assert_eq!(a2.e.view()["circle"]["removed"], true, "veraltete Sicherung wird erkannt");
    assert!(a2.data("chat", "c3").is_null());
}
