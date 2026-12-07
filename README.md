# Kissenpost

Pflegekreis bei ME/CFS und POTS. Ende-zu-Ende verschlüsselt, lokal zuerst.
Dieses Repo ist der **Code-Grundstock**: lauffähige Struktur, aber noch keine fertige App.

## Inhalt
- `docs/` Entwickler-Paket: Screens, Regeln, Sicherheit, Datenmodell, API, Plattformen, Fahrplan. Prototyp unter `docs/design/Kissenpost.dc.html` (im Browser öffnen).
- `app/` Flutter-App für iOS, Android, macOS, Windows. Enthält: Farbschemas (aus `docs/tokens.json` generiert), Textgrößen, Logo, Einrichtung mit sofort wirkender Darstellung, Heute-Seite mit Status, Energie und Notruf (2 Sekunden halten), Tests.
- `core/` Rust-Kern: Einladungscodes, Wiederherstellungswörter (12 aus 2048, mit Prüfsumme), verschlüsselter Export (Argon2id + XChaCha20-Poly1305), Sicherheitsnummern per Commit-Reveal. Mit Tests.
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
Stand 06.12.2026 (Bau- und Testlauf mit Claude):
- `core`: baut, 19 Tests grün, `clippy -D warnings` sauber, `cargo audit` ohne Befund.
- `server`: baut (auch `--release --locked` wie im Dockerfile), `clippy` sauber, Integrationstest `server/tests/api.rs` gegen echtes PostgreSQL 16 grün (Anmeldung, Einladung mit Commit-Reveal, Mitglieder, Nachrichten, WebSocket, Blobs, KeyPackages, Backups, Ablauf, Rate-Limits). `ed25519-dalek` auf 3 angehoben (RUSTSEC-2026-0620).
- `Cargo.lock` für Kern und Server liegen bei. Action-Commits sind festgeschrieben. Image-Digests noch nicht: dafür einmal `./tool/pin.sh` auf einem Rechner mit Docker ausführen.
- `app`: Flutter war in der Bauumgebung nicht verfügbar. Der Code wurde von Hand gegen die Lint-Regeln geprüft. **Erster echter Lauf ist die CI** (`flutter analyze`, `flutter test`) bzw. der Workflow „Apps bauen“.
- Neu: `.github/workflows/apps.yml` baut APK, AAB und IPA in der Cloud, optional direkt zu TestFlight. `deploy/einrichten.sh` richtet den Server mit einem Befehl ein.

Offen laut `docs/ROADMAP.md`:
1. Phase 0 Rest: flutter_rust_bridge verdrahten (`core` in die App).
2. Phase 1/2: restliche Screens nach Prototyp, Texte nach `lib/l10n/app_de.arb`, Schriften als TTF einbinden.
3. Phase 3: OpenMLS-Gruppen, SQLCipher, Automerge, 24-h-Schlüsselwechsel. Die deutsche Wortliste (`core/assets/wordlist_de.txt`) liegt vor und muss vor dem Start einmal gegengelesen werden.
4. Phase 4: Outbox, Sync und Push-Empfang in der App (Server-Seite steht). Notruf-Wiederholung bis zur Bestätigung im Client.
5. Phase 5/6: Widgets, Sperrbildschirm, Siri, kritische Warnungen, Barrierefreiheits-Audit, Pen-Test, Medizinprodukt-Prüfung.
