//! Schnittstelle zur App: eine einzige Funktion, JSON hinein, JSON heraus.
//!
//! Bewusst klein gehalten, damit auf der Dart-Seite nur `dart:ffi` nötig ist (kein Code-Generator,
//! keine zusätzliche Abhängigkeit). Speicher, den Rust anlegt, gibt auch Rust wieder frei
//! (`kp_alloc`, `kp_free`), Antworten werden vor dem Freigeben überschrieben.

use crate::{
    doc::Op,
    engine::{new_storage_key, Engine},
    CoreError,
};
use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use serde_json::{json, Value};
use std::{collections::BTreeMap, sync::Mutex};
use zeroize::Zeroize;

/// Offene Speicher nach Platz. "main" ist der Pflegekreis, weitere Plätze sind getrennte Bereiche
/// (z. B. "vault" für Vertraute) mit eigener Gruppe und eigenen Schlüsseln.
static ENGINES: Mutex<BTreeMap<String, Engine>> = Mutex::new(BTreeMap::new());

fn code(e: &CoreError) -> &'static str {
    match e {
        CoreError::InvalidFormat => "invalid_format",
        CoreError::BadChecksum => "bad_checksum",
        CoreError::UnknownWord => "unknown_word",
        CoreError::BadWordlist => "bad_wordlist",
        CoreError::Decrypt => "decrypt",
        CoreError::Crypto => "crypto",
        CoreError::Storage => "storage",
        CoreError::State => "state",
        CoreError::Forbidden => "forbidden",
        CoreError::NotFound => "not_found",
        CoreError::TooLarge => "too_large",
    }
}

fn text<'a>(v: &'a Value, key: &str) -> Result<&'a str, CoreError> {
    v[key].as_str().ok_or(CoreError::InvalidFormat)
}

