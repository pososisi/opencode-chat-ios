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
07005351f487056b7a2b52d5d76778d58ca7bbc54f634a9ef11e8678276b4177  install.sh
8d0e19feeee9da8676effe250180ddeecb48470f11e04aaee925cdcd4f05c964  server.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
