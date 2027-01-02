// Official Hermes Agent API: https://github.com/NousResearch/hermes-agent/blob/main/apps/docs/content/en/user-guide/features/api-server.md
// The native API runs with Hermes' configured tool permissions, NOT a Codex sandbox.
import { mkdirSync, readFileSync, writeFileSync, renameSync, realpathSync, statSync, accessSync, constants } from 'node:fs'
import { resolve, sep } from 'node:path'
import { randomUUID, createHash, randomBytes } from 'node:crypto'
import { createEGMReview, reviewProviderHost } from './egm-review.mjs'
import { spawn } from 'node:child_process'
import { createInterface } from 'node:readline'
import { safeProcessPreview, processSensitivePath, advisoryPlanInstruction, nativeAccessMode } from './agent-instructions.mjs'

const uuid = () => randomUUID()
const now = () => Math.floor(Date.now()/1000)
const active = new Set(['inProgress','stopping'])
const clean = (thread, includeTurns = false) => {
  const { id, cwd, name, preview, createdAt, updatedAt, turns } = thread
  return {id,cwd,name,preview,createdAt,updatedAt,...(includeTurns?{turns:turns.map(({runId,submissionKey,runDiagnostic,requestedDiagnostic,failureEvidence,startedAtMs,finalReplyUntil,openedRequestedModel,openedActualModel,model,...turn})=>{
    const requested=modelAttributionLabel(openedRequestedModel)||modelAttributionLabel(requestedDiagnostic?.model)||modelAttributionLabel(runDiagnostic?.selectedModel)
    const actual=modelAttributionLabel(openedActualModel)||modelAttributionLabel(runDiagnostic?.runtimeModel)||modelAttributionLabel(model)
    return {...turn,...(requested?{openedRequestedModel:requested}:{}),...(actual?{model:actual,openedActualModel:actual}:{}),status:turn.status==='stopping'?'inProgress':turn.status}
  })}:{})}
}
// Use the installed Hermes Desktop configuration functions, not shell commands
// or an exposed dashboard. Secrets travel only through stdin. The helper returns
// a strict projection and intentionally never prints upstream exception details.
const providerConfigScript = String.raw`
import contextlib, json, re, sys
sys.path.insert(0, sys.argv[1])
if sys.argv[2] == "managed":
    sys._hermes_pin_default_home = True
    import hermes_bootstrap
from urllib.parse import urlsplit
try:
    with contextlib.redirect_stdout(sys.stderr):
        from hermes_cli.web_routers.config_env import list_custom_endpoints, upsert_custom_endpoint, delete_custom_endpoint, activate_custom_endpoint
        from hermes_cli.web_models import CustomEndpointUpdate
        data = json.load(sys.stdin)
        config_fields = getattr(CustomEndpointUpdate, "model_fields", None) or getattr(CustomEndpointUpdate, "__fields__", {})
        multiple_models = "models" in config_fields and "discover_models" in config_fields
        op = data["op"]
        current = list_custom_endpoints()
        def rows(payload):
            result = []
            for x in payload.get("endpoints", []):
                if not isinstance(x, dict): continue
                ident = str(x.get("id", ""))
                base = str(x.get("base_url", ""))
                # Do not surface embedded URL credentials or arbitrary config.
                parsed = urlsplit(base)
                if not ident or parsed.scheme != "https" or parsed.username or parsed.password or parsed.query or parsed.fragment: continue
                model = str(x.get("model") or "").strip()
                explicit = x.get("models") if x.get("discover_models") is False and not re.fullmatch(r"openedchat-[0-9a-f]{32}", ident) else []
                explicit = explicit if isinstance(explicit, list) else []
                models = list(dict.fromkeys(m.strip() for m in [model, *explicit] if isinstance(m, str) and m.strip()))[:32]
                result.append({"id": ident, "name": str(x.get("name", ident)), "baseURL": base,
                    "model": model, "models": models, "hasKey": x.get("has_api_key") is True,
                    "source": str(x.get("source") or ""),
                    "active": x.get("is_current") is True,
                    "editable": bool(re.fullmatch(r"openedchat-[0-9a-f]{32}", ident)),
                    "apiMode": str(x.get("api_mode") or "chat_completions")})
            return result
        providers = rows(current)
        if op in ("review", "review_options"):
            # Bind public reviewer choices to the exact scoped credential and
            # config. The private per-engine HMAC salt never reaches the client.
            import hashlib, hmac
            from hermes_cli.config import read_raw_config
            from hermes_cli.config_secret_refs import provider_name_key_env
            from hermes_cli.runtime_provider_custom import named_custom_provider_config_path
            from hermes_cli.runtime_provider import resolve_runtime_provider
            from agent.secret_scope import get_secret_str
            from hermes_cli.web_server_profiles import _config_profile_scope
            salt = bytes.fromhex(data["salt"])
            if len(salt) != 32: raise ValueError("invalid review scope")
            def review_credential(row, cfg):
                ident, base = row["id"], row["baseURL"]
                if not row["editable"] or not row["hasKey"] or row["source"] != "providers" or row["apiMode"] != "chat_completions":
                    raise ValueError("unavailable reviewer")
                if named_custom_provider_config_path(ident, cfg) != ("providers", ident):
                    raise ValueError("ambiguous reviewer")
                entry = cfg["providers"][ident]
                env_name = provider_name_key_env(ident)
                if (entry.get("base_url") != base or entry.get("api_mode") != "chat_completions" or
                    entry.get("key_env") != env_name or entry.get("enabled") is False or
                    any(entry.get(k) for k in ("key_cmd", "keyCmd", "extra_headers", "extraHeaders", "extra_body", "request_overrides", "command", "args"))):
                    raise ValueError("unsupported reviewer configuration")
                if entry.get("api_key") not in (None, "", "${" + env_name + "}") or entry.get("apiKey"):
                    raise ValueError("unsupported reviewer credential")
                secret = get_secret_str(env_name)
                if not isinstance(secret, str) or not 4 <= len(secret) <= 4096 or secret == "no-key-required" or any(ord(c) <= 32 or ord(c) == 127 for c in secret):
                    raise ValueError("unavailable reviewer credential")
                payload = json.dumps([ident, base, row["apiMode"], row["name"], entry, secret], sort_keys=True, separators=(",", ":"), allow_nan=False).encode()
                fingerprint = hmac.new(salt, payload, hashlib.sha256).hexdigest()
                return secret, fingerprint
            with _config_profile_scope(None):
                cfg = read_raw_config()
                if op == "review_options":
                    # One local helper invocation for all providers, no model requests.
                    available = []
                    for row in providers:
                        try:
                            secret, fingerprint = review_credential(row, cfg)
                            extra = data.get("selectedModels", {}).get(row["id"], [])
                            if not isinstance(extra, list): continue
                            fields = [row["name"], row["baseURL"], row["model"], *row["models"], *extra]
                            # Public option metadata must never contain an actual
                            # credential, including owner-entered model labels.
                            if any(not isinstance(v, str) or secret in v for v in fields): continue
                            available.append({**row, "reviewFingerprint": fingerprint})
                        except Exception:
                            continue
                    providers = available
                else:
                    ident, model, base = data["id"], data["model"], data["baseURL"]
                    row = next((x for x in providers if x["id"] == ident), None)
                    if not row or row["baseURL"] != base: raise ValueError("unavailable reviewer")
                    secret, fingerprint = review_credential(row, cfg)
                    if not hmac.compare_digest(fingerprint, data["fingerprint"]):
                        raise ValueError("review route changed")
                    runtime = resolve_runtime_provider(requested=ident, target_model=model, explicit_api_key=secret)
                    if (runtime.get("provider") != "custom" or runtime.get("requested_provider") != ident or
                        not str(runtime.get("source") or "").startswith("custom_provider:") or
                        str(runtime.get("base_url") or "").rstrip("/") != base.rstrip("/") or
                        runtime.get("api_mode") != "chat_completions" or runtime.get("model") != model or
                        runtime.get("api_key") != secret or any(runtime.get(k) for k in ("credential_pool", "command", "args", "extra_headers", "request_overrides"))):
                        raise ValueError("review route mismatch")
                    review = {"key": secret, "model": model, "baseURL": base}
        elif op != "status":
            ident = data["id"]
            row = next((x for x in providers if x["id"] == ident), None)
            if op == "save":
                is_new = ident == "new"
                if not is_new and (not row or not row["editable"]): raise ValueError("not managed")
                if is_new:
                    import uuid
                    ident = "openedchat-" + uuid.uuid4().hex
                secret = data.get("key", "")
                if not secret and (is_new or not row["hasKey"] or row["baseURL"] != data["baseURL"]):
                    raise ValueError("key required")
                fields = dict(id=ident, name=data["name"], base_url=data["baseURL"], model=data["model"],
                              api_mode=data["apiMode"], make_default=data.get("activate", True))
                # New Hermes versions support disabling live model discovery.
                # Older versions ignore these extra Pydantic fields safely.
                if "discover_models" in config_fields: fields["discover_models"] = False
                if len(data["models"]) > 1 and not multiple_models: raise ValueError("native multi-model support required")
                if multiple_models: fields["models"] = data["models"]
                if secret: fields["api_key"] = secret
                upsert_custom_endpoint(CustomEndpointUpdate(**fields))
            elif op in ("select", "delete"):
                if not row or not row["editable"]: raise ValueError("not managed")
                if op == "select": activate_custom_endpoint(ident)
                else: delete_custom_endpoint(ident)
            else: raise ValueError("unknown operation")
            readback = list_custom_endpoints()
            providers = rows(readback)
            if op != "delete" and not any(x["id"] == ident and (x["active"] or (op == "save" and not data.get("activate", True))) for x in providers):
                raise ValueError("native readback failed")
            if op == "save":
                if not any(x["id"] == ident and x["model"] == data["model"] and x["hasKey"] for x in providers):
                    raise ValueError("native model readback failed")
                if len(data["models"]) > 1 and not any(
                    isinstance(x, dict) and x.get("id") == ident and x.get("source") == "providers" and
                    x.get("discover_models") is False and isinstance(x.get("models"), list) and
                    set(data["models"]).issubset(set(v for v in x["models"] if isinstance(v, str)))
                    for x in readback.get("endpoints", [])):
                    raise ValueError("native multi-model readback failed")
            if op == "delete" and any(x["id"] == ident for x in providers):
                raise ValueError("native readback failed")
    print(json.dumps({"review": review} if op == "review" else {"providers": providers, "multipleModels": multiple_models, **({"savedID": ident} if op == "save" else {})}))
except Exception:
    sys.exit(1)
`
function nativeHermesRuntime(env) {
  // Only a Hermes process managed by this installer shares its configuration
  // with the bridge. Never edit a separately supervised or remote instance.
  if(env.OPENED_HERMES_MANAGE_GATEWAY!=='1')return null
  const home=resolve(env.HOME||'/nonexistent','.hermes')
  const source=resolve(env.OPENED_HERMES_SOURCE||resolve(home,'hermes-agent'))
  let path=env.OPENED_HERMES_PYTHON||resolve(source,'.venv','bin','python')
  let mode='venv'
  // v1.x managed installer publishes an isolated runtime launcher rather
  // than .venv. Read only its fixed exec path; never evaluate shell content.
  if(!env.OPENED_HERMES_PYTHON) {
    try { accessSync(path,constants.X_OK) }
    catch {
      try {
        const launcher=readFileSync(resolve(source,'.hermes','bin','hermes'),'utf8')
        const target=/^exec (\/[^\s]+\/bin\/python3) -I -c /m.exec(launcher)?.[1]
        if(!target||!realpathSync(target).startsWith(realpathSync(resolve(home,'tools'))+sep))return null
        path=target;mode='managed'
      } catch { return null }
    }
  }
  try { accessSync(path,constants.X_OK) } catch { return null }
  const childEnv=Object.fromEntries(Object.entries(env).filter(([k])=>['HOME','PATH','LANG','LC_ALL','USER','LOGNAME','HERMES_HOME','XDG_CONFIG_HOME','XDG_CACHE_HOME'].includes(k)))
  return {source,path,mode,childEnv}
}
function nativeProviderRunner(env,root) {
  const runtime=nativeHermesRuntime(env)
  if(!runtime)return null
  const {source,path,mode,childEnv}=runtime
  return data=>new Promise((ok,fail)=>{
    const child=spawn(path,['-I','-c',providerConfigScript,source,mode],{cwd:root,env:childEnv,stdio:['pipe','pipe','ignore']})
    let out='',finished=false
    const done=(err,value)=>{if(finished)return;finished=true;clearTimeout(timer);err?fail(err):ok(value)}
    const error=()=>Error('Hermes provider configuration failed. Check the endpoint, credentials, and installed Hermes version.')
    const timer=setTimeout(()=>{child.kill('SIGKILL');done(error())},20000)
    child.stdout.on('data',chunk=>{out+=chunk;if(out.length>256000){child.kill('SIGKILL');done(error())}})
    child.on('error',()=>done(error()))
    child.stdin.on('error',()=>{})
    child.on('close',code=>{try{if(code!==0)throw 0;const r=JSON.parse(out);if(data.op==='review'){if(!r.review||typeof r.review.key!=='string'||typeof r.review.model!=='string'||typeof r.review.baseURL!=='string')throw 0}else if(!Array.isArray(r.providers))throw 0;done(null,r)}catch{done(error())}})
    child.stdin.end(JSON.stringify(data))
  })
}
// Native Hermes dashboard OAuth adapters, only inside this gateway's verified
// local runtime. Never expose native session IDs, credential previews, logs or
// provider exceptions. Native auth persists in Hermes, not the app Keychain.
const oauthScript=String.raw`
import sys, asyncio, json, signal
wire=sys.stdout
sys.stdout=sys.stderr
sys.path.insert(0,sys.argv[1])
if sys.argv[2]=="managed":
    sys._hermes_pin_default_home=True
sid=None
provider=None
flow=None
try:
    from hermes_cli.web_routers import oauth as native
    from hermes_cli.web_routers import oauth_pkce
    from hermes_cli.web_server_oauth import _oauth_sessions, _oauth_sessions_lock
except Exception:
    wire.write('{"unavailable":true}\n'); wire.flush(); sys.exit(0)
async def catalog():
    result=await native.list_oauth_providers()
    rows=[]
    for p in result["providers"]:
        if p.get("flow") not in ("device_code","pkce"): continue
        status=p.get("status") or {}
        rows.append({"id":p["id"],"flow":p["flow"],
          "connected":status.get("logged_in") is True and not status.get("check_failed") and not status.get("inherited") and not status.get("inherited_from_default") and status.get("auth_verified") is not False})
    return rows
def cancel():
    global sid
    # This helper process owns its entire native session registry, including
    # a native session registered before the /start call returns its ID.
    with _oauth_sessions_lock:
        sessions=list(_oauth_sessions.values())
        for sess in sessions: sess["cancelled"]=True
        _oauth_sessions.clear()
    for sess in sessions: oauth_pkce.close(sess)
    sid=None
async def handle(data):
    global sid,provider,flow
    op=data["op"]
    if op=="list": return {"providers":await catalog()}
    if op=="start":
        if sid is not None: raise ValueError()
        provider=data["providerID"]
        row=next((r for r in await catalog() if r["id"]==provider),None)
        if not row: raise ValueError()
        flow=row["flow"]
        r=await (oauth_pkce.start(provider,None) if flow=="pkce" else native._start_device_code_flow(provider,profile=None))
        sid=r["session_id"]
        return {"stage":"pending","flow":flow,"authorizationURL":r.get("auth_url") or r.get("authorization_url") or r.get("verification_url"),"userCode":r.get("user_code"),"expiresIn":r.get("expires_in")}
    if op=="cancel": cancel(); return {"stage":"cancelled"}
    if sid is None: raise ValueError()
    if op=="complete":
        if flow!="pkce": raise ValueError()
        with _oauth_sessions_lock: sess=_oauth_sessions.get(sid)
        if not sess: raise ValueError()
        await oauth_pkce.submit(sess,data["code"])
    elif op!="status": raise ValueError()
    result=await native.poll_oauth_session(provider,sid,profile=None,wait=0)
    stage=result.get("status")
    if stage=="pending": return {"stage":"pending"}
    if stage=="approved":
        verified=any(r["id"]==provider and r["connected"] for r in await catalog())
        return {"stage":"connected" if verified else "failed"}
    return {"stage":"cancelled" if stage=="cancelled" else "failed"}
async def main():
    asyncio.get_running_loop().add_signal_handler(signal.SIGTERM,cancel)
    try:
        while True:
            line=await asyncio.to_thread(sys.stdin.readline)
            if not line: break
            try:
                response=await handle(json.loads(line))
            except Exception:
                response={"stage":"failed"}
            wire.write(json.dumps(response)+"\n"); wire.flush()
    finally:
        cancel()
asyncio.run(main())
`
const oauthNames={
  nous:['Nous Research',['nousresearch.com']],
  'openai-codex':['OpenAI Codex',['openai.com','chatgpt.com']],
  'minimax-oauth':['MiniMax',['minimax.io','minimaxi.com']],
  'xai-oauth':['xAI',['x.ai','grok.com']],
  openrouter:['OpenRouter',['openrouter.ai']],
  huggingface:['Hugging Face',['huggingface.co']],
  kilo:['Kilo',['kilo.ai','kiloapps.io','kilocode.ai']],
  kilocode:['Kilo Code',['kilo.ai','kiloapps.io','kilocode.ai']],
  copilot:['GitHub Copilot',['github.com']],
  'kimi-coding':['Kimi',['kimi.com','kimi.ai']],
  'kimi-for-coding':['Kimi',['kimi.com','kimi.ai']]
}
function safeOAuthURL(provider,value) {
  if(typeof value!=='string'||value.length>8192)return null
  try {
    const u=new URL(value)
    if(u.protocol!=='https:'||u.username||u.password||u.port||u.hash||
       !oauthNames[provider]?.[1].some(h=>u.hostname===h||u.hostname.endsWith('.'+h))||
       [...u.searchParams.keys()].some(k=>/^(?:access_token|refresh_token|id_token|client_secret|code)$/i.test(k)))return null
    return u.href
  }catch{return null}
}
function oauthWorker(runtime,root) {
  const child=spawn(runtime.path,['-I','-c',oauthScript,runtime.source,runtime.mode],{cwd:root,env:runtime.childEnv,stdio:['pipe','pipe','ignore']})
  const lines=createInterface({input:child.stdout,crlfDelay:Infinity})
  let waiting=null,dead=false,buffer=0
  const failure=()=>Error('Native Hermes OAuth is unavailable or the attempt has ended')
  function fail() {
    if(dead)return
    dead=true
    if(waiting){clearTimeout(waiting.timer);waiting.reject(failure());waiting=null}
    child.stdin.destroy();child.kill('SIGKILL');lines.close()
  }
  child.stdout.on('data',x=>{buffer+=x.length;if(buffer>524288)fail()})
  lines.on('line',line=>{
    if(!waiting){fail();return}
    const pending=waiting;waiting=null;clearTimeout(pending.timer);buffer=0
    try{pending.resolve(JSON.parse(line))}catch{pending.reject(failure());fail()}
  })
  child.on('error',fail);child.on('exit',fail);child.stdin.on('error',fail)
  return {
    send(data){return new Promise((resolve,reject)=>{
      if(dead||waiting){reject(failure());return}
      waiting={resolve,reject,timer:setTimeout(fail,20000)}
      child.stdin.write(JSON.stringify(data)+'\n')
    })},
    close(){if(dead)return;if(waiting)child.kill('SIGTERM');child.stdin.end();const timer=setTimeout(fail,1000);timer.unref()}
  }
}
function createHermesOAuth(env,root,isBusy,onConnected) {
  const runtime=nativeHermesRuntime(env)
  let attempt=null,receipt=null,closed=false,lastCatalog=null,lastCatalogAt=0,catalogPromise=null
  async function providers(fresh=false){
    if(!runtime||closed)return []
    if(!fresh&&lastCatalogAt&&Date.now()-lastCatalogAt<30000)return lastCatalog
    if(catalogPromise)return catalogPromise
    catalogPromise=readProviders()
    try{lastCatalog=await catalogPromise;lastCatalogAt=Date.now();return lastCatalog}finally{catalogPromise=null}
  }
  async function readProviders(){
    const worker=oauthWorker(runtime,root)
    try{
      const r=await worker.send({op:'list'})
      if(!Array.isArray(r.providers))return []
      return [...new Map(r.providers.filter(row=>Object.hasOwn(oauthNames,row.id)&&['pkce','device_code'].includes(row.flow)).map(row=>[row.id,{
        providerID:row.id,name:oauthNames[row.id][0],methodID:'native',
        label:row.flow==='pkce'?'OAuth':'Device code',connected:row.connected===true
      }])).values()]
    }catch{return []}finally{worker.close()}
  }
  function finish(a,stage){
    if(attempt!==a)return receipt?.id===a.id?receipt.value:{id:a.id,stage:'cancelled'}
    clearTimeout(a.timer);a.worker.close();attempt=null
    const value={id:a.id,stage}
    receipt={id:a.id,value,expires:Date.now()+60000}
    if(stage==='connected'){lastCatalogAt=0;onConnected()}
    return value
  }
  function arm(a){
    clearTimeout(a.timer)
    a.timer=setTimeout(()=>finish(a,'cancelled'),Math.max(0,Math.min(a.expires-Date.now(),a.value?.needsCode?900000:60000)))
    a.timer.unref()
  }
  return {
    providers,busy:()=>!!attempt,
    close(){closed=true;if(attempt)finish(attempt,'cancelled')},
    async rpc(method,params={}){
      if(method==='oauth/providers')return {providers:await providers(true)}
      if(!runtime||closed)throw Error('Native Hermes OAuth is unavailable')
      if(method==='oauth/start'){
        if(params.confirmed!==true||params.methodID!=='native'||!Object.hasOwn(oauthNames,params.providerID))throw Error('Confirm a supported native OAuth provider')
        if(attempt||isBusy())throw Error('Wait until Hermes is idle before starting OAuth')
        const a={id:uuid(),provider:params.providerID,worker:oauthWorker(runtime,root),expires:Date.now()+900000,working:true}
        attempt=a;arm(a)
        try{
          const r=await a.worker.send({op:'start',providerID:a.provider})
          const url=safeOAuthURL(a.provider,r.authorizationURL)
          if(r.stage!=='pending'||!url||!['pkce','device_code'].includes(r.flow))return finish(a,'failed')
          const needsCode=r.flow==='pkce'
          const code=typeof r.userCode==='string'&&/^[A-Za-z0-9 -]{3,64}$/.test(r.userCode)?r.userCode:null
          if(!needsCode&&!code)return finish(a,'failed')
          a.value={id:a.id,stage:'pending',authorizationURL:url,needsCode,...(code?{userCode:code}:{})}
          if(needsCode)a.value.instructions='Open the authorization page and paste the code or callback URL shown by the provider.'
          if(Number.isFinite(r.expiresIn)&&r.expiresIn>0)a.expires=Math.min(a.expires,Date.now()+r.expiresIn*1000)
          if(attempt!==a)return {id:a.id,stage:'cancelled'}
          arm(a);return a.value
        }catch{return finish(a,'failed')}finally{a.working=false}
      }
      const a=attempt
      if(!a||params.id!==a.id){
        if(method==='oauth/status'&&receipt?.id===params.id&&receipt.expires>Date.now())return receipt.value
        throw Error('OAuth attempt not found')
      }
      if(method!=='oauth/status'&&params.confirmed!==true)throw Error('Confirm OAuth action')
      if(method==='oauth/cancel'){
        if(a.working)return finish(a,'cancelled')
        a.working=true
        try{await a.worker.send({op:'cancel'})}catch{}
        return finish(a,'cancelled')
      }
      if(a.working)throw Error('OAuth attempt is busy')
      if(method==='oauth/complete'&&(!a.value?.needsCode||typeof params.code!=='string'||!params.code.trim()||params.code.length>4096||/[\x00-\x1f]/.test(params.code)))throw Error('Invalid authorization code')
      if(!['oauth/status','oauth/complete'].includes(method))throw Error('Unsupported OAuth action')
      a.working=true;arm(a)
      try{
        const r=await a.worker.send(method==='oauth/status'?{op:'status'}:{op:'complete',code:params.code})
        if(r.stage==='pending')return attempt===a?a.value:{id:a.id,stage:'cancelled'}
        return finish(a,['connected','cancelled'].includes(r.stage)?r.stage:'failed')
      }catch{return finish(a,'failed')}finally{a.working=false}
    }
  }
}