fn dispatch(req: &Value) -> Result<Value, CoreError> {
    let cmd = text(req, "cmd")?;
    // Nach einem abgefangenen Absturz bleibt die Sperre "vergiftet": trotzdem weiterarbeiten
    let mut engines = ENGINES.lock().unwrap_or_else(|e| e.into_inner());
    let slot = req["slot"].as_str().unwrap_or("main");
    if slot.is_empty() || slot.len() > 32 || !slot.chars().all(|c| c.is_ascii_alphanumeric() || c == '_') {
        return Err(CoreError::InvalidFormat);
    }
    match cmd {
        "version" => return Ok(json!(crate::version())),
        "new_key" => return Ok(json!(B64.encode(new_storage_key()))),
        "open" => {
            let mut raw = B64.decode(text(req, "key")?).map_err(|_| CoreError::InvalidFormat)?;
            let key: [u8; 32] = raw.as_slice().try_into().map_err(|_| CoreError::InvalidFormat)?;
            raw.zeroize();
            let platform = text(req, "platform")?;
            if !matches!(platform, "ios" | "android" | "macos" | "windows") {
                return Err(CoreError::InvalidFormat);
            }
            // Erst schließen, dann öffnen: nie zwei Maschinen auf derselben Datei
            let path = text(req, "path")?;
            engines.remove(slot);
            if engines.values().any(|e| e.path() == std::path::Path::new(path)) {
                return Err(CoreError::State);
            }
            let engine = Engine::open(path, key, platform)?;
            let view = engine.view();
            engines.insert(slot.to_string(), engine);
            return Ok(view);
        }
        "backup_words" => return Ok(json!(Engine::backup_words())),
        "backup_check" => {
            let words: Vec<&str> = text(req, "words")?.split_whitespace().collect();
            Engine::backup_check(&words)?;
            return Ok(Value::Null);
        }
        "restore" => {
            // Nur auf einem Gerät ohne Kreis: Eine Sicherung überschreibt nie einen laufenden Kreis
            if engines.get(slot).is_some_and(|e| e.has_circle()) {
                return Err(CoreError::State);
            }
            let key: [u8; 32] = B64.decode(text(req, "key")?).map_err(|_| CoreError::InvalidFormat)?.try_into().map_err(|_| CoreError::InvalidFormat)?;
            let platform = match req["platform"].as_str() {
                Some("ios") => "ios",
                _ => "android",
            };
            let path = text(req, "path")?;
            if engines.iter().any(|(s, e)| s != slot && e.path() == std::path::Path::new(path)) {
                return Err(CoreError::State);
            }
            let data = B64.decode(text(req, "data")?).map_err(|_| CoreError::InvalidFormat)?;
            let words: Vec<&str> = text(req, "words")?.split_whitespace().collect();
            let engine = Engine::restore(path, key, platform, &data, &words)?;
            let view = engine.view();
            engines.insert(slot.to_string(), engine);
            return Ok(view);
        }
        "close" => {
            engines.remove(slot);
            return Ok(Value::Null);
        }
        "wipe" => {
            if let Some(e) = engines.remove(slot) {
                e.wipe()?;
            }
            return Ok(Value::Null);
        }
        _ => {}
    }
    let e = engines.get_mut(slot).ok_or(CoreError::State)?;
    let out = match cmd {
        "view" => e.view(),
        "set_relay" => {
            e.set_relay(text(req, "url")?)?;
            Value::Null
        }
        "set_local" => {
            e.set_local(text(req, "key")?, req["value"].clone());
            Value::Null
        }
        "set_push_token" => {
            e.set_push_token(req["token"].as_str().map(String::from));
            Value::Null
        }
        "create_circle" => {
            e.create_circle(text(req, "circle")?, text(req, "name")?)?;
            Value::Null
        }
        "submit" => {
            let ops: Vec<Op> = serde_json::from_value(req["ops"].clone()).map_err(|_| CoreError::InvalidFormat)?;
            if ops.is_empty() || ops.iter().any(|o| !matches!(o.k.as_str(), "put" | "patch" | "claim" | "del")) {
                return Err(CoreError::InvalidFormat);
            }
            e.submit(ops, req["urgent"] == true, req["notify"] == true)?;
            Value::Null
        }
        "invite_new" => e.invite_new(text(req, "role")?)?,
        "invite_cancel" => {
            e.invite_cancel(text(req, "id")?)?;
            Value::Null
        }
        "invite_admit" => {
            match req["expect_device"].as_str() {
                Some(dev) => e.invite_admit_bound(text(req, "id")?, dev, text(req, "expect_key")?)?,
                None => e.invite_admit(text(req, "id")?)?,
            }
            Value::Null
        }
        "remove_member" => {
            e.remove_member(text(req, "device_id")?)?;
            Value::Null
        }
        "grant_admin" => {
            e.grant_admin(text(req, "device_id")?)?;
            Value::Null
        }
        "lock_set" => {
            e.lock_set(req["old"].as_str(), text(req, "pin")?)?;
            Value::Null
        }
        "lock_clear" => {
            e.lock_clear(text(req, "pin")?)?;
            Value::Null
        }
        "lock_check" => json!(e.lock_check(text(req, "pin")?)?),
        "join_begin" => {
            e.join_begin(text(req, "code")?, text(req, "name")?)?;
            Value::Null
        }
        "join_confirm" => {
            e.join_confirm()?;
            Value::Null
        }
        "join_cancel" => {
            e.join_cancel();
            Value::Null
        }
        "backup" => {
            let words: Vec<&str> = text(req, "words")?.split_whitespace().collect();
            json!(B64.encode(e.backup(&words)?))
        }
        "leave" => {
            e.leave()?;
            Value::Null
        }
        "forget_circle" => {
            e.forget_circle()?;
            Value::Null
        }
        "sync" => {
            e.sync();
            Value::Null
        }
        "poll" => serde_json::to_value(e.poll()).map_err(|_| CoreError::InvalidFormat)?,
        "complete" => {
            let id = req["id"].as_u64().ok_or(CoreError::InvalidFormat)?;
            let status = req["status"].as_u64().and_then(|s| u16::try_from(s).ok()).ok_or(CoreError::InvalidFormat)?;
            e.complete(id, status, &req["body"])?;
            Value::Null
        }
        "events" => Value::Array(e.take_events()),
        _ => return Err(CoreError::InvalidFormat),
    };
    e.save()?;
    Ok(out)
}

