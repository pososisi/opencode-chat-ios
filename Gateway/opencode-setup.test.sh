#!/usr/bin/env bash
set -euo pipefail
testdir=$(mktemp -d)
repo="$(cd "$(dirname "$0")/.." && pwd)"
source "$repo/Gateway/installer-test-fixture.sh"
opened_installer_fixture "$repo" "$testdir/installer"
manager="$PWD/Gateway/opencode-install.sh"
export HOME="$testdir/home"
mkdir "$HOME"
export OPENED_OPENCODE_STATE="$testdir/state" OPENED_PROJECTS_ROOT="$HOME/work"
export OPENCODE_PUBLIC_URL=https://example.invalid OPENCODE_PASSWORD=fixture_only_1234567
export OPENCODE_PORT=$(python3 - <<'PY'
import socket
s=socket.socket()
s.bind(("127.0.0.1",0))
print(s.getsockname()[1])
PY
)
trap 'bash "$manager" stop >/dev/null 2>&1 || :; rm -rf "$testdir"' EXIT
export PATH="$testdir:$PATH"
cat > "$testdir/opencode" <<'PY'
#!/usr/bin/env python3
import os,sys,http.server,base64
assert os.getcwd()==os.path.join(os.environ["OPENED_PROJECTS_ROOT"],"new-project")
class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        token=base64.b64encode(("opencode:"+os.environ["OPENCODE_PASSWORD"]).encode()).decode()
        mode=os.environ.get("OPENED_TEST_AUTH_MODE","strict")
        supplied=self.headers.get("Authorization")
        authorized=supplied == "Basic "+token
        if mode=="ignore": authorized=True
        if mode=="any-password": authorized=bool(supplied)
        if not authorized:
            self.send_error(401)
            return
        data={"/api/info":b'{"version":"2.5.0"}',"/api/project":b"[]"}.get(self.path)
        if data is None: self.send_error(404);return
        self.send_response(200);self.end_headers();self.wfile.write(data)
http.server.HTTPServer(("127.0.0.1",int(sys.argv[-1])),Handler).serve_forever()
PY
chmod +x "$testdir/opencode"
bash "$manager" start
cmp "$(dirname "$manager")/integration-isolator.py" "$HOME/.local/share/openedchat/integration-isolator.py"
for engine in opencode opencode-free; do
  test "$(cat "$HOME/.local/share/openedchat/integration-state/$engine/workspace-root")" = "$HOME/work"
done
bash "$manager" start | grep -Fq "Authentication verified"
bash "$manager" status
test "$(cat "$OPENED_OPENCODE_STATE/address")" = "$OPENCODE_PUBLIC_URL"
test "$(stat -c %a "$OPENED_OPENCODE_STATE/password")" = 600
test "$(stat -c %a "$OPENED_OPENCODE_STATE")" = 700
test "$(cat "$OPENED_OPENCODE_STATE/password")" = "$OPENCODE_PASSWORD"
bash "$manager" stop
! bash "$manager" status
# Both bad backends serve the correct authenticated JSON. The manager must
# reject them nevertheless, terminate the process it started and never save
# a usable public address/password for an unprotected server.
for mode in ignore any-password; do
    export OPENED_OPENCODE_STATE="$testdir/$mode" OPENED_TEST_AUTH_MODE="$mode"
    if bash "$manager" start >"$testdir/$mode.log" 2>&1; then
        echo "Installer accepted unsafe authentication: $mode" >&2
        exit 1
    fi
    grep -Fq 'OpenCode authentication could not be verified' "$testdir/$mode.log"
    ! bash "$manager" status
    test ! -e "$OPENED_OPENCODE_STATE/process"
    test ! -e "$OPENED_OPENCODE_STATE/address"
    test ! -e "$OPENED_OPENCODE_STATE/password"
done
echo "OpenCode manager test passed."
