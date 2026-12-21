#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export SRC="$PWD"
export HOME=$(mktemp -d)
trap 'rm -rf "$HOME"' EXIT
mkdir "$HOME/bin"
export PATH="$HOME/bin:$PATH"
cat > "$HOME/bin/curl" <<'MOCK'
#!/bin/bash
set -eu
cp "$SRC/Gateway/${2##*/}" "$4"
if [[ ${CORRUPT:-} ]]; then echo bad >> "$4"; fi
MOCK
chmod +x "$HOME/bin/curl"
if CORRUPT=1 bash setup.sh >/dev/null 2>&1; then exit 1; fi
[[ ! -e "$HOME/.opened-chat" ]]
dir="$HOME/.opened-chat/personal"
mkdir -p "$dir/node_modules/.bin"
cat > "$dir/node_modules/.bin/codex" <<'JS'
#!/usr/bin/env node
require("readline").createInterface({input:process.stdin}).on("line",s=>{
  const {id}=JSON.parse(s)
  if(id) console.log(JSON.stringify({id,result:{}}))
})
JS
chmod +x "$dir/node_modules/.bin/codex"
export OPENED_HOST=127.0.0.1
timeout 2 bash setup.sh > "$HOME/out" || [[ $? == 124 ]]
grep -q '^https://127.0.0.1:8787#oc1[.]' "$HOME/out"
cmp Gateway/server.mjs "$dir/server.mjs"
echo 'Setup and download integrity checks passed'
for target in 'https://8787-test.sbx.sandboxes-cloud.docker.com' 'https://proxy.example.org'; do
  export OPENED_HOST="$target"
  timeout 3 bash setup.sh > "$HOME/out" || [[ $? == 124 ]]
  bind=127.0.0.1
  if [[ "$target" == *docker.com ]]; then bind=0.0.0.0; fi
  grep -Fxq "Opened Chat listening on $bind:8787" "$HOME/out"
  grep -Fq "$target#oc1.system." "$HOME/out"
done
echo 'Docker and standard proxy checks passed'
