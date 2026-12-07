> **App-Name: Kissenpost.** Logo: Kissen mit Umschlag, siehe `design/Kissenpost Namen und Logos.dc.html`, Abschnitt „Kissenpost“.

## Schnellstart
1. Ordner `design/` im Browser öffnen: `Kissenpost.dc.html` (Prototyp), `Kissenpost Konzept.dc.html`, `Kissenpost Namen und Logos.dc.html`. Die Dateien brauchen `support.js` und `fonts/` im selben Ordner.
2. Der Ordner `kissenpost/` ist das Repo. `REPO_CLAUDE.md` dort in `REPO_CLAUDE.md` (im Repo als `CLAUDE.md`) umbenennen.
3. In Claude Code mit Phase 0 aus `ROADMAP.md` starten.

# Handoff: Kissenpost – Pflegekreis bei ME/CFS & POTS

> Paket für die Umsetzung mit Claude Code. Lies zuerst diese Datei, dann `ARCHITECTURE.md`, `SECURITY.md`, `DATA_MODEL.md`, `API.md`, `PLATFORMS.md`, `ROADMAP.md`. `REPO_CLAUDE.md` (im Repo als `CLAUDE.md`) gehört in die Wurzel des neuen Code-Repos.

## Überblick
Kissenpost verbindet eine Person mit ME/CFS oder POTS (gepflegte Person) mit ihrem Pflegekreis (Familie, Freund:innen, Pflegekräfte). Kernfunktionen: Status und Energie teilen, Bitten mit einem Tipp, Notruf und Crash-Modus, Planer (Tag/Woche/Monat), geteilte Aufgaben, Einkaufsliste, Medikamente, Chat, Wiki, Notizen (auch Sprache), Symptom-Tagebuch, Arztbericht als PDF, Ordner & Termine. Alles Ende-zu-Ende verschlüsselt, lokal zuerst, synchron über einen inhaltsblinden Server in Deutschland.

Zielplattformen: **iOS, Android, macOS, Windows** (eine Flutter-Codebasis + gemeinsamer Rust-Kern) und **Server** (selbst gehostet, Hetzner/IONOS).

## Über die Design-Dateien
Die Dateien in `design/` sind **Design-Referenzen in HTML**: ein klickbarer Prototyp, der Aussehen und Verhalten zeigt. Sie sind **kein Produktionscode**. Aufgabe ist, diese Designs in Flutter nachzubauen (siehe `ARCHITECTURE.md`) und die im Prototyp nur simulierten Teile (Krypto, Sync, Push, Sprache, Widgets) echt zu implementieren.

Prototyp öffnen: `design/Kissenpost.dc.html` im Browser. Oben gibt es eine Demo-Leiste: *Einrichtung*, *Mira (gepflegt)*, *Anke (pflegend)*, *Ilse (temporär)*, *Ruhe-Bildschirm*. Diese Leiste gehört **nicht** in die App.

## Fidelity
**High-fidelity.** Farben, Typografie, Abstände, Texte und Interaktionen sind final gemeint. Nachbauen möglichst exakt, mit Flutter-Mitteln (ThemeData-Erweiterungen, eigene Widgets).

## Rollen
| Rolle | Intern | Wer | Sieht |
|---|---|---|---|
| Gepflegte Person | `patient` | legt den Kreis an, Admin | alles |
| Pflegeperson | `carer` | nur per Einladung | je nach Rechtestufe: `alles`, `standard`, `wenig` |
| Temporärer Gast | `temp` | nur per Einladung, mit Ablauf | nur Status, Besuchsregeln, 1:1-Chat mit der gepflegten Person |

Eine Pflegeperson kann mehrere gepflegte Personen begleiten (Personen-Umschalter auf *Heute*). Rechte werden **kryptografisch** durchgesetzt (getrennte MLS-Gruppen), nicht nur in der UI – siehe `SECURITY.md`.

## Screens
Navigation: Breit (≥ 52 × Root-Schriftgröße px, also 936 px bei 18 px) linke Seitenleiste 17rem; schmal Bottom-Navigation mit 5 Einträgen (*Heute, Planer, Aufgaben, Chat, Mehr*; temporär nur *Heute, Chat, Einstellungen*). Kopfzeile sticky, **ohne Logo** (Logo nur in Einrichtung und Ladebildschirm): Seitentitel, bei `patient` Hilfe-Knopf, Glocke mit Zähler, bei Offline ein Badge „Offline, n wartend“. Linkshänder-Layout spiegelt die Kopfzeile.

