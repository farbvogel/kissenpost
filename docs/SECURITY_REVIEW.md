# Sicherheitstest: Bericht (Stand 06.12.2026)

## Umfang und Grenzen
Geprüft wurden der klickbare Prototyp (`design/Kissenpost.dc.html`) und das Sicherheitskonzept (`SECURITY.md`, `API.md`).
**Kein Penetrationstest eines Produktivsystems:** Server und native Apps existieren noch nicht. Dafür steht unten ein Testplan, der vor dem Start mit dem echten Build durchgeführt werden muss, idealerweise von einem externen Prüfer.

Methoden: manuelles Code-Review der gesamten Logik, statische Prüfungen (Syntax, Template-Struktur, verbotene Funktionen wie `innerHTML`/`eval`, unsichere Zufallszahlen), automatisierte Ablauftests im Browser (45 Prüfungen), Bedrohungsmodell-Abgleich.

## Ergebnis der Ablauftests (alle bestanden)
Ein-Tipp- und Auswahl-Bitten, Notruf nach 2 s Halten, Live-Bestätigung, Entwarnung, Sprachnachrichten-Sperre bei „Nur Text“, Übernehmen mit Bestätigungs-Animation, Zugang entziehen mit Rückfrage, Neu-Einladung, Code finden, Sicherheitsnummer gleich auf beiden Geräten, Beitritt erst nach Bestätigung, benutzter Code abgelehnt, Sperre nach 5 Fehlversuchen (auch für gültige Codes), temporärer Gast sieht weder Gruppenchat noch Planer/Aufgaben, App-Sperre nach Neustart, Daten nach Neustart erhalten (verschlüsselt), Planer-Validierung, überlappende Zeitblöcke werden korrekt geteilt. Zusätzlich: alle 18 Seiten bei Textgröße „Maximal“ ohne horizontales Scrollen, Kontrast in allen 4 Farbschemas mindestens 5,3 : 1.

## Befunde
| # | Schwere | Befund | Status |
|---|---|---|---|
| 1 | Hoch | Daten lagen unverschlüsselt im Browser-Speicher | Behoben: AES-256-GCM, Schlüssel nicht exportierbar in IndexedDB |
| 2 | Hoch | Einladungscode allein reichte für den Beitritt | Behoben: Beitrittsanfrage, gepflegte Person vergleicht Sicherheitsnummer und bestätigt |
| 3 | Hoch | Speichern brach wegen Fehler ab, Daten gingen verloren | Behoben |
| 4 | Mittel | Wiederherstellungswörter und Einladungscodes mit unsicherem Zufall (`Math.random`) | Behoben: `crypto.getRandomValues` mit Rejection Sampling, keine Verzerrung |
| 5 | Mittel | Passwort-Vorschlag hatte nur etwa 16 Bit Zufall, wurde aber als „Stark“ angezeigt | Behoben: 5 Wörter plus Zahl (Prototyp etwa 46 Bit, mit 2.048er-Liste etwa 62 Bit) |
| 6 | Mittel | Einladungscodes mehrfach nutzbar, Ablauf nicht geprüft | Behoben: einmalig, 24 h gültig, danach einheitliche Fehlermeldung |
| 7 | Mittel | Kein Schutz gegen Durchprobieren von Codes | Behoben im Prototyp: 5 Versuche, dann 15 Min Sperre. Echt: serverseitig (siehe API.md) |
| 8 | Mittel | „Zugang entziehen“ wirkte bei regulären Mitgliedern nicht | Behoben: entfernt wirklich, neuer Kreisschlüssel, Farbe frei, Liste „Entfernt“, Rückkehr nur mit neuer Einladung, entfernte Person sieht „Zugang beendet“ |
| 9 | Mittel | App-Sperre ließ sich durch Neuladen umgehen | Behoben: Sperre greift beim Start (Modus „Beim Öffnen“). Neu: drei Stufen je Rolle, siehe README |
| 10 | Niedrig | Chat-Zugriff hing nur an der Oberfläche, ein temporärer Gast konnte theoretisch einen fremden Verlauf öffnen | Behoben: Zugriff wird bei jeder Anzeige geprüft. Echt: getrennte MLS-Gruppen |
| 11 | Niedrig | Text versprach 2.048 Wörter, Prototyp nutzt 250 | Behoben: Text ehrlich, echte Liste in Phase 3 |
| 12 | Niedrig | Foto-Upload ohne Typ- und Größenprüfung | Behoben: nur Bilder bis 15 MB, wird auf 160 px verkleinert |
| 13 | Niedrig | Fehler beim Kopieren in die Zwischenablage blieb unbehandelt | Behoben |
| 14 | Info | Alte unverschlüsselte Demo-Daten (`kissenpost-proto-v1`) liegen noch im Browser | Nur Beispieldaten. Echte App: Migration löscht Altbestände |
| 15 | Info | Demo-PIN akzeptiert beliebige 4 Ziffern, Test-Codes sind mehrfach nutzbar | Gewollt für die Vorführung, in der App nicht vorhanden |

