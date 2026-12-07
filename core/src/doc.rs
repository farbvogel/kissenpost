//! Die gemeinsamen Daten eines Kreises: Sammlungen von Einträgen (Status, Bitten, Notrufe, Chat ...).
//!
//! Alle Geräte wenden dieselben Änderungen in derselben Reihenfolge an (die Reihenfolge vergibt
//! der Relay), deshalb sehen am Ende alle dasselbe. Wer zuerst kommt, gewinnt: `claim` setzt ein
//! Feld nur, wenn es noch leer ist ("Übernehme ich" bekommt genau eine Person).

use serde::{Deserialize, Serialize};
use serde_json::{json, Map, Value};
use std::collections::{BTreeMap, VecDeque};

const SEEN_MAX: usize = 4000;
/// Sammlungen, die nur die Verwaltung des Kreises ändern darf.
const ADMIN_ONLY: &[&str] = &["circle", "vaultinv"];
/// Felder im eigenen Mitglieds-Eintrag, die nur die Verwaltung setzen darf.
const MEMBER_ADMIN_FIELDS: &[&str] = &["role", "trusted"];
/// Felder, die nur die Person selbst setzt (ihr Gerät im Bereich der Vertrauten). Auch die Verwaltung nicht.
const MEMBER_SELF_FIELDS: &[&str] = &["vault_dev", "vault_key"];
/// Höchstzahl an Einträgen je Sammlung, bevor die ältesten weichen (Schutz vor vollem Speicher).
const CAPS: &[(&str, usize)] = &[("chat", 500), ("sos", 100), ("requests", 300)];
const DEFAULT_CAP: usize = 2000;
/// Höchstzahl an Sammlungen (Schutz davor, dass ein Mitglied den Speicher der anderen füllt).
const MAX_COLLECTIONS: usize = 64;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq, Default)]
pub struct Op {
    #[serde(default)]
    pub id: String,
    /// Zeitpunkt beim Absender in Millisekunden (nur zur Anzeige, nie für die Reihenfolge)
    #[serde(default)]
    pub t: i64,
    /// put, patch, claim, del, snap
    pub k: String,
    /// Sammlung
    #[serde(default)]
    pub c: String,
    /// Eintrag
    #[serde(default)]
    pub i: String,
    #[serde(default)]
    pub v: Value,
}

impl Op {
    pub fn put(c: &str, i: &str, v: Value, t: i64) -> Self {
        Op { id: String::new(), t, k: "put".into(), c: c.into(), i: i.into(), v }
    }
    pub fn patch(c: &str, i: &str, v: Value, t: i64) -> Self {
        Op { id: String::new(), t, k: "patch".into(), c: c.into(), i: i.into(), v }
    }
    pub fn del(c: &str, i: &str, t: i64) -> Self {
        Op { id: String::new(), t, k: "del".into(), c: c.into(), i: i.into(), v: Value::Null }
    }
    /// Setzt `field` nur, wenn es noch leer ist.
    pub fn claim(c: &str, i: &str, field: &str, value: Value, t: i64) -> Self {
        Op { id: String::new(), t, k: "claim".into(), c: c.into(), i: i.into(), v: json!({ "k": field, "v": value }) }
    }
}

#[derive(Serialize, Deserialize, Clone, Default, Debug)]
pub struct Doc {
    pub colls: BTreeMap<String, BTreeMap<String, Value>>,
    pub admins: Vec<String>,
    /// Schon angewendete Änderungen (gegen doppelte Zustellung)
    seen: VecDeque<String>,
}

fn valid_name(s: &str) -> bool {
    !s.is_empty() && s.len() <= 64 && s.chars().all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_' || c == ':')
}

impl Doc {
    pub fn get(&self, c: &str, i: &str) -> Option<&Value> {
        self.colls.get(c)?.get(i)
    }

    fn allowed(&self, op: &Op, by: &str) -> bool {
        let admin = self.admins.iter().any(|a| a == by);
        if ADMIN_ONLY.contains(&op.c.as_str()) {
            return admin;
        }
        if op.c == "members" {
            // Jede Person ändert nur ihren eigenen Eintrag, die Verwaltung alle
            return admin || (op.i == by && op.k != "del");
        }
        true
    }

