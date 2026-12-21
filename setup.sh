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
95157e1580c8e74b96bbfba362c12bfd9268e307212298585066e02f4e17e6c1  install.sh
209483bc5a4cb8c00b44fa76c33c2833ae091ac0ca3f467817ec5c00660b17e9  server.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