**Injektionstest (bestanden):** In Chat und Bitten wurden eingegeben: `<img src=x onerror=…>`, `"><svg onload=…>`, `<script>…</script>`, `</style><style>body{display:none}</style>`, `{{ meName }}` (Template-Platzhalter), `javascript:alert(1)`. Ergebnis: alles erscheint als normaler Text, nichts wird ausgeführt, keine Elemente entstehen, Layout bleibt intakt, Platzhalter werden nicht ausgewertet. Grund: Texte werden nur als Textknoten ausgegeben. Python/SQL: Der Server bekommt nur verschlüsselte Pakete und führt nichts davon aus; Datenbankzugriffe im Server ausschließlich mit Parametern (sqlx), nie per String-Verkettung. Arztbericht-PDF: Text wird als Text gesetzt, keine Formulare oder Skripte im PDF. Regeln für den echten Build: keine HTML-Darstellung von Nutzertext (in Flutter ohnehin Text-Widgets), Links aus Nachrichten nur als reiner Text oder mit Bestätigung und nur `https:`, Content-Security-Policy auf der Website.

Positiv: Keine Ausgabe von Nutzertext als HTML (kein `innerHTML`, kein `eval`), keine externen Anfragen (Schriften lokal), Notruf ohne Entsperren immer mit 5-s-Countdown, sensible Seiten für temporäre Gäste ausgeblendet.

## Testplan für den echten Build (vor dem Start Pflicht)
**Server** (OWASP ASVS Stufe 2, für Auth/Krypto Stufe 3)
- Anmeldung per Geräteschlüssel: Replay, abgelaufene Tokens, fremde Geräte-ID.
- Einladungen: Durchprobieren (Rate-Limits), gleichzeitiges Einlösen, Einlösen nach Rückzug, einheitliche Antworten (keine Hinweise, ob ein Code existiert).
- Gruppen: Commit mit falscher Epoch, Nachrichten an Gruppen ohne Mitgliedschaft, Zugriff nach Ablauf (`410`), Blob-Zugriff ohne Gruppe.
- Metadaten: Was sieht der Server? Logs ohne IP und ohne Inhalte, Push-Payload nur IDs.
- Last und Missbrauch: Flut an Nachrichten, große Blobs, WebSocket-Verbindungen.
- Infrastruktur: TLS-Konfiguration, Header, offene Ports, SSH nur per Schlüssel und WireGuard, Backups verschlüsselt und Wiederherstellung getestet.

**Apps** (OWASP MASVS Stufe 2 plus Resilienz)
- Speicher: SQLCipher-Datei ohne Schlüssel unlesbar, Schlüssel nur im Hardware-Speicher, keine Daten in Logs, Backups des Betriebssystems ausgeschlossen.
- Sperrbildschirm und Widgets zeigen keine sensiblen Inhalte, App-Switcher-Vorschau abgedeckt.
- Mitteilungen: Inhalt erst auf dem Gerät entschlüsselt, „Inhalte verbergen“ greift.
- Entfernen und Ablauf: Gerät des Gastes löscht Daten, auch wenn es zum Ablaufzeitpunkt offline war.
- Wiederherstellung: falsche Wörter, Prüfsumme, Shamir mit zu wenigen Anteilen.

**Kryptografie**
- Review der OpenMLS-Einbindung durch Fachleute, Test-Vektoren, Nachweis: entfernte Mitglieder können nach dem Commit nichts mehr entschlüsseln.
- 24-h-Schlüsselwechsel auch, wenn das Gerät der gepflegten Person lange offline ist.

**Lieferkette**
- `cargo audit`, `flutter pub outdated`, Abhängigkeiten pinnen, Builds reproduzierbar, Signaturschlüssel getrennt und gesichert.

## Empfehlung
Vor der ersten echten Nutzung: externer Penetrationstest von Server und Apps plus Krypto-Review. Danach jährlich und bei größeren Änderungen. Ein Kontakt für Sicherheitsmeldungen (`security.txt`) gehört auf die Website.

## Zweite Prüfung (06.12.2026): Prototyp, Relay-Server, Kern, Betrieb
Zwei Durchgänge: erst Befunde suchen und beheben, dann alle Änderungen erneut gegenlesen. Der Rust-Code wurde hier nicht kompiliert: vor dem Einsatz muss die CI (`cargo clippy`, `cargo test`) grün sein.

