#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in install.sh server.mjs; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
70ecc1888ffb684512c9cf5a6ff13def565374895340e4077d6e1acee355d18b  install.sh
466de63114ef81f11af74cf3f19bb4ec765cfd0f3af90098947ad6cc33813c95  server.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
