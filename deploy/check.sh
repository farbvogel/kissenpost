#!/usr/bin/env bash
# Prüft, ob der Server von außen erreichbar und richtig eingerichtet ist.
set -uo pipefail
cd "$(dirname "$0")" || exit 1
[ -f .env ] || { echo "FEHLER: .env fehlt (SERVER_EINRICHTEN.md, Schritt 8)"; exit 1; }
DOMAIN="$(grep -E '^DOMAIN=' .env | cut -d= -f2-)"
ok=0

step() { printf '%-48s' "$1"; }
pass() { echo "OK"; }
miss() { echo "FEHLER: $1"; ok=1; }

step "Container laufen"
if [ "$(docker compose ps --status running -q | wc -l)" -ge 3 ]; then pass; else miss "docker compose ps ansehen"; fi

step "DNS zeigt auf diesen Server"
ip_dns="$(getent ahostsv4 "$DOMAIN" | awk 'NR==1{print $1}')"
ip_me="$(curl -4 -fsS https://ifconfig.co 2>/dev/null || true)"
if [ -n "$ip_dns" ] && [ "$ip_dns" = "$ip_me" ]; then pass; else miss "DNS $ip_dns, Server $ip_me"; fi

step "HTTPS mit gültigem Zertifikat"
if curl -fsS "https://$DOMAIN/v1/health" >/dev/null; then pass; else miss "docker compose logs caddy"; fi

step "Datenbank erreichbar (Health)"
if [ "$(curl -s -o /dev/null -w '%{http_code}' "https://$DOMAIN/v1/health")" = "200" ]; then pass; else miss "docker compose logs relay"; fi

step "HTTP leitet auf HTTPS um"
code="$(curl -s -o /dev/null -w '%{http_code}' "http://$DOMAIN/v1/health")"
if [ "$code" = "308" ] || [ "$code" = "301" ]; then pass; else miss "Antwort $code"; fi

step "HSTS gesetzt"
if curl -sI "https://$DOMAIN/v1/health" | grep -qi strict-transport-security; then pass; else miss "Caddyfile prüfen"; fi

step "Anmeldung ohne Schlüssel wird abgelehnt"
code="$(curl -s -o /dev/null -w '%{http_code}' "https://$DOMAIN/v1/groups/00000000-0000-0000-0000-000000000000/messages")"
if [ "$code" = "401" ]; then pass; else miss "Antwort $code"; fi

step "Push"
docker compose logs relay 2>/dev/null | grep -q "Push ist aus" && echo "aus (noch nicht eingerichtet, siehe Schritt 11)" || echo "eingerichtet"

exit $ok
