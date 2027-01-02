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
# Simulate only the external toolchain processes. The installer still runs
# its actual compile/execute + manifest smoke, creates its real fingerprint
# checker, and verifies the owner-provided archive/status. A version-only
# mock used to fail at native compiler verification before reaching the SDK.
cat > "$HOME/bin/swift" <<'MOCK'
#!/bin/bash
set -euo pipefail
if [[ "$*" == --version ]]; then echo 'Swift version 6.4.4'; exit 0; fi
[[ "$#" == 12 && "$1" == package && "$2" == --cache-path && -d "$3" &&
   "$4" == --config-path && -d "$5" && "$6" == --security-path && -d "$7" &&
   "$8" == --scratch-path && -d "$9" && "${10}" == --manifest-cache &&
   "${11}" == none && "${12}" == dump-package ]]
[[ -x "$SWIFT_EXEC" && "$("$SWIFT_EXEC" --version)" == 'Swift version 6.4.4' ]]
grep -Fxq 'let package = Package(name: "OpenedNativeSmoke")' Package.swift
grep -Fxq 'import PackageDescription' Package.swift
echo manifest >> "$HOME/native-smoke-events"
printf '{"name":"OpenedNativeSmoke"}\n'
MOCK
cat > "$HOME/bin/swiftc" <<'MOCK'
#!/bin/bash
set -euo pipefail
if [[ "$*" == --version ]]; then echo 'Swift version 6.4.4'; exit 0; fi
[[ "$#" == 5 && "$1" == -module-cache-path && -d "$2" &&
   "$3" == */native-smoke/smoke.swift && "$4" == -o && "$5" == "${3%.swift}" ]]
grep -Fxq 'print(42)' "$3"
# The lifecycle test fixture is not a real compiler; the opt-in
# xtool-native-real test covers binary compilation/SwiftPM on real Swift.
cat > "$5" <<'SMOKE'
#!/bin/bash
printf '42\n'
SMOKE
chmod 700 "$5"
echo compile >> "$HOME/native-smoke-events"
MOCK
# Never leave a failing fixture able to contact a package repository.
cat > "$HOME/bin/apt-get" <<'MOCK'
#!/bin/bash
echo 'Unexpected package access in installer lifecycle fixture' >&2
exit 99
MOCK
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
chmod +x "$HOME/bin/"{swift,swiftc,xtool,apt-get}
try_setup() {
  timeout 2 bash setup.sh > "$HOME/out" 2>&1 || [[ $? == 124 ]]
  grep -Fq "$OPENED_HOST#oc1.system." "$HOME/out"
}
try_setup
grep -q 'Xcode.xip' "$HOME/out"
grep -Fq 'Native Swift compiler and SwiftPM manifest verified.' "$HOME/out"
ios="$dir/ios"
[[ -s "$ios/native-ready" && -x "$ios/bin/opened-native-check" ]]
"$ios/bin/opened-native-check"
printf 'compile\nmanifest\n' > "$HOME/native-smoke-expected"
cmp "$HOME/native-smoke-expected" "$HOME/native-smoke-events"
check_status=0
bash "$dir/setup-ios.sh" check > "$HOME/check" || check_status=$?
[[ "$check_status" == 3 ]]
grep -Fxq @toolsReady "$HOME/check"
printf 'xar!fixture' > "$OPENED_XCODE"
try_setup
try_setup
[[ $(wc -l < "$HOME/imports") == 1 ]]
bash "$dir/setup-ios.sh" check > "$HOME/check"
grep -Fxq @toolsReady "$HOME/check"
grep -Fxq @archiveAvailable "$HOME/check"
"$ios/bin/opened-native-check"
[[ $(grep -c '^compile$' "$HOME/native-smoke-events") == 3 ]]
[[ $(grep -c '^manifest$' "$HOME/native-smoke-events") == 3 ]]
printf '#!/bin/bash\nexit 1\n' > "$HOME/bin/xtool"
if "$ios/bin/opened-native-check"; then
  echo 'Stale toolchain readiness unexpectedly accepted' >&2
  exit 1
fi
try_setup
[[ ! -e "$ios/native-ready" ]]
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
