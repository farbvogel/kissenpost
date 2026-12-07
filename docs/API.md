# Relay-API (`kissenpost-relay`)

Basis: `https://relay.kissenpost.de/v1` (Platzhalter). JSON, außer Blobs (`application/octet-stream`). Alle Inhalte sind Ciphertext. Der Server kennt keine Namen.

## Anmeldung (ohne Passwort)
- `POST /devices` `{ deviceId, identityKey, platform, pushToken? }` → `201`
- `POST /auth/challenge` `{ deviceId }` → `{ nonce }`
- `POST /auth/verify` `{ deviceId, signature("kissenpost-auth-v1" || nonce) }` → `{ token, expiresIn: 900 }` (Bearer, 15 Min). Der feste Vorsatz trennt Anmelde-Signaturen von allen anderen Signaturen desselben Schlüssels. Die Nonce wird erst nach gültiger Signatur verbraucht.
- `PUT /devices/me/push` `{ pushToken, platform }`
- `DELETE /devices/{deviceId}` (eigene oder von gepflegter Person signierte Entfernung)

## MLS
- `POST /keypackages` `[base64...]` (Vorrat von 20 hochladen)
- `GET /keypackages/{deviceId}` → ein KeyPackage (wird verbraucht)
- `POST /groups` `{ groupId }`
- `POST /groups/{groupId}/messages` `{ epoch, ciphertext, priority: 'urgent'|'normal', kind: 'app'|'commit'|'welcome', to?: deviceId[] }` → `{ seq }`
  - Commits werden nur angenommen, wenn `epoch` passt (Server erzwingt lineare Reihenfolge, 409 bei Konflikt → Client holt nach und wiederholt).
- `GET /groups/{groupId}/messages?after={seq}&limit=500`
- `POST /groups/{groupId}/snapshots` (verschlüsselter Snapshot), `GET .../snapshots/latest`

## Echtzeit
`GET /stream` (WebSocket, Bearer). Server sendet `{ type:'new', groupId, seq, priority }`. Client holt dann per REST. Heartbeat 30 s.

## Einladungen
- `POST /invites` `{ inviteId, tag: HMAC, expiresAt, groupId }` (nur Gerät der gepflegten Person)
- `POST /invites/redeem` `{ tag, encryptedKeyPackage }` → `202` oder `404 invite_invalid` (einheitlich für falsch/benutzt/zurückgezogen/abgelaufen)
- `GET /invites/{inviteId}/requests` (gepflegte Person holt Beitrittsanfragen)
- `DELETE /invites/{inviteId}` (zurückziehen)
- Rate-Limit Redeem: 5/h pro IP-Netz (nur als gesalzener Hash im Arbeitsspeicher). Der erste Treffer verbraucht die Einladung.
- Sicherheitsnummer (Commit-Reveal, siehe SECURITY.md): Die Anfrage enthält die Festlegung, die gepflegte Person antwortet mit `PUT /invites/{inviteId}/reply`, das beitretende Gerät holt die Antwort mit `POST /invites/reply { tag }` und legt mit `POST /invites/reveal { tag, payload }` offen.

## Mitgliedschaften (Ablauf)
- `PUT /groups/{groupId}/members/{deviceId}` `{ expiresAt? }` (signiert von gepflegter Person)
- Nach `expiresAt`: jede Anfrage dieses Geräts zur Gruppe → `410 membership_expired`

## Blobs (Fotos, Sprachnachrichten, Dokumente)
- `POST /blobs` → `{ blobId }` (max. 25 MB, bereits clientseitig verschlüsselt)
- `GET /blobs/{blobId}`, `DELETE /blobs/{blobId}`
- Aufbewahrung: bis gelöscht oder Gruppe gelöscht.

## Backups
- `PUT /backups/{backupId}` (backupId = HKDF aus Wiederherstellungsschlüssel, Server kann sie nicht zuordnen)
- `GET /backups/{backupId}`

