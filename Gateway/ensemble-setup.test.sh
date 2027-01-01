#!/usr/bin/env bash
# Isolated signed gateway and actual process lifecycle, without agent inference.
set -euo pipefail
if [[ ${OPENED_TEST_ISOLATED:-0} != 1 ]]; then
  network=()
  if [[ ${OPENED_REAL_ENSEMBLE_RUNTIME:-} == install ]]; then
    # Retain only configured network proxies for the explicitly requested
    # public-source download, not provider keys or account credentials.
    for key in HTTPS_PROXY HTTP_PROXY ALL_PROXY NO_PROXY https_proxy http_proxy all_proxy no_proxy NPM_CONFIG_PROXY NPM_CONFIG_HTTPS_PROXY NPM_CONFIG_HTTP_PROXY NPM_CONFIG_NOPROXY npm_config_proxy npm_config_https_proxy npm_config_http_proxy npm_config_noproxy npm_config_cache; do
      [[ ! -v "$key" ]] || network+=("$key=${!key}")
    done
  fi
  exec env -i PATH="$PATH" "${network[@]}" OPENED_TEST_ISOLATED=1 OPENED_REAL_ENSEMBLE_RUNTIME="${OPENED_REAL_ENSEMBLE_RUNTIME:-}" bash "$0"
fi
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
source Gateway/installer-test-fixture.sh
opened_installer_fixture "$PWD" "$tmp/installer"
export HOME="$tmp/home" OPENED_HOST=https://ensemble.example.invalid OPENED_IOS=0 OPENED_ENSEMBLE_ALLOW_NATIVE_TOOLS=0
mkdir -p "$HOME/bin"
export PATH="$HOME/bin:$PATH"
external=
cleanup(){
  OPENED_ACTION=stop OPENED_ENGINE=ensemble bash Gateway/install.sh >/dev/null 2>&1 || true
  [[ -z "$external" ]] || kill "$external" 2>/dev/null || true
  rm -rf "$tmp"
}
trap cleanup EXIT
cat > "$HOME/bin/curl" <<'MOCK'
#!/usr/bin/env bash
set -euo pipefail
[[ "$2" == https://raw.githubusercontent.com/pososisi/opencode-chat-ios/main/* ]]
src="${2##*/}"
[[ "$2" != */Gateway/* ]] || src=Gateway/"$src"
cp "$SRC/$src" "$4"
MOCK
cat > "$HOME/bin/tmux" <<'MOCK'
#!/bin/bash
case "$1" in -V) echo "tmux fixture";; kill-server) exit 0;; *) exit 1;; esac
MOCK
chmod +x "$HOME/bin/"*
dir="$HOME/.opened-chat/personal-ensemble"
mkdir -p "$dir"
if [[ "$OPENED_REAL_ENSEMBLE_RUNTIME" == install ]]; then
  # Fresh download and dependency install, using only public source and packages.
  :
elif [[ -n "$OPENED_REAL_ENSEMBLE_RUNTIME" ]]; then
  mkdir -p "$dir/ensemble-runtime"
  cp -a "$OPENED_REAL_ENSEMBLE_RUNTIME/." "$dir/ensemble-runtime/"
else
  # Offline pin/install fixture. Real upstream startup is separately tested
  # by supplying its already verified checkout with npm dependencies.
  mkdir -p "$dir/ensemble-runtime/node_modules/.bin" "$dir/ensemble-runtime/node_modules/tsx"
  touch "$dir/ensemble-runtime/node_modules/.bin/tsx"
  chmod +x "$dir/ensemble-runtime/node_modules/.bin/tsx"
  printf '{"name":"tsx","type":"module","exports":"./index.mjs"}' > "$dir/ensemble-runtime/node_modules/tsx/package.json"
  touch "$dir/ensemble-runtime/node_modules/tsx/index.mjs"
  cat > "$dir/ensemble-runtime/server.ts" <<'JS'
import http from 'node:http'
if(process.env.ENSEMBLE_HOST!=='127.0.0.1'||process.env.PAIR_SECRET||process.env.ENSEMBLE_MEMORY_URL!=='disabled-by-opened-chat')process.exit(2)
http.createServer((q,r)=>{r.setHeader('Content-Type','application/json');r.end(JSON.stringify(q.url==='/api/v1/health'?{status:'healthy'}:{teams:[]}))}).listen(23000,'127.0.0.1')
JS
  cat > "$HOME/bin/git" <<'MOCK'
#!/bin/bash
[[ "$1" == -C && "$3" == rev-parse && "$4" == HEAD ]] || exit 1
printf '%s\n' 8865e43b9f9126fa15d244a95aa86cf7f7a61c80
MOCK
  chmod +x "$HOME/bin/git"
fi
free_port(){ node -e 'const s=require("node:net").createServer(); s.listen(0,"127.0.0.1",()=>{console.log(s.address().port);s.close()})'; }
export GATEWAY_PORT="$(free_port)"
# Refuse to disrupt any pre-existing service in the test environment.
node -e 'const s=require("net").createServer();s.once("error",()=>process.exit(1));s.listen(23000,"127.0.0.1",()=>s.close())'
bash ensemble-setup.sh start >"$tmp/out"
cmp Gateway/integration-isolator.py "$HOME/.local/share/openedchat/integration-isolator.py"
test "$(cat "$HOME/.local/share/openedchat/integration-state/ensemble/workspace-root")" = "$HOME/work"
grep -q 'https://ensemble.example.invalid#oc1.system.' "$tmp/out"
node -e 'fetch("http://127.0.0.1:23000/api/v1/health").then(r=>r.json()).then(x=>{if(x.status!=="healthy")process.exit(1)})'
node -e 'fetch("http://127.0.0.1:"+process.env.GATEWAY_PORT+"/health").then(r=>r.json()).then(x=>{if(!x.ok)process.exit(1)})'
cp "$dir/supervisor.pid" "$tmp/pid"
bash ensemble-setup.sh start >"$tmp/out"
cmp "$dir/supervisor.pid" "$tmp/pid"
bash ensemble-setup.sh stop
node -e 'fetch("http://127.0.0.1:23000/api/v1/health",{signal:AbortSignal.timeout(1500)}).then(()=>process.exit(1)).catch(()=>process.exit(0))'
test -d "$dir/ensemble-data"
echo "Ensemble managed launch, idempotent start, stop and preserved state: OK"
# Independent healthy local Ensemble must not be adopted or killed.
node -e 'require("http").createServer((q,r)=>r.end(JSON.stringify({status:"healthy"}))).listen(23000,"127.0.0.1")' & external=$!
for _ in {1..30}; do
  if node -e 'fetch("http://127.0.0.1:23000/api/v1/health").catch(()=>process.exit(1))'; then break; fi
  sleep .1
done
bash ensemble-setup.sh start >"$tmp/out"
grep -q 'Existing loopback Ensemble detected' "$tmp/out"
bash ensemble-setup.sh stop
kill -0 "$external"
echo "External Ensemble preserved: OK"
