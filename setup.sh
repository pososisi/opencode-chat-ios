#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in install.sh server.mjs agent-instructions.mjs agent-skills.mjs claude-engine.mjs hermes-engine.mjs ensemble-engine.mjs ensemble-runtime.sh steel-browser.mjs agent-memory.mjs egm-review.mjs integration-isolator.py integration-isolator-bootstrap.sh; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
6eda44ae67f139cd292bcff37ce029c551c9a097bd451df524025cb3c15ec497  install.sh
c8769a83b3b553ee8b65f9b282a32c251aab888a33d63a701fb71f47b9596a4d  server.mjs
4da7c5a3d695c93c46ac4604577d889732740ab81691e84bafc84627637d3a08  agent-instructions.mjs
e8da557b7d1c28ba232a284492a49a9d29891d620aecab9ee5f4a7d5d506640b  agent-skills.mjs
085783594dc4daec69fc16997c7ef0bb1c33784ba63be08c6e1192cba6954e6c  claude-engine.mjs
76bdafa02e3c1d6404291584f44cc67b1cc8345f9a58166089e649f325810154  hermes-engine.mjs
73d6a742ac2b978f93d1458cebcebe746cde24571978e5b2bac734a1b110949a  steel-browser.mjs
68d268d77f455a5fb04e8eb03db9c6c3aab2cdd1e82538b0fea68b05c33b9fa2  agent-memory.mjs
eabeb15f1dc2e14efd99544d9007b955c8b8d5ec5de40cdae94259b71f82ee2f  ensemble-engine.mjs
41504b6c53c909c21d51b448ca6938d475e2421b414e85b053bc2be034e74172  ensemble-runtime.sh
375cf0bde6620e3fa83e03b0fa42dfc3fce2129bca7902d8be126b48e00e7a1b  egm-review.mjs
20090be71efd16aa25585940d47350e88b4a672bd88c25540e13af9ff495166d  integration-isolator.py
e7371d618cde5ff49df17b351daba7520365eb3a2a3a5300148a882224a31560  integration-isolator-bootstrap.sh
HASHES
)
bash "$tmp/install.sh" </dev/null
