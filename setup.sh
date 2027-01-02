#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in install.sh server.mjs agent-instructions.mjs agent-skills.mjs claude-engine.mjs hermes-engine.mjs ensemble-engine.mjs ensemble-opencode-oauth.mjs ensemble-runtime.sh steel-browser.mjs agent-memory.mjs egm-review.mjs integration-isolator.py integration-isolator-bootstrap.sh host-profile.py; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
d60e902d797b21adbf7988898af284ef53999847ffff3e88a8e8aea48083b8b1  install.sh
e2e095d1c412cebed856d5927d9a844ef85267e34f5fef98e52d340709cb3788  server.mjs
98a03900a58f5b7581342c665be41531feb20a14c47a156779664854f23654d5  agent-instructions.mjs
82b8291d3f8f2dbde9a297f6552a5633d835e44fd4733239e5d6faa5c1e78050  agent-skills.mjs
aa6f25037fbc3f0ef7116817aa38032126a2c97c8da58179fe12e55699050159  claude-engine.mjs
8ce7396a9812047ae61bc05dcd974f2f7136ae037aadd82a38f2d2ca38f85ebf  hermes-engine.mjs
75b32aeeb5205239c5b8e8f1de6191fdb15388e4dddd829125ca2e982367cc62  steel-browser.mjs
e5a797834e56fca6546125e2ced1c727a3b710cb12876e2952c25e5d43169295  agent-memory.mjs
db6d8a95690a2ae12b6cf16f13494331dea3b4d58c21ae0ad7fc5e3ec33f1723  ensemble-engine.mjs
51209012d9bfe5c7d1a7c4c9f334a01c65869f9cd867eeaf630864d3f451d55b  ensemble-runtime.sh
375cf0bde6620e3fa83e03b0fa42dfc3fce2129bca7902d8be126b48e00e7a1b  egm-review.mjs
77dabe1b4fe2af76ab652910c2b22ae4d3905ebe23b8822f44f47d956cfe1c2a  integration-isolator.py
e0b5643114291f688d5714140ff724170aea254aee3c5ad6aeb223607d7c04d5  integration-isolator-bootstrap.sh
2c9932f907a080fa15d340f85ffe0fd077ef188078b3cc0bf336733d516bb824  host-profile.py
ddb0ea6548f92358c23c01bd533da848e915f4ce7d86db696dcc1dfe4015c8f6  ensemble-opencode-oauth.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
