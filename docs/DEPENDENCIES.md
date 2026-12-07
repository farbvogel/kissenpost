# Abhängigkeiten & Datenflüsse

**Grundsatz:** Kissenpost spricht nur mit dem eigenen Relay-Server. Keine fremden SDKs, die Daten senden. Keine Analyse-, Werbe- oder Crash-Dienste. Keine Inhalte zur Laufzeit von fremden Servern laden: Schriften, Icons, Sprachmodelle und Wortlisten werden mit der App ausgeliefert.

## Unvermeidbar: Push-Dienste der Betriebssysteme
Ein Handy im Ruhezustand lässt sich nur über den Dienst des Herstellers wecken.
| Dienst | Wofür | Was er sieht |
|---|---|---|
| Apple Push (APNs) | iPhone, iPad, Mac wecken | Gerätetoken, Zeitpunkt, zufällige Gruppen-ID + Sequenznummer. **Kein Inhalt, keine Namen.** |
| Google FCM | Android wecken | wie oben, nur `data`-Nachrichten |

- Inhalte holt das Gerät danach verschlüsselt vom eigenen Relay.
- Android-Alternative ohne Google: **UnifiedPush** mit eigenem ntfy-Server (in `deploy/` mitbetreiben). Als Einstellung anbieten. Für zuverlässige Notrufe auf Geräten mit aggressivem Energiesparen bleibt FCM die sichere Wahl.
- Windows und macOS-Desktop: kein Push-Dienst, dauerhafte Verbindung zum eigenen Relay.
- Server-Zertifikat: Let's Encrypt (nur das Zertifikat, keine Nutzerdaten) oder eigenes Zertifikat.

## Erlaubte Pakete (alle lokal, keine eigenen Netzwerkzugriffe)
**Rust-Kern:** `openmls`, `openmls_rust_crypto`, `openmls_basic_credential`, `openmls_traits`, `openmls_memory_storage` (MLS nach RFC 9420, eine Familie), `tls_codec` (deren Serialisierung), `argon2`, `chacha20poly1305`, `hkdf`, `hmac`, `sha2`, `rand`, `ed25519-dalek`, `zeroize`, `thiserror`, `serde`, `serde_json`, `base64`. Nur für Tests: `ureq`. Geplant für spätere Phasen: `automerge`, `rusqlite` (SQLCipher), `vsss-rs` (Shamir). Bewusst ignorierte Meldungen von `cargo audit` stehen mit Begründung in `core/.cargo/audit.toml`.
**Server:** `axum`, `tokio`, `sqlx` (Postgres), `serde`, `serde_json`, `uuid`, `time`, `base64`, `rand`, `sha2`, `ed25519-dalek`, `jsonwebtoken` (Anmeldung bei APNs und FCM), `reqwest` (nur für APNs/FCM/ntfy-Aufrufe), `tracing`, `tracing-subscriber` (ohne personenbezogene Daten). Rate-Limits sind im Server selbst umgesetzt. Nur für die Integrationstests (`server/tests/`, nicht im ausgelieferten Server): `tokio-tungstenite`, `futures-util`.
**Flutter (Stand Kern-Version):** keine fremden Pakete. Die App nutzt nur das Flutter-SDK und das eigene Paket `app/native/kissenpost_core` (Bindung an den Rust-Kern über `dart:ffi`, Android Keystore, iOS-Schlüsselbund, Push-Anmeldung). Netzwerk über `dart:io`, ausschließlich zur Adresse des eigenen Relays.
**Android nativ:** `com.google.firebase:firebase-messaging` **nur** als Push-Transport. Analyse und automatische Datensammlung sind im Manifest abgeschaltet, das Gradle-Plugin von Google wird nicht verwendet. Ohne Firebase-Konfiguration bleibt der Dienst aus.
**Geplant für spätere Phasen (bei Bedarf, jeweils vorher prüfen):** `local_auth`, `wakelock_plus`, `flutter_tts` (nur Gerätestimmen), `qr_flutter`, `pdf`, `printing`, `file_picker`, `share_plus`, `health`, `home_widget`, `window_manager`, `tray_manager`.

## Bewusst NICHT verwenden
| Nicht | Warum | Stattdessen |
|---|---|---|
| `google_fonts` | lädt Schriften zur Laufzeit von Google | Schriften als Assets (`fonts/`) |
| `speech_to_text` / Android-SpeechRecognizer / Browser-Spracherkennung | kann Audio an Google/Apple-Server senden | **whisper.cpp** oder **Vosk** mit gebündeltem deutschem Modell, komplett offline. iOS alternativ `SFSpeechRecognizer` mit `requiresOnDeviceRecognition = true` |
| `mobile_scanner`, `flutter_zxing`, `camera`, `image_picker` mit Kamera | brauchen die Kamera-Berechtigung, teils Modell-Download über Play-Dienste | QR-Codes scannt die Kamera-App des Handys (Link `kissenpost://invite`), Bilder kommen über `file_picker` |
| Firebase Analytics, Crashlytics, Sentry, Google Maps, Facebook SDK, Werbe-SDKs | Telemetrie | nichts; optionaler eigener Crash-Upload ohne Inhalte an das eigene Relay |
| Cloud-TTS | Text verlässt das Gerät | `flutter_tts` mit lokalen Stimmen, sonst Hinweis |

## Durchsetzung
- `cargo audit` in CI für Kern und Server, Versionen festgeschrieben (`tool/pin.sh`, `--locked`). **Noch offen:** cargo-deny (nur crates.io, Lizenz-Allowlist, Bann-Liste) mit eigener `deny.toml`.
- **Dart:** Versionen fest (`pubspec.lock` eingecheckt), keine Git-Abhängigkeiten, neue Pakete nur nach Review gegen diese Liste.
- **SBOM** (CycloneDX) für jede Version.
- **Netzwerk-Allowlist im App-Code:** iOS App Transport Security + `NSPinnedDomains`, Android `network_security_config.xml` (nur Relay-Domain, kein Klartext), Zertifikat-Pinning (SPKI, 2 Reserve-Pins).
- **CI-Prüfung:** gebaute Apps nach fremden Domains durchsuchen (`strings` + Allowlist), Build bricht bei Fund ab.
- **Entwicklungswerkzeuge:** `flutter --disable-analytics`, `dart --disable-analytics`.

## Prototyp
Der HTML-Prototyp lädt nichts mehr von fremden Servern: Schriften und Icons liegen in `fonts/` (Atkinson Hyperlegible Next, Lexend, OpenDyslexic, Material Symbols Rounded, alle unter offenen Lizenzen). Echte Spracherkennung ist im Prototyp abgeschaltet (Browser senden Audio an Cloud-Dienste), Vorlesen nutzt nur lokale Gerätestimmen.