### Behoben
| # | Schwere | Bereich | Befund | Lösung |
|---|---|---|---|---|
| 16 | Hoch | Prototyp | Ließ sich der Speicher nicht entschlüsseln, startete die App leer und überschrieb beim nächsten Speichern alle Daten | Kopie des Chiffrats bleibt erhalten, deutliche Meldung, Speicherfehler werden gemeldet |
| 17 | Hoch | Prototyp | Notruf ohne Netz meldete „gesendet, alle werden alarmiert“ | Ehrliche Meldung mit Hinweis auf 112, keine vorgetäuschte Bestätigung |
| 18 | Hoch | Prototyp | Rechte „Standard“ und „Eingeschränkt“ wurden nicht durchgesetzt: alle Pflegepersonen sahen Medikamente und Ordner | Seiten, Navigation und Widget prüfen jetzt die Rechte der Person |
| 19 | Mittel | Prototyp | Beitritt unter dem Namen eines Mitglieds (z. B. „Anke“) übernahm dessen Identität, Chats und Rechte | Vergebene Namen werden abgelehnt |
| 20 | Mittel | Prototyp | Modus „Nur sensible Bereiche“: nach Neuladen blieb z. B. das Tagebuch ohne Entsperren offen | Start immer auf „Heute“ |
| 21 | Mittel | Prototyp | Nach „Zugang entziehen“ blieben Tagebuch-Freigabe, Wiederherstellungs-Rolle und „geprüft“ bestehen und galten bei erneuter Einladung sofort wieder | Werden beim Entziehen entfernt |
| 22 | Mittel | Prototyp | Verschlüsselter Export enthielt die Wiederherstellungswörter (Passwort schwächer als der Schlüssel) | Nicht mehr im Export |
| 23 | Mittel | Prototyp | Temporäre Gäste konnten den Medikamentenplan ändern | Nur abhaken, nicht ändern |
| 24 | Niedrig | Prototyp | Eigene Meldung für zurückgezogene Codes verriet, dass der Code existierte (Server antwortet einheitlich) | Einheitliche Meldung, zählt als Fehlversuch |
| 25 | Niedrig | Prototyp | Sperre nach Fehlversuchen blockierte auch den QR-Scan, obwohl der Text ihn als Ausweg nennt | QR-Scan ist ausgenommen (trägt 256-bit-Geheimnis) |
| 26 | Niedrig | Prototyp | Einladungscodes nutzten ein anderes Alphabet als der Kern (L und U möglich), Sicherheitsnummer 3×4 statt 4×3 Ziffern | An `core` angeglichen |
| 27 | Niedrig | Prototyp | Sprachbefehl „Hilfe beim Aufstehen“ startete den Notruf, alte Klartext-Daten wurden nie gelöscht, Eingaben und Dokumente ohne Längen- und Größengrenze | Behoben |
| 28 | Hoch | Server | Jeder konnte die Anmeldung eines fremden Geräts stören: neue Challenge überschrieb die alte, ein falscher Verify-Versuch löschte sie | Challenge wird nicht überschrieben und erst nach gültiger Signatur verbraucht, Limit für Verify |
| 29 | Hoch | Server | Kein Limit für Nachrichten: ein Mitglied (auch temporär) konnte Platte füllen und alle mit Push fluten | Limits je Gerät, Notrufe mit eigenem Kontingent, 5 GB je Kreis |
| 30 | Mittel | Server | Jedes angemeldete Gerät konnte die KeyPackages eines anderen leerräumen (niemand kann es mehr einladen) | Letztes KeyPackage bleibt (last resort) |
| 31 | Mittel | Server | Limits je IP waren mit IPv6 wirkungslos (ein Anschluss hat Milliarden Adressen), erster statt letzter `X-Forwarded-For`-Eintrag | /64-Netz, letzter Eintrag |
| 32 | Mittel | Server | Gerät löschen oder Herabstufen konnte einen Kreis ohne Admin hinterlassen. Verwaiste Kreise und ihre Dateien wurden nie gelöscht | `409 last_admin` oder ausdrückliches Auflösen, stündliches Aufräumen |
| 33 | Mittel | Server | Anmelde-Signatur ohne Zweckbindung: ein böswilliger Server hätte sich beliebige 32 Byte signieren lassen können | Fester Vorsatz `kissenpost-auth-v1` |
| 34 | Niedrig | Server | WebSocket blieb nach Ablauf der Sitzung unbegrenzt offen, ungültige Identitätsschlüssel wurden angenommen, doppelte Einladungs-ID ergab 500 | 12 h Höchstdauer, Prüfung bei Registrierung, 409 |
| 35 | Niedrig | Betrieb | Container ohne Härtung, Protokolle unbegrenzt, keine Größengrenze im Proxy, Sicherungen mit offener Dateimaske, CI ohne Rechtebegrenzung und ohne `cargo audit` für den Server | Behoben |

### Zuvor offen, jetzt umgesetzt (dritte und vierte Runde)
| # | Befund | Lösung |
|---|---|---|
| A | Sicherheitsnummer mit 12 Ziffern gegen böswilligen Server zu kurz | Commit-Reveal-Verfahren in `core/src/safety.rs`, drei neue Schritte unter `/v1/invites`, beschrieben in SECURITY.md. 12 Ziffern bleiben |
| B | Kurzcode offline errechenbar, `circle_salt` beim Beitretenden unbekannt | Salt entfernt. Kurzcode ist ausdrücklich nur Treffpunkt, Vergleich der Sicherheitsnummer dort Pflicht. QR-Weg mit Nachweis über das 256-bit-Geheimnis (`qr_proof`) |
| C | Jedes Mitglied konnte Dateien löschen | Nur noch hochladendes Gerät oder Admin |
| D | Versionen nicht festgeschrieben | Build und CI verlangen `Cargo.lock` (`--locked`), `tool/pin.sh` schreibt Lockfiles, Image-Digests und Action-Commits fest, Dependabot hält sie aktuell. **Noch zu tun: `tool/pin.sh` einmal ausführen und einchecken**, vorher schlägt der Build bewusst fehl |
| E | Backups nie gelöscht | Löschung nach 400 Tagen ohne Erneuerung. Die App muss ihr Backup mindestens monatlich neu hochladen |
| F | Wortliste fehlte | 2.048 Wörter in `core/assets/wordlist_de.txt`, fest eingebaut und getestet. **Noch zu tun: einmal von einem Menschen gegenlesen** |
| G | Schwache Passwörter als „Stark“ bewertet | Bekannte Muster werden abgelehnt, „Stark“ erst ab 4 Wörtern oder 14 Zeichen mit 3 Zeichenarten. In der App zusätzlich zxcvbn |
| H | „Heute“ zeigte eingeschränkten Pflegepersonen Medikamente | Karten und Neuigkeiten richten sich nach den Rechten |

