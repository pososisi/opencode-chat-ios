#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
source Gateway/installer-test-fixture.sh
opened_installer_fixture "$PWD" "$tmp/installer"
export HOME="$tmp/home" OPENED_HOST=https://fixture.invalid OPENED_IOS=0
mkdir -p "$HOME/bin"
export PATH="$HOME/bin:$PATH"
trap 'OPENED_ENGINE=claude OPENED_ACTION=stop bash Gateway/install.sh >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT
cat > "$HOME/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ "$2" == https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/* ]]
src="${2##*/}"
[[ "$2" != */Gateway/* ]] || src=Gateway/"$src"
cp "$SRC/$src" "$4"
MOCK
cat > "$HOME/bin/claude" <<'MOCK'
#!/usr/bin/env bash
echo 'Claude fixture; no provider access'
MOCK
chmod +x "$HOME/bin/"*
export GATEWAY_PORT="$(node -e 'const s=require("node:net").createServer();s.listen(0,"127.0.0.1",()=>{console.log(s.address().port);s.close()})')"
bash claude-setup.sh start > "$tmp/start"
grep -q 'https://fixture.invalid#oc1.system.' "$tmp/start"
cmp Gateway/integration-isolator.py "$HOME/.local/share/openedchat/integration-isolator.py"
test "$(cat "$HOME/.local/share/openedchat/integration-state/claude/workspace-root")" = "$HOME/work"
bash claude-setup.sh stop >/dev/null
# FREE wrapper downloads/checks the new helper; no actual router exists in this fixture.
bash opencode-free-setup.sh stop >/dev/null
echo 'Claude installer and OpenCode FREE checksum wrapper: OK'
