//! Geräte-ID eines iPhones ohne Mac herausfinden (für die Installation ohne Store).
//!
//! Ablauf: Das iPhone lädt in Safari ein kleines Profil ("Profile Service"). Nach der Bestätigung
//! schickt es seine Geräte-ID an diesen Server, der sofort auf eine Seite weiterleitet, die sie anzeigt.
//! Der Server speichert und protokolliert die ID nicht. Sie steht nur in der Adresse der Anzeige-Seite.

use axum::{
    body::Bytes,
    extract::{Query, State},
    http::{header, HeaderMap, StatusCode},
    response::{IntoResponse, Response},
};
use serde::Deserialize;

use crate::{ip_key, limit, AppState};

/// Öffentlicher Name dieses Servers (ohne https://). Ohne ihn ist die Funktion aus.
fn host() -> Option<String> {
    let h = std::env::var("PUBLIC_HOST").ok()?.trim().to_ascii_lowercase();
    let ok = !h.is_empty()
        && h.len() <= 253
        && h.contains('.')
        && h.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'-')
        && !h.starts_with(['.', '-'])
        && !h.ends_with(['.', '-']);
    ok.then_some(h)
}

/// Geräte-IDs: 40 Hex-Zeichen (ältere iPhones) oder 8 + Bindestrich + 16 Hex-Zeichen.
pub fn valid_udid(s: &str) -> bool {
    let hex = |p: &str| !p.is_empty() && p.bytes().all(|b| b.is_ascii_hexdigit());
    match s.split_once('-') {
        None => s.len() == 40 && hex(s),
        Some((a, b)) => a.len() == 8 && b.len() == 16 && hex(a) && hex(b),
    }
}

/// Sucht die Geräte-ID in der Antwort des iPhones. Die Antwort ist eine signierte Hülle,
/// in der die Liste der Eigenschaften als lesbarer Text steckt.
pub fn find_udid(body: &[u8]) -> Option<String> {
    let text = String::from_utf8_lossy(body);
    let rest = &text[text.find("<key>UDID</key>")? + 15..];
    let start = rest.find("<string>")? + 8;
    // Zwischen Schlüssel und Wert darf nur Leerraum stehen
    if !rest[..start - 8].trim().is_empty() {
        return None;
    }
    let end = rest[start..].find("</string>")?;
    let udid = rest[start..start + end].trim();
    valid_udid(udid).then(|| udid.to_string())
}

fn html(status: StatusCode, body: String) -> Response {
    (
        status,
        [
            (header::CONTENT_TYPE, "text/html; charset=utf-8"),
            (header::CACHE_CONTROL, "no-store"),
            (header::CONTENT_SECURITY_POLICY, "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"),
            (header::X_FRAME_OPTIONS, "DENY"),
        ],
        body,
    )
        .into_response()
}

