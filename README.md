# Kissenpost

Pflegekreis bei ME/CFS und POTS. Ende-zu-Ende verschlüsselt, lokal zuerst.
Dieses Repo ist der **Code-Grundstock**: lauffähige Struktur, aber noch keine fertige App.

## Inhalt
- `docs/` Entwickler-Paket: Screens, Regeln, Sicherheit, Datenmodell, API, Plattformen, Fahrplan. Prototyp unter `docs/design/Kissenpost.dc.html` (im Browser öffnen).
- `app/` Flutter-App für iOS und Android: Einrichtung, Heute (Status, Energie, Notruf, Bitten), Chat, Kreis (Einladen, Entfernen), Einstellungen. Ohne fremde Pakete.
- `app/native/kissenpost_core/` Bindung an den Rust-Kern, Android Keystore, iOS-Schlüsselbund, Push.
- `core/` Rust-Kern: Geräte-Identität, verschlüsselter Speicher, MLS-Gruppe (OpenMLS), Einladung, Abgleich (`engine.rs`), gemeinsame Daten (`doc.rs`), C-Schnittstelle (`ffi.rs`). Dazu Einladungscodes, Wiederherstellungswörter, Export, Sicherheitsnummern.
- `server/` Relay in Rust (axum, PostgreSQL): Geräte, Anmeldung per Geräteschlüssel, Mitglieder mit Admin-Rechten und Ablauf, KeyPackages, Einladungen (einmalig, Rate-Limit, einheitliche Fehlerantwort), Gruppen-Nachrichten mit Epoch-Prüfung, Blobs, Backups, Push über APNs und FCM ohne Inhalt, Echtzeit per WebSocket, stündliches Aufräumen. Speichert nur Chiffretext.
- `deploy/` Docker Compose mit PostgreSQL und Caddy (TLS, HSTS, keine Zugriffslogs), `check.sh`, `backup.sh`. **Anleitung: `deploy/SERVER_EINRICHTEN.md`.**
- `app/tool/setup_platforms.dart` legt die Plattform-Ordner an und trägt Berechtigungen und Signatur ein. **Anleitung: `docs/APPS_BAUEN.md`.**
- `.github/workflows/ci.yml` Prüft alles bei jedem Push. `tool/pin.sh` schreibt Versionen fest (Lockfiles, Image-Digests, Action-Commits), Dependabot hält sie aktuell.
- `CLAUDE.md` Regeln für Claude Code.
- `ANLEITUNG.md` **Hier anfangen:** Reihenfolge für Server und Apps.

## Loslegen
```bash
# Cargo.lock liegen bei. Einmal auf einem Rechner mit Docker: auch die Image-Digests festschreiben, dann einchecken
./tool/pin.sh

# Kern
cd core && cargo test

# Server lokal (braucht Docker)
cd deploy && cp env.example .env   # Werte eintragen
docker compose up --build

# App: Plattform-Ordner einmalig erzeugen, dann starten
cd app
dart run tool/setup_platforms.dart --org de.DEINNAME
flutter test
flutter run
```

## Stand und nächste Schritte
Stand 07.12.2026. **Anfangen mit `ANLEITUNG.md`.**
- **Kern-Version läuft:** Kreis, Einladung mit Sicherheitsnummer, MLS-Verschlüsselung mit Schlüsselwechsel, Status, Bitten, Notruf, Chat, Push. Details und bewusste Abweichungen vom Konzept: `docs/SECURITY_REVIEW.md`, achte Runde.
- **Geprüft bei jedem Push (`.github/workflows/ci.yml`):** Kern (27 Tests), Kern gegen echten Relay (`core/tests/e2e.rs`, mit Angriffsfällen), Relay gegen echtes PostgreSQL, App (Oberflächen-Tests und ein Durchlauf über Dart, Rust-Bibliothek und Relay), `cargo audit`, Docker-Image.
- **Apps bauen:** `.github/workflows/apps.yml` baut APK, AAB und IPA und eine Installationsseite für den eigenen Server. `.github/workflows/geraetetest.yml` startet die App im Android-Emulator und iPhone-Simulator.
- **Aufbau der App:** Die gesamte Logik (Verschlüsselung, Protokoll, Daten) liegt in `core/src/engine.rs` und kommt ohne Netzwerk aus: Sie sagt der App, welche Anfrage an den Relay geht (`poll`), und bekommt die Antwort zurück (`complete`). Die App (`app/lib/`) zeigt nur an und überträgt. Verbindung über `app/native/kissenpost_core` (dart:ffi, Schlüsselspeicher, Push).
- Image-Digests sind noch nicht festgeschrieben: einmal `./tool/pin.sh` auf einem Rechner mit Docker ausführen.

Offen laut `docs/ROADMAP.md`:
1. Phase 2 Rest: Wochenplan mit Zeitblöcken, Übergabe, Fristen, Ordner (Dokumente), Sprachnachrichten und Bilder (Blobs), Bitten mit Ablaufzeit und direktem Empfänger, Besuchsregeln als eigene Ansicht. Fertig sind Termine, Aufgaben, Einkauf, Medikamente, Wiki, Notizen, Tagebuch, Arztbericht, Ruhe-Bildschirm (`app/lib/features/daily/`, eine Liste ist eine `ListSpec` in `daily_page.dart`).
2. Phase 3 Rest: Wiederherstellung (12 Wörter, Backup auf dem Relay), eigene Gruppen je Bereich (Tagebuch teilen, temporäre Gäste, Medikamente nur für Vertraute), mehrere Geräte je Person, Entsperren per Biometrie. Fertig: PIN-Sperre (`lock_*` im Kern), Mitverwaltung (`grant_admin`).
3. Phase 5: Widgets, Sprachbefehle, kritische Warnungen (Antrag bei Apple), Swift Package Manager für das eigene Plugin (Flutter kündigt CocoaPods ab).
4. Phase 6: Pen-Test, Krypto-Review, rechtliche Punkte (`docs/REGULATORY.md`).
5. Aufräumen: Texte aus dem Code nach `lib/l10n/app_de.arb` (Regel aus `CLAUDE.md`, bisher nicht umgesetzt), Material-Import auf `package:material_ui` umstellen.
