# Kissenpost: Hier anfangen

Diese Seite sagt dir, in welcher Reihenfolge du vorgehst. Die Details stehen in zwei Anleitungen:
- Server: [`deploy/SERVER_EINRICHTEN.md`](deploy/SERVER_EINRICHTEN.md)
- Apps: [`docs/APPS_BAUEN.md`](docs/APPS_BAUEN.md)

## Was du gerade in der Hand hast

| Teil | Zustand |
|---|---|
| Server (Relay) | **Fertig für den Betrieb.** Gebaut, gegen eine echte Datenbank getestet, Einrichtung mit einem Skript. |
| Rust-Kern | Gebaut und getestet. Noch nicht mit der App verbunden (Phase 0 Rest). |
| App für Android und iPhone | **Grundstock**: Einrichtung, Farbschemas, Textgrößen, Heute-Seite mit Status, Energie und Notruf-Knopf. Alles nur lokal auf dem Gerät. Noch **keine Verbindung zum Server**, kein Versand von Notrufen, keine Verschlüsselung zwischen Geräten. Das kommt in den Phasen 2 bis 5 (`docs/ROADMAP.md`). |
| Bauen der Apps | Eingerichtet: GitHub baut APK, AAB und iPhone-Datei in der Cloud, ohne Mac. |

Wichtig: Die App ist in diesem Zustand zum **Ausprobieren und Testen der Bau-Kette** gedacht, nicht für echte Notfälle.

## Reihenfolge

### 1. Code zu GitHub (15 Minuten)
`docs/APPS_BAUEN.md`, Abschnitt **D1**: privates Repo anlegen, Code hochladen, Variable `APP_ORG` setzen.
Danach prüft GitHub automatisch Kern, Server und App (Reiter **Actions**, „CI“). **Der erste grüne CI-Lauf ist die Bestätigung, dass auch die App fehlerfrei kompiliert.** Ist „app“ rot: Fehlermeldung kopieren und Claude Code geben.

### 2. Erste App-Builds (30 Minuten, davon 20 warten)
Abschnitt **D2**: Workflow „Apps bauen“ starten. Die APK kannst du sofort auf ein Android-Handy spielen.

### 3. Server aufsetzen (etwa 45 Minuten)
`deploy/SERVER_EINRICHTEN.md`, Schritte 1 bis 5 und 7 von Hand (Server bestellen, Domain, absichern, Code hochladen), dann:
```bash
cd ~/kissenpost/deploy
./einrichten.sh
```
Am Ende muss `check.sh` überall `OK` zeigen. Die Adresse `https://relay.DEINEDOMAIN.de` brauchst du später in der App.

### 4. Signatur-Schlüssel und Stores (je 1 bis 2 Stunden, plus Wartezeit bei Google und Apple)
- Android: Abschnitt **D3** (Schlüssel), dann **A5** (Play Console, interner Test)
- iPhone: Abschnitt **D4** (Apple-Schlüssel, TestFlight)

Entwicklerkonten bei Google und Apple brauchen einige Tage für die Identitätsprüfung. Am besten gleich beantragen.

### 5. App ausbauen (mehrere Wochen)
Mit Claude Code im Repo, Phase für Phase nach `docs/ROADMAP.md`. Die Prompts stehen dort. Sobald Phase 4 steht (Verbindung zum Server), folgt Schritt 11 der Server-Anleitung (Push für iPhone und Android).

### 6. Vor echter Nutzung mit Gesundheitsdaten (Pflicht)
- Wortliste `core/assets/wordlist_de.txt` einmal von einem Menschen gegenlesen
- Externer Sicherheitstest von Server und Apps, Krypto-Review (`docs/SECURITY_REVIEW.md`, Testplan)
- Rechtliche Punkte in `docs/REGULATORY.md` (Datenschutzerklärung, Datenschutz-Folgenabschätzung, Medizinprodukt-Einschätzung)

## Wenn etwas nicht klappt
- Server: Tabelle am Ende von `deploy/SERVER_EINRICHTEN.md`
- GitHub-Builds: auf den roten Schritt klicken, die letzten Zeilen lesen, mit Claude Code beheben
- Stand aller Sicherheitsbefunde: `docs/SECURITY_REVIEW.md`
