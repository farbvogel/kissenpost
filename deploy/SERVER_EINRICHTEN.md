# Server einrichten (Hetzner, Schritt für Schritt)

Dauer: etwa 45 Minuten. Du brauchst keine Programmierkenntnisse, aber du tippst Befehle in ein Terminal.
Alles in `grauen Kästen` kopierst du genau so. Teile in GROSSBUCHSTABEN ersetzt du durch deine Werte.

**Was der Server tut:** Er reicht verschlüsselte Päckchen zwischen den Geräten des Pflegekreises weiter und weckt Handys per Push. Er kann nichts davon lesen. Namen, Telefonnummern und IP-Adressen speichert er nicht.

**Was du brauchst**
- Ein Konto bei Hetzner Cloud (console.hetzner.cloud)
- Eine eigene Domain, z. B. `deinname.de` (bei Hetzner, IONOS, INWX oder ähnlich, ab etwa 1 € im Monat)
- Einen Computer mit Terminal: Mac (Programm „Terminal“), Windows (Programm „PowerShell“), Linux

---

## 1. SSH-Schlüssel erzeugen (auf deinem Computer)

Damit meldest du dich später ohne Passwort sicher am Server an.

```bash
ssh-keygen -t ed25519 -C "kissenpost"
```
Dreimal Enter drücken (oder ein Passwort für den Schlüssel vergeben). Dann den öffentlichen Teil anzeigen:

```bash
cat ~/.ssh/id_ed25519.pub
```
Unter Windows: `type $env:USERPROFILE\.ssh\id_ed25519.pub`. Die ganze Zeile kopieren (beginnt mit `ssh-ed25519`).

## 2. Server bestellen

In der Hetzner Cloud Console:
1. Projekt anlegen, z. B. „Kissenpost“.
2. **Server hinzufügen**
   - Standort: **Falkenstein** oder **Nürnberg** (Deutschland)
   - Image: **Ubuntu 24.04**
   - Typ: kleinster Typ mit **2 vCPU und 4 GB RAM** (mit 2 GB RAM kann das erste Bauen abbrechen)
   - Netzwerk: IPv4 und IPv6 an
   - SSH-Key: **hinzufügen**, die kopierte Zeile einfügen
   - **Backups** anhaken (kostet etwa 20 % Aufpreis, lohnt sich)
   - Name: `kissenpost-relay`
3. **Firewall** anlegen (Menü „Firewalls“) und dem Server zuweisen. Eingehend erlauben:
   - TCP 22 (SSH). Hast du zu Hause eine feste IP-Adresse, erlaube Port 22 nur von dieser Adresse.
   - TCP 80 (für das Zertifikat)
   - TCP 443 (HTTPS)
   - UDP 443 (HTTP/3)
4. Die **IPv4- und IPv6-Adresse** des Servers notieren.

## 3. Domain auf den Server zeigen lassen

Beim Anbieter deiner Domain im DNS zwei Einträge anlegen:

| Typ | Name | Wert |
|---|---|---|
| A | relay | IPv4 DEINES SERVERS |
| AAAA | relay | IPv6 DEINES SERVERS |

Der Server heißt dann `relay.DEINEDOMAIN.de`. Prüfen (kann bis zu einer Stunde dauern):

```bash
ping relay.DEINEDOMAIN.de
```
Es muss die IPv4 deines Servers erscheinen. Mit Strg+C beenden.

## 4. Zum ersten Mal einloggen

```bash
ssh root@IPV4-DEINES-SERVERS
```
Bei der Frage nach dem Fingerabdruck `yes` eingeben.

## 5. Server absichern

Alles auf dem Server ausführen:

```bash
apt update && apt upgrade -y
apt install -y unattended-upgrades unzip
dpkg-reconfigure -plow unattended-upgrades
```
Bei der Frage „Ja“ wählen. Damit spielt der Server Sicherheitsupdates selbst ein.

Eigenen Benutzer anlegen und den SSH-Schlüssel übernehmen:

