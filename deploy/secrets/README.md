# Geheime Schlüssel für Push

Hier liegen auf dem Server (nie im Repo, nie per E-Mail):

- `apns.p8` Schlüssel für Apple Push (developer.apple.com, Keys)
- `fcm.json` Dienstkonto für Firebase Cloud Messaging (Android)

Rechte setzen, damit nur der Relay sie lesen kann:

```bash
sudo chown 10001:10001 apns.p8 fcm.json
sudo chmod 400 apns.p8 fcm.json
```

Ablauf siehe `../SERVER_EINRICHTEN.md`, Schritt 11.