## Push
- iOS (APNs, Token-Auth .p8): `apns-push-type: alert`, `mutable-content: 1`, Payload nur `{ g: groupId, s: seq, u: 1? }`. Notification Service Extension holt & entschlüsselt. Notruf: `interruption-level: critical` (Entitlement nötig) + `sound.critical = 1`.
- Android (FCM HTTP v1): **data-only**, `priority: high`, gleicher Payload. App zeigt lokal an (Kanal `emergency` für Notrufe).
- Desktop: WebSocket solange App läuft (Autostart).
- Notruf: Wiederholung alle 60 s bis eine Bestätigung (`kind: app` mit Typ ack) eingeht, max. 10 Min.

## PostgreSQL (Kurz)
```sql
create table devices (id uuid primary key, identity_key bytea not null, platform text, push_token text, created_at timestamptz default now());
create table keypackages (id bigserial primary key, device_id uuid references devices on delete cascade, kp bytea not null);
create table groups (id uuid primary key, epoch bigint not null default 0, created_at timestamptz default now());
create table group_members (group_id uuid references groups on delete cascade, device_id uuid references devices on delete cascade, expires_at timestamptz, primary key (group_id, device_id));
create table messages (group_id uuid references groups on delete cascade, seq bigserial, epoch bigint, kind text, priority text, ciphertext bytea not null, created_at timestamptz default now(), primary key (group_id, seq));
create table invites (id uuid primary key, group_id uuid references groups on delete cascade, tag bytea unique not null, expires_at timestamptz not null, used boolean default false, revoked boolean default false, attempts int default 0);
create table invite_requests (invite_id uuid references invites on delete cascade, payload bytea not null, created_at timestamptz default now());
create table blobs (id uuid primary key, group_id uuid references groups on delete cascade, size int, data_path text, created_at timestamptz default now());
create table backups (id bytea primary key, data bytea not null, updated_at timestamptz default now());
```
Aufräumen: Nachrichten älter als 30 Tage löschen, sobald ein neuerer Snapshot existiert.

## Fehlercodes
`400 bad_request`, `401 unauthorized`, `404 invite_invalid`, `409 epoch_conflict`, `409 last_admin`, `409 exists`, `410 membership_expired`, `413 too_large`, `429 rate_limited`, `507 quota`.

Grenzen je Gerät und Stunde: 3000 Nachrichten, 300 Notrufe (eigenes Kontingent), 200 Blobs. Je Kreis höchstens 5 GB Dateien. WebSocket-Verbindungen enden nach 12 Stunden, der Client meldet sich neu an. Limits je IP gelten bei IPv6 für das ganze /64-Netz.


## Umgesetzt im Server (Stand 0.2.0)
Alle Pfade unter `/v1`. Anmeldung: `Authorization: Bearer TOKEN` (15 Min gültig).