Weitere Funde dieser Runden:
| # | Schwere | Bereich | Befund | Lösung |
|---|---|---|---|---|
| 36 | Hoch | App (Flutter) | Notruf-Knopf meldete „Hilfe ist alarmiert“, obwohl diese Version noch nichts sendet | Ehrlicher Hinweis, bis der Versand eingebaut ist |
| 37 | Niedrig | App (Flutter) | Code-Eingabe lehnte O, I und L ab, der Kern nimmt sie als 0 und 1 an. Rollenwechsel ohne Benachrichtigung der Oberfläche | Angeglichen |
| 38 | Niedrig | Prototyp | Meldung beim Notruf ohne Netz verwies auf 112, obwohl der Notruf an den Pflegekreis geht | Text verweist auf den Kreis |
| 39 | Niedrig | Doku | SECURITY.md und API.md wichen vom Server ab (Geheimnis 128 statt 256 bit, „20 Versuche je Einladung“, IP-Hash 24 h, Auto-Sperre 1/5/15 Min) | Angeglichen |

## Fünfte Runde (Kamera, Bilder, erneute Durchsicht)
| # | Schwere | Bereich | Befund | Lösung |
|---|---|---|---|---|
| 40 | Mittel | Server | Bilder und Dateien blieben dauerhaft auf dem Server | Nur noch Zwischenstation: Löschen nach Empfangsbestätigung aller Geräte, spätestens nach 30 Tagen. Nicht im Server-Backup |
| 41 | Niedrig | App | Kamera-Berechtigung war vorgesehen, wird aber nicht gebraucht | Entfernt. Bilder über die Fotoauswahl, QR über die Kamera-App und `kissenpost://invite` |
| 42 | Hoch | Konzept | Rechte waren nicht überall Kryptografie: Stufe „Standard“ lag mit Medikamenten und Ordner in derselben Gruppe, das Tagebuch hing an der Stufe statt an der Einzelfreigabe | Neue Gruppe `full`, Tagebuch-Gruppe nach Einzelfreigabe (ARCHITECTURE.md, DATA_MODEL.md) |
| 43 | Niedrig | Doku | DEPENDENCIES.md nannte Pakete, die der Server nicht nutzt, und verschwieg genutzte. ARCHITECTURE.md nannte `apps/kissenpost/` statt `app/` | Angeglichen |
| 44 | Hoch | Prototyp | Pflegepersonen konnten in den Einstellungen offene Einladungen sehen und zurückziehen, Entfernte neu einladen und Miras Vertrauenspersonen ändern | Nur noch für die gepflegte Person |
| 45 | Mittel | Prototyp | Pflegepersonen konnten im Planer Miras Ruhezeiten überschreiben | Pflegepersonen tragen nur Termine ein |
| 46 | Mittel | Server | Ein Mitglied konnte mit ungültigen Commits den Zähler hochtreiben und den Kreis blockieren. Temporäre Gäste durften Commits senden | Commits nur von festen Mitgliedern, Zähler-Regel für Clients in API.md |
| 47 | Mittel | Server | Backups bis 25 MB, 20 je Stunde und Gerät: Datenbank ließ sich füllen | 8 MB, 6 je Stunde |

Offen: cargo-deny mit `deny.toml`, Eingabe der Telefonnummern für den Notruf ohne Internet, Annahme des Links `kissenpost://invite` in der App (Phase 4).

## Sechste Runde: jeder Bildschirm gelesen, alle Abläufe automatisch durchgespielt
Methode diesmal: die komplette Oberfläche Bildschirm für Bildschirm gelesen (vorher nur per Skript durchsucht) und die Logik ohne Browser ausgeführt. 84 Ausgangslagen (jede Seite in jeder Rolle, jede Einrichtungsstufe), rund 5.000 zufällige Bedienschritte, dazu 43 gezielte Prüfungen zu Notruf, Beitritt, Rechten, Sperren und Passwörtern. Ergebnis nach den Korrekturen: kein Absturz, alle 43 bestanden.

