# Kissenpost: Hier anfangen

Diese Seite sagt dir, was fertig ist und was du noch tun musst. Die Details stehen in zwei Anleitungen:
- Server: [`deploy/SERVER_EINRICHTEN.md`](deploy/SERVER_EINRICHTEN.md)
- Apps: [`docs/APPS_BAUEN.md`](docs/APPS_BAUEN.md)

## Was die App jetzt kann (Kern-Version)

| Funktion | Stand |
|---|---|
| Kreis anlegen, Einladen mit Code, Bestätigen mit Sicherheitsnummer | fertig |
| Ende-zu-Ende-Verschlüsselung (MLS), neuer Schlüssel mindestens alle 24 Stunden und bei jedem Entfernen | fertig, gegen echten Server getestet |
| Status und Energie, Bitten mit „Übernehme ich“, Notruf mit „Ich komme“, Chat | fertig |
| Mitglied entfernen, Kreis verlassen, Gerät zurücksetzen | fertig |
| Push bei geschlossener App (iPhone und Android) | eingebaut, braucht Schlüssel von Apple bzw. Firebase (siehe unten) |
| Daten auf dem Gerät verschlüsselt, Schlüssel im Schlüsselspeicher des Handys | fertig |
| Alltag: Termine, Aufgaben, Einkauf, Medikamente (mit „Genommen“ für heute), Wiki, Notizen | fertig, alle im Kreis sehen sie |
| Tagebuch, private Notizen, Arztbericht (als Text zum Kopieren) | fertig, nur auf dem eigenen Gerät |
| Ruhe-Bildschirm | fertig |
| App-Sperre mit PIN, Notruf vom Sperrbildschirm mit 5 Sekunden Countdown | fertig |
| Mitverwaltung: eine Vertrauensperson kann den Kreis mitverwalten und dich nach Handyverlust zurückholen | fertig |
| Entsperren mit Face ID oder Fingerabdruck, Wiederherstellung mit 12 Wörtern, mehrere Geräte pro Person | noch offen |
| Getrennte Bereiche (z. B. Medikamente nur für Vertraute), temporäre Gäste, Bitten mit Ablaufzeit | noch offen |
| Sprachnachrichten, Fotos, Dokumente | noch offen |
| Widgets, Sprachbefehle, Notruf trotz Stummschaltung auf dem iPhone | noch offen (das letzte muss Apple genehmigen) |

**Zum Notruf, bitte lesen:** Er erreicht die anderen nur, wenn der Server läuft, Push eingerichtet ist und die Empfänger Mitteilungen erlaubt haben. Auf Android klingelt er über den Wecker-Kanal auch bei lautlosem Handy, auf dem iPhone bisher nur als „zeitkritische“ Mitteilung. Probiert ihn gemeinsam aus, bevor sich jemand darauf verlässt. Er ersetzt nie den Notruf 112.

**Handy der gepflegten Person verloren oder kaputt:** Hat vorher eine Vertrauensperson die Mitverwaltung bekommen (**Kreis**, Symbol neben dem Namen), lädt sie das neue Handy ein und entfernt das alte. Ohne Mitverwaltung ist der Kreis nicht wiederherstellbar, dann legt ihr einen neuen an. Tagebuch und private Notizen liegen nur auf dem jeweiligen Gerät und gehen mit ihm verloren.

## Deine Schritte

### 1. Server aufsetzen (etwa 45 Minuten)
`deploy/SERVER_EINRICHTEN.md`, Schritte 1 bis 5 und 7 von Hand, dann auf dem Server:
```bash
cd ~/kissenpost/deploy
./einrichten.sh
```
Am Ende muss `check.sh` überall `OK` zeigen.

### 2. Einstellungen im GitHub-Repo (**Settings**, **Secrets and variables**, **Actions**)
| Art | Name | Wert | Wofür |
|---|---|---|---|
| Variable | `APP_ORG` | z. B. `de.deinname` | App-Kennung (ist gesetzt) |
| Variable | `RELAY_URL` | `https://relay.DEINEDOMAIN.de` | Vorgabe in der App und Installationsseite |
| Secret | `APPLE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`, `ASC_KEY_P8_BASE64` | siehe `docs/APPS_BAUEN.md` D4 | iPhone-App signieren |
| Secret | `GOOGLE_SERVICES_JSON` | siehe D7 | Push auf Android |
| Secret | `ANDROID_KEYSTORE_BASE64` und drei weitere | siehe D3 | eigene Android-Signatur (empfohlen vor dem Weitergeben) |

Dazu bei Apple: App-Kennung anlegen und die iPhones eintragen (D4, Punkte 1 und 6).

### 3. Push auf dem Server einschalten
`deploy/SERVER_EINRICHTEN.md`, Schritt 11: Push-Schlüssel von Apple (`apns.p8`) und Dienstkonto von Firebase (`fcm.json`) hochladen, `.env` ergänzen. `APNS_TOPIC` ist deine App-Kennung, z. B. `de.deinname.kissenpost`.

### 4. Bauen und verteilen
GitHub, **Actions**, **Apps bauen**, **Run workflow**. Danach das Paket `kissenpost-install-NR` auf den Server legen (D6) und den Link `https://relay.DEINEDOMAIN.de/install/` weitergeben.

### 5. Gemeinsam ausprobieren
1. Die gepflegte Person: „Ich werde gepflegt“, Kreis anlegen, unter **Kreis** einladen.
2. Pflegeperson: „Ich pflege oder helfe“, Code eingeben.
3. Beide vergleichen die Sicherheitsnummer (Telefon oder persönlich), dann **Nummer stimmt, zulassen**.
4. Notruf testen: App bei der Pflegeperson schließen, Handy sperren, Notruf 2 Sekunden halten. Es muss eine Mitteilung kommen.

## Vor echter Nutzung mit Gesundheitsdaten (Pflicht)
- Externer Sicherheitstest von Server und Apps, Krypto-Review (`docs/SECURITY_REVIEW.md`, Testplan)
- Rechtliche Punkte in `docs/REGULATORY.md` (Datenschutzerklärung, Datenschutz-Folgenabschätzung, Medizinprodukt-Einschätzung)
- Wortliste `core/assets/wordlist_de.txt` gegenlesen (für die spätere Wiederherstellung)

## Wenn etwas nicht klappt
- Server: Tabelle am Ende von `deploy/SERVER_EINRICHTEN.md`
- GitHub-Builds: auf den roten Schritt klicken, die letzten Zeilen lesen
- Stand aller Sicherheitsbefunde: `docs/SECURITY_REVIEW.md`