```bash
adduser kp
usermod -aG sudo kp
rsync --archive --chown=kp:kp ~/.ssh /home/kp
```
Für `adduser` ein starkes Passwort vergeben (brauchst du für `sudo`), die übrigen Fragen mit Enter überspringen.

**Wichtig:** Jetzt ein zweites Terminal öffnen und testen, ob das klappt:

```bash
ssh kp@IPV4-DEINES-SERVERS
```
Erst wenn das funktioniert, im ersten Terminal Root-Login und Passwörter abschalten:

```bash
printf "PermitRootLogin no\nPasswordAuthentication no\n" > /etc/ssh/sshd_config.d/10-kissenpost.conf
systemctl restart ssh
exit
```
Ab jetzt immer als `kp` einloggen.

## 6. Docker installieren

```bash
ssh kp@IPV4-DEINES-SERVERS
curl -fsSL https://get.docker.com | sudo sh
sudo usermod -aG docker kp
echo '{"log-driver":"local","log-opts":{"max-size":"10m","max-file":"3"}}' | sudo tee /etc/docker/daemon.json
sudo systemctl restart docker
exit
```
Neu einloggen, damit die Docker-Rechte gelten:

```bash
ssh kp@IPV4-DEINES-SERVERS
docker run --rm hello-world
```
Es muss „Hello from Docker!“ erscheinen.

## 7. Code auf den Server bringen

**Weg A, aus dem Download:** Auf deinem Computer im Ordner, in dem `kissenpost.zip` liegt:

```bash
scp kissenpost.zip kp@IPV4-DEINES-SERVERS:~/
```
Auf dem Server:

```bash
unzip kissenpost.zip
```
Falls ein Unterordner entsteht, in den Ordner wechseln, in dem `deploy/` und `server/` liegen.

**Weg B, aus GitHub (privates Repo):** `git clone git@github.com:DEINNAME/kissenpost.git` (vorher einen Deploy-Key im Repo hinterlegen).

**Wichtig:** Der Code muss die Datei `server/Cargo.lock` enthalten, sonst bricht das Bauen in Schritt 9 mit „Cargo.lock not found“ ab. Im gelieferten Paket ist sie schon enthalten und getestet. Erzeugt bzw. erneuert wird sie mit `tool/pin.sh` auf dem Entwicklungsrechner. Das Skript schreibt alle Versionen fest, damit niemand unbemerkt veränderte Bausteine unterschieben kann.

Dann:

```bash
cd ~/kissenpost/deploy
chmod +x backup.sh check.sh einrichten.sh
```

### Kurzweg: Schritte 6, 8, 9, 10 und 12 mit einem Befehl

```bash
./einrichten.sh
```
Das Skript installiert Docker (falls nötig), fragt nach der Adresse (`relay.DEINEDOMAIN.de`), erzeugt das Datenbank-Passwort, legt bei wenig Arbeitsspeicher auf Wunsch eine Auslagerungsdatei an, baut und startet alles, führt `check.sh` aus und trägt auf Wunsch die tägliche Sicherung ein. Es fragt einmal nach deinem `sudo`-Passwort. Du kannst es gefahrlos mehrmals ausführen.

Läuft es durch und zeigt `check.sh` überall `OK`, mach weiter mit **Schritt 11** (Push). Die Schritte 6 bis 10 unten beschreiben dasselbe von Hand, falls du jeden Schritt selbst sehen willst oder etwas schiefgeht.

## 8. Einstellungen eintragen

```bash
cp env.example .env
openssl rand -hex 32
```
Die ausgegebene Zeichenkette kopieren. Dann die Datei bearbeiten:

```bash
nano .env
```
- `DOMAIN=relay.DEINEDOMAIN.de`
- `POSTGRES_PASSWORD=` die kopierte Zeichenkette

Speichern mit Strg+O, Enter, beenden mit Strg+X. Dann die Datei schützen:

```bash
chmod 600 .env
```

