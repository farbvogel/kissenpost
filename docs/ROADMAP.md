# Umsetzungsplan mit Claude Code

Jede Phase endet mit grünen Tests und einem lauffähigen Stand. Prompts sind Vorschläge zum Einfügen in Claude Code (im Repo-Root, `CLAUDE.md` vorhanden, `docs/` = dieses Paket).

## Phase 0 – Grundgerüst (1–2 Tage)
Prompt: *„Lege das Monorepo laut docs/ARCHITECTURE.md an: Flutter-App apps/kissenpost (iOS, Android, macOS, Windows), Rust-Crates core und server, flutter_rust_bridge v2 verdrahtet, CI (GitHub Actions) mit flutter test, cargo test, cargo clippy -D warnings, cargo audit.“*
Abnahme: App startet auf allen 4 Plattformen, ruft `core.version()` auf.

## Phase 1 – Design-System (2–4 Tage)
Prompt: *„Baue lib/design nach docs/README.md und tokens.json: 4 Themes, 4 Textstufen, Schriftwahl, Zeilenabstand, Icons (Material Symbols Rounded, FILL 0 wght 300 GRAD -25), Basis-Widgets RpButton, RpSwitch, RpChip, RpSegmented, RpCard, RpAvatar, AckOverlay, Toast. Mit Golden-Tests je Theme und Textstufe 200 %.“*
Abnahme: Golden-Tests, Kontrast-Test (alle Text/Hintergrund-Paare ≥ 4.5:1).

## Phase 2 – Lokale App ohne Sync (1–2 Wochen)
Alle Screens aus `design/Kissenpost.dc.html` mit lokalen Daten (Automerge im Kern, SQLCipher). Reihenfolge: Einrichtung → Heute (3 Rollen) → Bitten → Notruf/Crash → Planer → Aufgaben → Einkauf → Medikamente → Chat (lokal) → Wiki → Notizen → Tagebuch → Arztbericht (pdf) → Ordner → Einstellungen → Ruhe-Bildschirm.
Prompt-Muster: *„Implementiere features/<x> exakt nach design/Kissenpost.dc.html (Abschnitt on.<x>) und README.md. Texte in app_de.arb. Widget-Tests für alle Zustände.“*

## Phase 3 – Krypto-Kern (1–2 Wochen)
Prompt: *„Implementiere in core: Geräte-Identität, SQLCipher-Speicher mit Plattform-Schlüssel, OpenMLS-Gruppen (core/diary/lite/temp/dm), Einladungen nach SECURITY.md, Sicherheitsnummern, 24-h-Rotation, Sperrliste, Wiederherstellung (Wortliste 2048, BIP-39-Prüfsumme, Shamir), .kissenpost-Export (Argon2id + XChaCha20-Poly1305). Property-Tests und Test-Vektoren.“*
Abnahme: Entfernte/abgelaufene Mitglieder können nach Rotation nichts entschlüsseln (Test). Benutzte Einladung → `invite_invalid`.

## Phase 4 – Relay & Sync (1–2 Wochen)
Prompt: *„Baue server nach API.md (axum, sqlx, Postgres, Migrations), WebSocket-Stream, APNs/FCM-Push ohne Inhalt, Rate-Limits, Docker-Compose + Caddy in deploy/. Client: Outbox mit Prioritäten, Offline-Badge, Wiederholung, Snapshot.“*
Abnahme: Zwei Simulatoren + ein Desktop: Änderungen < 2 s synchron; offline 50 Änderungen → verbinden → keine Verluste; gleichzeitiges „Übernehme ich“ → genau eine Person gewinnt.

## Phase 5 – Plattform-Integrationen (2–3 Wochen)
Widgets, Live Activity, Siri/App Intents, Android-Mitteilung mit Aktionen + Tile, kritische Warnungen, Wakelock, Spracherkennung on-device, Vorlesen, HealthKit/Health Connect, Desktop-Tray/Menüleiste. Siehe `PLATFORMS.md`.

## Phase 6 – Härtung & Start
Siehe `SECURITY_REVIEW.md` (Testplan) und `REGULATORY.md` (Zweckbestimmung, rote Linien).
Barrierefreiheits-Audit (VoiceOver, TalkBack, NVDA, 200 % Text), Pen-Test, Krypto-Review, DSFA, Datenschutzerklärung, MDR-Einschätzung, Store-Einreichungen, Beta über TestFlight / Play Internal / MSIX-Sideload.

## Testplan (Auszug)
- Notruf: Halten 1.9 s → kein Alarm; 2.0 s → Alarm; Countdown abbrechen → kein Alarm; Pflegende stumm → trotzdem laut.
- Bitten: Ablauf 30 Min → verschwindet; direkte Bitte nur beim Empfänger.
- Temporär: sieht nie Notiz/Tagebuch/andere Mitglieder (Test auf Kryptoebene: Gast-Gerät hat keine Schlüssel der core-Gruppe); Ablauf → Daten gelöscht, 410 vom Server.
- Einstellungen: Einrichtung neu starten löscht nichts.
- Barrierefreiheit: jede Seite mit Textstufe *Maximal* ohne horizontales Scrollen.
