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
5c67fe263d2308303864ef4ad30ac2827cf54144020af312e8e0b8c39e4ec39c  install.sh
bf59a111c0894eb2186932ba0bf4bcb1374b582e5a065b0e1a354c4e2dc5e782  server.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
