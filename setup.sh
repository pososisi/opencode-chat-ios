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
37ccb6114fadd9bed8b7307c4b6860c0c57a5dc2ad8e6bcee7604ef21e3e195d  server.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
