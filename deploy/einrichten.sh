#!/usr/bin/env bash
# Kurzweg für SERVER_EINRICHTEN.md, Schritte 6, 8, 9, 10 und 12:
# Docker installieren, .env anlegen, Relay bauen und starten, prüfen, tägliche Sicherung eintragen.
#
# Aufruf auf dem Server, als Benutzer kp, im Ordner deploy/:
#   ./einrichten.sh
# Mehrfach ausführbar: Vorhandenes (Docker, .env, Sicherung) bleibt, wie es ist.
set -euo pipefail
cd "$(dirname "$0")"
HERE="$(pwd)"

say()  { printf '\n\033[1m%s\033[0m\n' "$*"; }
warn() { printf '\033[33mHinweis:\033[0m %s\n' "$*"; }
die()  { printf '\033[31mFehler:\033[0m %s\n' "$*" >&2; exit 1; }
ask()  { local a; read -r -p "$1 [j/N] " a; [[ "$a" =~ ^[jJyY] ]]; }

[ "$(id -u)" -ne 0 ] || die "Bitte nicht als root ausführen, sondern als Benutzer kp (Schritt 5)."
[ -f docker-compose.yml ] && [ -f ../server/Dockerfile ] || die "Bitte im Ordner deploy/ des Kissenpost-Codes ausführen."
[ -f ../server/Cargo.lock ] || die "server/Cargo.lock fehlt. Siehe SERVER_EINRICHTEN.md, Schritt 7."
command -v sudo >/dev/null || die "sudo fehlt."
sudo -v

# ---------- Docker ----------
say "1/6 Docker"
if ! command -v docker >/dev/null; then
  sudo apt-get update -qq
  sudo apt-get install -y -qq curl ca-certificates openssl dnsutils >/dev/null
  curl -fsSL https://get.docker.com | sudo sh
  echo '{"log-driver":"local","log-opts":{"max-size":"10m","max-file":"3"}}' | sudo tee /etc/docker/daemon.json >/dev/null
  sudo systemctl restart docker
  sudo usermod -aG docker "$USER"
  echo "Docker installiert."
else
  echo "Docker ist schon da: $(docker --version)"
fi
# Bis zum nächsten Login gilt die Gruppe docker noch nicht: so lange mit sudo
if docker info >/dev/null 2>&1; then DOCKER=(docker); else DOCKER=(sudo docker); fi
"${DOCKER[@]}" compose version >/dev/null || die "docker compose fehlt."

# ---------- Arbeitsspeicher ----------
say "2/6 Arbeitsspeicher"
mem_mb=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
swap_mb=$(awk '/SwapTotal/ {print int($2/1024)}' /proc/meminfo)
echo "RAM ${mem_mb} MB, Auslagerung ${swap_mb} MB"
if [ "$mem_mb" -lt 3500 ] && [ "$swap_mb" -lt 1000 ]; then
  warn "Unter 4 GB RAM kann das erste Bauen abbrechen."
  if ask "2 GB Auslagerungsdatei anlegen (empfohlen)?"; then
    sudo fallocate -l 2G /swapfile && sudo chmod 600 /swapfile && sudo mkswap /swapfile >/dev/null && sudo swapon /swapfile
    grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab >/dev/null
    echo "Auslagerungsdatei aktiv."
  fi
fi

# ---------- .env ----------
say "3/6 Einstellungen (.env)"
if [ -f .env ] && grep -qE '^POSTGRES_PASSWORD=.+' .env && ! grep -q '^DOMAIN=relay.example.de' .env; then
  echo ".env ist schon ausgefüllt, bleibt unverändert."
else
  domain=""
  while ! [[ "$domain" =~ ^[a-z0-9]([a-z0-9.-]*[a-z0-9])?\.[a-z]{2,}$ ]]; do
    read -r -p "Adresse des Servers, z. B. relay.deinedomain.de: " domain
    domain="$(echo "$domain" | tr '[:upper:]' '[:lower:]' | sed 's#^https\?://##; s#/.*$##')"
  done
  pw="$(openssl rand -hex 32)"
  umask 077
  sed -e "s/^DOMAIN=.*/DOMAIN=$domain/" -e "s/^POSTGRES_PASSWORD=.*/POSTGRES_PASSWORD=$pw/" env.example > .env
  chmod 600 .env
  echo ".env angelegt (Passwort zufällig erzeugt, nur in dieser Datei)."
fi
DOMAIN="$(grep -E '^DOMAIN=' .env | cut -d= -f2-)"

# ---------- DNS ----------
say "4/6 DNS für $DOMAIN"
ip_me="$(curl -4 -fsS --max-time 10 https://ifconfig.co 2>/dev/null || true)"
ip_dns="$(getent ahostsv4 "$DOMAIN" | awk 'NR==1{print $1}' || true)"
echo "Server: ${ip_me:-unbekannt}   DNS: ${ip_dns:-kein Eintrag}"
if [ -z "$ip_dns" ] || [ "$ip_dns" != "$ip_me" ]; then
  warn "Der DNS-Eintrag zeigt noch nicht auf diesen Server (Schritt 3). Ohne ihn bekommt Caddy kein Zertifikat."
  ask "Trotzdem starten? Caddy versucht es später von selbst erneut." || die "Abgebrochen. DNS eintragen, warten, dann erneut ausführen."
fi

# ---------- Starten ----------
say "5/6 Bauen und starten (beim ersten Mal 5 bis 15 Minuten)"
chmod +x backup.sh check.sh
"${DOCKER[@]}" compose up -d --build
echo "Warte auf den Relay ..."
for _ in $(seq 1 60); do
  if "${DOCKER[@]}" compose ps relay --format '{{.Health}}' 2>/dev/null | grep -q healthy; then break; fi
  sleep 5
done
"${DOCKER[@]}" compose ps
"${DOCKER[@]}" compose logs relay 2>/dev/null | tail -n 5

# Zertifikat abwarten (bis zu 2 Minuten)
for _ in $(seq 1 24); do
  curl -fsS --max-time 5 "https://$DOMAIN/v1/health" >/dev/null 2>&1 && break
  sleep 5
done

# ---------- Prüfen ----------
say "6/6 Prüfen"
if [ "${DOCKER[0]}" = sudo ]; then sudo ./check.sh || true; else ./check.sh || true; fi

line="30 3 * * * $HERE/backup.sh >> /var/log/kissenpost-backup.log 2>&1"
if sudo crontab -l 2>/dev/null | grep -qF "$HERE/backup.sh"; then
  echo "Tägliche Sicherung ist schon eingetragen."
elif ask "Tägliche Sicherung um 3:30 Uhr eintragen (Schritt 12)?"; then
  (sudo crontab -l 2>/dev/null || true; echo "$line") | sudo crontab -
  echo "Eingetragen. Sicherungen liegen in /var/backups/kissenpost."
fi

say "Fertig."
echo "Adresse für die App: https://$DOMAIN"
echo "Push einrichten, sobald es die Apps gibt: SERVER_EINRICHTEN.md, Schritt 11."
[ "${DOCKER[0]}" = sudo ] && echo "Einmal ab- und wieder anmelden, dann gehen docker-Befehle ohne sudo."
exit 0
