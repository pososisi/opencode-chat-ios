#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in install.sh server.mjs agent-instructions.mjs claude-engine.mjs hermes-engine.mjs; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
c0523ea01aede8d914166873f36a6c913a12828365c55adb031c4b45e3885e15  install.sh
8a7dc4d931891abcb358213d3c4fc9b54cf90a2a9d07b8cc9b9981e5d793d5f2  server.mjs
8527731ce96ce83b2ba18540c5dc3f492500e16f0c0a8a0a237c892c158b4ae7  agent-instructions.mjs
fe1ca5855b348f4016a9ad4292f3f0abff3ca0981e0041379529b8fb97f23226  claude-engine.mjs
15c9629ed4d5cb116467e62476d6db57f320f7d15510d75aad195f6b1951c9aa  hermes-engine.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
