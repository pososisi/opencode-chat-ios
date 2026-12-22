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
88fe572cb894af37e6fc55fdc57f8bcf663c6899e6feb4090c2b469d0f20ad39  install.sh
bf59a111c0894eb2186932ba0bf4bcb1374b582e5a065b0e1a354c4e2dc5e782  server.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