    /// Wendet eine Änderung an. `false`: abgelehnt, doppelt oder ohne Wirkung.
    pub fn apply(&mut self, op: &Op, by: &str, seq: i64) -> bool {
        if !valid_name(&op.c) || !valid_name(&op.i) || !self.allowed(op, by) {
            return false;
        }
        if op.k == "admin" {
            // Mitverwaltung vergeben: nur durch die Verwaltung, nur an ein eingetragenes Mitglied
            let ok = op.c == "members"
                && self.admins.iter().any(|a| a == by)
                && self.get("members", &op.i).is_some()
                && !self.admins.contains(&op.i);
            if ok {
                self.admins.push(op.i.clone());
            }
            return ok;
        }
        if !op.id.is_empty() {
            if self.seen.contains(&op.id) {
                return false;
            }
            self.seen.push_back(op.id.clone());
            if self.seen.len() > SEEN_MAX {
                self.seen.pop_front();
            }
        }
        if !self.colls.contains_key(&op.c) && self.colls.len() >= MAX_COLLECTIONS {
            return false;
        }
        let admin = self.admins.iter().any(|a| a == by);
        let strip = op.c == "members" && !admin;
        let coll = self.colls.entry(op.c.clone()).or_default();
        let stamp = |m: &mut Map<String, Value>| {
            m.insert("_by".into(), json!(by));
            m.insert("_at".into(), json!(op.t));
            if seq > 0 {
                m.insert("_seq".into(), json!(seq));
            }
        };
        let changed = match op.k.as_str() {
            "put" => {
                let Some(obj) = op.v.as_object() else { return false };
                let mut m = obj.clone();
                m.retain(|k, _| !k.starts_with('_'));
                let old = coll.get(&op.i).and_then(|v| v.as_object());
                let protected: Vec<&str> = if op.c != "members" {
                    Vec::new()
                } else {
                    let mut p = Vec::new();
                    if strip {
                        p.extend_from_slice(MEMBER_ADMIN_FIELDS);
                    }
                    if op.i != by {
                        p.extend_from_slice(MEMBER_SELF_FIELDS);
                    }
                    p
                };
                for f in protected {
                    m.remove(f);
                    if let Some(v) = old.and_then(|o| o.get(f)) {
                        m.insert(f.into(), v.clone());
                    }
                }
                // Wer den Eintrag angelegt hat und wann, bleibt erhalten
                let (cby, cat) = match old {
                    Some(o) => (o.get("_cby").cloned().unwrap_or(json!(by)), o.get("_cat").cloned().unwrap_or(json!(op.t))),
                    None => (json!(by), json!(op.t)),
                };
                m.insert("_cby".into(), cby);
                m.insert("_cat".into(), cat);
                stamp(&mut m);
                coll.insert(op.i.clone(), Value::Object(m));
                true
            }
            "patch" => {
                let Some(obj) = op.v.as_object() else { return false };
                let entry = coll.entry(op.i.clone()).or_insert_with(|| json!({ "_cby": by, "_cat": op.t }));
                let Some(m) = entry.as_object_mut() else { return false };
                for (k, v) in obj {
                    if k.starts_with('_') || (strip && MEMBER_ADMIN_FIELDS.contains(&k.as_str())) {
                        continue;
                    }
                    if op.c == "members" && op.i != by && MEMBER_SELF_FIELDS.contains(&k.as_str()) {
                        continue;
                    }
                    if v.is_null() {
                        m.remove(k);
                    } else {
                        m.insert(k.clone(), v.clone());
                    }
                }
                stamp(m);
                true
            }
            "claim" => {
                let (Some(field), Some(value)) = (op.v["k"].as_str(), op.v.get("v")) else { return false };
                if field.starts_with('_') {
                    return false;
                }
                let Some(m) = coll.get_mut(&op.i).and_then(|v| v.as_object_mut()) else { return false };
                if m.get(field).is_some_and(|v| !v.is_null()) {
                    return false;
                }
                m.insert(field.to_string(), value.clone());
                m.insert(format!("{field}_by"), json!(by));
                m.insert(format!("{field}_at"), json!(op.t));
                true
            }
            "del" => coll.remove(&op.i).is_some(),
            _ => false,
        };
        if changed {
            let cap = CAPS.iter().find(|(c, _)| *c == op.c).map(|(_, n)| *n).unwrap_or(DEFAULT_CAP);
            if coll.len() > cap {
                // Älteste zuerst (nach Anlagezeit)
                let mut ids: Vec<(i64, String)> = coll.iter().map(|(id, v)| (v["_cat"].as_i64().unwrap_or(0), id.clone())).collect();
                ids.sort();
                for (_, id) in ids.into_iter().take(coll.len() - cap) {
                    coll.remove(&id);
                }
            }
        }
        changed
    }