| Methode und Pfad | Wer | Zweck |
|---|---|---|
| GET /health | alle | 200 wenn Datenbank erreichbar |
| GET /install/device-id | alle, 30/h je IP | Profil, mit dem ein iPhone seine Geräte-ID meldet (nur wenn `PUBLIC_HOST` gesetzt ist) |
| POST /install/device-id | iPhone | Antwort des iPhones. Leitet auf die Anzeige weiter, speichert nichts |
| GET /install/device-id/show?u= | alle | Zeigt die Geräte-ID zum Kopieren |
| POST /devices | alle, 10/h je IP | Gerät mit Ed25519-Schlüssel und optionalem Push-Token anmelden |
| PUT /devices/me/push | Gerät | Push-Token setzen oder löschen (`null`) |
| DELETE /devices/me?dissolve= | Gerät | Gerät abmelden, Mitgliedschaften fallen weg. Letzter Admin eines Kreises mit weiteren Mitgliedern: `409 last_admin`, mit `dissolve=true` wird der Kreis samt Nachrichten und Dateien gelöscht |
| POST /auth/challenge, POST /auth/verify | alle | Anmeldung per Signatur, ergibt Token |
| POST /keypackages | Gerät | bis 100 je Aufruf, höchstens 200 vorrätig |
| GET /keypackages/{device} | Gerät, 60/h | ein KeyPackage holen und verbrauchen. Das letzte bleibt liegen und wird mehrfach ausgegeben (last resort) |
| POST /groups | Gerät | Gruppe anlegen, Ersteller ist Admin |
| PUT /groups/{id}/members/{device} | Admin | aufnehmen, `{ "expires_at": RFC3339?, "admin": bool }` |
| DELETE /groups/{id}/members/{device} | Admin oder das Gerät selbst | entfernen, letzter Admin nicht möglich (409) |
| POST /groups/{id}/messages | Mitglied | `{ epoch, ciphertext, priority, kind, to?, notify? }`, Welcome braucht `to`. Commits nur von Mitgliedern ohne Ablaufzeit. `epoch` ist der Commit-Zähler des Servers, nicht die MLS-Epoche: Verwirft ein Gerät einen ungültigen Commit, zählt es trotzdem weiter, sonst könnte ein einzelnes Mitglied den Kreis blockieren |
| PUT /backups/{id} | Gerät, 6/h | bis 8 MB, ohne Bilder und Dateien |
| GET /groups/{id}/messages?after=&limit= | Mitglied | ohne Nachrichten, die an andere Geräte adressiert sind |
| POST /groups/{id}/blobs | Mitglied | Rohdaten bis 25 MB, ergibt `blob_id` |
| GET /blobs/{id} | Mitglied der Gruppe | |
| POST /blobs/{id}/ack | Mitglied der Gruppe | Empfang bestätigen (nach dem Speichern auf dem Gerät). Haben alle aktiven Geräte bestätigt, löscht der Server die Datei sofort, sonst nach `BLOB_RETENTION_DAYS` (Standard 30) |
| DELETE /blobs/{id} | Hochladendes Gerät oder Admin | |
| PUT /invites/{id}/reply | Ersteller der Einladung | `{ payload }`, genau einmal, erst nach dem Einlösen |
| POST /invites/reply | alle, 240/h je IP-Netz | `{ tag }` → `{ payload }` oder `204`, solange keine Antwort da ist |
| POST /invites/reveal | alle, 20/h je IP-Netz | `{ tag, payload }` → `202`, genau einmal, erst nach der Antwort |
| GET /invites/{id}/requests | Ersteller der Einladung | `{ requests: [...], reveals: [...] }` |
| PUT /backups/{hex64} | Gerät, 20/h | verschlüsseltes Backup ablegen |
| GET /backups/{hex64} | alle, 20/h je IP | für die Wiederherstellung auf neuem Gerät |
| POST /invites | Admin | Ablauf höchstens 24 h |
| POST /invites/redeem | alle, 5/h je IP | einmalig, sonst `invite_invalid` |
| GET /invites/{id}/requests | Ersteller | Beitrittsanfragen abholen |
| DELETE /invites/{id} | Ersteller | zurückziehen |
| GET /stream | Gerät | WebSocket, `{ type: "new", group_id, seq, priority }` oder `{ type: "resync" }` |

Push: `notify: false` schickt stille Synchronisation. `priority: "urgent"` wird bei iOS als kritische (falls genehmigt) oder dringliche Mitteilung gesendet, bei Android mit hoher Priorität. Commits lösen keinen Push aus. Ungültige Push-Tokens werden automatisch gelöscht.
Aufräumen stündlich: Einladungen 1 Tag nach Ablauf, Beitrittsanfragen nach 2 Tagen, abgelaufene Mitgliedschaften nach 30 Tagen, Nachrichten nach `MESSAGE_RETENTION_DAYS` (Standard 90).
