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
7ead40018a8b5dd6e4f8a49a41c33ffb3fa27e95e7d35f08209becfbd9e5b708  install.sh
db1fb7f90cc02422b06a0954d92b483c4898b81a49eb3539bdb6dd17b5d09e5d  server.mjs
1547d0588a00a5d6bfce975eaabeea03c9868f7b4d615f50925139f437954e82  agent-instructions.mjs
95110044e44c07e3f2f160ed2b0aa7653d20cb4d100f8175345a9866e4200f96  claude-engine.mjs
caf0ec816a0e46d2255ee17a25e45bdd05cbc768124590835c664e8c24704c7b  hermes-engine.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