| # | Schwere | Befund | Lösung |
|---|---|---|---|
| 48 | Hoch | Temporäre Gäste bekamen ohne Zutun Einkauf, Wiki (mit Diagnosen) und Medikamente, obwohl die Einladung „keine sensiblen Daten“ verspricht | Standard: nichts freigegeben. Texte im Gast-Bereich nennen genau, was freigegeben ist |
| 49 | Hoch | Wiki-Abschnitt „Medikamente“ war für Stufe „Standard“ und Gäste sichtbar, obwohl Medikamente gesperrt sind | Abschnitt folgt dem Medikamenten-Recht |
| 50 | Hoch | Ruhe-Bildschirm und Widgets zeigten Pflegenden ohne Entsperren Medikamentennamen und den Text von Bitten | Mit „Inhalte verbergen“ (Standard) nur noch „eine Bitte ist offen“ und die Uhrzeit |
| 51 | Hoch | Wiederherstellungsschlüssel war in den Einstellungen ohne Face ID oder PIN sichtbar und blieb nach Neuladen offen | Erst nach Entsperren, wird nie gespeichert |
| 52 | Mittel | „Sicherheitsnummer prüfen“ setzte mit einem Tipp „geprüft“, ohne eine Nummer zu zeigen. Daneben stand eine feste „Nummer des Kreises“ | Prüfung zeigt eine frische Nummer mit „Stimmt“ und „Stimmt nicht“, feste Nummer entfernt |
| 53 | Mittel | Notruf-Kachel in der Widget-Vorschau löste auch auf dem Gerät einer Pflegeperson einen „Notruf von Mira“ aus | Nur auf Miras Gerät |
| 54 | Mittel | Notruf bei leerem Kreis meldete „alle werden alarmiert“ | Klare Meldung, dass niemand im Kreis ist |
| 55 | Mittel | „Import“ meldete Erfolg ohne Datei, „Gerät entfernen“ meldete „gesperrt“ nach einem Tipp | Ehrliche Hinweise, dass der Prototyp hier nichts tut |
| 56 | Mittel | Tagebuch-Freigabe an eine Person mit Stufe „Eingeschränkt“ wurde angezeigt, wirkte aber nicht | Einzelfreigabe gilt unabhängig von der Stufe |
| 57 | Niedrig | Temporäre Gäste mussten einen Wiederherstellungsschlüssel bestätigen, obwohl ihre Daten ohnehin gelöscht werden. Schritt 5 sagte „Du bist dabei“ vor Miras Bestätigung | Schlüssel entfällt für Gäste, Überschrift geändert |
| 58 | Niedrig | Chat-Nachrichten waren auf 200 Zeichen begrenzt (Nebenwirkung der Längengrenzen aus Runde 1) | 4.000 Zeichen |
| 59 | Niedrig | Entfernte Mira eine eigene Bitte, meldete die App dem Kreis „Erledigt“ | „Bitte zurückgezogen“ |
| 60 | Niedrig | Puls ohne Plausibilitätsgrenze, negativer Anstieg als „+-5“, Arztbericht mit „Von“ nach „Bis“, „Notfallplan“-Knopf ohne Wirkung bei fehlendem Recht, Absturz bei leerer Mehrfach-Bitte, Text zum Einladungscode versprach einen Schlüsselaustausch | Behoben |


## Siebte Runde (06.12.2026): erster Bau- und Testlauf
Kern und Server wurden erstmals kompiliert und ausgeführt. Der Server lief dabei gegen ein echtes PostgreSQL 16, der neue Integrationstest `server/tests/api.rs` spielt alle Endpunkte durch, auch Angriffsfälle aus dem Testplan oben (Replay der Anmeldung, Signatur ohne Zweck-Vorsatz, fremde Signatur, zweites Einlösen, Einlösen nach Rückzug, Offenlegung vor Antwort, Commit mit falscher Epoche, Gast-Commit, Welcome an Nicht-Mitglied, Zugriff nach Ablauf `410`, Blob-Zugriff ohne Gruppe, Rate-Limit je IP und je IPv6-/64-Netz). Ergebnis: alle Prüfungen bestanden, keine Änderung an der Server-Logik nötig.

| # | Schwere | Bereich | Befund | Lösung |
|---|---|---|---|---|
| 60 | Mittel | Lieferkette | `curve25519-dalek` 4.1.3 (über `ed25519-dalek` 2) mit RUSTSEC-2026-0620 (Rechenfehler im AVX-512-Pfad; auf stabilem Rust nicht einkompiliert, trotzdem behoben) | `ed25519-dalek` 3, `curve25519-dalek` 5.1 |
| 61 | Info | Lieferkette | `cargo audit` meldet `rsa` (RUSTSEC-2023-0071) und `libsqlite3-sys` (RUSTSEC-2026-0459). Beide stehen nur in `Cargo.lock` (optionale Treiber von sqlx 0.8) und werden nie gebaut (`cargo tree -i … --target all -e all` leer) | Begründet ignoriert in `server/.cargo/audit.toml`, erledigt sich mit sqlx 0.9 |
| 62 | Niedrig | CI | `clippy -D warnings` schlug fehl (`type_complexity`), Server hatte keine Tests, CI-Schritte ohne `pipefail` | Typ-Alias, Integrationstest mit Postgres-Dienst in der CI, `shell: bash` |
| 63 | Niedrig | Betrieb | `check.sh` lief ohne `.env` mit leerer Domain weiter | Klare Fehlermeldung |