### 1. Einrichtung (7 Schritte, Fortschrittsbalken bei 1–6)
- **0 Willkommen:** Logo (Kreis mit Punkt) + „Kissenpost“ + Unterzeile „Pflegekreis bei ME/CFS & POTS“. Knöpfe: *Ich werde gepflegt: Kreis anlegen* (primär), *Ich habe eine Einladung*, *Konto wiederherstellen*. Hinweis: Pflegende treten nur per Einladung bei.
- **1 Darstellung:** Farbschema (4 Karten 2×2, Karte in Schema-Farben, Häkchen-Ecke, Auswahl = Ring außen, keine Größenänderung), Textgröße (4), Schalter *Animationen & Bestätigungen*, *Beschriftung unter Symbolen*. Änderungen wirken sofort.
- **2 Rolle/Code:** `patient`: Bestätigungskarte „Du legst deinen Kreis an“. Eingeladene: Code-Feld (KP-XXXX-XXXX) + *QR-Code scannen*; Zustände: zu kurz, falsches Format, wird geprüft, nicht gefunden, zurückgezogen, gefunden („Kreis gefunden: Mira. Du trittst als Pflegeperson / temporärer Gast bei.“ + Sicherheitsnummer).
- **3 Über dich:** Name; Chips (gepflegt: Bedürfnisse wie Lichtempfindlich …; pflegend: Beziehung).
- **4 Benachrichtigungen:** Ton & Vibration / Nur Vibration / Lautlos; Schalter Statuswechsel, Bitten & Aufgaben, Chat, Ruhezeiten respektieren. Pflegende: Hinweis „Notrufe kommen immer laut an“ (kritische Warnungen anfragen).
- **5 Einladen / Beigetreten:** `patient`: *Pflegeperson einladen* (öffnet Einladungsdialog). Eingeladene: Karte „Du bist dabei“ mit Rechten; temporär mit Ablaufhinweis.
- **Warten auf Bestätigung (nach Schritt 7 für Eingeladene):** „Fast geschafft“, eigene Sicherheitsnummer groß, Hinweis zum Vorlesen; Zustände wartend / bestätigt (*Zu Kissenpost*) / abgelehnt (*Zurück zum Start*). Erst nach Bestätigung Zugriff.
- **6 Sicherheit:** 4 Erklärpunkte (Gerät verschlüsselt, Ende-zu-Ende, Server sieht nichts, kein Tracking), Schalter App-Sperre und Inhalte in Mitteilungen verbergen, Wiederherstellungsschlüssel (Erklärliste, 12 Wörter nummeriert, *Ausdrucken*, Checkbox „Ich habe den Schlüssel sicher aufbewahrt“ – Pflicht).
- **7 Fertig:** Zusammenfassung, *Zu Kissenpost*.
- *Einrichtung erneut starten* (Einstellungen) springt zu Schritt 1 mit Banner „Deine Daten bleiben vollständig erhalten“ und löscht **nichts**.

### 2. Heute – gepflegte Person
Ganz oben (wenn vorhanden) **Beitrittsanfrage**: Avatar, „Name möchte als Pflegeperson / temporärer Gast beitreten“, Rechte, Code, Sicherheitsnummer groß, *Nummer stimmt, zulassen* / *Ablehnen*. Zulassen erzeugt neuen Kreisschlüssel und vergibt eine freie Avatarfarbe.

Raster `repeat(auto-fit, minmax(min(100%, 22rem), 1fr))`.
- **Mein Status jetzt:** Symbol, Stufe, Beschreibung; Energie 0–10 als 10 Segmente (je 2.9rem hoch, antippbar); *Gilt bis* (1 Std, 3 Std, Bis morgen früh, Bis ich’s ändere); Schalter *Sprachnachrichten an mich: Erlaubt / Nur Text*; Textfeld „Was gerade wichtig ist“ + Mikrofon; *Update an alle senden*.
- **Dringend Hilfe:** großer Notruf-Knopf (Crash-Farbe), Standard 2 s halten (Fortschritt als Füllung), alternativ zweimal tippen (4 s Fenster).
- **Wie geht’s dir gerade?:** 4 Stufen (Ruhe, Wenig Energie, Kurz ansprechbar, Gutes Fenster) + *Crash: Ruhemodus starten*.
- **Spontan offen für …:** 5-Min-Anruf, Nachrichten, Kurzer Besuch; Dauer 15/30/60 Min; aktives Signal mit *Beenden*.
- **Bitten:** Umschalter *Ein Tipp / Auswahl*; *Geht an* Alle/Anke/Tom/Lea (gespeicherter Standard); 8 Vorlagen-Kacheln (Auswahl-Modus: invertiert + Häkchen, Sendeleiste „n ausgewählt … senden“); eigene Bitte + Mikrofon; *Offene Bitten* mit Ablaufhinweis („Verschwinden automatisch nach 1 Stunde“) und dezentem *Entfernen*.
- **Medikamente heute** (nächste 3), **Von deiner Uhr** (wenn verbunden), **Heute geplant**, Einkaufslisten-Kurzlink, Knopf *Ruhe-Bildschirm*.

