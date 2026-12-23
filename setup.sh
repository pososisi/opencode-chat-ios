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
e50f400b95d09e384284fc4a6a799a6aeda889f2a95a0b467967e243373911c4  install.sh
1d8fb7c8742e2cf72faf804c8f09b7e2368437f959427e1f35c240c7e1580392  server.mjs
cd962bc7e80ecf63e332b0a92c318401770eee0509fa92614206ed0dae8d3ad9  agent-instructions.mjs
95110044e44c07e3f2f160ed2b0aa7653d20cb4d100f8175345a9866e4200f96  claude-engine.mjs
caf0ec816a0e46d2255ee17a25e45bdd05cbc768124590835c664e8c24704c7b  hermes-engine.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