Nicht geprüft in dieser Runde: die Flutter-App (kein Flutter-SDK in der Bauumgebung) und das Docker-Image selbst (kein Zugriff auf Docker Hub). Beides prüft die CI beim ersten Push.

## Achte Runde (07.12.2026): Kern-Version mit echter Verschlüsselung
Der Kern (`core/src/engine.rs`) setzt jetzt Kreis, Beitritt und Abgleich um. Geprüft mit `core/tests/e2e.rs` gegen einen echten Relay und mit `app/test/native_e2e_test.dart` über alle Schichten (Dart, Rust-Bibliothek, Relay).

| # | Schwere | Bereich | Befund | Lösung |
|---|---|---|---|---|
| 64 | Hoch | Beitritt | Ein böswilliger Relay konnte ein beitretendes Gerät in einen nachgebauten Kreis locken: Das Gerät nahm jedes Welcome an, das zum (vom Angreifer gelieferten) Schlüssel passte, ohne dass die eingeladene Person die Sicherheitsnummer bestätigt hatte | Beim Kurzcode-Weg bestätigen **beide** Seiten die Nummer (`join_confirm`). Vorher fragt das Gerät nicht einmal nach einem Welcome. Test `vertauschte_anfrage_faellt_auf` |
| 65 | Hoch | Rechte | Ein Mitglied ohne Verwaltungsrechte konnte einem neuen Mitglied einen gefälschten Stand schicken und sich darin zur Verwaltung erklären | Stand (`snap`) nur von Geräten, die schon als Verwaltung bekannt sind (Absender des Welcome). Test `gefaelschter_stand_wird_ignoriert`, per Gegenprobe bestätigt (ohne die Prüfung schlägt er fehl) |
| 66 | Mittel | Verfügbarkeit | Ein Mitglied konnte beliebig viele Sammlungen anlegen und den Speicher der anderen füllen | Höchstens 64 Sammlungen, je Sammlung eine Obergrenze |
| 67 | Mittel | Lieferkette | OpenMLS 0.9 bringt vier Meldungen von `cargo audit` mit, alle in nicht benutzten Wegen (NIST-Kurven, AVX-512, Post-Quanten-Suiten) | Einzeln begründet in `core/.cargo/audit.toml`, entfällt mit OpenMLS 0.10 |
| 68 | Niedrig | Kern | Nach einem abgefangenen Absturz blieb die Sperre des Kerns „vergiftet“, die App hätte bis zum Neustart nichts mehr gekonnt | Sperre wird übernommen |
| 69 | Info | App | Berechtigungen für Mikrofon und Biometrie standen schon im Manifest, obwohl die Funktionen fehlen | Entfernt, kommen mit den Funktionen |

### Was umgesetzt ist
- Geräte-Identität Ed25519, zugleich MLS-Credential. Anmeldung am Relay per Challenge mit Zweck-Vorsatz.
- MLS (OpenMLS 0.9, RustCrypto): `MLS_128_DHKEMX25519_CHACHA20POLY1305_SHA256_Ed25519`, nur verschlüsselte Rahmen (auch Commits), Auffüllung auf 64 Byte, Ratchet-Tree im Welcome, höchstens 3 alte Epochen.
- Schlüsselwechsel: nach 24 Stunden durch die gepflegte Person, nach 48 Stunden durch jedes Mitglied, sofort beim Entfernen und beim Austritt. Gleichzeitige Commits löst der Relay (einer gewinnt, der andere holt nach).
- Einladung: Kurzcode als Treffpunkt, Anfrage/Antwort/Offenlegung verschlüsselt (beim QR-Weg mit dem 256-bit-Geheimnis), Sicherheitsnummer per Commit-Reveal, KeyPackage an Schlüssel und Geräte-ID gebunden, Welcome nur vom Schlüssel aus der Sicherheitsnummer.
- Gerätespeicher: eine Datei, XChaCha20-Poly1305, 256-bit-Schlüssel im Android Keystore (AES-GCM-verpackt) bzw. iOS-Schlüsselbund (nur dieses Gerät, nicht in Backups). Atomares Schreiben.
- Push ohne Inhalt, Mitteilungstext ohne Inhalt.
- App ohne fremde Dart-Pakete, Netzwerk nur zum eigenen Relay (nur https).

