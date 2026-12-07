# Sicherheitskonzept

## Ziele
1. Nur Mitglieder eines Kreises können dessen Inhalte lesen – auch der Betreiber nicht.
2. Rechte (z. B. „kein Tagebuch“, „temporär“) werden kryptografisch durchgesetzt.
3. Entfernte, abgelaufene oder fremde Personen kommen nicht wieder hinein, auch nicht mit alten Codes oder Sicherheitsnummern.
4. Gerät verloren → Daten geschützt; Wiederherstellung nur durch die Person selbst.
5. Notrufe kommen an, auch wenn alles andere ausfällt.

## Bedrohungsmodell (Kurz)
Angreifer: neugieriger/kompromittierter Server, Netzwerk, gestohlenes Gerät, Ex-Mitglied mit altem Code, Mitlesende im Raum (Sperrbildschirm). Außerhalb: kompromittiertes, entsperrtes Mitgliedsgerät (Bildschirmfotos, Abschreiben) – dagegen hilft nur Datenminimierung pro Rolle.

## Schlüssel
| Schlüssel | Wo | Zweck |
|---|---|---|
| Geräte-Identität (Ed25519) | Secure Enclave / Android Keystore (StrongBox) / macOS Keychain / Windows CNG (DPAPI-geschützt) | Anmeldung am Relay (Challenge-Response), MLS-Credential |
| Datenbank-Schlüssel (256 bit) | wie oben, `ThisDeviceOnly`, nach erstem Entsperren | SQLCipher-Datenbank |
| MLS-Gruppenschlüssel | in SQLCipher | Inhalte je Gruppe; Epoch-Wechsel = neuer Schlüssel |
| Backup-Schlüssel (128 bit Entropie) | nur als 12 Wörter beim Menschen | verschlüsseltes Backup |

## Kreisschlüssel-Rotation
- Jede Gruppe macht **mindestens alle 24 h** einen MLS-Commit mit Update-Path (neue Epoch). Auslöser: Gerät der gepflegten Person (oder, falls 24 h offline, jedes Vollmitglied).
- Bei **Entfernen**, **Ablauf** (temporär) oder **Gerät entfernen**: sofortiger Remove-Commit. Entfernte bekommen den neuen Schlüssel nie.
- Aktive Mitglieder wechseln automatisch mit, beim nächsten Abruf. Alte Epochs werden nach 7 Tagen gelöscht (Forward Secrecy).

## Einladung & Beitritt
1. Gepflegte Person erstellt Einladung: Kurzcode `KP-XXXX-XXXX` (Crockford-Base32, 40 bit) und ein zufälliges 256-bit-Geheimnis `s`, dazu Rolle, Rechte, ggf. Ablauf. Der QR-Code enthält Kurzcode und `s`.
2. Relay speichert nur den Tag `HMAC(Kurzcode, "kissenpost-invite-v1")`, Ablauf (24 h), `used=false`. Limit: 5 Versuche je Stunde und IP-Netz, der erste Treffer verbraucht die Einladung.
   **Der Kurzcode ist ein Treffpunkt, kein Geheimnis.** Mit 40 bit lässt er sich aus dem Tag errechnen (Server, Datenbank-Leck). Er bewirkt deshalb nie mehr als eine Beitrittsanfrage. Zugang entsteht erst in Schritt 4.
