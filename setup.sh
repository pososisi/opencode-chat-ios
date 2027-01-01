#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(id -u) != 0 ]] || { echo "Use a dedicated non-root Linux account." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
base=https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/Gateway
for file in install.sh server.mjs agent-instructions.mjs agent-skills.mjs claude-engine.mjs hermes-engine.mjs ensemble-engine.mjs ensemble-runtime.sh steel-browser.mjs agent-memory.mjs egm-review.mjs integration-isolator.py integration-isolator-bootstrap.sh host-profile.py; do
  curl -fsS "$base/$file" -o "$tmp/$file"
done
(cd "$tmp" && sha256sum -c - <<'HASHES'
429ce17b5e9fd8e03b0f84d1053931468492c547b3ac60548c1a809b5e01f8a0  install.sh
daec3e005a182c14897bd0100ec04986868fed3d8da8f00596362115bf952212  server.mjs
78b6c3685d003889877cd298a791a2d3cd68ec88ffa376fc8a87efc518910ea7  agent-instructions.mjs
e8da557b7d1c28ba232a284492a49a9d29891d620aecab9ee5f4a7d5d506640b  agent-skills.mjs
085783594dc4daec69fc16997c7ef0bb1c33784ba63be08c6e1192cba6954e6c  claude-engine.mjs
76bdafa02e3c1d6404291584f44cc67b1cc8345f9a58166089e649f325810154  hermes-engine.mjs
03a08e68bfcfbd2cd935b8235a05b7c6fd8cc1e4b267534103360d8d27cec0ec  steel-browser.mjs
68d268d77f455a5fb04e8eb03db9c6c3aab2cdd1e82538b0fea68b05c33b9fa2  agent-memory.mjs
3cfba46746e1d690fad4a1be39fd3fc0d58f8c59534871438f3f18ccf0ddc63e  ensemble-engine.mjs
6a8c293a31260f652ae54beb2ab4da8d06cb8abe062a87f805698bb6855ffa0c  ensemble-runtime.sh
375cf0bde6620e3fa83e03b0fa42dfc3fce2129bca7902d8be126b48e00e7a1b  egm-review.mjs
c3652eceb52fdd8a51615da03030db6a0305dfa11dd77ddf2eb4bbf18b7c5383  integration-isolator.py
e0b5643114291f688d5714140ff724170aea254aee3c5ad6aeb223607d7c04d5  integration-isolator-bootstrap.sh
d2b0b3a7147087dd522aec0a5315986380487e62797ca241f29f3a5098c58937  host-profile.py
HASHES
)
bash "$tmp/install.sh" </dev/null