### Bewusste Abweichungen vom Konzept (offen)
| Konzept | Stand | Folge |
|---|---|---|
| SQLCipher | verschlüsselte Datei | gleichwertiger Schutz im Ruhezustand, aber kein Teil-Laden. Für die jetzigen Datenmengen ausreichend |
| Automerge | Änderungsliste in der Reihenfolge des Relays | einfacher und eindeutig. Wer länger offline ist als `MESSAGE_RETENTION_DAYS`, verliert den Anschluss und muss neu beitreten |
| Eigene Gruppen je Bereich (Tagebuch, temporär, direkt) | eine Gruppe je Kreis | alle Mitglieder lesen alles. Rollen wirken noch nicht kryptografisch |
| Sperrliste für entfernte Geräte | fehlt | Wiederbeitritt braucht ohnehin eine neue Einladung und die Bestätigung der gepflegten Person |
| Wiederherstellung (12 Wörter), Backup | seit Runde 11 in der App (Datei plus zwölf Wörter). Shamir-Teilung an Vertrauenspersonen fehlt | siehe Runde 11 |
| App-Sperre, Screenshot-Schutz | seit Runde 9 und 11 vorhanden | |
| Zertifikat-Pinning | fehlt | es gilt die normale TLS-Prüfung des Betriebssystems |
| Kritische Warnungen (iPhone) | fehlt, braucht Freigabe von Apple | Notruf kommt als zeitkritische Mitteilung, nicht bei Stummschaltung/Fokus |
| Texte in `app_de.arb` | Texte stehen noch im Code | nur eine Sprache, kein Sicherheitsthema |
| Mehrere Geräte je Person | fehlt | jedes Gerät ist ein eigenes Mitglied |

Weiterhin gilt: Vor echter Nutzung mit Gesundheitsdaten externer Pen-Test und Krypto-Review. Der neue Kern ist dafür der wichtigste Prüfgegenstand.


## Neunte Runde (07.12.2026): Alltag, App-Sperre, Mitverwaltung

| # | Schwere | Bereich | Befund / Entscheidung | Lösung |
|---|---|---|---|---|
| 70 | Hoch | Lieferkette | `serde_json` 1.0.156: RUSTSEC-2026-0649 und -0650 (Stapelüberlauf beim Lesen fremder JSON-Daten), betrifft Kern und Relay | 1.0.157 in beiden |
| 71 | Mittel | Privatsphäre | Solange es nur eine Gruppe je Kreis gibt, kann das Tagebuch nicht kryptografisch vor Pflegenden verborgen werden | Tagebuch, private Notizen und Arztbericht liegen nur auf dem eigenen Gerät (verschlüsselt, nie gesendet). Test: Eintragen erzeugt keine Nachricht an den Kreis |
| 72 | Mittel | Privatsphäre | Medikamente sollten laut Konzept nur Vertraute sehen (Gruppe `full`) | Geschlossen in Runde 10 (Bereich für Vertraute) |
| 73 | Mittel | Verfügbarkeit | Verlust des Geräts der gepflegten Person zerstörte den Kreis | Mitverwaltung (`grant_admin`): nur durch die Verwaltung, erst beim Relay, dann als Änderung im Kreis. Test `mitverwaltung_rettet_den_kreis`. Risiko: Mitverwaltende können auch die gepflegte Person entfernen. Rückfrage in der App nennt das |
| 74 | Mittel | App-Sperre | PIN-Sperre ist eine Bildschirmsperre, keine zweite Verschlüsselung: Der Speicherschlüssel liegt weiter im Schlüsselspeicher des Geräts | PIN als Argon2id-Hash im verschlüsselten Speicher, Wartezeiten ab 5 Fehlversuchen (übersteht Neustart), Sperren beim Verlassen der App. Offen: PIN in die Schlüsselableitung einbeziehen, Biometrie, Screenshot-Schutz |
| 75 | Niedrig | Notruf | Notruf vom Sperrbildschirm ohne PIN | Wie vorgeschrieben mit 5 Sekunden Countdown und Abbrechen, nur für die gepflegte Person. Eingehende Notrufe sind auch gesperrt sichtbar und lassen sich bestätigen |
| 76 | Niedrig | Notruf | Notruf-Hinweis fehlte auf Unterseiten | Steht jetzt auf jeder Seite oben (`SosBanners` in `KpPage`) |


## Zehnte Runde (07.12.2026): Bereich für Vertraute

Medikamente, Einnahmeprotokoll, Fragen an die Ärztin und Fristen liegen jetzt in einer zweiten MLS-Gruppe mit eigener Identität und eigenen Schlüsseln (zweite Speicherdatei `kissenpost_vault.kps`, Platz `vault` im Kern). Damit ist Befund 72 geschlossen: Wer nicht vertraut ist, besitzt keine Schlüssel für diese Inhalte.

