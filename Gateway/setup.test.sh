#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
export HOME=$(mktemp -d)
trap 'OPENED_ACTION=stop bash Gateway/install.sh >/dev/null 2>&1 || true; rm -rf "$HOME"' EXIT
source Gateway/installer-test-fixture.sh
opened_installer_fixture "$PWD" "$HOME/installer"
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
export OPENED_FOREGROUND=1 OPENED_IOS=0 OPENED_HOST=127.0.0.1
timeout 2 bash setup.sh > "$HOME/out" || [[ $? == 124 ]]
grep -q '^https://127.0.0.1:8787#oc1[.]' "$HOME/out"
cmp Gateway/server.mjs "$dir/server.mjs"
cmp Gateway/integration-isolator.py "$HOME/.local/share/openedchat/integration-isolator.py"
test "$(cat "$HOME/.local/share/openedchat/integration-state/codex/workspace-root")" = "$HOME/work"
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

export OPENED_IOS=1 OPENED_XCODE="$HOME/My Xcode.xip"
printf '#!/bin/bash\necho "Swift version 6.4.4"\n' > "$HOME/bin/swift"
cat > "$HOME/bin/xtool" <<'MOCK'
#!/bin/bash
set -eu
case "$*" in
  --version) echo 'xtool 1.26.0' ;;
  'sdk status') if [[ -f "$HOME/imports" ]]; then echo Installed; else echo 'Not installed'; fi ;;
  'sdk install '*)
    [[ "$3" == "$OPENED_XCODE" && "$4" == --slim && -f "$3" ]]
    echo imported >> "$HOME/imports" ;;
  *) exit 1 ;;
esac
MOCK
chmod +x "$HOME/bin/"{swift,xtool}
try_setup() {
  timeout 2 bash setup.sh > "$HOME/out" 2>&1 || [[ $? == 124 ]]
  grep -Fq "$OPENED_HOST#oc1.system." "$HOME/out"
}
try_setup
grep -q 'Xcode.xip' "$HOME/out"
printf 'xar!fixture' > "$OPENED_XCODE"
try_setup
try_setup
[[ $(wc -l < "$HOME/imports") == 1 ]]
printf '#!/bin/bash\nexit 1\n' > "$HOME/bin/xtool"
try_setup
grep -q 'Codex продолжит работу' "$HOME/out"
echo 'Optional SDK, repeat setup and tool failure checks passed'

# Default launch is detached; a repeated invocation shows the same pairing
# link, restart reuses the saved address, and stop releases the lock.
unset OPENED_FOREGROUND
export OPENED_IOS=0 OPENED_HOST=https://8787-test.sbx.sandboxes-cloud.docker.com
bash setup.sh > "$HOME/out"
grep -Fq "$OPENED_HOST#oc1.system." "$HOME/out"
# Avoid the fake downloader, use Node to exercise the actual HTTP gateway.
node -e 'fetch("http://127.0.0.1:8787/health").then(r=>r.json()).then(x=>{if(!x.ok)process.exit(1)})'
bash setup.sh > "$HOME/out"
grep -q 'уже запущен' "$HOME/out"
unset OPENED_HOST
OPENED_ACTION=restart bash setup.sh > "$HOME/out"
grep -Fq "https://8787-test.sbx.sandboxes-cloud.docker.com#oc1.system." "$HOME/out"
OPENED_ACTION=stop bash setup.sh > "$HOME/out"
grep -q 'остановлен' "$HOME/out"
echo 'Detached supervisor, address memory and stop checks passed'
