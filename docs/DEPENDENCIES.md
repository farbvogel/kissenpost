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
**Rust-Kern:** `openmls`, `openmls_rust_crypto`, `automerge`, `rusqlite` (Feature `bundled-sqlcipher-vendored-openssl`), `argon2`, `chacha20poly1305`, `hkdf`, `hmac`, `sha2`, `rand`, `ed25519-dalek`, `vsss-rs` (Shamir), `zeroize`, `thiserror`, `serde`.
**Server:** `axum`, `tokio`, `sqlx` (Postgres), `serde`, `serde_json`, `uuid`, `time`, `base64`, `rand`, `sha2`, `ed25519-dalek`, `jsonwebtoken` (Anmeldung bei APNs und FCM), `reqwest` (nur für APNs/FCM/ntfy-Aufrufe), `tracing`, `tracing-subscriber` (ohne personenbezogene Daten). Rate-Limits sind im Server selbst umgesetzt. Nur für die Integrationstests (`server/tests/`, nicht im ausgelieferten Server): `tokio-tungstenite`, `futures-util`.
**Flutter:** `flutter_rust_bridge`, `go_router`, `riverpod`, `flutter_local_notifications`, `local_auth`, `wakelock_plus`, `flutter_tts` (nur Gerätestimmen), `qr_flutter` (QR-Code anzeigen), `pdf`, `printing`, `file_picker` (Bilder und Dokumente über die Auswahl des Systems, ohne Kamera- oder Galerie-Berechtigung), `share_plus` (nur auf Nutzeraktion), `health` (Gerät-API), `permission_handler`, `home_widget`, `window_manager`, `tray_manager`, `firebase_messaging` **nur** als Push-Transport (ohne Analytics, Crashlytics, Installations-Telemetrie so weit abschaltbar).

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
