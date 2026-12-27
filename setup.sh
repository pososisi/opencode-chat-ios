#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in install.sh server.mjs agent-instructions.mjs agent-skills.mjs claude-engine.mjs hermes-engine.mjs ensemble-engine.mjs ensemble-runtime.sh steel-browser.mjs agent-memory.mjs; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
f82bdecf1c6e20bb839bb6bac05cbac9c6835b66ded89ce88776a3d4b1649604  install.sh
1a0617c4e16b14dfdc3c49c872cbb59aee6b7afa0310758810ceae73f452b174  server.mjs
3bf317d1b1cc0c426cfa89cf36d09d3f714d22dd967f08cabb58d5163fe26228  agent-instructions.mjs
fe6e7ca73b8bf8937b3d3b2e5aac4ac716322a0c7d3efaf9c3160021b3d0edce  agent-skills.mjs
9077c6ad70fef2ef387b2b6e1354c749db06873f854894033acf8df9ab4dbbb4  claude-engine.mjs
81d32c0fece6b1ae1272380f44a7e186711af49478d81c2b7d5d6c02058e5f52  hermes-engine.mjs
63ec52020a5632c368728b5d7b108b0dc97c5cffff122605c3b4dbb258cf461e  steel-browser.mjs
fdd84a9950c4f9ee6eda2e399fdc1202540ae14aab39d2284844720a35626ed1  agent-memory.mjs
f041830fce6d2171e8180086a4763490727e217a84864131bd2cfad33e93e31e  ensemble-engine.mjs
b052191535b7c11337ef347b0dbe18d38ff811aba10fea41b879441263b930cb  ensemble-runtime.sh
HASHES
)
bash "$tmp/install.sh" </dev/null
