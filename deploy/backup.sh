#!/usr/bin/env bash
# Sicherung von Datenbank und Dateien. Inhalte sind ohnehin Ende-zu-Ende verschlüsselt.
# Die Datenbank enthält aber Metadaten (Push-Tokens, wer mit wem in einem Kreis ist):
# Sicherungen nur verschlüsselt vom Server kopieren, z. B. mit age oder restic.
# Täglich per cron:  30 3 * * * /home/kp/kissenpost/deploy/backup.sh >> /var/log/kissenpost-backup.log 2>&1
set -euo pipefail
umask 077
cd "$(dirname "$0")"

DEST="${BACKUP_DIR:-/var/backups/kissenpost}"
KEEP_DAYS="${KEEP_DAYS:-14}"
TS="$(date +%Y-%m-%d_%H%M)"

mkdir -p "$DEST"
chmod 700 "$DEST"

docker compose exec -T db pg_dump -U kissenpost -d kissenpost -Fc > "$DEST/db_$TS.dump"
docker run --rm -v kissenpost_blobs:/b:ro -v "$DEST":/out debian:bookworm-slim \
  tar czf "/out/blobs_$TS.tgz" -C /b .

find "$DEST" -type f -mtime +"$KEEP_DAYS" -delete
echo "$(date -Is) Sicherung fertig: $DEST (db_$TS.dump, blobs_$TS.tgz)"
