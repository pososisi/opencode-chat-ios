#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in install.sh server.mjs agent-instructions.mjs claude-engine.mjs hermes-engine.mjs ensemble-engine.mjs ensemble-runtime.sh steel-browser.mjs agent-memory.mjs; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
ad153a92f7ef092c0bd44bf0730015f86bae0a786f1edb435668c9caf825b223  install.sh
73f15cb2568d8d7ca7055f29e0b2e8e09ffa1990c00d27b8c6238fced0eb8b4f  server.mjs
be052da20e825f4cc664283e6ab8eac7d8b3250a73d9524e069a6fa8d0e2b47c  agent-instructions.mjs
27d0587d91144211f61e7a488f84de41a723b361a7a7b159f3ff236f55610d81  claude-engine.mjs
80a7491a7d20fb1cec33a5f8effe8d71df5474623be4fffae1e5be86a9f2663d  hermes-engine.mjs
b81239ed9993bd62eae59ddd5e05f1f9b151f78eddccdf9e5af414d071917c8b  steel-browser.mjs
53ecd7dc7bd4899ebf2cb845fe073a7711288d3eeefa107fb8605237f60e5105  agent-memory.mjs
f041830fce6d2171e8180086a4763490727e217a84864131bd2cfad33e93e31e  ensemble-engine.mjs
b052191535b7c11337ef347b0dbe18d38ff811aba10fea41b879441263b930cb  ensemble-runtime.sh
HASHES
)
bash "$tmp/install.sh" </dev/null
