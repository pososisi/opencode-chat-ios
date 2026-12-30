#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in opencode-install.sh integration-isolator.py integration-isolator-bootstrap.sh; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
3816e8ab53bbd6af27674ace16e2ba5a1e16524a34b6c2fdc13ee7458861b8ad  opencode-install.sh
20090be71efd16aa25585940d47350e88b4a672bd88c25540e13af9ff495166d  integration-isolator.py
e7371d618cde5ff49df17b351daba7520365eb3a2a3a5300148a882224a31560  integration-isolator-bootstrap.sh
HASHES
)
bash "$tmp/opencode-install.sh" "$@"