fn respond(req: &[u8]) -> Vec<u8> {
    let result = std::panic::catch_unwind(|| {
        let v: Value = serde_json::from_slice(req).map_err(|_| CoreError::InvalidFormat)?;
        dispatch(&v)
    });
    let out = match result {
        Ok(Ok(v)) => json!({ "ok": v }),
        Ok(Err(e)) => json!({ "error": code(&e) }),
        Err(_) => json!({ "error": "internal" }),
    };
    out.to_string().into_bytes()
}

/// Reserviert `len` Bytes für eine Anfrage. Mit `kp_free` wieder freigeben.
#[no_mangle]
pub extern "C" fn kp_alloc(len: usize) -> *mut u8 {
    let boxed: Box<[u8]> = vec![0u8; len.max(1)].into_boxed_slice();
    Box::into_raw(boxed) as *mut u8
}

/// Gibt einen Puffer von `kp_alloc` oder `kp_call` frei und überschreibt ihn vorher.
///
/// # Safety
/// `ptr` und `len` müssen genau aus `kp_alloc(len)` bzw. `kp_call` stammen und dürfen nur einmal
/// freigegeben werden.
#[no_mangle]
pub unsafe extern "C" fn kp_free(ptr: *mut u8, len: usize) {
    if ptr.is_null() {
        return;
    }
    let mut boxed = Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len.max(1)));
    boxed.zeroize();
}

/// Führt einen Befehl aus. Die Antwort (JSON, UTF-8) gehört dem Aufrufer: mit `kp_free(ptr, *out_len)`
/// freigeben.
///
/// # Safety
/// `req` muss auf `len` lesbare Bytes zeigen, `out_len` auf einen beschreibbaren `usize`.
#[no_mangle]
pub unsafe extern "C" fn kp_call(req: *const u8, len: usize, out_len: *mut usize) -> *mut u8 {
    if req.is_null() || out_len.is_null() {
        return std::ptr::null_mut();
    }
    let input = std::slice::from_raw_parts(req, len);
    let out = respond(input).into_boxed_slice();
    *out_len = out.len();
    Box::into_raw(out) as *mut u8
}

#[cfg(test)]
mod tests {
    use super::*;

    fn call(v: Value) -> Value {
        let req = v.to_string().into_bytes();
        unsafe {
            let buf = kp_alloc(req.len());
            std::ptr::copy_nonoverlapping(req.as_ptr(), buf, req.len());
            let mut n = 0usize;
            let out = kp_call(buf, req.len(), &mut n);
            kp_free(buf, req.len());
            let res: Value = serde_json::from_slice(std::slice::from_raw_parts(out, n)).unwrap();
            kp_free(out, n);
            res
        }
    }