fn page(inner: &str) -> String {
    format!(
        r#"<!doctype html>
<html lang="de"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex"><title>Kissenpost: iPhone anmelden</title>
<style>
body{{font-family:system-ui,sans-serif;background:#121110;color:#ebe6dd;margin:0;padding:24px;line-height:1.45;font-size:18px}}
main{{max-width:520px;margin:0 auto}}h1{{font-size:28px;margin:0 0 12px}}
.id{{font-family:ui-monospace,monospace;font-size:20px;word-break:break-all;background:#1d1b19;border:1px solid #3a3733;border-radius:12px;padding:16px;margin:16px 0;user-select:all;-webkit-user-select:all}}
button{{display:block;width:100%;background:#ebe6dd;color:#121110;border:0;font:inherit;font-weight:800;padding:18px;border-radius:12px;margin:12px 0}}
.hint{{color:#b5afa5;font-size:16px}}
</style></head><body><main>{inner}</main></body></html>"#
    )
}

/// GET: das Profil, das das iPhone nach seiner Geräte-ID fragt.
pub async fn profile(State(s): State<AppState>, headers: HeaderMap) -> Response {
    if limit(&s, "udid", ip_key(&s, &headers), 30).await.is_err() {
        return StatusCode::TOO_MANY_REQUESTS.into_response();
    }
    let Some(host) = host() else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let body = format!(
        r#"<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>PayloadContent</key><dict>
    <key>URL</key><string>https://{host}/v1/install/device-id</string>
    <key>DeviceAttributes</key><array><string>UDID</string></array>
  </dict>
  <key>PayloadOrganization</key><string>Kissenpost</string>
  <key>PayloadDisplayName</key><string>Kissenpost: Geräte-ID anzeigen</string>
  <key>PayloadDescription</key><string>Liest einmal die Geräte-ID dieses iPhones aus, damit die Kissenpost-App dafür freigeschaltet werden kann. Ändert nichts am Gerät und wird nicht dauerhaft installiert.</string>
  <key>PayloadVersion</key><integer>1</integer>
  <key>PayloadUUID</key><string>{}</string>
  <key>PayloadIdentifier</key><string>kissenpost.geraete-id</string>
  <key>PayloadType</key><string>Profile Service</string>
</dict></plist>
"#,
        uuid::Uuid::new_v4().to_string().to_uppercase()
    );
    (
        [
            (header::CONTENT_TYPE, "application/x-apple-aspen-config"),
            (header::CACHE_CONTROL, "no-store"),
            (header::CONTENT_DISPOSITION, "attachment; filename=\"kissenpost-geraete-id.mobileconfig\""),
        ],
        body,
    )
        .into_response()
}

/// POST: Das iPhone meldet seine Geräte-ID. Antwort ist eine Weiterleitung auf die Anzeige.
pub async fn receive(State(s): State<AppState>, headers: HeaderMap, body: Bytes) -> Response {
    if limit(&s, "udid", ip_key(&s, &headers), 30).await.is_err() {
        return StatusCode::TOO_MANY_REQUESTS.into_response();
    }
    let Some(host) = host() else {
        return StatusCode::NOT_FOUND.into_response();
    };
    let Some(udid) = find_udid(&body) else {
        return StatusCode::BAD_REQUEST.into_response();
    };
    // iOS folgt nur einer dauerhaften Weiterleitung und öffnet sie in Safari
    (
        StatusCode::MOVED_PERMANENTLY,
        [(header::LOCATION, format!("https://{host}/v1/install/device-id/show?u={udid}")), (header::CACHE_CONTROL, "no-store".to_string())],
    )
        .into_response()
}

#[derive(Deserialize)]
pub struct ShowQuery {
    u: Option<String>,
}

/// GET: zeigt die Geräte-ID zum Kopieren.
pub async fn show(Query(q): Query<ShowQuery>) -> Response {
    let Some(udid) = q.u.filter(|u| valid_udid(u)) else {
        return html(StatusCode::BAD_REQUEST, page("<h1>Das hat nicht geklappt</h1><p>Bitte öffne den Link zum Anmelden noch einmal in Safari.</p>"));
    };
    // `udid` enthält nach der Prüfung nur Hex-Zeichen und höchstens einen Bindestrich
    html(
        StatusCode::OK,
        page(&format!(
            r#"<h1>Geräte-ID deines iPhones</h1>
<p>Schick diese Zeichenfolge an die Person, die dir Kissenpost einrichtet. Damit wird die App für dein iPhone freigeschaltet.</p>
<div class="id" id="id">{udid}</div>
<button id="copy" type="button">Kopieren</button>
<p class="hint" id="done" aria-live="polite"></p>
<p class="hint">Die Geräte-ID ist kein Passwort. Sie wird auf diesem Server nicht gespeichert. Das Profil kannst du danach löschen: Einstellungen, Allgemein, VPN und Geräteverwaltung. Meist ist es dort schon nicht mehr vorhanden.</p>
<script>
document.getElementById('copy').addEventListener('click', function () {{
  var t = document.getElementById('id').textContent, d = document.getElementById('done');
  if (navigator.clipboard) {{ navigator.clipboard.writeText(t).then(function () {{ d.textContent = 'Kopiert.'; }}, function () {{ d.textContent = 'Bitte die Zeichenfolge antippen und von Hand kopieren.'; }}); }}
  else {{ d.textContent = 'Bitte die Zeichenfolge antippen und von Hand kopieren.'; }}
}});
</script>"#
        )),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn geraete_id_aus_der_antwort_des_iphones() {
        let mut body = vec![0x30, 0x82, 0x0b, 0x9f, 0x06, 0x09];
        body.extend_from_slice(b"<?xml version=\"1.0\"?><plist version=\"1.0\"><dict>\n\t<key>UDID</key>\n\t<string>00008110-001A2B3C4D5E801E</string>\n</dict></plist>");
        body.extend_from_slice(&[0xa0, 0x82, 0xff, 0x00]);
        assert_eq!(find_udid(&body).as_deref(), Some("00008110-001A2B3C4D5E801E"));
        assert_eq!(find_udid(b"<key>UDID</key><string>0123456789abcdef0123456789abcdef01234567</string>").as_deref(), Some("0123456789abcdef0123456789abcdef01234567"));
        // Kein Wert, fremder Inhalt, Versuch, etwas in die Seite zu schmuggeln
        assert_eq!(find_udid(b"<key>UDID</key>"), None);
        assert_eq!(find_udid(b"<key>UDID</key><string><script>alert(1)</script></string>"), None);
        assert_eq!(find_udid(b"<key>UDID</key><key>X</key><string>00008110-001A2B3C4D5E801E</string>"), None);
        assert_eq!(find_udid(b"<key>PRODUCT</key><string>iPhone14,5</string>"), None);
        assert!(!valid_udid("00008110-001A2B3C4D5E801E\"><b>"));
        assert!(!valid_udid("00008110-001A2B3C-D5E801E0"));
        assert!(!valid_udid(""));
    }
}