### 3. Heute – Pflegeperson
Personen-Umschalter (mehrere gepflegte Personen); Statuskarte in Statusfarbe mit Zitat der Notiz, „offen für …“ mit *Kurz anrufen*/*Nachricht*, Ruhezeit-Hinweis, „Bitte nur schreiben“-Hinweis, bei Crash *Notfallplan ansehen*. Darunter: **Bevor du zu Mira gehst** (Besuchsregeln), **Übergabe** (letzte + eigene schreiben, an Alle/Person), **Medikamente heute**, **Bitten von Mira** (*Übernehme ich*/*Erledigt*), **Wer macht gerade was** (Avatare, Verfügbarkeit, eigener Status inkl. *Brauche Pause*), **Neuigkeiten**, **Heute geplant**. Bei Notruf: rotes Banner oben mit *Ich komme*, *Mira anrufen*, *Notfallplan*.

### 4. Heute – temporärer Gast
Gestrichelter Hinweis „Temporärer Zugang bis …“, Statuskarte (nur Stufe + Beschreibung, **keine Notiz**), Besuchsregeln, *Mira schreiben*.

### 5. Planer
Umschalter Tag/Woche/Monat, *Zeit eintragen* (Typ Ruhe/Wenig/Kurz offen/Gut/Termin, Von, Bis, Bezeichnung). Tag: Zeitblöcke mit Statusfarbe, „Jetzt“-Markierung, Termine im Block. Woche: 7×4-Raster (Morgens, Mittags, Nachm., Abends), gepflegte Person tippt zum Durchschalten. Monat: Kalender Dez. 2026, vergangene Tage mit Zustand, Puffertag nach Crash.

### 6. Aufgaben
Filter Alle/Meine/Offen, *Neue Aufgabe* (Titel, Wann, Wer). „Diese Woche übernommen“ (Balken je Person in Avatarfarbe, Pause-Hinweis). 3 Spalten: *Offen: wer übernimmt?*, *Übernommen oder in Arbeit*, *Erledigt*. Karte: Titel, Wann, von wem, Avatar (gestrichelt „?“ wenn niemand), Aktionen: Übernehme ich → Starte jetzt → Erledigt / Abgeben; gepflegt: Erinnern.

### 7. Einkauf
Formular (Artikel, Menge, Bereich, Dringend), *Liste an Kreis pushen*; Gruppen Apotheke/Lebensmittel/Drogerie/Sonstiges; Checkbox, „Ich kaufe das“.

### 8. Chat
Liste (breit 17rem links; schmal Kacheln in Zeilen), Unterhaltungen: Ganzer Kreis + Einzelchats (temporär nur mit Mira). Kopf: Name, „Ende-zu-Ende verschlüsselt“, bei gepflegter Person Schalter *Erlaubt/Nur Text*. Bei „Nur Text“ sehen Pflegende in Chats mit der gepflegten Person einen Hinweis und ein **durchgestrichenes, ausgegrautes** Mikrofon. Sprachnachricht mit lokalem Transkript. Schnellantworten für die gepflegte Person.