3. Eingeladene Person sendet eine Beitrittsanfrage: Name, MLS-KeyPackage und die Festlegung für die Sicherheitsnummer (siehe unten). Beim QR-Weg zusätzlich `qr_proof = HMAC(s, Anfrage)`: Damit ist bewiesen, dass das Gerät den QR-Code gesehen hat, und der Server kann die Anfrage nicht fälschen. Relay markiert `used=true` (einmalig).
4. **Gerät der gepflegten Person bestätigt den Beitritt** (Name + Sicherheitsnummer anzeigen, *Zulassen/Ablehnen*) und schickt ein MLS-Welcome. Beim Kurzcode ist der Vergleich der Sicherheitsnummer Pflicht (kein „Überspringen“). Beim QR-Weg mit gültigem `qr_proof` ist er freiwillig. Ohne diese Bestätigung kein Zugang – ein abgefangener Code reicht nicht. Im Prototyp umgesetzt: Warte-Bildschirm beim Eingeladenen, Beitrittsanfrage-Karte auf „Heute“ der gepflegten Person.
5. Zurückgezogene/benutzte/abgelaufene Einladungen: Relay antwortet einheitlich `invite_invalid` (keine Unterscheidung nach außen).
6. Wiederbeitritt nach Entfernen/Ablauf: nur mit **neuer** Einladung; das alte Geräte-Credential ist in der Kreis-Sperrliste (signiert von der gepflegten Person) und wird beim Commit abgelehnt.

## Bilder, Sprachnachrichten, Dokumente
Liegen nur auf den Endgeräten. Der Relay ist Zwischenstation, weil Geräte selten gleichzeitig online sind: Er hält die verschlüsselte Datei, bis alle Geräte der Gruppe den Empfang bestätigt haben, und löscht sie dann sofort, spätestens nach 30 Tagen (`BLOB_RETENTION_DAYS`). Profilfotos (160 px) stecken direkt im verschlüsselten Kreis-Dokument. Die App fragt nie nach der Kamera: Bilder kommen aus der Fotoauswahl des Systems, QR-Codes scannt die Kamera-App des Handys.

## Temporärer Zugang
- Eigene Gruppe `temp:{id}` mit nur gepflegter Person + Gast. Andere Kreisdaten werden **nie** für den Gast verschlüsselt.
- Ablaufzeit liegt signiert in der Gruppe. Bei Ablauf: Gerät der gepflegten Person entfernt den Gast (Commit) und löscht die Gruppe; Relay verweigert ab Ablauf jede Zustellung an das Gast-Gerät (`membership_expired`).
- Gast-App löscht bei Ablauf (lokaler Timer + Serverantwort) Datenbank und Schlüssel. Ehrlich: bereits gesehene Inhalte können nicht „zurückgeholt“ werden – deshalb sieht der Gast nur Minimales (Status ohne Notiz, Besuchsregeln, eigener Chat).

## Sicherheitsnummer
12 Ziffern in 3er-Gruppen, erzeugt per Commit-Reveal (Short Authentication String wie bei ZRTP und der Matrix-Geräteprüfung), umgesetzt in `core/src/safety.rs`:

1. Gerät B (tritt bei oder wird geprüft) wählt einen Zufallswert und sendet nur die Festlegung `commit(key_b, nonce_b)`.
2. Gerät A antwortet mit `key_a` und `nonce_a`.
3. Gerät B legt `key_b` und `nonce_b` offen, A prüft sie gegen die Festlegung.
4. Beide zeigen dieselben 12 Ziffern aus allen vier Werten und dem Vorgang (Einladungs-Tag oder Gruppen-ID).

Warum nicht einfach ein Hash über beide Schlüssel: Bei 12 Ziffern könnte ein böswilliger Server Schlüssel durchprobieren, bis beide Seiten dieselbe Zahl sehen (etwa eine Million Versuche je Seite). Mit der Festlegung hat er genau einen Versuch mit der Chance 1 zu 10¹². Beim Beitritt laufen die Schritte über `/v1/invites` (Anfrage, Antwort, Offenlegung), bei einer späteren Prüfung über die bestehende Gruppe. Jede Prüfung ergibt eine neue Nummer. Prüfung persönlich oder am Telefon; Status „geprüft“ wird lokal gespeichert, Änderung des Schlüssels setzt ihn zurück und warnt.

