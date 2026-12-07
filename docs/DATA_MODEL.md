# Datenmodell

Alle geteilten Daten sind **Automerge-Dokumente**, je Gruppe (siehe `ARCHITECTURE.md`). IDs: ULID. Zeiten: ISO 8601 UTC, Anzeige in Lokalzeit. Typen in TypeScript-Notation; in Rust als `serde`-Structs, in Dart per Bridge generiert.

## Gruppe `core`
```ts
Circle { id; patientId; name?: string; createdAt }
Member { id; displayName; relation?: string; role: 'patient'|'carer'|'temp';
         rights: 'alles'|'standard'|'wenig'|'temp'; color: 0..7; photo?: bytes /* 160 px JPEG, direkt im Dokument */;
         phone?: string /* für Notruf per SMS oder Anruf ohne Internet, nur im verschlüsselten Dokument */;
         availability?: 'Verfügbar'|'Unterwegs'|'Ab 18 Uhr'|'Brauche Pause'|'Nicht erreichbar';
         verifiedBy: Record<memberId, boolean>; joinedAt; expiresAt? }
Status { patientId; level: 'ruhe'|'wenig'|'kurz'|'gut'|'crash'; battery: 0..10;
         validUntil?: string; note?: string; voiceAllowed: boolean;
         openFor?: { type: 'anruf'|'nachricht'|'besuch'; until }; updatedAt; updatedBy }
Request { id; patientId; icon; text; voice?: BlobRef; to: 'alle'|memberId;
          takerId?: memberId; createdAt; expiresAt?; doneAt? }
RequestSettings { defaultTo: 'alle'|memberId; expiryMin: 30|60|120|240|0 }
Task { id; title; when: 'Heute'|'Morgen'|'Diese Woche'|'Ohne Termin'|string; byId;
       assigneeId?; state: 'open'|'taken'|'doing'|'done'; doneAt? }
ShopItem { id; name; qty?; cat: 'Apotheke'|'Lebensmittel'|'Drogerie'|'Sonstiges';
           urgent: boolean; buyerId?; done: boolean }
ShopMeta { pushedAt }
PlanBlock { id; date; from: 'HH:MM'; to: 'HH:MM'; level; title }
WeekSlot { date; slot: 0..3; level }
Event { id; date; at; title; who; icon }
WikiSection { id; icon; title; body; updatedAt }
VisitRules { maxMin: 5|10|15|30; leise; duft; dimm; ankuendigen; kurz: boolean }
Handover { id; fromId; to: 'alle'|memberId; text; at }
Med { id; name; dose; times: 'HH:MM'[] }
MedLog { medId; date; time; byId; at }           // Schlüssel medId|date|time
Deadline { id; title; date; assigneeId?; done }
Doc { id; name; blobId; addedBy; addedAt }
Question { id; text; byId; appointmentId }
Note { id; byId; text?; voice?: BlobRef; share: 'privat'|'alle'|memberId[]; at }
Feed { id; icon; text; at; kind }                // abgeleitet, nicht synchronisiert nötig
ChatMessage { id; threadId; fromId; text?; voice?: BlobRef & { transcript?: string }; image?: BlobRef; at }
```
**Dateien (`BlobRef`):** Bilder, Sprachnachrichten und Dokumente liegen nur auf den Endgeräten. Der Server reicht sie verschlüsselt durch und löscht sie, sobald alle Geräte der Gruppe den Empfang bestätigt haben, spätestens nach 30 Tagen. Fehlt einem Gerät eine Datei (lange offline, neues Gerät), fordert es sie bei einem anderen Gerät der Gruppe neu an. Dateien sind nicht Teil des Server-Backups.

**Aufteilung nach Rechten:** `Med`, `MedLog`, `Deadline`, `Doc` und `Question` gehören in die Gruppe `full` (nur Stufe „Alles“), nicht in `core`. Siehe `ARCHITECTURE.md`.

Hinweis: `Note.share='privat'` wird **nicht** in `core` gespeichert, sondern nur lokal; Notizen an Einzelpersonen in `dm`-Gruppen.

## Gruppe `diary`
```ts
DiaryEntry { date; erschoepfung; schmerz; fog; ortho; schlaf: 0..10;
             pulseLying?; pulseStanding?; pem: boolean; fluidL; salt; uprightH }
HealthSample { at; pulse?; steps? }              // aus Apple Health/Health Connect
```

## Gruppen `lite`/`temp`
Gespiegelte Teilmengen, geschrieben vom Gerät der gepflegten Person: `StatusLite { level; label; battery?; updatedAt }`, `VisitRules`, `ChatMessage`. Bei `temp` zusätzlich `TempGrant { memberId; expiresAt; signature }`.

## Nur lokal (nie synchronisiert)
```ts
DevicePrefs { theme: 'nacht'|'tag'|'swd'|'swh'; scale: 0..3; animPatient; animCarer;
  navLabels; sound: 'ton'|'vibration'|'lautlos'; notif: {status, req, chat, quiet};
  lock: {app, hide}; autoLockMin; font: 'atk'|'lex'|'dys'|'sys'; lineHeight;
  tts; lefty; haptic; dimInRest; emMode: 'halten'|'doppelt';
  ways: {voice, widget, loc, crash}; health: {on, stepLimit}; restScreenDim }
Outbox { id; groupId; ciphertext; priority: 'urgent'|'normal'; createdAt; tries }
PrivateNotes, Drafts, VerificationState
```

## Abgeleitete Regeln
- Bitte sichtbar, wenn `!doneAt && (expiresAt == null || now < expiresAt)`.
- Ruhezeit = `level in {ruhe, crash}`.
- Medikament fällig, wenn `time <= now` und kein `MedLog`.
- Farbe eines Mitglieds eindeutig: beim Setzen prüfen; Konflikt (zwei setzen gleichzeitig) → später gesetzte Farbe wird auf nächste freie verschoben.
