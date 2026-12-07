#!/usr/bin/env bash
# Setzt die Adresse dieses Servers in die Installationsseite ein.
#
# Die Adresse steht absichtlich nicht im Repo und nicht in den Dateien, die GitHub baut.
# Nach dem Hochladen eines neuen Pakets nach deploy/install/ einmal ausführen:
#   cd ~/kissenpost/deploy && ./install_seite.sh
# Mehrfaches Ausführen schadet nicht.
set -euo pipefail
cd "$(dirname "$0")"

[ -f .env ] || { echo "Die Datei .env fehlt. Bitte zuerst ./einrichten.sh ausführen." >&2; exit 1; }
DOMAIN="$(grep -E '^DOMAIN=' .env | cut -d= -f2-)"
if ! [[ "$DOMAIN" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?\.[a-z]{2,}$ ]] || [ "$DOMAIN" = "relay.example.de" ]; then
  echo "In .env steht keine gültige Adresse (DOMAIN=...)." >&2
  exit 1
fi
[ -f install/index.html ] || { echo "In install/ liegt noch kein Paket (index.html fehlt)." >&2; exit 1; }

for f in install/index.html install/manifest.plist; do
  [ -f "$f" ] || continue
  sed -i "s/__ADRESSE__/$DOMAIN/g" "$f"
done
chmod -R a+rX install

if grep -rqs "__ADRESSE__" install/index.html install/manifest.plist; then
  echo "Der Platzhalter ließ sich nicht ersetzen." >&2
  exit 1
fi
echo "Fertig. Installationsseite: https://$DOMAIN/install/"
[ -f install/manifest.plist ] || echo "Hinweis: Dieses Paket enthält keine iPhone-Version."