    #[test]
    fn ablauf_ueber_die_c_schnittstelle() {
        let path = std::env::temp_dir().join(format!("kp-ffi-{}.kps", crate::engine::new_uuid()));
        let path = path.to_str().unwrap();
        assert_eq!(call(json!({ "cmd": "view" }))["error"], "state", "vor dem Öffnen");
        let key = call(json!({ "cmd": "new_key" }))["ok"].as_str().unwrap().to_string();
        let v = call(json!({ "cmd": "open", "path": path, "key": key, "platform": "android" }));
        assert_eq!(v["ok"]["device_id"].as_str().unwrap().len(), 36);
        assert_eq!(call(json!({ "cmd": "set_relay", "url": "http://boese.example" }))["error"], "invalid_format", "nur https");
        assert!(call(json!({ "cmd": "set_relay", "url": "https://relay.example.de/" }))["error"].is_null());
        assert!(call(json!({ "cmd": "set_local", "key": "theme", "value": "dark" }))["error"].is_null());
        assert!(call(json!({ "cmd": "create_circle", "circle": "Kreis", "name": "Mia" }))["error"].is_null());
        let ops = json!([{ "k": "put", "c": "status", "i": "current", "v": { "level": "ok" } }]);
        assert!(call(json!({ "cmd": "submit", "ops": ops }))["error"].is_null());
        assert_eq!(call(json!({ "cmd": "submit", "ops": [{ "k": "snap", "v": {} }] }))["error"], "invalid_format");
        let req = call(json!({ "cmd": "poll" }));
        assert_eq!(req["ok"]["path"], "/v1/devices");
        assert_eq!(call(json!({ "cmd": "complete", "id": req["ok"]["id"], "status": 0, "body": null }))["ok"], Value::Null);
        // Neu öffnen: alles ist noch da
        call(json!({ "cmd": "close" }));
        let v = call(json!({ "cmd": "open", "path": path, "key": key, "platform": "android" }));
        assert_eq!(v["ok"]["local"]["theme"], "dark");
        assert_eq!(v["ok"]["relay"], "https://relay.example.de");
        assert_eq!(v["ok"]["circle"]["data"]["status"]["current"]["level"], "ok");
        assert_eq!(call(b"kaputt".to_vec().into_iter().map(|b| b as char).collect::<String>().into())["error"], "invalid_format");
        // Zweiter Platz: eigener Speicher, eigene Identität. Dieselbe Datei geht nicht zweimal auf.
        assert_eq!(call(json!({ "cmd": "view", "slot": "vault" }))["error"], "state");
        assert_eq!(call(json!({ "cmd": "open", "slot": "vault", "path": path, "key": key, "platform": "android" }))["error"], "state");
        let path2 = format!("{path}.vault");
        let v2 = call(json!({ "cmd": "open", "slot": "vault", "path": path2, "key": key, "platform": "android" }));
        assert_ne!(v2["ok"]["device_id"], v["ok"]["device_id"]);
        assert_eq!(v2["ok"]["identity_key"].as_str().unwrap().len(), 44);
        assert!(v2["ok"]["circle"].is_null());
        assert_eq!(call(json!({ "cmd": "open", "slot": "../x", "path": path2, "key": key, "platform": "android" }))["error"], "invalid_format");
        // Sicherung: zwölf Wörter, einspielen nur auf einem Platz ohne Kreis
        let words = call(json!({ "cmd": "backup_words" }))["ok"].as_array().unwrap().iter().map(|w| w.as_str().unwrap().to_string()).collect::<Vec<_>>().join(" ");
        assert_eq!(words.split(' ').count(), 12);
        assert!(call(json!({ "cmd": "backup_check", "words": words }))["error"].is_null());
        assert_eq!(call(json!({ "cmd": "backup_check", "words": "eins zwei drei" }))["error"], "invalid_format");
        let data = call(json!({ "cmd": "backup", "words": words }))["ok"].as_str().unwrap().to_string();
        assert_eq!(call(json!({ "cmd": "restore", "path": path, "key": key, "data": data, "words": words }))["error"], "state", "nie über einen laufenden Kreis");
        let r = call(json!({ "cmd": "restore", "slot": "vault", "path": path2, "key": key, "platform": "android", "data": data, "words": words }));
        assert_eq!(r["ok"]["device_id"], v["ok"]["device_id"], "dieselbe Identität wie in der Sicherung");
        assert_eq!(r["ok"]["circle"]["data"]["status"]["current"]["level"], "ok");
        assert!(call(json!({ "cmd": "wipe", "slot": "vault" }))["error"].is_null());
        assert!(call(json!({ "cmd": "wipe" }))["error"].is_null());
        assert!(!std::path::Path::new(path).exists());
    }
}
