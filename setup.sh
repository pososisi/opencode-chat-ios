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
209483bc5a4cb8c00b44fa76c33c2833ae091ac0ca3f467817ec5c00660b17e9  server.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
