#!/usr/bin/env bash
# Schreibt alle Versionen fest (Lieferkette):
#   1. Cargo.lock für core und server, pubspec.lock für die App
#   2. Docker-Images per Digest (docker-compose.yml, Dockerfile, backup.sh)
#   3. GitHub-Actions per Commit-Hash (ci.yml)
# Einmal ausführen, Ergebnis ansehen (git diff) und einchecken. Danach hält Dependabot alles aktuell.
# Braucht: cargo, git, perl. Docker (mit buildx) und Flutter sind optional.
# Ohne Zugriff auf Docker Hub: SKIP_IMAGES=1 ./tool/pin.sh (Images später festschreiben).
set -euo pipefail
cd "$(dirname "$0")/.."

need() { command -v "$1" >/dev/null || { echo "Fehlt: $1" >&2; exit 1; }; }
need cargo; need git; need perl

echo "1/3 Lockfiles"
(cd core && cargo generate-lockfile)
(cd server && cargo generate-lockfile)
if command -v flutter >/dev/null; then (cd app && flutter pub get); else echo "  Flutter nicht gefunden: app/pubspec.lock später mit 'flutter pub get' erzeugen"; fi

echo "2/3 Docker-Images"
if ! command -v docker >/dev/null || ! docker buildx version >/dev/null 2>&1; then
  echo "  Docker mit buildx fehlt: Images bleiben auf ihren Tags. Später erneut ausführen." >&2
  SKIP_IMAGES=1
fi
pin_image() { # Datei, Image mit Tag
  [ -n "${SKIP_IMAGES:-}" ] && return 0
  local file="$1" image="$2" digest
  digest="$(docker buildx imagetools inspect "$image" --format '{{.Manifest.Digest}}')"
  [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]] || { echo "Kein Digest für $image" >&2; exit 1; }
  IMG="$image" DIG="$digest" perl -pi -e 's/\Q$ENV{IMG}\E(\@sha256:[0-9a-f]{64})?(?=\s|$)/$ENV{IMG}\@$ENV{DIG}/g' "$file"
  grep -q "$image@$digest" "$file" || { echo "$image nicht in $file gefunden" >&2; exit 1; }
  echo "  $image -> $digest"
}
pin_image deploy/docker-compose.yml postgres:16
pin_image deploy/docker-compose.yml caddy:2
pin_image server/Dockerfile rust:1-bookworm
pin_image server/Dockerfile debian:bookworm-slim
pin_image deploy/backup.sh debian:bookworm-slim

echo "3/3 GitHub-Actions"
pin_action() { # owner/repo, Tag
  local repo="$1" tag="$2" sha file found=0
  # Bei annotierten Tags zeigt die Zeile mit ^{} auf den Commit
  sha="$(git ls-remote "https://github.com/$repo" "refs/tags/$tag" "refs/tags/$tag^{}" | sort -k2 -r | head -n1 | cut -f1)"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || { echo "Kein Commit für $repo@$tag" >&2; exit 1; }
  for file in .github/workflows/*.yml; do
    grep -q "uses: *$repo@" "$file" || continue
    REPO="$repo" SHA="$sha" TAG="$tag" perl -pi -e 's/(uses:\s*\Q$ENV{REPO}\E)\@\S+.*/$1\@$ENV{SHA} # $ENV{TAG}/' "$file"
    grep -q "$repo@$sha" "$file" && found=1
  done
  [ "$found" = 1 ] || { echo "$repo in keinem Workflow gefunden" >&2; exit 1; }
  echo "  $repo@$tag -> $sha"
}
pin_action actions/checkout v4
pin_action subosito/flutter-action v2
pin_action actions/setup-java v4
pin_action actions/upload-artifact v4
pin_action actions/download-artifact v4
pin_action ReactiveCircus/android-emulator-runner v2

echo "Fertig. Bitte prüfen und einchecken:  git diff && git add -A && git commit -m 'Versionen festschreiben'"