| # | Schwere | Bereich | Befund / Entscheidung | Lösung |
|---|---|---|---|---|
| 77 | Hoch | Zugang | Die Einladung in den Bereich läuft durch den Pflegekreis. Jedes Mitglied dort könnte den Link lesen und selbst benutzen | Der Kern lässt ohne Vergleich von Hand nur zu, wenn die Anfrage das Geheimnis aus dem Link kennt und Gerät und Schlüssel genau denen entsprechen, die die vertraute Person in ihrem eigenen Mitgliedseintrag genannt hat (`invite_admit_bound`). Diese Felder (`vault_dev`, `vault_key`) kann nur die Person selbst setzen, auch die Verwaltung nicht. Test `bereich_fuer_vertraute` |
| 78 | Hoch | Zugang | Mitverwaltende dürfen Mitgliedseinträge ändern. Ein Feld „vertraut“ im Kreis hätte ihnen den Bereich geöffnet | Entschieden wird allein mit einer Liste auf dem Gerät der gepflegten Person (verschlüsselt, nie gesendet). Das Feld im Kreis dient nur der Anzeige |
| 79 | Mittel | Echtheit | Mitverwaltende könnten eine Einladung in einen nachgebauten Bereich ablegen | Einladungen (`vaultinv`) schreibt nur die Verwaltung. Das Gerät merkt sich beim ersten Mal, wem der Bereich gehört, und nutzt ihn nur, wenn das vom Besitzer selbst genannte Gerät den Bereich verwaltet. Restrisiko: Mitverwaltende können vor dem ersten Beitritt einer neuen Vertrauten umleiten. Sie sähen dann nur, was diese Person neu einträgt, nie die echten Inhalte |
| 80 | Mittel | Entzug | Vertrauen zurücknehmen oder Mitglied entfernen | Das Gerät fliegt aus der Gruppe, der Bereich bekommt sofort neue Schlüssel, das entfernte Gerät löscht seinen Stand. Wer den Pflegekreis verlässt oder entfernt wird, verliert auch den zweiten Speicher |
| 81 | Niedrig | Kern | Mehrere Speicher gleichzeitig offen | Plätze mit festem Namensmuster. Dieselbe Datei lässt sich nicht zweimal öffnen |
| 82 | Niedrig | Mitteilungen | Das zweite Gerät hat kein Push-Token | Änderungen im Bereich wecken niemanden. Sie erscheinen beim nächsten Öffnen. Erinnerungen an Medikamente rechnet das Gerät selbst |


## Elfte Runde (07.12.2026): Sicherung, Bildschirmschutz

| # | Schwere | Bereich | Befund / Entscheidung | Lösung |
|---|---|---|---|---|
| 83 | Hoch | Sicherung | Die Sicherung enthält die Identität des Geräts und alle Schlüssel | XChaCha20-Poly1305 mit einem Schlüssel aus zwölf Wörtern (128 bit Zufall, Prüfsumme, HKDF). Die Wörter werden nur angezeigt, nie gespeichert. Die App sagt deutlich: Wer Datei und Wörter hat, liest alles. Test `sicherung_einspielen` |
| 84 | Mittel | Sicherung | Einspielen darf keinen laufenden Kreis überschreiben und bei falschen Wörtern nichts zerstören | Erst entschlüsseln und prüfen, dann schreiben. Nur auf einem Gerät ohne Kreis (`state`) |
| 85 | Mittel | Sicherung | Ein alter Stand kann dem Kreis nicht mehr folgen, wenn das Gerät nach der Sicherung selbst Schlüssel erneuert hat. Früher hätte es still nichts mehr empfangen | Nach dem Einspielen erkennt der Kern Nachrichten aus einer Epoche, die er nicht erreichen kann, und meldet den Zugang als verloren. Eigene Daten bleiben. Der Kreis braucht dann eine neue Einladung |
| 86 | Mittel | Sicherung | Zwei Geräte mit derselben Identität (altes Handy läuft weiter) bringen den Stand durcheinander | Hinweis in der Anleitung: Sicherung ist für Umzug und Verlust gedacht. Offen: altes Gerät beim Einspielen automatisch abmelden |
| 87 | Niedrig | Sicherung | Das Push-Token gehört zum alten Gerät | Wird beim Einspielen gelöscht, das neue Gerät meldet sein eigenes |
| 88 | Niedrig | Bildschirm | Inhalte in Bildschirmfotos, Aufzeichnungen und der App-Übersicht | Android: `FLAG_SECURE`. iPhone: Inhalt wird verdeckt, sobald die App nicht aktiv ist. Bildschirmfotos lassen sich auf dem iPhone nicht verhindern |
| 89 | Niedrig | Dateidialog | Lesen fremder Dateien | Nur über den Dateidialog des Systems, höchstens 64 MB, Inhalt wird vor dem Einspielen geprüft |


## Zwölfte Runde (07.12.2026): öffentliches Repo, Geräte-ID fürs iPhone

| # | Schwere | Bereich | Befund / Entscheidung | Lösung |
|---|---|---|---|---|
| 90 | Mittel | Repo | Das Repo ist öffentlich. Die Adresse des eigenen Servers soll es nicht sein | Keine Adresse in Code, Build, Protokollen oder App. Eingabe bei der Einrichtung, Installationsseite bekommt sie erst auf dem Server (`deploy/install_seite.sh`). Verlauf und alte Protokolle geprüft: keine Schlüssel, keine Adresse |
| 91 | Niedrig | Server | Neue Endpunkte ohne Anmeldung: `/v1/install/device-id` (Profil, Empfang) und `/show` | Nur die Geräte-ID wird abgefragt. Nichts wird gespeichert oder protokolliert. Eingabe höchstens 64 KB, Limit je Anschluss, strenge Formatprüfung vor der Anzeige, Content-Security-Policy. Ohne `PUBLIC_HOST` abgeschaltet. Tests `iphone_geraete_id`, `geraete_id_aus_der_antwort_des_iphones` |
| 92 | Niedrig | Server | Das Profil ist nicht signiert, das iPhone zeigt eine Warnung | In der Anleitung erklärt. Eine Signatur bräuchte ein eigenes Zertifikat auf dem Server |