### 9–14. Wiki, Notizen, Medikamente, Ordner & Termine, Tagebuch, Arztbericht
- **Wiki:** Abschnitte (Diagnosen, Notfallplan bei Crash – rot umrandet, Was hilft, Was schadet, Medikamente, Kontakte, So erreichst du mich). Nur gepflegte Person bearbeitet; Änderung erzeugt Meldung.
- **Notizen:** Text oder Sprache; Freigabe *Nur ich*, *Ganzer Kreis* oder einzelne Personen (Mehrfachauswahl).
- **Medikamente:** Heute-Liste (Fällig/Überfällig/Gegeben von X um HH:MM, Rückgängig), Plan, Erinnerung an den Kreis bei 30 Min Verzug.
- **Ordner & Termine:** Nächster Arzttermin mit Fragenliste und Nachbericht; Fristen mit Countdown und Zuständigkeit; Dokumente (verschlüsselt hochladen/öffnen).
- **Tagebuch:** 5 Regler 0–10, Puls liegend/stehend (nur Differenz anzeigen, **keine** Bewertung oder Markierung, siehe REGULATORY.md), PEM-Schalter, Zähler (Getrunken, Salz, Zeit aufrecht), 14-Tage-Verlauf (Crash-Tage = leere, gestrichelte Balken).
- **Arztbericht:** Zeitraum (2 Wochen, Monat, 3 Monate, eigener), Inhalte (6 Schalter), Vorschau, *PDF mit Passwort schützen* (Passwort + Wiederholung + Anzeigen + Vorschlag + Stärke), *PDF erstellen*.

### 15. Einstellungen (Abschnitte)
Darstellung · Benachrichtigungen · Bitten (Standard-Empfänger, Ausblenden nach 30 Min/1/2/4 Std/Nie) · Notruf & Crash (2 s halten / zweimal tippen, Sprachbefehl, Widget, Standort, Crash still informieren) · Kreis & Rechte (Avatar mit Farbkontur + Foto, 8 Farben, keine Doppelung, Sicherheitsnummer prüfen, Zugang entziehen mit Rückfrage „Nochmal tippen“, *Pflegeperson einladen*, offene Einladungen, Liste *Entfernt* mit *Neu einladen*) · Daten & Sicherheit (4 Erklärpunkte, Sicherheitsnummer, Kreisschlüssel mit Rotation, App-Sperre in 3 Stufen je Rolle: *Keine eigene Sperre* (Standard gepflegt), *Nur sensible Bereiche* (Tagebuch, Arztbericht, Ordner, einmal pro Start), *Beim Öffnen* (Standard pflegend); Auto-Sperre nur bei „Beim Öffnen“ (Nie/15 Min/1 Std/4 Std, nie während Ruhe-Bildschirm), Vertrauenspersonen, Export/Import/Schlüssel/Gerät entfernen) · Synchronisation · Lesen & Bedienen (Schriftart, Zeilenabstand, Vorlesen, Linkshänder, Haptik, Abdunkeln) · Besuchsregeln · Gesundheitsdaten · Sprachbefehl & Widgets · Konto · Neu in dieser Version (Beta). Für `temp` nur: Zugang, Darstellung, Benachrichtigungen, Lesen & Bedienen, Konto.

### Überlagerungen
Notruf (gepflegt: „Hilfe ist alarmiert“, Liste wer bestätigt, *112 anrufen*, *Entwarnung*), Crash-Modus (6 große Knöpfe, Notruf, Beenden), Sprach-Countdown (5 s, Abbrechen/Sofort senden), Ruhe-Bildschirm (Bildschirm bleibt an, Helligkeit Normal/Gedimmt/Sehr dunkel, Widgets je Rolle), Widget-Vorschau iPhone/Android, Einladungsdialog, App-Sperre (Face ID/PIN), Zugang abgelaufen / Zugang beendet (entfernte Person: Daten gelöscht, nur neue Einladung hilft), Benachrichtigungen (Glocke), Toast unten (Text + Tonzustand).

