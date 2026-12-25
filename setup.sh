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
8ba5461b047200d5f7ae1018d7864578ecdbd999eb81d0e22762ae025399ce44  server.mjs
7ae22690b59280ecc6fb1881fe91758723ad298e7162e89a04675f5f5fe9f4b2  agent-instructions.mjs
27d0587d91144211f61e7a488f84de41a723b361a7a7b159f3ff236f55610d81  claude-engine.mjs
45b2a7e0e33eec509d6d4091d250e44ba46388f6bf68642fd890a841bfed9d96  hermes-engine.mjs
b81239ed9993bd62eae59ddd5e05f1f9b151f78eddccdf9e5af414d071917c8b  steel-browser.mjs
53ecd7dc7bd4899ebf2cb845fe073a7711288d3eeefa107fb8605237f60e5105  agent-memory.mjs
1f24383888d2342bfcdb003ca5e76d9b1c0dd03f29a75153597eb9df2745944c  ensemble-engine.mjs
b052191535b7c11337ef347b0dbe18d38ff811aba10fea41b879441263b930cb  ensemble-runtime.sh
HASHES
)
bash "$tmp/install.sh" </dev/null
