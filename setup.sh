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
582e9813e447c454262108d203566cf48f44a0b92e31ab3a639943f7b2cd8643  install.sh
f043e0c02fcd35fe282c5465201255c531f604741499b1f644443303f6cc7d25  server.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