function providerInput(params) {
  const {name,model,key,id,apiMode}=params
  if(typeof name!=='string'||!name.trim()||name.length>100||/[\x00-\x1f]/.test(name)||
     typeof model!=='string'||!model.trim()||model.length>160||/[\x00-\x1f]/.test(model)||
     typeof key!=='string'||key.length>4096||/[\x00-\x1f]/.test(key)||
     !['chat_completions','codex_responses','anthropic_messages'].includes(apiMode)||
     (id!=='new'&&!/^openedchat-[0-9a-f]{32}$/.test(id)))throw Error('Invalid Hermes provider fields')
  let url;try{url=new URL(params.baseURL)}catch{throw Error('Invalid HTTPS provider URL')}
  if(url.protocol!=='https:'||url.username||url.password||url.search||url.hash||!url.hostname||url.href.length>2048)
    throw Error('Enter a trusted HTTPS provider URL without embedded credentials')
  const normalizeModel=value=>url.hostname==='api.groq.com'&&/^gpt-oss-(20|120)b$/.test(value.trim())?'openai/'+value.trim():value.trim()
  const selected=params.models??[model]
  if(!Array.isArray(selected)||selected.length<1||selected.length>32||
     selected.some(x=>typeof x!=='string'||!x.trim()||x.length>160||/[\x00-\x1f]/.test(x)))throw Error('Invalid Hermes model list')
  const models=[...new Set([normalizeModel(model),...selected.map(normalizeModel)])]
  if(models.length>32)throw Error('Too many Hermes models')
  return {id,name:name.trim(),model:models[0],models,key,apiMode,activate:params.activate!==false,baseURL:url.href.replace(/\/+$/,'')}
}
// A run outcome is not an HTTP response. Never store arbitrary provider
// messages, prompts/output, URLs, paths, stack traces or credentials.
const runReasons=new Set([
 'model_temporarily_unavailable','model_not_found','model_entitlement','auth','auth_permanent','billing','billing_unverified','free_plan_limit','usage_window',
 'rate_limit','upstream_rate_limit','upstream_blocked','region_blocked','overloaded','server_error','timeout','ssl_cert_verification',
 'context_overflow','payload_too_large','image_too_large','image_corrupt','content_policy_blocked','provider_policy_blocked','data_policy_denied',
 'guardrail_blocked','format_error','role_alternation','invalid_encrypted_content','multimodal_tool_content_unsupported','reasoning_mandatory',
 'reasoning_configuration','thinking_signature','long_context_tier','oauth_long_context_beta_forbidden','llama_cpp_grammar_pattern','incomplete_response',
 'empty_response','invalid_response','malformed_tool_call','truncated','loop_error','interpreter_shutdown','session_busy','gateway_connection','host_error',
 'workspace_unavailable','launch_credentials_unavailable','local_runtime_unavailable','disk_full','iteration_budget_exhausted',
 'hermes_timeout','hermes_unavailable','hermes_http_error','missing_run_id','run_not_retained','run_unknown','no_details'
])
const genericReasons=new Set(['no_details','server_error','format_error','hermes_http_error'])
const safeStatus=value=>Number.isInteger(value)&&value>=400&&value<=599?value:undefined
const safeCount=value=>Number.isInteger(value)&&value>=1&&value<=100000000?value:undefined
function diagnosticLabel(value,redact=String){
  if(typeof value!=='string'||!(/^[A-Za-z0-9][A-Za-z0-9._/-]{0,119}$/.test(value)||value==='Custom API')||
    value.includes('..')||value.endsWith('/')||/\/{2}|(?:^|\/)(?:sk[-_]|rk[-_]|gsk_|gh[pousr]_|github_pat_|xox[baprs]-|xapp-|hf_|glpat-|npm_|pypi-|AIza|AKIA|ASIA|ya29[._-]|Bearer|apikey|token|password|secret)|[A-Za-z0-9_]{25,}|(?:^|[-_/])[0-9a-f]{16,}(?:$|[-_/])|[0-9]{16,}/i.test(value)||redact(value)!==value)return undefined
  return value
}
// History attribution is not exported diagnostic metadata. Model IDs can
// legitimately contain a provider slash, variant suffix (:free), or @version.
// Preserve valid IDs while keeping the same credential-pattern rejection and
// configured-secret redaction as the strict diagnostic projection.
function modelAttributionLabel(value,redact=String){
  if(typeof value!=='string'||!/^[A-Za-z0-9][A-Za-z0-9._/:+@-]{0,159}$/.test(value)||
    value.includes('..')||value.endsWith('/')||/\/{2}|(?:^|[\/+:@])(?:sk[-_]|rk[-_]|gsk_|xai-|gh[pousr]_|github_pat_|xox[baprs]-|xapp-|hf_|glpat-|npm_|pypi-|AIza|AKIA|ASIA|ya29[._-]|Bearer|apikey|token|password|secret)|[A-Za-z0-9_]{25,}|(?:^|[-_/])[0-9a-f]{16,}(?:$|[-_/])|[0-9]{16,}/i.test(value)||redact(value)!==value)return undefined
  return value==='hermes-agent'?undefined:value
}
function rankedEvidence(e){
  if(!e)return 0
  const reason=e.reason||'no_details'
  return (reason==='model_temporarily_unavailable'?30:genericReasons.has(reason)?(reason==='no_details'?0:10):20)+(e.providerStatus?2:0)+(e.tokenLimit?1:0)+(e.requestedTokens?1:0)
}
function pickEvidence(old,next){return rankedEvidence(next)>rankedEvidence(old)?next:old||next}
// Classify the authenticated run's own receipt/event. Drop all original text:
// the exported reason is always a known constant, even when the provider
// echoes a prompt, secret or an arbitrary vendor error code.
export function classifyHermesFailure(payload,source='api_poll'){
  const o=payload&&typeof payload==='object'?payload:{}
  let best={reason:'no_details',source}
  const reasons=[o.error?.code,o.error_surface?.code,o.failure_reason?.code,o.failure_reason,o.error?.type,o.reason,o.turn_exit_reason,o.code]
  const selectedCode=reasons.find(x=>typeof x==='string'&&runReasons.has(x)&&!genericReasons.has(x))||reasons.find(x=>typeof x==='string'&&runReasons.has(x)&&x!=='no_details')
  const canBeProvider=!['gateway','disk','streaming'].includes(o.error_surface?.layer)
  const explicitStatus=canBeProvider?[o.error?.status_code,o.error?.status,o.provider_status,o.status_code,o.error_surface?.status_code].map(safeStatus).find(Boolean):undefined
  const textCandidates=[o.error?.message,o.error,o.failure_reason?.message,o.error_surface?.message,o.message]
  // Old versions sometimes expose a failure summary only in output. Require
  // a leading API error marker; never export or classify ordinary answer text.
  if(typeof o.output==='string'&&/^\s*(?:HTTP\s+[45]\d\d\b|Error code:\s*[45]\d\d\b|API (?:call|request) failed\b)/i.test(o.output))textCandidates.push(o.output)
  function inferHTTP(status){
    return ({400:'format_error',401:'auth',402:'billing',404:'model_not_found',408:'timeout',413:'payload_too_large',429:'rate_limit',503:'overloaded',529:'overloaded'})[status]||(status>=500?'server_error':'no_details')
  }
  if(selectedCode||explicitStatus)best={reason:selectedCode||inferHTTP(explicitStatus),source,...(explicitStatus?{providerStatus:explicitStatus}:{})}
  for(const raw of textCandidates){
    if(typeof raw!=='string')continue
    const value=raw.slice(0,4096)
    const status=canBeProvider?(explicitStatus||safeStatus(Number(/\b(?:HTTP\s+|Error code:\s*|status(?:_code)?\s*[:=]\s*)["']?([45]\d\d)\b/i.exec(value)?.[1]))):undefined
    const tokenLimit=safeCount(Number(/\b(?:token limit|max(?:imum)? tokens?)\s*[:=]?\s*(\d{1,8})\b/i.exec(value)?.[1]))
    const requestedTokens=safeCount(Number(/\b(?:request(?:ed)?(?: tokens?)?|got)\s*[:=]?\s*(\d{1,8})\b/i.exec(value)?.[1]))
    let reason
    if(/\bmodel_temporarily_unavailable\b/i.test(value)||/\bmodel (?:is )?temporarily unavailable\b/i.test(value))reason='model_temporarily_unavailable'
    else if(/\b(?:context_length_exceeded|context_window_exceeded|context overflow|maximum context length)\b/i.test(value))reason='context_overflow'
    else if(/\b(?:rate_limit_exceeded|rate limited|too many requests|tokens per minute)\b/i.test(value))reason='rate_limit'
    else if(/\b(?:insufficient_quota|insufficient credits|billing exhausted)\b/i.test(value))reason='billing'
    else if(/\b(?:invalid_api_key|authentication failed|unauthorized)\b/i.test(value))reason='auth'
    else if(/\b(?:model_not_found|model not found|unsupported model)\b/i.test(value))reason='model_not_found'
    else if(/\b(?:reasoning_effort|reasoning_configuration)\b/i.test(value))reason='reasoning_configuration'
    else if(/\b(?:timed out|connection timeout|read timeout)\b/i.test(value))reason='timeout'
    else if(/\b(?:overloaded|overload_error|at capacity)\b/i.test(value))reason='overloaded'
    else if(status)reason=inferHTTP(status)
    if(reason){
      const evidence={reason,source,...(status?{providerStatus:status}:{}),...(tokenLimit?{tokenLimit}:{}),...(tokenLimit&&requestedTokens?{requestedTokens}:{})}
      if(selectedCode&&!genericReasons.has(selectedCode)&&genericReasons.has(reason))evidence.reason=selectedCode
      best=pickEvidence(best,evidence)
    }
  }
  return best
}
function failureText(e){
  const reason=e?.reason||'no_details',status=e?.providerStatus
  const labels={model_temporarily_unavailable:'Provider reports the selected model is temporarily unavailable',model_not_found:'Provider model not found',auth:'Provider authentication failed',auth_permanent:'Provider authentication failed',billing:'Provider billing or credits exhausted',rate_limit:'Provider rate limit',upstream_rate_limit:'Upstream rate limit',server_error:'Provider server error',overloaded:'Provider overloaded',context_overflow:'Provider context limit exceeded',payload_too_large:'Provider request exceeds a limit',reasoning_configuration:'Provider rejected reasoning configuration',timeout:'Provider timeout',no_details:'Hermes run failed. No details were returned by the native Hermes API.'}
  const message=labels[reason]||('Hermes run failed: '+reason.replace(/_/g,' '))
  return (status?'HTTP '+status+': ':'')+message+(e?.tokenLimit?'; token limit '+e.tokenLimit:'')+(e?.requestedTokens?'; request '+e.requestedTokens:'')
}
function sanitizeEvidence(e){
  if(!e||!runReasons.has(e.reason)||!['api_poll','api_sse','native_receipt','local'].includes(e.source))return undefined
  const status=safeStatus(e.providerStatus),hermesStatus=safeStatus(e.hermesStatus),limit=safeCount(e.tokenLimit),tokens=safeCount(e.requestedTokens)
  return {reason:e.reason,source:e.source,...(status?{providerStatus:status}:{}),...(hermesStatus?{hermesStatus}:{}),...(limit?{tokenLimit:limit}:{}),...(limit&&tokens?{requestedTokens:tokens}:{})}
}
// Current Hermes canonical run projection may omit its terminal error.
// Upstream: gateway/platforms/api_server_authority_runs.py run_projection,
// persistence/sqlite/authority/_admission_owner.py admission_result and
// persistence/sqlite/conversation/_store/terminal.py (result key v1).
// Managed only, SQLite read-only, exact four identifiers + API principal.
// No log scanning, transcript reads, writes, or runtime patching. Unknown
// schema, profiles, mismatch, or missing fields fail closed to API evidence.
const receiptScript=String.raw`
import json, sqlite3, sys
from pathlib import Path
try:
    ids=json.load(sys.stdin)
    db=Path(sys.argv[1]).resolve(strict=True)
    conn=sqlite3.connect(db.as_uri()+"?mode=ro",uri=True,timeout=1)
    conn.execute("PRAGMA query_only=ON")
    rows=conn.execute("""
        SELECT
          substr(json_extract(saved.value,'$.result.error'),1,4096),
          substr(json_extract(saved.value,'$.result.error.code'),1,128),
          substr(json_extract(saved.value,'$.result.error.message'),1,4096),
          json_extract(saved.value,'$.result.error.status_code'),
          substr(json_extract(saved.value,'$.result.failure_reason'),1,128),
          substr(json_extract(saved.value,'$.result.error_surface.code'),1,128),
          substr(json_extract(saved.value,'$.result.turn_exit_reason'),1,128)
        FROM session_admissions run
        JOIN state_meta saved ON saved.key='gateway.admission.result.v1.'||run.admission_id
        WHERE run.principal_id='api' AND run.status='terminal'
          AND run.admission_id=? AND run.request_id=? AND run.target_session_id=? AND run.generation=?
          AND CASE WHEN length(saved.value)<=16000000 AND json_valid(saved.value)
              THEN json_extract(saved.value,'$.result.failed')=1 ELSE 0 END
        LIMIT 2
    """, (ids['admission'],ids['run'],ids['session'],ids['generation'])).fetchall()
    conn.close()
    if len(rows)!=1: sys.exit(1)
    error,code,message,status,reason,surface,exit_reason=rows[0]
    clean=lambda x: x[:4096] if isinstance(x,str) else None
    print(json.dumps({'error':{'message':clean(message) or clean(error),'code':clean(code),'status_code':status if type(status) is int else None},'failure_reason':clean(reason),'error_surface':{'code':clean(surface)},'turn_exit_reason':clean(exit_reason)}))
except Exception:
    sys.exit(1)
`
async function nativeReceiptEvidence(env,runID,sessionID,result){
  if(env.OPENED_HERMES_MANAGE_GATEWAY!=='1'||result.run_id!==runID||result.session_id!==sessionID||
     !/^[A-Za-z0-9_-]{1,128}$/.test(result.admission_id??'')||!/^[A-Za-z0-9_-]{1,128}$/.test(runID)||
     !Number.isSafeInteger(result.execution_generation)||result.execution_generation<0)return undefined
  let db
  try{const home=realpathSync(resolve(env.HERMES_HOME||resolve(env.HOME||'/nonexistent','.hermes')));db=realpathSync(resolve(home,'state.db'));if(db!==resolve(home,'state.db')||!statSync(db).isFile())return undefined}catch{return undefined}
  const childEnv=Object.fromEntries(Object.entries(env).filter(([k])=>['PATH','HOME','LANG','LC_ALL','HERMES_HOME'].includes(k)))
  return new Promise(ok=>{
    const child=spawn('python3',['-I','-c',receiptScript,db],{env:childEnv,stdio:['pipe','pipe','ignore']})
    let out='',done=false
    const finish=value=>{if(done)return;done=true;clearTimeout(timer);ok(value)}
    const timer=setTimeout(()=>{child.kill('SIGKILL');finish(undefined)},2000)
    child.stdout.on('data',chunk=>{out+=chunk;if(out.length>32000){child.kill('SIGKILL');finish(undefined)}})
    child.on('error',()=>finish(undefined));child.stdin.on('error',()=>{})
    child.on('close',code=>{try{if(code!==0)throw 0;finish(classifyHermesFailure(JSON.parse(out),'native_receipt'))}catch{finish(undefined)}})
    child.stdin.end(JSON.stringify({admission:result.admission_id,run:runID,session:sessionID,generation:result.execution_generation}))
  })
}
export async function createHermesEngine({cwd,stateDir,env=process.env,toolInstructions='',redactProcess=String,onRunDiagnostic=()=>{},egmReviewRun}) {
  const root=realpathSync(cwd)
  const base=new URL(env.OPENED_HERMES_API_URL||'http://127.0.0.1:8642')
  if(base.protocol!=='http:'||!['127.0.0.1','[::1]'].includes(base.hostname)||base.username||base.password||base.pathname!=='/'||base.search||base.hash)
    throw Error('Hermes API must be a local loopback HTTP origin')
  const key=env.OPENED_HERMES_API_KEY||env.API_SERVER_KEY
  const nativeTools=env.OPENED_HERMES_ALLOW_NATIVE_TOOLS==='1'
  mkdirSync(stateDir,{recursive:true,mode:0o700})
  const file=resolve(stateDir,'hermes-threads.json')
  let threads={}
  try{threads=JSON.parse(readFileSync(file,'utf8'))}catch(e){if(e.code!=='ENOENT')throw e}
  function safe(text){return String(text??'').split(key||'\u0000').join('[REDACTED]')}
  function save(){writeFileSync(file+'.tmp',JSON.stringify(threads),{mode:0o600});renameSync(file+'.tmp',file)}
  function directory(path){const folder=realpathSync(path||root);if((folder!==root&&!folder.startsWith(root+sep))||!statSync(folder).isDirectory())throw Error('Project outside workspace');return folder}
  function get(id){if(typeof id!=='string'||!Object.hasOwn(threads,id))throw Error('Hermes chat not found');return threads[id]}
  async function request(path,body,timeout=12000,extra={}){
    if(!key)throw Error('Configure OPENED_HERMES_API_KEY on the server')
    let response;const signal=AbortSignal.timeout(timeout)
    try{response=await fetch(new URL(path,base),{method:body===undefined?'GET':'POST',headers:{Authorization:`Bearer ${key}`,'Content-Type':'application/json',...extra},body:body===undefined?undefined:JSON.stringify(body),signal,redirect:'error'})}catch{const e=Error(signal.aborted?'Hermes API request timed out':'Hermes API is unavailable on the configured local port');e.diagnosticReason=signal.aborted?'hermes_timeout':'hermes_unavailable';throw e}
    if(!response.ok){const e=Error(`Hermes API returned HTTP ${response.status}`);e.status=response.status;e.diagnosticReason='hermes_http_error';throw e}
    try{return await response.json()}catch{const e=Error(signal.aborted?'Hermes API response timed out':'Hermes API returned an invalid response');e.diagnosticReason=signal.aborted?'hermes_timeout':'invalid_response';throw e}
  }
  async function capabilities(){const cap=await request('/v1/capabilities',undefined,5000);if(cap.platform!=='hermes-agent'||!cap.features?.run_submission||!cap.features?.run_status||!cap.features?.run_stop)throw Error('Update Hermes Agent: run submission, status and stop API required');return cap}
  async function status(){try{const cap=await capabilities();return {loggedIn:true,account:{type:'hermes'},engine:'hermes',nativeTools,nativeAccessRequired:true,capabilities:{models:true,reasoning:catalog.some(x=>x.supportedReasoningEfforts.length),fast:catalog.some(x=>x.additionalSpeedTiers?.includes('fast')),interrupt:true,workspaceSandbox:false,readOnly:false,tools:nativeTools,runEvents:!!cap.features.run_events_sse}}}catch(e){return {loggedIn:false,account:null,engine:'hermes',nativeTools,nativeAccessRequired:true,error:safe(e.message)}}}
  // Hermes model inventory uses provider slug, model IDs and per-model capability
  // metadata. Export only sanitized names/flags, never provider credentials or URLs.
  // https://github.com/NousResearch/hermes-agent/blob/main/hermes_cli/inventory.py
  let catalog=[],catalogAt=0
  const configureProvider=nativeProviderRunner(env,root)
  const selectionFile=resolve(stateDir,'hermes-provider-models.json')
  let selections={}
  try{
    const decoded=JSON.parse(readFileSync(selectionFile,'utf8'))
    if(decoded&&typeof decoded==='object'&&!Array.isArray(decoded))selections=decoded
  }catch(e){if(e.code!=='ENOENT')throw e}
  function persistSelections(next){
    writeFileSync(selectionFile+'.tmp',JSON.stringify(next),{mode:0o600})
    renameSync(selectionFile+'.tmp',selectionFile);selections=next
  }
  // Hermes merges its native models map on edits. The private app selection
  // is the authority for OpenedChat endpoints and binds to the current origin
  // and exact default model. A migrated/external edit never revives old IDs.
  function projectProviders(result){
    return {...result,providers:result.providers.map(row=>{
      if(!/^openedchat-[0-9a-f]{32}$/.test(row.id))return row
      const value=Object.hasOwn(selections,row.id)?selections[row.id]:null
      const valid=value&&value.baseURL===row.baseURL&&value.model===row.model&&
        Array.isArray(value.models)&&value.models.length>0&&value.models.length<=32&&value.models[0]===row.model&&
        value.models.every(m=>typeof m==='string'&&m.trim()===m&&m.length>0&&m.length<=160&&!/[\x00-\x1f]/.test(m))
      const models=valid&&row.source==='providers'?[...new Set(value.models)]:[row.model].filter(Boolean)
      return {...row,models}
    })}
  }
  async function readConfiguredProviders(){return projectProviders(await configureProvider({op:'status'}))}
  let providerWriting=false,catalogGeneration=0,hasNativeProviders=false
  const oauth=createHermesOAuth(env,root,()=>providerWriting||reviews.busy()||Object.values(threads).some(t=>t.turns.some(x=>active.has(x.status))),()=>{catalogGeneration++;catalog=[];catalogAt=0})
  // The independent reviewer is a fresh model-only request, not a native
  // Hermes run with the potentially unrestricted global toolsets.
  const reviewSalt=randomBytes(32).toString('hex')
  async function reviewRoutes(){
    if(!configureProvider||providerWriting||oauth.busy())return []
    const generation=catalogGeneration
    const selectedModels=Object.fromEntries(Object.entries(selections).map(([id,row])=>[id,Array.isArray(row?.models)?row.models:[]]))
    const result=projectProviders(await configureProvider({op:'review_options',salt:reviewSalt,selectedModels})).providers
    if(providerWriting||generation!==catalogGeneration)return []
    const routes=[]
    for(const row of result){
      if(!row.editable||!row.hasKey||row.source!=='providers'||row.apiMode!=='chat_completions'||!/^[0-9a-f]{64}$/.test(row.reviewFingerprint||''))continue
      let host;try{host=reviewProviderHost(row.baseURL,'chat_completions')}catch{continue}
      for(const model of row.models){
        const id=createHash('sha256').update(JSON.stringify([row.id,row.baseURL,model,row.reviewFingerprint,generation])).digest('hex')
        routes.push({id,label:row.name,model,host,providerId:row.id,baseURL:row.baseURL,fingerprint:row.reviewFingerprint})
      }
    }
    return routes
  }
  const reviews=createEGMReview({
    directory,run:egmReviewRun,
    routes:async()=>(await reviewRoutes()).map(({id,label,model,host})=>({id,label,model,host})),
    resolveRoute:async id=>{
      const selected=(await reviewRoutes()).find(x=>x.id===id)
      if(!selected||providerWriting)throw Error('Review provider unavailable')
      const {review}=await configureProvider({op:'review',id:selected.providerId,model:selected.model,baseURL:selected.baseURL,salt:reviewSalt,fingerprint:selected.fingerprint})
      if(review.model!==selected.model||review.baseURL!==selected.baseURL||providerWriting)throw Error('Review provider changed')
      if(selected.label.includes(review.key)||selected.model.includes(review.key))throw Error('Invalid review route')
      return {label:selected.label,model:selected.model,baseURL:selected.baseURL,key:review.key,mode:'chat_completions'}
    }
  })
  async function models(refresh=false){
    if(providerWriting||oauth.busy())throw Error('Wait for the provider change to finish')
    const generation=catalogGeneration
    const finish=rows=>{
      if(generation!==catalogGeneration||providerWriting||oauth.busy())throw Error('Hermes provider changed. Reload models.')
      catalog=rows;catalogAt=Date.now();return rows
    }
    if(!refresh&&catalogAt&&Date.now()-catalogAt<30000)return catalog
    const rows=[],modelIDs=new Set()
    let nativeProviders=[]
    if(configureProvider){
      nativeProviders=(await readConfiguredProviders()).providers
      hasNativeProviders=nativeProviders.length>0
    }
    const isGroq=(provider,slug)=>{
      if(slug==='groq')return true
      try{return new URL(provider?.baseURL).hostname==='api.groq.com'}catch{return false}
    }
    // Groq exposes speech, transcription and moderation models in /models
    // too. These models cannot act as coding/chat agents.
    const groqNonChat=model=>/^(?:whisper-|canopylabs\/orpheus-|playai-tts|openai\/gpt-oss-safeguard-|meta-llama\/llama-prompt-guard-)/i.test(model)
    const groqReasoning=['low','medium','high']
    const isGroqOSS=(groq,model)=>groq&&/^openai\/gpt-oss-(20|120)b$/.test(model)
    const add=(provider,model,displayName,providerName,caps={},route)=>{
      const id=`${provider}/${model}`,groq=isGroq(route,provider)
      if(!model||model==='hermes-agent'||(groq&&groqNonChat(model))||modelIDs.has(id))return
      modelIDs.add(id)
      const groqOSS=isGroqOSS(groq,model)
      const levels=groqOSS?groqReasoning:caps.reasoning===true&&Array.isArray(caps.reasoning_efforts)?caps.reasoning_efforts.filter(x=>typeof x==='string'&&['none','minimal','low','medium','high','xhigh','max','ultra'].includes(x)&&!(x==='none'&&caps.can_disable_reasoning===false)):[]
      rows.push({model:id,displayName,openedProviderName:providerName,openedProviderID:provider,
        ...(route?.provider?{provider:route.provider,providerModel:model}:{}),groqOSS,
        supportedReasoningEfforts:[...new Set(levels)].map(reasoningEffort=>({reasoningEffort})),
        ...(!groq&&caps.fast===true?{additionalSpeedTiers:['fast']}:{}),
        ...(groqOSS?{defaultReasoningEffort:'low'}:(typeof caps.default_reasoning_effort==='string'&&levels.includes(caps.default_reasoning_effort)?{defaultReasoningEffort:caps.default_reasoning_effort}:{}))})
    }
    // App-managed endpoints have only explicitly configured models. Never
    // call the global inventory for these: it probes arbitrary providers' full
    // catalogs and can import hundreds of unselected, unusable models.
    if(nativeProviders.length){
      for(const x of nativeProviders){
        if(!x.hasKey||typeof x.model!=='string'||!x.model.trim()||typeof x.id!=='string'||!x.id)continue
        // Hermes' v12+ named providers are routed by the stored key, not a
        // guessed slug or another provider's active global configuration.
        // Older direct/legacy configs without an explicit named route are
        // usable only as the native active default.
        const provider=x.source==='providers'?x.id:undefined
        const declared=provider&&Array.isArray(x.models)?[x.model,...x.models]:[x.model]
        for(const raw of declared){
          if(typeof raw!=='string'||!raw.trim()||raw.length>160||/[\x00-\x1f]/.test(raw))continue
          let model=raw.trim()
          if(isGroq(x,x.id)&&/^gpt-oss-(20|120)b$/.test(model))model='openai/'+model
          if(!provider&&(!x.active||model!==x.model.trim()))continue
          add(x.id,model,model,x.name,{}, {...x,provider})
        }
      }
    }
    const oauthIDs=nativeProviders.length?new Set((await oauth.providers()).filter(p=>p.connected).map(p=>p.providerID)):null
    if(oauthIDs&&!oauthIDs.size)return finish(rows)
    try{
      const payload=await request('/api/model/options',undefined,8000)
      for(const provider of (Array.isArray(payload.providers)?payload.providers:[])){
        if(typeof provider.slug!=='string'||!provider.slug||!Array.isArray(provider.models)||(oauthIDs&&!oauthIDs.has(provider.slug)))continue
        // App-managed custom endpoints require a verified configuration
        // projection. Never resurrect their discovery rows if it is empty.
        if(/^(?:custom:)?openedchat-[0-9a-f]{32}$/.test(provider.slug))continue
        const providerName=provider.slug==='groq'?'Groq':provider.slug.replace(/^(?:custom:)?openedchat-[0-9a-f]{32}$/,'Custom API')
        for(const model of provider.models){
          if(typeof model!=='string')continue
          add(provider.slug,model,model,providerName,provider.capabilities?.[model]||{},{provider:provider.slug})
        }
      }
    }catch{} // older gateways may not serve the Hermes Desktop inventory route
    if(!rows.length&&!oauthIDs){
      const result=await request('/v1/models')
      for(const x of (Array.isArray(result.data)?result.data:[]))
        if(typeof x.id==='string'&&x.id&&x.id!=='hermes-agent'&&!/^(?:custom:)?openedchat-[0-9a-f]{32}(?:\/|$)/.test(x.id))rows.push({model:x.id,displayName:x.id,supportedReasoningEfforts:[]})
    }
    return finish(rows)
  }
  function item(turn,text,type='agentMessage'){turn.items.push({id:uuid(),type,text:safe(text)})}
  function runError(detail){
    return safeProcessPreview(detail,x=>redactProcess(safe(x)).replace(/\bgsk_[A-Za-z0-9_-]+/g,'[REDACTED]'),1000)
  }
  const label=value=>diagnosticLabel(value,x=>redactProcess(safe(x)))
  const attributionModel=value=>modelAttributionLabel(value,x=>redactProcess(safe(x)))
  const selection=chosen=>({model:label(chosen?.providerModel||chosen?.displayName||chosen?.model),provider:label(chosen?.openedProviderName||chosen?.provider)||'Custom API'})
  function sanitizedRun(record){
    if(!record||!['completed','failed','interrupted','unknown'].includes(record.runState)||
      !['submission','runtime','status'].includes(record.stage)||!Number.isFinite(record.endedAt)||record.endedAt<0)return undefined
    const selectedModel=label(record.selectedModel),selectedProvider=label(record.selectedProvider),runtimeModel=label(record.runtimeModel),runtimeProvider=label(record.runtimeProvider)
    const evidence=sanitizeEvidence(record.evidence)
    return {runState:record.runState,stage:record.stage,endedAt:record.endedAt,durationMs:Math.min(86400000,Math.max(0,Math.round(Number(record.durationMs)||0))),
      ...(selectedModel?{selectedModel}:{}),...(selectedProvider?{selectedProvider}:{}),...(runtimeModel?{runtimeModel}:{}),...(runtimeProvider?{runtimeProvider}:{}),...(evidence?{evidence}:{})}
  }
  function publishRun(turn){
    const row=sanitizedRun(turn.runDiagnostic)
    if(row)try{onRunDiagnostic(turn.id,row)}catch{} // diagnostics must not break execution
  }
  function recordRun(turn,runState,stage,evidence,runtime){
    const nowMs=Date.now(),previous=turn.runDiagnostic
    // A failed status observation is explicitly unknown, not a terminal run.
    // If the agent later returns a terminal result, measure through that result.
    const old=previous?.stage==='status'&&previous.runState==='unknown'&&stage!=='status'?undefined:previous
    turn.runDiagnostic=sanitizedRun({runState,stage,endedAt:old?.endedAt??nowMs,
      durationMs:old?.durationMs??(nowMs-(turn.startedAtMs||turn.startedAt*1000||nowMs)),
      selectedModel:turn.requestedDiagnostic?.model,selectedProvider:turn.requestedDiagnostic?.provider,
      runtimeModel:runtime?.model??old?.runtimeModel,runtimeProvider:runtime?.provider??old?.runtimeProvider,evidence})
    publishRun(turn)
  }
  function rememberFailure(turn,evidence){
    const next=sanitizeEvidence(pickEvidence(sanitizeEvidence(turn.failureEvidence),evidence))
    if(!next)return
    turn.failureEvidence=next
    // Late precise SSE event may upgrade the same failed runtime. It must
    // never overwrite a completed/interrupted/unknown run or add duplicates.
    if(turn.status==='failed'&&turn.runDiagnostic?.runState==='failed'&&turn.runDiagnostic.stage==='runtime'){
      turn.error={message:failureText(next)};recordRun(turn,'failed','runtime',next)
    }
  }
  // A native approval is not a generic launch confirmation. Never resolve it
  // automatically, and never send a session-wide or permanent approval.
  function rememberApproval(turn,event){
    if(!event||typeof event!=='object')return
    const requestID=typeof event.request_id==='string'&&event.request_id.length<=256?event.request_id:''
    const source=[event.command,event.description].filter(x=>typeof x==='string'&&x.trim()).join('\n')
    const message=runError(source)
    const choices=Array.isArray(event.choices)?event.choices.map(x=>typeof x==='string'?x:x?.value??x?.choice??x?.id):[]
    const complete=!!event.command&&typeof event.command==='string'&&!event.effect&&!event.smart_denied&&!!source&&!!message&&message===source&&source.length<=1000&&!processSensitivePath(source)&&!/\[(?:redacted|secret|omitted)\]|…/i.test(source)
    turn.openedApproval={requestID, message:message||'Hermes requires approval for a native tool.',canApprove:!!requestID&&complete&&choices.includes('once'),canDeny:!!requestID}
  }
  function settle(thread,turn,result){
    // A busy run is polled by both foreground reads and reconciliation.
    // Rewriting the entire saved history for identical running metadata
    // blocks the Node event loop and wears disk without recording progress.
    const beforeStatus=turn.status,beforeModel=turn.model,beforeActual=turn.openedActualModel
    const beforeApproval=JSON.stringify(turn.openedApproval)
    const status=result.status
    const runtimeModel=attributionModel(result.runtime?.model)
    if(runtimeModel){turn.model=runtimeModel;turn.openedActualModel=runtimeModel}
    if(status==='waiting_for_approval'){
      if(result.approval)rememberApproval(turn,result.approval)
      else if(!turn.openedApproval)turn.openedApproval={requestID:'',message:'Hermes is waiting for an approval that the server did not expose.',canApprove:false,canDeny:false}
    }else if(typeof status==='string'){
      delete turn.openedApproval
    }
    if(status==='completed'){
      const output=typeof result.output==='string'?safe(result.output):''
      if(output.trim()&&!turn.items.some(i=>i.type==='agentMessage'&&typeof i.text==='string'&&i.text.trim()))item(turn,output)
      const hasText=turn.items.some(i=>i.type==='agentMessage'&&typeof i.text==='string'&&i.text.trim())
      if(hasText)delete turn.finalReplyUntil
      else if(!turn.finalReplyUntil)turn.finalReplyUntil=Date.now()+60000
      turn.status='completed';recordRun(turn,'completed','runtime',undefined,result.runtime)
    }
    else if(status==='failed'){
      rememberFailure(turn,classifyHermesFailure(result));turn.error={message:failureText(turn.failureEvidence)};turn.status='failed';recordRun(turn,'failed','runtime',turn.failureEvidence,result.runtime)
    }
    else if(['cancelled','interrupted'].includes(status)){turn.status='interrupted';recordRun(turn,'interrupted','runtime',undefined,result.runtime)}
    else if(status==='unknown'){turn.error={message:'Hermes cannot confirm this run after a restart. Check the server before retrying.'};turn.status='failed';thread.uncertain=true;recordRun(turn,'unknown','status',{reason:'run_unknown',source:'api_poll'})}
    else if(status==='stopping')turn.status='stopping'
    if(!active.has(turn.status)){
      thread.updatedAt=now();for(const item of turn.items)if(item.type==='dynamicToolCall'&&item.status==='inProgress')item.status='unknown'
      save() // terminal or late final output always durable before reply
    }else if(beforeStatus!==turn.status||beforeModel!==turn.model||beforeActual!==turn.openedActualModel||beforeApproval!==JSON.stringify(turn.openedApproval))save()
  }
  const eventReaders=new Map()
  async function observe(thread,turn){
    if(!turn.runId||eventReaders.has(turn.id))return
    const controller=new AbortController();eventReaders.set(turn.id,controller)
    try{
      const cap=await capabilities();if(!cap.features.run_events_sse)return
      const res=await fetch(new URL(`/v1/runs/${encodeURIComponent(turn.runId)}/events`,base),{headers:{Authorization:`Bearer ${key}`,Accept:'text/event-stream'},redirect:'error',signal:controller.signal})
      if(!res.ok||!res.body)return
      let buf='';const decoder=new TextDecoder()
      for await(const chunk of res.body){
        buf+=decoder.decode(chunk,{stream:true});if(buf.length>128000){controller.abort();break}
        let match
        while((match=/\r?\n\r?\n/.exec(buf))){
          const frame=buf.slice(0,match.index);buf=buf.slice(match.index+match[0].length)
          const lines=frame.split(/\r?\n/);const raw=lines.filter(x=>x.startsWith('data:')).map(x=>x.slice(5).trimStart()).join('\n');if(!raw)continue
          let e;try{e=JSON.parse(raw)}catch{continue}
          const type=lines.find(x=>x.startsWith('event:'))?.slice(6).trim()||e.type||e.event
          if(type==='approval.request'){
            if(active.has(turn.status)){rememberApproval(turn,e);save()}
            continue
          }
          if(type==='approval.responded'){
            if(!e.request_id||e.request_id===turn.openedApproval?.requestID){delete turn.openedApproval;save()}
            continue
          }
          if(type==='run.failed'||type==='error'){
            if(e.run_id!==undefined&&e.run_id!==turn.runId)continue
            if(active.has(turn.status)||turn.runDiagnostic?.runState==='failed'){
              rememberFailure(turn,classifyHermesFailure(e,'api_sse'));save()
            }
          }
          if(type==='message.interim'&&typeof e.text==='string'){
            const preview=safeProcessPreview(e.text,x=>redactProcess(safe(x)),1200)
            if(preview){
              const id=typeof e.seq==='number'?'interim-'+String(e.seq):'interim-'+uuid()
              if(!turn.items.some(i=>i.id===id||i.type==='agentCommentary'&&i.text===preview)){
                turn.items.push({id,type:'agentCommentary',text:preview,status:'completed'});save()
              }
            }
            continue
          }
          if(!['tool.started','tool.completed','tool.failed'].includes(type))continue
          if(typeof e.tool!=='string')continue
          const id=typeof e.tool_call_id==='string'?`hermes-${e.tool_call_id}`:null
          let target=id?turn.items.find(i=>i.id===id):null
          if(type!=='tool.started'&&!target&&!id)target=turn.items.find(i=>i.type==='dynamicToolCall'&&i.tool===safe(e.tool)&&i.status==='inProgress')
          if(!target){target={id:id||uuid(),type:'dynamicToolCall',tool:safe(e.tool).slice(0,128),status:'inProgress'};turn.items.push(target)}
          const trace=target.openedTrace??{}
          if(type==='tool.started'){
            // A replay or a late SSE frame must not revive a finished tool.
            if(target.status==='inProgress'&&!active.has(turn.status))target.status='unknown'
            if(typeof e.preview==='string'&&processSensitivePath(e.preview))trace.sensitive=true
            const preview=trace.sensitive?undefined:safeProcessPreview(e.preview,x=>redactProcess(safe(x)),500)
            if(preview)trace.request=preview
          }else{
            target.status=type==='tool.failed'||e.error?'failed':'completed'
            const preview=trace.sensitive?undefined:safeProcessPreview(e.preview,x=>redactProcess(safe(x)),500)
            if(preview)trace[target.status==='failed'?'errorPreview':'resultPreview']=preview
            if(target.status==='failed'&&!trace.errorPreview){
              trace.errorPreview='Hermes reported that this tool failed.'
            }
            delete trace.sensitive
          }
          target.openedTrace=trace
          // Do not retain raw arguments or unbounded tool results.
          save()
        }
      }
    }catch{}finally{eventReaders.delete(turn.id)}
  }
  const updating=new Map()
  async function update(thread){
    const turn=thread.turns.at(-1)
    const recovering=turn?.status==='completed'&&Number.isFinite(turn.finalReplyUntil)&&turn.finalReplyUntil>Date.now()
    if(!turn||(!active.has(turn.status)&&!recovering)||!turn.runId)return
    if(updating.has(turn.id))return updating.get(turn.id)
    const poll=(async()=>{try{const result=await request(`/v1/runs/${encodeURIComponent(turn.runId)}`,undefined,5000);if(result.run_id!==undefined&&result.run_id!==turn.runId){const e=Error('Hermes returned a mismatched run status');e.diagnosticReason='invalid_response';throw e}
    if(thread.turns.at(-1)!==turn||recovering&&(result.status!=='completed'||typeof result.output!=='string'||!safe(result.output).trim()))return
    if(result.status==='failed'){
      rememberFailure(turn,classifyHermesFailure(result));if(!turn.failureEvidence||genericReasons.has(turn.failureEvidence.reason)){const receipt=await nativeReceiptEvidence(env,turn.runId,thread.id,result);if(receipt)rememberFailure(turn,receipt)}
    }settle(thread,turn,result)}catch(e){if(recovering){if(e.status===404){delete turn.finalReplyUntil;save()}return}if(e.status===404){turn.error={message:'Hermes no longer retains this run. Check the server before submitting again.'};turn.status='failed';thread.uncertain=true;recordRun(turn,'unknown','status',{reason:'run_not_retained',source:'local',hermesStatus:404});delete turn.openedApproval;for(const item of turn.items)if(item.type==='dynamicToolCall'&&item.status==='inProgress')item.status='unknown';save()}else{recordRun(turn,'unknown','status',{reason:e.diagnosticReason||'run_unknown',source:'local',hermesStatus:e.status});save();throw e}}})()
    updating.set(turn.id,poll);try{return await poll}finally{updating.delete(turn.id)}
  }
  // Reconcile final results while the owner is away, before Hermes' run cache expires.
  // A restarted gateway resumes persisted run IDs, never resubmits them.
  const reconcile=setInterval(()=>{for(const t of Object.values(threads))update(t).catch(()=>{})},2000);reconcile.unref()
  // Run receipts survive gateway restart; transport summaries remain in memory.
  for(const turn of Object.values(threads).flatMap(t=>t.turns).filter(t=>t.runDiagnostic).sort((a,b)=>(b.runDiagnostic.endedAt||0)-(a.runDiagnostic.endedAt||0)).slice(0,50))publishRun(turn)
  for(const t of Object.values(threads)){for(const turn of t.turns.filter(x=>active.has(x.status)&&!x.runId)){t.uncertain=true;turn.status='failed';turn.error={message:'Hermes submission outcome is unknown after restart. Check the server before retrying.'};recordRun(turn,'unknown','submission',{reason:'run_unknown',source:'local'});save()}const turn=t.turns.at(-1);if(turn&&active.has(turn.status)&&turn.runId)void observe(t,turn)}

  return {status,providerManagement:!!configureProvider,close(){oauth.close();reviews.close();clearInterval(reconcile);for(const controller of eventReaders.values())controller.abort()},async rpc(method,params={},timeout=12000){
    switch(method){
      case 'oauth/providers':case 'oauth/start':case 'oauth/status':case 'oauth/complete':case 'oauth/cancel':return oauth.rpc(method,params)
      case 'egm/options':case 'egm/start':case 'egm/status':case 'egm/cancel':return reviews.rpc(method,params)
      case 'status':case 'account/read':return status()
      case 'hermes/provider/status': {
        if(!configureProvider)throw Error('Provider management requires a locally managed Hermes installation')
        return readConfiguredProviders()
      }
      case 'hermes/provider/save':case 'hermes/provider/select':case 'hermes/provider/delete': {
        if(!configureProvider)throw Error('Provider management requires a locally managed Hermes installation')
        if(providerWriting||oauth.busy()||reviews.busy()||Object.values(threads).some(t=>t.turns.some(x=>active.has(x.status))))throw Error('Wait until Hermes is idle before changing a provider')
        const op=method.split('/').at(-1)
        const fields=op==='save'?providerInput(params):{id:params.id}
        if(op!=='save'&&!/^openedchat-[0-9a-f]{32}$/.test(fields.id??''))throw Error('Invalid provider')
        providerWriting=true;catalogGeneration++;catalog=[];catalogAt=0
        try {
          const result=await configureProvider({op,...fields})
          if(op==='save'){
            const row=result.providers.find(x=>x.id===result.savedID)
            if(!row)throw Error('Hermes provider readback failed')
            // The native config API may retain catalog entries from before an
            // edit. Persist only the explicitly supplied application choices.
            persistSelections({...selections,[row.id]:{baseURL:row.baseURL,model:row.model,models:fields.models}})
          }else if(op==='delete'){
            const next={...selections};delete next[fields.id];persistSelections(next)
          }
          return projectProviders(result)
        }
        finally{providerWriting=false}
      }
      case 'model/list':return {data:(await models()).map(({providerModel,provider,groqOSS,...item})=>item),nextCursor:null}
      case 'thread/list':{const all=Object.values(threads).filter(t=>!t.archived),project=params.cwd&&all.length?directory(params.cwd):null;const data=all.filter(t=>!project||t.cwd===project).sort((a,b)=>b.updatedAt-a.updatedAt).map(t=>clean(t));return {data,nextCursor:null}}
      case 'thread/start':{const t={id:uuid(),cwd:directory(params.cwd),name:'',preview:'',createdAt:now(),updatedAt:now(),turns:[]};threads[t.id]=t;save();return {thread:clean(t,true)}}
      case 'thread/name/set':{const t=get(params.threadId);if(t.archived||t.turns.some(x=>active.has(x.status)))throw Error('Chat is archived or running');t.name=safe(params.name);save();return {}}
      case 'thread/archive':{const t=get(params.threadId);if(t.uncertain||t.turns.some(x=>active.has(x.status)))throw Error('Check the current run before archiving');t.archived=true;save();return {}}
      case 'thread/resume':case 'thread/read':{const t=get(params.threadId);if(params.cwd&&directory(params.cwd)!==t.cwd)throw Error('Hermes project does not match chat');await update(t);return {thread:clean(t,true)}}
      case 'turn/start':{
        if(providerWriting||oauth.busy())throw Error('Wait for the provider change to finish')
        const t=get(params.threadId)
        if(t.archived)throw Error('Chat is archived')
        if(directory(params.cwd||t.cwd)!==t.cwd)throw Error('Hermes project does not match chat')
        const {planning}=nativeAccessMode(params.sandboxPolicy,nativeTools)
        if(t.uncertain)throw Error('A previous Hermes execution is uncertain. Confirm its outcome directly in Hermes before starting another chat.');if(t.turns.some(x=>active.has(x.status)))throw Error('An existing Hermes turn is still active')
        if(!Array.isArray(params.input)||!params.input.length||params.input.some(x=>x.type!=='text'||typeof x.text!=='string'))throw Error('Hermes adapter currently supports text input only')
        const input=params.input.map(x=>x.text).join('\n');if(!input.trim())throw Error('Empty Hermes input')
        const generation=catalogGeneration;const advertised=await models(hasNativeProviders);const selected=advertised.find(x=>x.model===params.model)
        if(!advertised.length)throw Error('Connect a model provider in Models before starting Hermes')
        if(!selected)throw Error('Choose an advertised model for Hermes')
        const effort=params.effort||params.reasoningEffort||(selected.groqOSS?'low':undefined)
        if(effort&&!selected?.supportedReasoningEfforts.some(x=>x.reasoningEffort===effort))throw Error('The Hermes server has not advertised this reasoning setting')
        const tier=params.serviceTierForTurn||params.serviceTier
        if(tier&&(!['fast','default'].includes(tier)||!selected?.additionalSpeedTiers?.includes('fast')))throw Error('The Hermes server has not advertised this speed setting')
        const modelOptions={...(effort?{reasoning_effort:effort}:{}),...(tier?{service_tier:tier==='fast'?'priority':'default'}:{})}
        const routing=selected?.provider?{model:selected.providerModel,provider:selected.provider}:{}

        const instructions=typeof toolInstructions==='function'?await toolInstructions({threadId:t.id,cwd:t.cwd,writable:!planning}):toolInstructions
        if(generation!==catalogGeneration||providerWriting||oauth.busy())throw Error('Hermes provider changed. Reload models.')
        const requestedDiagnostic=selection(selected)
        const turn={id:uuid(),status:'inProgress',startedAt:now(),startedAtMs:Date.now(),requestedDiagnostic,openedRequestedModel:attributionModel(selected?.providerModel||selected?.displayName||selected?.model),items:[{id:uuid(),type:'userMessage',content:[{type:'text',text:safe(input)}]}]}
        turn.submissionKey=turn.id;t.turns.push(turn);if(!t.preview)t.preview=safe(input.slice(0,120));t.updatedAt=now();save()
        // Managed fallback entries use the owner's active native default;
        // inventory entries route explicitly to the advertised provider/model.
        try{const r=await request('/v1/runs',{input,session_id:t.id,...routing,...(Object.keys(modelOptions).length?{model_options:modelOptions}:{}),instructions:`The selected project directory is ${t.cwd}. Work primarily in this directory; native Hermes tool permissions apply.\n${instructions}\n${params.openedClientReceiptContext||''}\n${planning?advisoryPlanInstruction:''}`},timeout,{'Idempotency-Key':turn.submissionKey});if(typeof r.run_id!=='string'||!r.run_id){const e=Error('Hermes returned no run identifier');e.diagnosticReason='missing_run_id';throw e}turn.runId=r.run_id;save();void observe(t,turn);return {turn:{id:turn.id,status:turn.status,openedRequestedModel:turn.openedRequestedModel,openedActualModel:turn.openedActualModel,items:turn.items}}}catch(e){turn.status='failed';turn.error={message:safe(`Hermes submission status is uncertain: ${e.message}. Check the server before retrying.`)};t.uncertain=true;recordRun(turn,'unknown','submission',{reason:e.diagnosticReason||'run_unknown',source:'local',hermesStatus:e.status});save();throw e}
      }
      case 'turn/approval':{
        const t=get(params.threadId),turn=t.turns.find(x=>x.id===params.turnId)
        if(!turn?.runId||!active.has(turn.status)||params.confirmed!==true)throw Error('No active Hermes approval')
        await update(t)
        const a=turn.openedApproval
        if(!active.has(turn.status)||!a?.requestID||params.requestID!==a.requestID||
           !['once','deny'].includes(params.choice)||(params.choice==='once'&&!a.canApprove)||(params.choice==='deny'&&!a.canDeny))
          throw Error('The Hermes approval is no longer available or cannot be safely approved')
        const response=await request(`/v1/runs/${encodeURIComponent(turn.runId)}/approval`,{request_id:a.requestID,choice:params.choice},timeout)
        if(turn.openedApproval?.requestID===a.requestID)delete turn.openedApproval
        save()
        return response
      }
      case 'turn/interrupt':{const t=get(params.threadId);const turn=t.turns.find(x=>x.id===params.turnId);if(!turn?.runId||!active.has(turn.status))throw Error('No active Hermes turn');await request(`/v1/runs/${encodeURIComponent(turn.runId)}/stop`,{},timeout);turn.status='stopping';save();return {}}
      case 'account/logout':return {} // Local Hermes credentials are managed by the owner, never deleted by this adapter.
      default:throw Error(`Hermes does not support RPC ${method}`)
    }
  }}
}
