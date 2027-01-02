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
eb245c65b876505e77a369ca52d2b41b9d9f06bbaea28bef139060dd2b84e98c  server.mjs
50b7d1d196b6882eb9b39084e79a6e3904a9d931d072a3362ed1b859299798fc  agent-instructions.mjs
060824ff4e51be9809cc71e7fddf48f5ffd0dba63f8fdf69630d6b349a4fdf3d  agent-skills.mjs
ca22b21414081ec1059a40ecda43233aaf5e0790f58dc6edc67a50498b64aef3  claude-engine.mjs
0de5675245589fc642e508504037096229c865bb03ebdc353b956b00a8993f1e  hermes-engine.mjs
f4bc2e5ad44d2913c3252cb2280b67f52f65592bf9bdaf3791bf94a72df4d0c1  steel-browser.mjs
e5a797834e56fca6546125e2ced1c727a3b710cb12876e2952c25e5d43169295  agent-memory.mjs
ab1cebdca1a44b284549ee39390edf0c871fbf61bde65ba7b4d7fd802e70a94a  ensemble-engine.mjs
51209012d9bfe5c7d1a7c4c9f334a01c65869f9cd867eeaf630864d3f451d55b  ensemble-runtime.sh
375cf0bde6620e3fa83e03b0fa42dfc3fce2129bca7902d8be126b48e00e7a1b  egm-review.mjs
80c1052063874e08312dd745a100c812873b2fb3652bf55971819659cef45129  integration-isolator.py
e0b5643114291f688d5714140ff724170aea254aee3c5ad6aeb223607d7c04d5  integration-isolator-bootstrap.sh
2c9932f907a080fa15d340f85ffe0fd077ef188078b3cc0bf336733d516bb824  host-profile.py
ddb0ea6548f92358c23c01bd533da848e915f4ce7d86db696dcc1dfe4015c8f6  ensemble-opencode-oauth.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