## 9. Starten

```bash
docker compose up -d --build
```
Das erste Bauen dauert 5 bis 15 Minuten. Danach:

```bash
docker compose ps
```
Alle drei (`db`, `relay`, `caddy`) müssen „running“ bzw. „healthy“ zeigen. Logs ansehen:

```bash
docker compose logs -f relay
```
Erwartet: `Kissenpost Relay auf 0.0.0.0:8080`. Mit Strg+C verlassen (der Server läuft weiter).
Die Meldung `Push ist aus` ist richtig, solange Schritt 11 noch nicht erledigt ist.

## 10. Prüfen

```bash
./check.sh
```
Alle Zeilen müssen `OK` zeigen. Zusätzlich im Browser `https://relay.DEINEDOMAIN.de/v1/health` öffnen: Schloss-Symbol in der Adresszeile, leere Seite, kein Fehler.

**Der Server läuft.** Die Adresse `https://relay.DEINEDOMAIN.de` trägst du später in der App ein.

## 11. Push einrichten (sobald es die Apps gibt)

Ohne Push bekommen Pflegende Bitten und Notrufe nur, wenn die App offen ist. Für Notrufe ist das Pflicht.

### iPhone (Apple)
Voraussetzung: Apple Developer Program (siehe `docs/APPS_BAUEN.md`).
1. developer.apple.com, **Certificates, Identifiers & Profiles**, **Keys**, **+**
2. Name „Kissenpost Push“, **Apple Push Notifications service (APNs)** anhaken, bei „Configure“ Umgebung **Sandbox & Production** wählen
3. **Register**, dann **Download**. Die Datei `AuthKey_XXXXXXXXXX.p8` gibt es **nur einmal**. Sicher aufbewahren.
4. Notieren: **Key ID** (steht beim Schlüssel) und **Team ID** (oben rechts unter deinem Namen, oder unter „Membership details“)
5. Hochladen (auf deinem Computer):
   ```bash
   scp AuthKey_XXXXXXXXXX.p8 kp@IPV4-DEINES-SERVERS:~/kissenpost/deploy/secrets/apns.p8
   ```
6. In `.env` die Zeilen einkommentieren (Raute entfernen) und ausfüllen:
   ```
   APNS_KEY_FILE=/run/secrets/apns.p8
   APNS_KEY_ID=DEINE-KEY-ID
   APNS_TEAM_ID=DEINE-TEAM-ID
   APNS_TOPIC=DEINE-BUNDLE-ID   (z. B. de.deinname.kissenpost)
   APNS_SANDBOX=0
   APNS_CRITICAL=0
   ```
   `APNS_SANDBOX=1` nur, solange du die App direkt aus Xcode auf dein iPhone spielst. Für TestFlight und App Store `0`.
   `APNS_CRITICAL=1` erst, wenn Apple die kritischen Warnungen genehmigt hat. Bis dahin kommen Notrufe als „dringliche Mitteilung“, die den Fokus-Modus durchbricht, aber nicht den Stummschalter.

### Android (Google Firebase)
1. console.firebase.google.com, **Projekt hinzufügen**, Name „Kissenpost“, **Google Analytics ausschalten**
2. **Android-App hinzufügen**, Paketname wie in der App (z. B. `de.deinname.kissenpost`). Die Datei `google-services.json` brauchst du später für die App, nicht für den Server.
3. Zahnrad, **Projekteinstellungen**, **Dienstkonten**, **Neuen privaten Schlüssel generieren**. Es lädt eine JSON-Datei herunter.
4. Hochladen:
   ```bash
   scp DATEINAME.json kp@IPV4-DEINES-SERVERS:~/kissenpost/deploy/secrets/fcm.json
   ```
5. In `.env`: `FCM_SERVICE_ACCOUNT_FILE=/run/secrets/fcm.json`

