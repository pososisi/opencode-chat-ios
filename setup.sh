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
695cb4cf8bf3278e7727eee01b7b957f3b3c13df85979fa84401c75a645c0e95  install.sh
15f72ea76d64ac4378e319bf8e8294cc8195f4553d3e3e32daf0d580ac7ffbda  server.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