## Interaktionen & Verhalten (Regeln)
- **Notruf:** Halten 2000 ms; Loslassen bricht ab. Tastatur: Space/Enter halten. Sprachbefehl und Widgets lösen **immer** einen 5-s-Countdown aus. Notruf erreicht alle Vollmitglieder laut (kritische Warnung), nicht temporäre Gäste. Bestätigungen („Ich komme“) erscheinen live bei der gepflegten Person.
- **Ruhezeit:** Status Ruhe oder Crash → Mitteilungen an die gepflegte Person lautlos (wenn eingeschaltet); Pflegende sehen den Hinweis.
- **Bitten-Ablauf:** sichtbar bis `createdAt + expiry` (Standard 60 Min), danach gelten sie als erledigt. Direkte Bitte (an eine Person) gilt als von dieser übernommen und ist nur für sie sichtbar.
- **Bestätigungs-Animation (Pflegende, Standard an):** Beim Übernehmen/Abhaken legt sich 950 ms ein Overlay (Hintergrund `c-gut-bg`, Rand 3px `c-gut`, Häkchen + Text „Übernommen/Erledigt/Gegeben/Gekauft“) über die Karte, Karte pulsiert (`scale 1 → 1.03 → 1`, 600 ms ease-out), erst danach ändert sich der Zustand. Bei der gepflegten Person standardmäßig aus. `prefers-reduced-motion` respektieren (Overlay statisch).
- **Sprachnachrichten-Sperre:** `voiceAllowed=false` → Pflegende können in Chats mit der gepflegten Person nicht aufnehmen (Icon `mic_off`, 45 % Deckkraft, `aria-disabled`).
- **Avatare:** Kreis mit 3px Kontur in Personenfarbe; ohne Foto die ersten zwei Buchstaben auf Personenfarbe. 8 Farben, jede nur einmal pro Kreis. Im S/W-Modus Kontur und Text in Textfarbe.
- **Offline:** Änderungen landen in einer Outbox; Badge „Offline, n wartend“; beim Verbinden „n Änderungen synchronisiert, ohne Konflikte“.
- **Notruf ohne Internet:** Der Notruf bleibt in der App. Sie sendet ihn von selbst, sobald wieder Verbindung besteht, und wiederholt bis zur Bestätigung. Solange er wartet, zeigt der Notruf-Bildschirm „Notruf wartet auf Netz“ mit *Notruf per SMS senden* (vorbereiteter Text an alle Pflegenden; Android sendet nach einmaliger Erlaubnis direkt, iOS öffnet die fertige Nachricht zum Absenden) und *Anrufen* je Person. Telefonnummern stehen dafür nur im verschlüsselten Kreis-Dokument, nie auf dem Server.
- **Auto-Sperre:** nach Inaktivität (Nie/15 Min/1 Std/4 Std) App-Sperre; Notruf-Widget funktioniert auch gesperrt.
- **Validierung:** Passwörter ≥ 8 Zeichen, Wiederholung muss passen, Stärke „Stark“ ab 12 Zeichen mit Ziffer und Sonderzeichen. Einladungscode: `^KP[A-Z0-9]{8}$` nach Entfernen von Trennzeichen. Nach 5 Fehlversuchen 15 Min Sperre (auch für gültige Codes). Codes einmalig, 24 h gültig.
- **Gesundheitsdaten:** nur anzeigen, Schritt-Limit legt die Person selbst fest, Hinweis ohne Empfehlung. Keine Schwellwert-Warnungen aus Vitalwerten (Medizinprodukt-Grenze).

## Design-Tokens
Siehe `tokens.json` (maschinenlesbar). Kurzfassung:

**Themen** (alle warm, kein reines Weiß, kein reines Schwarz):
| Token | Nacht (Standard) | Tag | S/W dunkel | S/W hell |
|---|---|---|---|---|
| bg | #121110 | #e9e4da | #121110 | #e9e4da |
| surface | #1b1a18 | #f1ede5 | #1b1a18 | #f1ede5 |
| surface2 | #262421 | #dfd8cc | #262421 | #dfd8cc |
| ink | #ebe6dd | #1c1a17 | #ebe6dd | #1c1a17 |
| ink2 | #b5afa5 | #514c44 | #b5afa5 | #514c44 |
| line | #3b3833 | #bdb4a5 | #3b3833 | #bdb4a5 |
| focus | #9db8ff | #1a47c9 | #ebe6dd | #1c1a17 |

**Statusfarben** (Nacht / Tag, als OKLCH): Ruhe `0.8 0.08 295` / `0.45 0.13 295`; Wenig `0.82 0.09 75` / `0.47 0.1 65`; Kurz `0.8 0.07 225` / `0.45 0.1 235`; Gut `0.8 0.09 150` / `0.45 0.11 150`; Crash `0.76 0.13 27` / `0.5 0.17 27`. Hintergründe: Nacht L≈0.27–0.3, Tag L≈0.94–0.95, gleiche Hue. In S/W alle Statusfarben = ink, Hintergründe = surface2. **Farbe nie allein:** jeder Status hat Symbol + Text.

