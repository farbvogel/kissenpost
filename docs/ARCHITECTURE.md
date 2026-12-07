# Architektur

## Empfehlung
| Schicht | Technik | Warum |
|---|---|---|
| UI (iOS, Android, macOS, Windows) | **Flutter 3.x (Dart)** | Eine Codebasis für alle vier Plattformen, reife Desktop-Unterstützung, gute Barrierefreiheit (Semantics), eigene Themes 1:1 nachbaubar |
| Kern (Krypto, Sync, Speicher) | **Rust-Crate `kissenpost-core`** via `flutter_rust_bridge` v2 | Bewährte Bibliotheken: OpenMLS (RFC 9420), Automerge (CRDT), SQLCipher; einmal geschrieben, auf allen Plattformen identisch, gut testbar |
| Native Erweiterungen | Swift (WidgetKit, ActivityKit, App Intents, Notification Service Extension), Kotlin (Glance-Widgets, TileService, Notification Channels) | Widgets, Live-Aktivitäten, Siri, kritische Warnungen gehen nur nativ |
| Server | **Rust `kissenpost-relay`** (axum, tokio, sqlx/PostgreSQL) | Inhaltsblind, klein, schnell; teilt Typen mit dem Kern |
| Betrieb | Hetzner Cloud (Falkenstein/Nürnberg), Docker Compose, Caddy (TLS), PostgreSQL 16, restic-Backups (verschlüsselt) | Deutschland, günstig, volle Kontrolle |

Alternative ohne Rust: Dart-only mit `cryptography`/`pointycastle` und eigener Gruppenkrypto. **Nicht empfohlen** – eigene Gruppenkrypto ist das größte Sicherheitsrisiko.

## Monorepo
```
kissenpost/
  CLAUDE.md
  app/                            Flutter-App
    lib/
      app/                     Router (go_router), Theme, Startlogik
      design/                  Tokens, Themes, Typo, Icons, Basis-Widgets (RpButton, RpSwitch, RpChip, RpAvatar, RpCard, AckOverlay)
      features/
        onboarding/ today/ planner/ tasks/ shopping/ chat/ wiki/ notes/
        meds/ folder/ diary/ report/ settings/ emergency/ rest_screen/
      core/                    Bridge zu kissenpost-core, Repositories, Outbox, Notifications, Wakelock, Speech
      l10n/app_de.arb
    ios/  android/  macos/  windows/
  core/                        Rust: kissenpost-core
    src/{mls.rs, crdt.rs, store.rs, invite.rs, recovery.rs, export.rs, sync.rs, api.rs}
  server/                      Rust: kissenpost-relay
    src/{main.rs, routes/, push/, db/}  migrations/
  native/
    ios/KissenpostWidgets/  ios/NotificationService/  ios/LiveActivity/
    android/widgets/
  deploy/                      docker-compose.yml, Caddyfile, backup/
  docs/                        dieses Paket
```

## Datenfluss (lokal zuerst)
1. UI ruft `core.apply(change)` → Automerge-Dokument lokal ändern → in SQLCipher speichern → UI aktualisiert sofort.
2. Änderung wird als MLS-Application-Message der passenden Gruppe verschlüsselt und in die **Outbox** gelegt.
3. Sync-Dienst sendet Outbox per WebSocket (Fallback HTTPS) an den Relay. Priorität: `urgent` (Notruf) vor allem anderen.
4. Relay speichert Ciphertext pro Gruppe mit fortlaufender Sequenznummer und löst Push an alle anderen Geräte der Gruppe aus (**ohne Inhalt**).
5. Empfangende Geräte holen ab `lastSeq`, entschlüsseln, mergen in ihr Automerge-Dokument. Konflikte löst der CRDT automatisch; für „wer übernimmt“ gilt: erster Commit nach Sequenznummer gewinnt, die zweite Person sieht „Tom übernimmt schon“.
6. Snapshots: Tritt ein neues Gerät bei, komprimiert ein vorhandenes Gerät die Dokumente und schickt einen verschlüsselten Snapshot, damit das neue Gerät nicht die ganze Historie braucht.
7. Dateien (Bilder, Sprachnachrichten, Dokumente) liegen nur auf den Endgeräten. Der Relay reicht sie verschlüsselt durch und löscht sie, sobald alle Geräte der Gruppe den Empfang bestätigt haben (`POST /v1/blobs/{id}/ack`), spätestens nach 30 Tagen.

## Gruppen (Rechte = Kryptografie)
- `circle:{id}:core` – gepflegte Person + Pflegende mit Stufe `alles`/`standard`. Status, Bitten, Aufgaben, Einkauf, Planer, Wiki (mit Notfallplan), Gruppenchat.
- `circle:{id}:full` – gepflegte Person + Pflegende mit Stufe `alles`. Medikamente, Ordner (Dokumente, Fristen, Arztfragen). Stufe `standard` sieht beides nicht, wie im Prototyp.
- `circle:{id}:diary` – gepflegte Person + nur die Personen, denen sie das Tagebuch einzeln freigegeben hat (unabhängig von der Stufe). Tagebuch, Gesundheitsdaten. Wird die Freigabe entzogen: Remove-Commit, neuer Schlüssel.
- `circle:{id}:lite:{memberId}` – gepflegte Person + Person mit Stufe `wenig`. Gerät der gepflegten Person spiegelt Status/Bitten hinein.
- `circle:{id}:temp:{memberId}` – gepflegte Person + temporärer Gast. Nur Status (ohne Notiz), Besuchsregeln, 1:1-Chat. Wird bei Ablauf gelöscht.
- `dm:{a}:{b}` – Einzelchats.
Wer eine Gruppe nicht kennt, hat ihre Schlüssel nie besessen.

## Wichtige Flutter-Pakete
Siehe **`DEPENDENCIES.md`**: erlaubte Pakete, bewusst ausgeschlossene SDKs, Push-Dienste, Durchsetzung. Kurz: nur lokale Bibliotheken, Schriften und Sprachmodell gebündelt, Netzwerk nur zum eigenen Relay (plus Weck-Signal über APNs/FCM ohne Inhalt).

## Desktop
macOS: Menüleisten-Symbol mit Status und Notruf-Bestätigung, Mitteilungen über UNUserNotificationCenter. Windows: Tray-Symbol, Toasts, Autostart; dauerhafte WebSocket-Verbindung solange angemeldet (kein Push-Dienst nötig).

## Beobachtbarkeit
Keine Inhalte, keine Nutzer-IDs im Klartext in Logs. Server-Metriken (Prometheus): Anfragen, Latenz, Push-Zustellrate, Queue-Länge. Client-Crash-Reports nur opt-in und ohne Inhalte.