    /// Der ganze Stand in Stücken, die jeweils in eine Nachricht passen.
    pub fn snapshot_ops(&self, max_bytes: usize) -> Vec<Op> {
        let mut parts: Vec<Vec<(String, String, Value)>> = vec![Vec::new()];
        let mut size = 0usize;
        for (c, items) in &self.colls {
            for (i, v) in items {
                let len = v.to_string().len() + c.len() + i.len() + 16;
                if len > max_bytes {
                    continue;
                }
                if size + len > max_bytes && !parts.last().is_some_and(Vec::is_empty) {
                    parts.push(Vec::new());
                    size = 0;
                }
                size += len;
                if let Some(p) = parts.last_mut() {
                    p.push((c.clone(), i.clone(), v.clone()));
                }
            }
        }
        let n = parts.len();
        parts
            .into_iter()
            .enumerate()
            .map(|(idx, items)| Op {
                id: String::new(),
                t: 0,
                k: "snap".into(),
                c: String::new(),
                i: String::new(),
                v: json!({ "items": items, "admins": self.admins, "last": idx + 1 == n }),
            })
            .collect()
    }

    /// Übernimmt aus einem Stand nur, was hier noch fehlt. Neuere Änderungen bleiben also erhalten.
    pub fn merge_snapshot(&mut self, op: &Op) {
        if let Some(admins) = op.v["admins"].as_array() {
            for a in admins.iter().filter_map(|a| a.as_str()) {
                if !self.admins.iter().any(|x| x == a) && a.len() == 36 {
                    self.admins.push(a.to_string());
                }
            }
        }
        let Some(items) = op.v["items"].as_array() else { return };
        for item in items {
            let (Some(c), Some(i), Some(v)) = (item[0].as_str(), item[1].as_str(), item.get(2)) else { continue };
            if !valid_name(c) || !valid_name(i) || !v.is_object() {
                continue;
            }
            if !self.colls.contains_key(c) && self.colls.len() >= MAX_COLLECTIONS {
                continue;
            }
            self.colls.entry(c.to_string()).or_default().entry(i.to_string()).or_insert_with(|| v.clone());
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn doc() -> Doc {
        Doc { admins: vec!["admin".into()], ..Default::default() }
    }

    #[test]
    fn claim_gewinnt_nur_einmal() {
        let mut d = doc();
        assert!(d.apply(&Op::put("requests", "r1", json!({ "text": "Wasser" }), 1), "admin", 1));
        assert!(d.apply(&Op::claim("requests", "r1", "taken", json!(true), 2), "anna", 2));
        assert!(!d.apply(&Op::claim("requests", "r1", "taken", json!(true), 3), "ben", 3));
        assert_eq!(d.get("requests", "r1").unwrap()["taken_by"], "anna");
    }

    #[test]
    fn doppelte_zustellung_wirkt_einmal() {
        let mut d = doc();
        let mut op = Op::put("chat", "m1", json!({ "text": "Hallo" }), 1);
        op.id = "x".into();
        assert!(d.apply(&op, "anna", 1));
        assert!(!d.apply(&op, "anna", 2));
    }

    #[test]
    fn rollen_setzt_nur_die_verwaltung() {
        let mut d = doc();
        assert!(d.apply(&Op::put("members", "anna", json!({ "name": "Anna", "role": "carer" }), 1), "admin", 1));
        // Anna darf ihren Namen ändern, aber sich nicht zur Verwalterin machen
        assert!(d.apply(&Op::patch("members", "anna", json!({ "name": "Anna B.", "role": "patient" }), 2), "anna", 2));
        assert!(d.apply(&Op::put("members", "anna", json!({ "name": "Anna C.", "role": "patient" }), 3), "anna", 3));
        let m = d.get("members", "anna").unwrap();
        assert_eq!((m["name"].as_str(), m["role"].as_str()), (Some("Anna C."), Some("carer")));
        // Fremde Einträge und Kreis-Daten sind tabu
        assert!(!d.apply(&Op::patch("members", "admin", json!({ "name": "x" }), 4), "anna", 4));
        assert!(!d.apply(&Op::del("members", "anna", 5), "anna", 5));
        assert!(!d.apply(&Op::put("circle", "info", json!({ "name": "x" }), 6), "anna", 6));
        assert!(d.apply(&Op::del("members", "anna", 7), "admin", 7));
    }

    #[test]
    fn mitverwaltung_vergibt_nur_die_verwaltung() {
        let mut d = doc();
        d.apply(&Op::put("members", "anna", json!({ "name": "Anna", "role": "carer" }), 1), "admin", 1);
        d.apply(&Op::put("members", "ben", json!({ "name": "Ben", "role": "carer" }), 2), "admin", 2);
        let grant = |who: &str| Op { k: "admin".into(), c: "members".into(), i: who.into(), ..Default::default() };
        assert!(!d.apply(&grant("anna"), "anna", 3), "nicht sich selbst");
        assert!(!d.apply(&grant("ben"), "anna", 4));
        assert!(!d.apply(&grant("fremd"), "admin", 5), "nur eingetragene Mitglieder");
        assert!(d.apply(&grant("anna"), "admin", 6));
        assert!(!d.apply(&grant("anna"), "admin", 7), "nur einmal");
        assert_eq!(d.admins, vec!["admin", "anna"]);
        // Anna verwaltet jetzt mit
        assert!(d.apply(&grant("ben"), "anna", 8));
        assert!(d.apply(&Op::put("circle", "info", json!({ "name": "Neu" }), 9), "anna", 9));
    }

    #[test]
    fn vertrauen_vergibt_die_verwaltung_das_geraet_nennt_nur_die_person_selbst() {
        let mut d = doc();
        d.apply(&Op::put("members", "anna", json!({ "name": "Anna", "role": "carer" }), 1), "admin", 1);
        assert!(d.apply(&Op::patch("members", "anna", json!({ "trusted": true, "vault_dev": "x", "vault_key": "k" }), 2), "anna", 2));
        let m = d.get("members", "anna").unwrap();
        assert!(m.get("trusted").is_none(), "niemand erklärt sich selbst für vertraut");
        assert_eq!(m["vault_dev"], "x");
        // Die Verwaltung setzt das Vertrauen, kann aber kein fremdes Gerät unterschieben
        d.apply(&Op::patch("members", "anna", json!({ "trusted": true, "vault_dev": "boese", "vault_key": "boese" }), 3), "admin", 3);
        d.apply(&Op::put("members", "anna", json!({ "name": "Anna", "role": "carer", "trusted": true, "vault_dev": "boese2" }), 4), "admin", 4);
        let m = d.get("members", "anna").unwrap();
        assert_eq!((m["trusted"].as_bool(), m["vault_dev"].as_str(), m["vault_key"].as_str()), (Some(true), Some("x"), Some("k")));
    }

    #[test]
    fn interne_felder_lassen_sich_nicht_faelschen() {
        let mut d = doc();
        d.apply(&Op::put("requests", "r", json!({ "text": "a", "_by": "admin", "_cby": "admin" }), 1), "anna", 1);
        let r = d.get("requests", "r").unwrap();
        assert_eq!((r["_by"].as_str(), r["_cby"].as_str()), (Some("anna"), Some("anna")));
        assert!(!d.apply(&Op::claim("requests", "r", "_cby", json!("x"), 2), "ben", 2));
        assert!(!d.apply(&Op::put("../x", "r", json!({}), 3), "anna", 3));
    }

    #[test]
    fn snapshot_ergaenzt_ohne_zu_ueberschreiben() {
        let mut a = doc();
        for n in 0..50 {
            a.apply(&Op::put("chat", &format!("m{n}"), json!({ "text": "x".repeat(400) }), n), "admin", n);
        }
        a.apply(&Op::put("status", "current", json!({ "level": "ok" }), 99), "admin", 99);
        let parts = a.snapshot_ops(4000);
        assert!(parts.len() > 3);
        assert_eq!(parts.iter().filter(|p| p.v["last"] == true).count(), 1);
        let mut b = Doc::default();
        // Eine neuere Änderung kam vor dem Stand an
        b.admins.push("admin".into());
        b.apply(&Op::put("status", "current", json!({ "level": "crash" }), 100), "admin", 100);
        for p in &parts {
            b.merge_snapshot(p);
        }
        assert_eq!(b.colls["chat"].len(), 50);
        assert_eq!(b.get("status", "current").unwrap()["level"], "crash");
    }

    #[test]
    fn zahl_der_sammlungen_ist_begrenzt() {
        let mut d = doc();
        for n in 0..100 {
            d.apply(&Op::put(&format!("c{n}"), "x", json!({}), n), "anna", n);
        }
        assert_eq!(d.colls.len(), MAX_COLLECTIONS);
    }

    #[test]
    fn sammlungen_wachsen_nicht_endlos() {
        let mut d = doc();
        for n in 0..600 {
            d.apply(&Op::put("chat", &format!("m{n}"), json!({ "text": "x" }), n), "admin", n);
        }
        assert_eq!(d.colls["chat"].len(), 500);
        assert!(d.get("chat", "m0").is_none() && d.get("chat", "m599").is_some());
    }
}
