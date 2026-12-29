#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in install.sh server.mjs agent-instructions.mjs agent-skills.mjs claude-engine.mjs hermes-engine.mjs ensemble-engine.mjs ensemble-runtime.sh steel-browser.mjs agent-memory.mjs egm-review.mjs; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
44f10623dbab5c4e23e27fd34d370a26b7a2ab37eace3a0de50d7b9546cda9e2  install.sh
2c649c797e2fd5749e0978f8a94510cb54afc9ed0b12840eccabfc8fae0a2332  server.mjs
320b93f423ec293f6cef024d202d4093f409dedf4126ad485090e9eec69ee361  agent-instructions.mjs
438282225d856f2ba0744193c48a85ee7cdc5925a350dceddc10bdb33116db7c  agent-skills.mjs
f525d20426c050ebe5d648afc1d578ad56f27ef1edd9192636293d57395a62b6  claude-engine.mjs
76bdafa02e3c1d6404291584f44cc67b1cc8345f9a58166089e649f325810154  hermes-engine.mjs
c5c20858b423ba866f42dd73ab327589d4ac8d2427d1732374e1079a562f6661  steel-browser.mjs
68d268d77f455a5fb04e8eb03db9c6c3aab2cdd1e82538b0fea68b05c33b9fa2  agent-memory.mjs
99f653b0229be072b4f439e730a83a6a9f0cd50c4a047d21f5f24ecdced9bf08  ensemble-engine.mjs
41504b6c53c909c21d51b448ca6938d475e2421b414e85b053bc2be034e74172  ensemble-runtime.sh
2a70b42b3a6d03bb8ae2eaa3f676c42a6f6ce7a1823d49c11bc424edc3f5dbd4  egm-review.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
