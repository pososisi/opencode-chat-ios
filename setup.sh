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
27eb9e0cf3409577cb81a79e0a9528fad4b2acbbf6b21936200e3514e760472c  server.mjs
78d778c71d0595a473081e5f833e94b9e101edf0524d02b9184bff3afb3ea47a  agent-instructions.mjs
95110044e44c07e3f2f160ed2b0aa7653d20cb4d100f8175345a9866e4200f96  claude-engine.mjs
caf0ec816a0e46d2255ee17a25e45bdd05cbc768124590835c664e8c24704c7b  hermes-engine.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