## Speicherung auf dem Gerät
SQLCipher (AES-256), Schlüssel im Hardware-Speicher. App-Sperre (Biometrie/PIN, lokal), Auto-Sperre nach 15 Min, 1 Std, 4 Std oder nie (wie im Prototyp, bei Pflegenden Standard 1 Std). Screenshots in sensiblen Bereichen (Tagebuch, Wiki, Ordner) optional sperren (Android FLAG_SECURE, iOS Abdecken im App-Switcher). Mitteilungsinhalte standardmäßig verborgen.

## Wiederherstellung
- **12 Wörter**: eigene deutsche Wortliste mit **genau 2048 Wörtern** (4–8 Buchstaben, ohne Umlaute/ß, keine Verwechslungen, ersten 4 Buchstaben eindeutig), 128 bit Entropie + 4 bit Prüfsumme (BIP-39-Verfahren). Daraus per HKDF der Backup-Schlüssel. Die Liste liegt in `core/assets/wordlist_de.txt` und wird beim Bauen geprüft (Anzahl, Zeichen, Präfix-Eindeutigkeit). Vor dem Start einmal von einem Menschen gegenlesen lassen (Rechtschreibung, unpassende Wörter), danach nie mehr ändern.
- **Backup**: verschlüsselter Snapshot aller Dokumente + Geräteliste auf dem Relay (`/v1/backups`), XChaCha20-Poly1305. **Ohne Bilder, Sprachnachrichten und Dateien:** Die liegen nur auf den Endgeräten und kommen nach einer Wiederherstellung von den anderen Geräten des Kreises. Die App erneuert das Backup mindestens monatlich, sonst löscht der Relay es nach 400 Tagen.
- **Vertrauenspersonen**: Shamir-Secret-Sharing (k = ⌈n/2⌉ von n) des Backup-Schlüssels, jeder Anteil an das Gerät der Vertrauensperson verschlüsselt. Einzelne Anteile verraten nichts.

## Exporte
- `.kissenpost`: JSON-Snapshot → Argon2id (m=64 MiB, t=3, p=1, 16 B Salt) → XChaCha20-Poly1305. Kopf: Version, Salt, Nonce, KDF-Parameter.
- Arztbericht-PDF: lokal erzeugt; Passwortschutz mit AES-256 (PDF 2.0, R6). Passwort nie mit dem PDF zusammen versenden (UI-Hinweis).

## Server-Härtung
TLS 1.3, HSTS, nur Ciphertext + minimale Metadaten (Gruppen-IDs zufällig, Geräte-IDs zufällig), keine Nutzernamen/E-Mails/Telefonnummern. IP-Adressen nicht speichern (keine Zugriffslogs; für Limits nur ein gesalzener Hash im Arbeitsspeicher, das Salz wechselt bei jedem Neustart). Rate-Limits, Größenlimits (Nachricht 64 KB, Blob 25 MB). Admin-Zugang nur per SSH-Schlüssel, Port 22 möglichst auf die eigene Adresse beschränkt (besser: nur über WireGuard). Versionen festgeschrieben (`tool/pin.sh`, Dependabot). Automatische Sicherheitsupdates. Backups verschlüsselt (restic), Wiederherstellung quartalsweise testen.

## Recht & Prozesse
DSGVO Art. 9 (Gesundheitsdaten): Datenschutz-Folgenabschätzung, Verzeichnis, AV-Vertrag mit Hetzner, Datenschutzerklärung. **Medizinprodukt-Frage (MDR)** prüfen lassen: App dokumentiert und kommuniziert, stellt **keine Diagnosen** und gibt keine Therapieempfehlungen (Puls-Hinweis bleibt neutral). Apple: Antrag *Critical Alerts Entitlement*. Externer Penetrationstest + Krypto-Review vor dem Start.

## Hinweis zum Prototyp
Der HTML-Prototyp verschlüsselt seinen lokalen Speicher mit WebCrypto (AES-GCM, nicht exportierbarer Schlüssel in IndexedDB). Das ist **nur Demo-Niveau**. Einladungscodes, Rotation, Sperrlisten und Gruppen sind dort simuliert.
