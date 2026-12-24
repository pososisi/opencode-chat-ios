#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in install.sh server.mjs agent-instructions.mjs claude-engine.mjs hermes-engine.mjs ensemble-engine.mjs steel-browser.mjs agent-memory.mjs; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
81b5d481361f587881ee3bbd6821d407293f58bf874c050a1933497b1d7409dd  install.sh
77e30ea4d3c7958dc0e572d0093d2be9b92a42234dc176b3c4ab4b3f57304860  server.mjs
040af6998e9ae3c1c9060361a763e784d529f082bc32678f1e22f8421c8cbef3  agent-instructions.mjs
27d0587d91144211f61e7a488f84de41a723b361a7a7b159f3ff236f55610d81  claude-engine.mjs
7d336d372604d8d4e0f5b4a3156466fbc996f23c516bd71e30c821f9abaac645  hermes-engine.mjs
3220944ee0d326a9a02dbd944c090b21d83747e11f6971511745eafd53745dd1  steel-browser.mjs
53ecd7dc7bd4899ebf2cb845fe073a7711288d3eeefa107fb8605237f60e5105  agent-memory.mjs
6b8210c15949c1e8971fcd0071399963c3083d41c01916abbeb84a43b84ee38b  ensemble-engine.mjs
HASHES
)
bash "$tmp/install.sh" </dev/null
