#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in install.sh server.mjs agent-instructions.mjs claude-engine.mjs hermes-engine.mjs steel-browser.mjs agent-memory.mjs; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
fd98fac0bad3a2a0f3324e40d310f6bb42eb2d35d62ca760adb48a96520a25be  install.sh
7fbb070d4b212119a87fb71b5d5e66854dd8dd36b7cc198efa183f794f75034b  server.mjs
4e2db8d15732fa1ffc4af6e3d93cd8186b2ca812fd8159022362d04bdb3c4d71  agent-instructions.mjs
380ae5d914077f00ea0aca167dcdfeffd5cbb252f5183e11cf5dcc29c929f2d9  claude-engine.mjs
17cd6d2ab447c28a58a29ce6ed18e5915f136d9d6c752fa50345f94482bf6e30  hermes-engine.mjs
8d30b19aa19c1e7fb969ed85c33706e18eb2685ee34db90127d5de0ab8854698  steel-browser.mjs
53ecd7dc7bd4899ebf2cb845fe073a7711288d3eeefa107fb8605237f60e5105  agent-memory.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
