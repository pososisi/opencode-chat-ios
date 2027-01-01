#!/usr/bin/env bash
# Entry-point checks. Only local endpoints and fixture credentials, no paid inference.
set -euo pipefail
# Real CLI smoke checks must never inherit a user's auth, active CODEX_HOME,
# provider credentials or host profile. Keep only the requested executable.
if [[ ${OPENED_TEST_ISOLATED:-0} != 1 ]]; then
  exec env -i PATH="$PATH" OPENED_TEST_ISOLATED=1 OPENED_REAL_CODEX_BIN="${OPENED_REAL_CODEX_BIN:-}" bash "$0" "$@"
fi
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
source Gateway/installer-test-fixture.sh
opened_installer_fixture "$PWD" "$tmp/installer"
export HOME="$tmp/home"
mkdir -p "$HOME/bin"
export PATH="$HOME/bin:$PATH"
unset OPENED_ENGINE OPENED_ACTION OPENED_FOREGROUND OPENED_HOST OPENED_TLS OPENED_HERMES_API_KEY API_SERVER_KEY OPENED_HERMES_API_URL OPENED_HERMES_MANAGE_GATEWAY OPENED_HERMES_ALLOW_NATIVE_TOOLS
external_pid=
cleanup(){
  OPENED_ENGINE=codex OPENED_ACTION=stop bash Gateway/install.sh >/dev/null 2>&1 || true
  OPENED_ENGINE=hermes OPENED_ACTION=stop bash Gateway/install.sh >/dev/null 2>&1 || true
  [[ -z "$external_pid" ]] || kill "$external_pid" 2>/dev/null || true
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
if [[ ${CORRUPT_SETUP:-0} == 1 && "$src" == setup.sh ]]; then echo altered >> "$4"; fi
MOCK
chmod +x "$HOME/bin/curl"
if CORRUPT_SETUP=1 bash codex-setup.sh >/dev/null 2>&1; then echo "Unexpected accepted installer" >&2; exit 1; fi
[[ ! -e "$HOME/.opened-chat" ]]
free_port(){ node -e 'const s=require("node:net").createServer(); s.listen(0,"127.0.0.1",()=>{console.log(s.address().port);s.close()})'; }
health(){ PORT="$1" ENGINE="$2" node --input-type=module <<'JS'
import assert from 'node:assert/strict'
import {generateKeyPairSync,createPrivateKey,createPublicKey,sign} from 'node:crypto'
import {readFileSync,writeFileSync,existsSync} from 'node:fs'
import {join} from 'node:path'
const engine=process.env.ENGINE
const dir=join(process.env.HOME,'.opened-chat',engine==='codex'?'personal':'personal-'+engine)
const secret=readFileSync(join(dir,'secret'),'utf8').trim()
const origin='http://127.0.0.1:'+process.env.PORT
assert.equal((await(await fetch(origin+'/health')).json()).ok,true)
const post=(path,payload='',signature='')=>fetch(origin+'/'+path,{method:'POST',headers:{Authorization:'Bearer '+secret,'X-Assertion':signature},body:typeof payload==='string'?payload:JSON.stringify(payload),signal:AbortSignal.timeout(25000)})
const challenge=async()=>(await(await post('challenge')).json())
const keyfile=join(dir,'fixture-private-key')
const nonce=await challenge()
let privateKey
if(existsSync(keyfile))privateKey=createPrivateKey(readFileSync(keyfile))
else{
  privateKey=generateKeyPairSync('ec',{namedCurve:'prime256v1'}).privateKey
  writeFileSync(keyfile,privateKey.export({type:'pkcs8',format:'pem'}),{mode:0o600})
}
const keyId=createPublicKey(privateKey).export({type:'spki',format:'der'}).toString('base64')
const proof=s=>sign('sha256',Buffer.from(s),privateKey).toString('base64')
if(!nonce.enrolled)assert.equal((await post('pair',{keyId,challenge:nonce.challenge,attestation:proof(nonce.challenge)})).status,200)
const call=async(method,params={})=>{
  const body=JSON.stringify({keyId,challenge:(await challenge()).challenge,method,params})
  return post('rpc',body,proof(body))
}
const result=await call('status')
assert.equal(result.status,200)
const json=await result.json()
assert.equal(json.engine,engine)
assert.equal(json.integrationIsolation,true)
assert.equal(json.integrationActivation,true)
assert.equal(json.fullServerBrowsing,true)
if(engine==='hermes')assert.equal(json.loggedIn,true)
if(json.loggedIn){
  assert.equal((await call('workspace/directory',{path:'/'})).status,400)
  const root=await call('workspace/directory',{path:'/',fullAccess:true})
  assert.equal(root.status,200)
  assert.equal((await root.json()).path,'/')
  assert.equal((await call('workspace/directory',{path:process.env.HOME,fullAccess:true})).status,200)
  assert.equal((await call('workspace/directory',{path:dir,fullAccess:true})).status,400)
}
JS
}
export OPENED_HOST=https://example.invalid
export OPENED_IOS=0
export GATEWAY_PORT="$(free_port)"
codexdir="$HOME/.opened-chat/personal"
mkdir -p "$codexdir/node_modules/.bin"
if [[ -n ${OPENED_REAL_CODEX_BIN:-} ]]; then
  ln -s "$OPENED_REAL_CODEX_BIN" "$codexdir/node_modules/.bin/codex"
  "$codexdir/node_modules/.bin/codex" --version
else
  cat > "$codexdir/node_modules/.bin/codex" <<'JS'
#!/usr/bin/env node
require('readline').createInterface({input:process.stdin}).on('line',s=>{
  const {id,method}=JSON.parse(s);if(id)console.log(JSON.stringify({id,result:method==='account/read'?{account:{type:'chatgpt'}}:{}}))
})
JS
  chmod +x "$codexdir/node_modules/.bin/codex"
fi
bash codex-setup.sh > "$tmp/out"
grep -q 'https://example.invalid#oc1.system.' "$tmp/out"
health "$GATEWAY_PORT" codex
bash codex-setup.sh status > "$tmp/out"
grep -q 'уже запущен' "$tmp/out"
cp "$codexdir/supervisor.pid" "$tmp/original-pid"
bash codex-setup.sh start > "$tmp/out"
cmp "$tmp/original-pid" "$codexdir/supervisor.pid"
grep -q 'уже запущен' "$tmp/out"
cp "$codexdir/pair-link" "$tmp/original-pair"
unset OPENED_HOST
bash codex-setup.sh restart >"$tmp/out"
grep -q 'https://example.invalid#oc1.system.' "$tmp/out"
cmp "$tmp/original-pair" "$codexdir/pair-link"
health "$GATEWAY_PORT" codex
# An explicit CLI upgrade is opt-in and targets only this user's managed install.
if [[ -z ${OPENED_REAL_CODEX_BIN:-} ]]; then
  # A same-prefix Node/npm/npx fixture. npm's implementation must be JS
  # because the installer verifies it by invoking it with its paired Node.
  ln -s "$(command -v node)" "$HOME/bin/node"
  ln -s "$(command -v npx)" "$HOME/bin/npx"
  cat > "$HOME/bin/npm" <<'MOCKNPM'
#!/usr/bin/env node
const fs = require('node:fs')
const args = process.argv.slice(2)
if(args[0]==='--version') {console.log('11.21.3');process.exit(0)}
if(args.join(' ')!=='install --no-audit --no-fund --prefix '+process.env.HOME+'/.opened-chat/personal @openai/codex@latest')process.exit(1)
fs.appendFileSync(process.env.HOME+'/npm-upgrade.log','upgrade\n')
MOCKNPM
  chmod +x "$HOME/bin/npm"
  bash codex-setup.sh restart > "$tmp/out"
  [[ ! -e "$HOME/npm-upgrade.log" ]]
  OPENED_CODEX_UPDATE=1 bash codex-setup.sh restart > "$tmp/out"
  [[ $(cat "$HOME/npm-upgrade.log") == upgrade ]]
  health "$GATEWAY_PORT" codex
  rm -f "$HOME/bin/"{node,npm,npx}
fi
cmp "$tmp/original-pair" "$codexdir/pair-link"
bash codex-setup.sh stop > "$tmp/out"
grep -q 'Сервер остановлен' "$tmp/out"
echo "Codex wrapper, health, address memory, restart, opt-in CLI upgrade and stop passed"
# A local protocol fixture, not a substitute for a real Hermes engine test.
cat > "$HOME/bin/hermes" <<'JS'
#!/usr/bin/env node
const args=process.argv.slice(2)
if(args[0]==='config'&&args[1]==='get'){
  const key=args[2]
  if(!(key in process.env)){console.error('Config key not set: '+key);process.exit(1)}
  console.log(JSON.stringify(process.env[key]));process.exit(0)
}
if(args.join(' ')!=='gateway run'||process.env.API_SERVER_ENABLED!=='true'||process.env.API_SERVER_HOST!=='127.0.0.1'||!process.env.API_SERVER_KEY||process.env.PAIR_SECRET)process.exit(9)
require('node:http').createServer((q,r)=>{
  if(q.headers.authorization!=='Bearer '+process.env.API_SERVER_KEY){r.writeHead(401);r.end();return}
  if(q.url!=='/v1/capabilities'){r.writeHead(404);r.end();return}
  r.writeHead(200,{'Content-Type':'application/json'});r.end(JSON.stringify({platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true}}))
}).listen(+process.env.API_SERVER_PORT,'127.0.0.1')
JS
chmod +x "$HOME/bin/hermes"
export GATEWAY_PORT="$(free_port)"
port="$(free_port)"
export OPENED_HOST=https://hermes.example.invalid
export OPENED_HERMES_API_URL="http://127.0.0.1:$port" OPENED_HERMES_MANAGE_GATEWAY=1 OPENED_HERMES_ALLOW_NATIVE_TOOLS=0
export OPENED_HERMES_API_KEY=managed_local_fixture_key
export API_SERVER_ENABLED=true API_SERVER_HOST=127.0.0.1 API_SERVER_KEY="$OPENED_HERMES_API_KEY" API_SERVER_PORT="$port"
if API_SERVER_HOST=0.0.0.0 bash hermes-setup.sh >"$tmp/out" 2>&1; then echo "Unsafe managed Hermes bind was accepted" >&2; exit 1; fi
grep -q "Managed Hermes requires API_SERVER_ENABLED=true" "$tmp/out"
# The fixture also models an older config layer reporting a conflicting host.
if env 'platforms.api_server.extra.host=0.0.0.0' bash hermes-setup.sh >"$tmp/out" 2>&1; then echo "Conflicting managed Hermes YAML bind accepted" >&2; exit 1; fi
grep -q "Managed Hermes requires API_SERVER_ENABLED=true" "$tmp/out"
bash hermes-setup.sh > "$tmp/out"
grep -q 'https://hermes.example.invalid#oc1.system.' "$tmp/out"
health "$GATEWAY_PORT" hermes
[[ $(stat -c %a "$HOME/.opened-chat/personal-hermes/hermes-api-key") == 600 ]]
bash hermes-setup.sh stop
if PORT="$port" node -e 'fetch("http://127.0.0.1:"+process.env.PORT,{signal:AbortSignal.timeout(1500)}).catch(()=>process.exit(9))'; then echo "Managed Hermes left listening" >&2; exit 1; fi
echo "Managed Hermes fixture, key permissions and supervised stop passed"
# An independently running native API must not be stopped by Opened Chat.
export OPENED_HERMES_API_KEY=local_fixture_key
export API_SERVER_ENABLED=true API_SERVER_HOST=127.0.0.1 API_SERVER_KEY="$OPENED_HERMES_API_KEY" API_SERVER_PORT="$port"
hermes gateway run & external_pid=$!
for ((i=0;i<30;i++)); do
  if PORT="$port" node -e 'fetch("http://127.0.0.1:"+process.env.PORT+"/v1/capabilities",{headers:{Authorization:"Bearer "+process.env.API_SERVER_KEY}}).then(r=>{if(!r.ok)process.exit(9)}).catch(()=>process.exit(9))' >/dev/null 2>&1; then break; fi
  sleep .1
done
bash hermes-setup.sh >"$tmp/out"
grep -q 'Existing gateway will not be managed or stopped' "$tmp/out"
health "$GATEWAY_PORT" hermes
bash hermes-setup.sh stop
kill -0 "$external_pid"
echo "External Hermes API fixture preserved"
