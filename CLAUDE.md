# Kissenpost – Regeln für dieses Repo

- Doku in `docs/` (Handoff-Paket). Bei Unklarheit gilt: `docs/design/Kissenpost.dc.html` (Verhalten, Texte) > `docs/README.md` > Rest.
- Sprache UI: Deutsch, Du, warm, knapp. **Keine „·“ und keine „–“ in UI-Texten.** Alle Texte über `lib/l10n/app_de.arb`.
- Barrierefreiheit ist Pflicht: Semantics-Labels, Tippflächen ≥ 48 dp, Textstufe 200 % ohne Abschneiden, Farbe nie allein (immer Symbol + Text).
- Animationen: pro Rolle (gepflegt Standard aus, Pflegende Standard an) und `MediaQuery.disableAnimations` respektieren.
- Sicherheit: Niemals Klartext-Inhalte loggen, an den Server senden oder in Crash-Reports aufnehmen. Keine Analytics-SDKs. Krypto nur über `core` (OpenMLS, libsodium/RustCrypto), keine Eigenbauten.
- **Keine fremden SDKs oder Dienste.** Nur Pakete aus `docs/DEPENDENCIES.md`. Nichts zur Laufzeit von fremden Servern laden (Schriften, Modelle, Icons sind Assets). Netzwerk nur zur Relay-Domain. Neue Abhängigkeit = vorher fragen.
- Notruf-Pfade (Knopf, Widget, Siri, Tile, Sprachbefehl) nie ohne Tests ändern. Auslösen ohne Entsperren immer mit 5-s-Countdown.
- Rechte werden über Gruppenzugehörigkeit durchgesetzt, nie nur in der UI.
- Vor jedem Commit: `flutter analyze`, `flutter test`, `cargo clippy --all-targets -- -D warnings`, `cargo test`, `cargo audit`.
- Server-Tests brauchen PostgreSQL: `TEST_DATABASE_URL=postgres://USER@HOST:5432/DB cargo test` in `server/` (ohne die Variable wird `tests/api.rs` übersprungen). Neue Endpunkte immer dort mit abdecken.
- Apps bauen in der Cloud: `.github/workflows/apps.yml` (Anleitung `docs/APPS_BAUEN.md`, Abschnitt D).