### Aktivieren
```bash
cd ~/kissenpost/deploy
sudo chown 10001:10001 secrets/*.p8 secrets/*.json 2>/dev/null
sudo chmod 400 secrets/*.p8 secrets/*.json 2>/dev/null
docker compose up -d
docker compose logs relay | grep Push
```
Erwartet: `Push eingerichtet apns=true fcm=true`.

**Datenschutz-Hinweis:** Apple und Google sehen bei jedem Push nur, dass dieses Gerät eine Meldung bekommt, mit einer zufälligen Gruppen-ID und einer Zahl. Keine Inhalte, keine Namen.

## 12. Sicherungen

Hetzner-Backups (Schritt 2) sichern den ganzen Server täglich. Zusätzlich eine eigene Sicherung der Datenbank:

```bash
sudo crontab -e
```
Unten einfügen (Pfad anpassen, falls dein Ordner anders heißt):
```
30 3 * * * /home/kp/kissenpost/deploy/backup.sh >> /var/log/kissenpost-backup.log 2>&1
```
Einmal von Hand testen: `sudo ./backup.sh`. Die Sicherungen liegen in `/var/backups/kissenpost` und werden nach 14 Tagen gelöscht.

Die Sicherungen enthalten keine lesbaren Inhalte, aber Metadaten (Push-Adressen der Geräte, welche Geräte zu einem Kreis gehören). Deshalb nie unverschlüsselt vom Server kopieren. Für eine Kopie außerhalb des Servers: Hetzner Storage Box buchen und mit `restic` verschlüsselt dorthin sichern. Einmal im Quartal eine Wiederherstellung auf einem Testserver ausprobieren.

## 13. Aktualisieren

Neue Version des Codes einspielen (wie in Schritt 7), dann:

```bash
cd ~/kissenpost/deploy
docker compose up -d --build
./check.sh
```
Datenbank und Caddy sind auf eine geprüfte Version festgeschrieben. Neue Versionen schlägt Dependabot im Repo vor. Nach dem Einspielen einer neuen Code-Version:
```bash
docker compose pull db caddy && docker compose up -d
```
`postgres:16` nicht einfach auf eine neue Hauptversion ändern. Das braucht eine Sicherung und Wiederherstellung.

## 14. Datenschutz und Recht

- Im Hetzner-Konto den **Auftragsverarbeitungsvertrag** abschließen (Kundenkonto, Bereich Datenschutz).
- Server steht in Deutschland, Daten sind Ende-zu-Ende verschlüsselt, Caddy schreibt keine Zugriffslogs, der Relay speichert keine IP-Adressen.
- Für eine öffentliche App: Datenschutzerklärung, Datenschutz-Folgenabschätzung (Gesundheitsdaten) und die Fragen in `docs/REGULATORY.md`.

## 15. Wenn etwas nicht klappt

| Problem | Lösung |
|---|---|
| `check.sh`: HTTPS fehlt | DNS zeigt noch nicht auf den Server (Schritt 3) oder Ports 80/443 in der Firewall fehlen. `docker compose logs caddy` ansehen. |
| `relay` startet immer neu | `docker compose logs relay`. Meist falsches `POSTGRES_PASSWORD`. Wurde das Passwort nach dem ersten Start geändert, gilt in der Datenbank noch das alte. |
| Bauen bricht ab („Cargo.lock not found“) | `tool/pin.sh` auf dem Entwicklungsrechner ausführen, einchecken, Code neu auf den Server bringen (Schritt 7). |
| Bauen bricht ab („killed“) | Zu wenig Arbeitsspeicher. Servertyp mit 4 GB RAM wählen (in Hetzner jederzeit hochstufbar). |
| `Push ist aus`, obwohl eingerichtet | Pfade in `.env` müssen mit `/run/secrets/` beginnen, Dateien müssen in `deploy/secrets/` liegen, Rechte wie in Schritt 11 setzen. |
| SSH geht nicht mehr | In der Hetzner Console über „Konsole“ einloggen und `/etc/ssh/sshd_config.d/10-kissenpost.conf` prüfen. |