**Avatarfarben:** Koralle `oklch(0.74 0.13 28)`, Bernstein `0.8 0.12 75`, Limette `0.82 0.13 125`, Grün `0.76 0.12 155`, Türkis `0.78 0.1 195`, Blau `0.74 0.12 245`, Violett `0.74 0.12 295`, Rosa `0.78 0.11 345`; Text darauf #121110.

**Typografie:** Atkinson Hyperlegible Next (400/500/700/800). Alternativen: Lexend, OpenDyslexic, Systemschrift. Root 18 px (Stufen 18/21/24/28 = Normal/Groß/Sehr groß/Maximal), alles in rem. Zeilenhöhe 1.45/1.7/1.95. Größen: klein 0.89rem, Text 1rem, Abschnitt 1.1–1.15rem, Seitentitel 1.25–1.5rem, Einrichtungs-H1 1.75–2rem. Silbentrennung an (Deutsch), lange Wörter umbrechen.

**Icons:** Material Symbols Rounded, `FILL 0, wght 300, GRAD -25, opsz 24`. Schlichte Varianten verwenden (calendar_today, task_alt, chat_bubble, book, edit_note, pill, folder, favorite, description).

**Radien:** 8, 10, 12, 14, 16, 18, 20, 22, 28, 999 (Pillen). **Abstände:** 0.25/0.4/0.5/0.6/0.75/1/1.25/1.5/2 rem. **Tippflächen:** min. 2.75rem (≈ 50 px), Primärknöpfe 3.25rem, Notruf 4.5rem+. **Fokus:** 3px Outline `focus`, Offset 2px. **Auswahl:** invertiert (bg ink, Text bg) oder Ring `0 0 0 3px bg, 0 0 0 5px ink` – nie Rahmenbreite ändern. **Schatten:** nur Toast/Popover `0 8–10px 24–30px rgba(0,0,0,.25)`.

## Barrierefreiheit (Abnahmekriterien)
WCAG 2.2 AA (Ziel AAA-Kontrast für Text), Textgröße bis 200 % ohne Abschneiden/horizontales Scrollen, alle Funktionen per Tastatur/Screenreader (VoiceOver, TalkBack, Narrator, NVDA), Semantik wie im Prototyp (role=switch/radio/checkbox, aria-pressed, aria-live für Status/Toast), keine Zeitlimits außer bewusst (Notruf-Halten, Countdown abbrechbar), Animationen pro Rolle abschaltbar.

## Texte
Deutsch, Du, warm und knapp. **Keine Trennpunkte „·“ und keine Gedankenstriche „–“** in UI-Texten (Komma, Doppelpunkt, Klammer, „bis“). Alle Texte im Prototyp sind final; in ARB-Dateien übernehmen (`lib/l10n/app_de.arb`).

## Assets
Keine Bilder. Logo: abgerundetes Kissen (Kontur) mit kleinem Umschlag oben rechts in Ruhe-Farbe, Umschlag mit Hintergrund-Ring freigestellt. QR-Codes werden zur Laufzeit erzeugt. Schriften: Atkinson Hyperlegible Next, Lexend, OpenDyslexic, Material Symbols Rounded (alle offene Lizenzen, Dateien in `design/fonts/`) – **mit der App ausliefern**, nie zur Laufzeit laden.

## Dateien
- `design/Kissenpost.dc.html` – kompletter Prototyp (Template oben, Logik-Klasse unten im `<script data-dc-script>`; dort stehen alle Regeln, Demo-Daten und Texte).
- `design/Kissenpost Konzept.dc.html` – Konzeptseite (Sync, Sicherheit, Ideen).
- `design/Kissenpost Namen und Logos.dc.html` – Namens- und Logovorschläge (noch nicht entschieden, App heißt vorerst Kissenpost).
- `design/support.js` – Laufzeit nur für den Prototyp.
- `design/fonts/` – lokal ausgelieferte Schriften und Icons (für die App als Assets übernehmen).
- `REGULATORY.md` – Einschätzung Medizinprodukt (MDR), rote Linien, Zweckbestimmung.
- `SECURITY_REVIEW.md` – Sicherheitstest des Prototyps, Befunde, Testplan für den echten Build.
- `tokens.json`, `DEPENDENCIES.md`, `ARCHITECTURE.md`, `SECURITY.md`, `DATA_MODEL.md`, `API.md`, `PLATFORMS.md`, `ROADMAP.md`, `REPO_CLAUDE.md` (im Repo als `CLAUDE.md`).
