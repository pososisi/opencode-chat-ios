// Claude Code CLI adapter. The process uses its own server-side Anthropic login.
// https://code.claude.com/docs/en/cli-reference
// https://code.claude.com/docs/en/how-claude-code-works
import { spawn } from 'node:child_process'
import { randomUUID, createHmac, randomBytes } from 'node:crypto'
import { mkdirSync, readFileSync, writeFileSync, renameSync, realpathSync, statSync, unlinkSync, openSync, closeSync, fstatSync, constants, accessSync } from 'node:fs'
import https from 'node:https'
import { resolve, relative, isAbsolute } from 'node:path'
import { createInterface } from 'node:readline'
import { createEGMReview, createNativeEGMPlugin } from './egm-review.mjs'
import { safeProcessPreview, processToolContext } from './agent-instructions.mjs'

const stamp = () => Date.now()
const copy = x => JSON.parse(JSON.stringify(x))
const errorText = 'Claude Code request failed. Check the CLI login, server logs and model availability.'
const modelName = x => typeof x === 'string' && /^[a-zA-Z0-9_.:[\]/-]{1,160}$/.test(x)
const aliases = ['default', 'sonnet', 'opus', 'haiku']
const safeTools = ['Read','Glob','Grep']
const writeTools = ['Edit','Write']
const maximumTurnMs = 30 * 60 * 1000
const maxText = 256_000

// Model aliases do not prove access to an account or actual effort support.
// Only report known exact models observed from Anthropic's session output.
function effortsFor(model) {
  if (/^claude-(?:(?:opus|sonnet)-5(?:-[56])?|haiku-5-5|opus-4-[78]|fable-5(?:-[12])?)(?:\[1m\])?$/.test(model ?? '')) return ['low','medium','high','xhigh','max']
  if (/^claude-(?:opus|sonnet)-4-6(?:\[1m\])?$/.test(model ?? '')) return ['low','medium','high','max']
  return []
}
function describeModel(name, actual) {
  const efforts = effortsFor(actual ?? name)
  return {id:name,model:name,displayName:name,isDefault:name==='default',
    description:actual && actual!==name ? actual : 'Claude Code model selector',
    supportedReasoningEfforts:efforts.map(reasoningEffort=>({reasoningEffort})),
    defaultReasoningEffort:efforts.includes('medium')?'medium':'',supportsFast:false}
}
function contained(root,path) {
  const rel=relative(root,path)
  return !isAbsolute(rel) && rel!=='..' && !rel.startsWith('../')
}
function stop(child,signal='SIGTERM') {
  try { if (process.platform!=='win32' && child.pid) process.kill(-child.pid,signal); else child.kill(signal) } catch {}
}
async function capture(binary,args,opts,timeout=8000) {
  return new Promise((resolve,reject)=>{
    const child=spawn(binary,args,{...opts,stdio:['ignore','pipe','pipe'],detached:process.platform!=='win32'})
    let data='', done=false
    const finish=(error,value)=>{if(done)return;done=true;clearTimeout(timer);error?reject(error):resolve(value)}
    const timer=setTimeout(()=>{stop(child,'SIGKILL');finish(Error('Claude Code CLI timeout'))},timeout)
    child.stdout.on('data',chunk=>{data+=chunk;if(data.length>1_000_000){stop(child,'SIGKILL');finish(Error('Claude Code output too large'))}})
    child.stderr.resume()
    child.on('error',()=>finish(Error('Claude Code CLI not available. Install and authenticate claude on the server.')))
    child.on('close',code=>finish(null,{code,data}))
  })
}

// Native Claude CLI supports paste-code OAuth since 2.1.126; 2.1.268+
// reports configDirectory in auth status. 2.1.358 was smoke-tested locally.
// This only bridges the native terminal; it never exchanges codes or reads tokens.
const accountURL=value=>{try{if(typeof value!=='string'||value.length>4096||/[\x00-\x20\x7f]/.test(value))return null;const u=new URL(value);if(u.protocol!=='https:'||u.hostname!=='claude.ai'||u.port||u.username||u.password||u.pathname!=='/oauth/authorize'||u.hash||!u.search||!/^[A-Za-z0-9._~%+&=-]+$/.test(u.search.slice(1)))return null;return u.href}catch{return null}}
const exactAuthParams=(p,fields)=>p&&typeof p==='object'&&!Array.isArray(p)&&Object.keys(p).length===fields.length&&fields.every(k=>Object.hasOwn(p,k))
const authModeConflict=env=>Object.keys(env).some(k=>env[k]&&/^(?:ANTHROPIC_(?:API_KEY|AUTH_TOKEN|BASE_URL|CUSTOM_HEADERS)|CLAUDE_CODE_(?:OAUTH_TOKEN|USE_BEDROCK|USE_VERTEX|USE_FOUNDRY))$/i.test(k))
const authQuote=x=>"'"+String(x).replaceAll("'","'\\''")+"'"
export function createClaudeAccountLogin({binary,options,available=()=>true,idle=()=>true}={}){
  let attempt=null,starting=false,closed=false
  const current=()=>options()
  async function compatible(){try{if(closed)return false;const opts=current();if(authModeConflict(opts.env)||!opts.env.HOME)return false;accessSync('/usr/bin/script',constants.X_OK);const r=await capture(binary(),['--version'],opts);const v=r.data.match(/^2\.1\.(\d+)\b/);return r.code===0&&!!v&&Number(v[1])>=268}catch{return false}}
  async function verified(opts){try{const r=await capture(binary(),['auth','status'],opts);const a=JSON.parse(r.data),expected=resolve(opts.env.CLAUDE_CONFIG_DIR||resolve(opts.env.HOME,'.claude'));return r.code===0&&a.loggedIn===true&&a.authMethod==='claude.ai'&&typeof a.configDirectory==='string'&&resolve(a.configDirectory)===expected}catch{return false}}
  function busy(){return starting||!!(attempt&&['starting','awaitingCode','verifying','cancelling'].includes(attempt.state))}
  function reply(local){return {state:local.state==='cancelling'?'verifying':local.state,loginId:local.loginId,...(local.state==='awaitingCode'&&local.url?{verificationUrl:local.url}:{})}}
  function terminate(local,state){if(local.ended)return;local.state='cancelling';local.terminal=state;delete local.url;local.buffer='';clearTimeout(local.timer);if(local.child.exitCode===null&&local.child.signalCode===null){stop(local.child);local.killTimer=setTimeout(()=>{if(local.child.exitCode===null&&local.child.signalCode===null)stop(local.child,'SIGKILL')},1500);local.killTimer.unref()}}
  async function start(params){if(!exactAuthParams(params,['confirmed'])||params.confirmed!==true)throw Error('Confirm Claude account sign-in');if(closed||!available())throw Error('Claude account sign-in unavailable; remove the configured API key first');if(attempt&&busy()&&!starting)return reply(attempt);if(starting||!idle())throw Error('Wait for Claude Code to finish before signing in');starting=true
    try{if(!await compatible())throw Error('Native Claude account sign-in unavailable for this server');const opts=current();if(await verified(opts))return {state:'authenticated'};if(closed||!available()||!idle())throw Error('Claude account sign-in is no longer available')
      // util-linux script provides a native terminal for the pinned CLI. No log
      // destination, no arbitrary commands, no account code in arguments/env.
      const child=spawn('/usr/bin/script',['-qefc','stty cols 512 rows 24 -echo; exec '+authQuote(binary())+' auth login','/dev/null'],{cwd:opts.cwd,env:{...opts.env,SHELL:'/bin/sh',TERM:'xterm',BROWSER:'/bin/false',DISPLAY:'',WAYLAND_DISPLAY:''},stdio:['pipe','pipe','ignore'],detached:true})
      const local={child,state:'starting',loginId:randomUUID(),buffer:'',ended:false};attempt=local
      local.finished=new Promise(done=>{local.resolve=done})
      local.timer=setTimeout(()=>terminate(local,'expired'),10*60_000);local.timer.unref()
      local.startTimer=setTimeout(()=>{if(local.state==='starting')terminate(local,'failed')},30000);local.startTimer.unref()
      const finish=async(code)=>{if(local.ended)return;local.ended=true;clearTimeout(local.timer);clearTimeout(local.killTimer);clearTimeout(local.startTimer);delete local.url;local.buffer='';if(local.terminal)local.state=local.terminal;else if(code===0){local.state='verifying';local.state=await verified(opts)?'authenticated':'failed'}else local.state='failed';local.resolve()}
      child.stdout.setEncoding('utf8');child.stdout.on('data',piece=>{if(local.state!=='starting')return;local.buffer+=piece;if(local.buffer.length>16384){terminate(local,'failed');return}const output=local.buffer.replace(/\x1b\[[0-?]*[ -/]*[@-~]/g,'');if(!/Paste code here if prompted\s*>/i.test(output))return;const urls=[...local.buffer.matchAll(/https:\/\/[^\x00-\x20\x7f]+/g)].map(x=>accountURL(x[0])).filter(Boolean);const unique=[...new Set(urls)];if(unique.length!==1){terminate(local,'failed');return}local.url=unique[0];local.buffer='';local.state='awaitingCode';clearTimeout(local.startTimer)})
      child.stdin.on('error',()=>terminate(local,'failed'));child.on('error',()=>finish(-1));child.on('close',code=>finish(code))
      return reply(local)
    }finally{starting=false}
  }
  function get(params,fields){if(!exactAuthParams(params,fields)||typeof params.loginId!=='string'||params.loginId.length>40||!attempt||attempt.loginId!==params.loginId)throw Error('Unknown Claude authentication attempt');return attempt}
  async function submit(params){const local=get(params,['loginId','code','confirmed']);if(params.confirmed!==true||local.state!=='awaitingCode'||typeof params.code!=='string'||!/^[A-Za-z0-9._~+/%=#-]{4,4096}$/.test(params.code))throw Error('Enter the browser authorization code');local.state='verifying';delete local.url;local.child.stdin.write(params.code+'\n',e=>{if(e)terminate(local,'failed')});return reply(local)}
  async function cancel(params){const local=get(params,['loginId','confirmed']);if(params.confirmed!==true)throw Error('Confirm cancelling Claude sign-in');if(!local.ended)terminate(local,'cancelled');if(local.state==='cancelling'||local.state==='verifying')await Promise.race([local.finished,new Promise(done=>{const timeout=setTimeout(done,3500);timeout.unref()})]);return reply(local)}
  return {capabilities:async()=>({accountLogin:await compatible()}),start,status:params=>reply(get(params,['loginId'])),submit,cancel,busy,close(){closed=true;if(attempt&&!attempt.ended)terminate(attempt,'cancelled')}}
}

const apiOrigin='https://api.anthropic.com'
const validApiKey=x=>typeof x==='string'&&/^sk-ant-api[A-Za-z0-9_-]{20,512}$/.test(x)
export function claudeAPIKeyPath(stateDir){return resolve(stateDir,'claude-api-credentials.json')}
export function readClaudeAPIKey(stateDir){
  let fd
  try{
    fd=openSync(claudeAPIKeyPath(stateDir),constants.O_RDONLY|constants.O_NOFOLLOW|constants.O_NONBLOCK)
    const st=fstatSync(fd)
    if(!st.isFile()||st.nlink!==1||(st.mode&0o077)!==0||st.size>1024||st.uid!==process.getuid?.())throw Error('Invalid Claude API credential storage')
    const key=JSON.parse(readFileSync(fd,'utf8')).key
    if(!validApiKey(key))throw Error('Invalid Claude API credential storage')
    return key
  }catch(e){if(e.code==='ENOENT')return '';throw Error('Invalid Claude API credential storage')}
  finally{if(fd!==undefined)closeSync(fd)}
}
// No completion, no token spend. Only the first-party HTTPS model-list API,
// no caller-supplied host, redirects, TLS bypass, or response-body logging.
export async function verifyClaudeAPIKey(key){
  if(!validApiKey(key))throw Error('Enter an Anthropic API key')
  const status=await new Promise((resolve,reject)=>{
    const req=https.request(apiOrigin+'/v1/models?limit=1',{method:'GET',headers:{'x-api-key':key,'anthropic-version':'2023-06-01'},rejectUnauthorized:true,agent:false},res=>{
      res.destroy();resolve(res.statusCode)
    })
    const timer=setTimeout(()=>req.destroy(Error('timeout')),12000)
    req.once('close',()=>clearTimeout(timer))
    req.once('error',()=>reject(Error('Could not validate the Anthropic API key. Check the server connection.')))
    req.end()
  })
  if(status===401||status===403)throw Error('Anthropic rejected the API key')
  if(status!==200)throw Error('Could not validate the Anthropic API key (HTTP '+status+')')
}

export async function createClaudeEngine({cwd,stateDir,env=process.env,toolInstructions='',mcpConfig,mcpTools=[],onTurnCompleted,claudeBinary,turnTimeoutMs=maximumTurnMs,redactProcess=String,verifyAPIKey=verifyClaudeAPIKey}={}) {
  const root=realpathSync(cwd), folder=resolve(stateDir)
  if (!statSync(root).isDirectory()) throw Error('Invalid Claude workspace')
  mkdirSync(folder,{recursive:true,mode:0o700})
  const canonicalFolder=realpathSync(folder)
  if(contained(root,canonicalFolder))throw Error('Claude state must be outside project files')
  const keyFile=claudeAPIKeyPath(canonicalFolder)
  let managedKey=readClaudeAPIKey(canonicalFolder), authChanging=false
  function scrub(text){
    const value=redactProcess(String(text))
    return managedKey?value.split(managedKey).join('[REDACTED]'):value
  }
  const db=resolve(folder,'claude-threads.json')
  const binary=claudeBinary || env.OPENED_CLAUDE_BIN || 'claude'
  const options={cwd:root,env:{...env,CLAUDE_CODE_SKIP_PROMPT_HISTORY:'0'}}
  // Never inherit Codex/Gateway credentials in CLI child processes. Anthropic
  // login/API env remains available. The caller may pass a deliberately clean env.
  for (const key of Object.keys(options.env)) if (/^(?:OPENED_|CODEX_|OPENAI_|OPENCODE_)/.test(key)) delete options.env[key]
  delete options.env.CLAUDE_CODE_SKIP_PROMPT_HISTORY
  // Print mode uses ANTHROPIC_API_KEY without the interactive approval wizard.
  // Exclude higher-priority auth and proxy variables and pin the first-party endpoint.
  function cliOptions(key=managedKey){
    if(!key)return options
    const clean={...options.env}
    for(const name of Object.keys(clean))if(/^(?:ANTHROPIC_|CLAUDE_CODE_|CLAUDE_CONFIG_DIR$|.*PROXY$|NODE_EXTRA_CA_CERTS$)/i.test(name))delete clean[name]
    clean.ANTHROPIC_API_KEY=key
    clean.ANTHROPIC_BASE_URL=apiOrigin
    return {...options,env:clean}
  }
  let data={threads:{},observed:{}}
  try { const saved=JSON.parse(readFileSync(db,'utf8')); if(saved?.threads && saved?.observed) data=saved } catch(e) { if(e.code!=='ENOENT')throw e }
  const runs=new Map()
  const accountLogin=createClaudeAccountLogin({binary:()=>binary,options:()=>({...options,cwd:canonicalFolder}),available:()=>!managedKey&&!authChanging,idle:()=>!authChanging&&!runs.size&&!review.busy()&&!nativePlugin.busy()})
  function persist() {
    const temp=db+'.'+randomUUID()+'.tmp'
    writeFileSync(temp,JSON.stringify(data),{mode:0o600,flag:'wx'})
    renameSync(temp,db)
  }
  // Interrupted gateway restarts never leave a polling client stuck in progress.
  for(const thread of Object.values(data.threads)) for(const turn of thread.turns||[]) if(turn.status==='inProgress') {
    turn.status='interrupted';turn.completedAt=stamp()
  }
  persist()
  function directory(path=root) {
    const canonical=realpathSync(path)
    if(!contained(root,canonical)||!statSync(canonical).isDirectory())throw Error('Choose a project within the Claude workspace')
    return canonical
  }
  function lookup(id) {
    if(typeof id!=='string'||!Object.hasOwn(data.threads,id))throw Error('Unknown Claude Code conversation')
    return data.threads[id]
  }
  function publicThread(t, include=true) {
    const {sessionStarted,...publicData}=t
    return copy(include ? publicData : {...publicData,turns:[]})
  }
  const configuredModels=String(env.OPENED_CLAUDE_MODELS||'').split(',').map(x=>x.trim()).filter(modelName)
  const listModels=()=>[...new Set([...aliases,...configuredModels,...Object.values(data.observed).filter(modelName)])].map(x=>describeModel(x,data.observed[x]))
  function validateModel(model) {
    if(!listModels().some(m=>m.model===model))throw Error('Unknown Claude Code model')
    return model
  }
  const nativePlugin=createNativeEGMPlugin({engine:'claude',stateDir:canonicalFolder,binary,options:cliOptions})
  const reviewSalt=randomBytes(32)
  const reviewID=(model,account)=>createHmac('sha256',reviewSalt).update(JSON.stringify([model,managedKey,account?.email,account?.authMethod])).digest('hex')
  async function reviewerRoutes(){
    if((await nativePlugin.status()).state!=='installed')return []
    if(!managedKey&&authModeConflict(options.env))return []
    const account=(await auth()).account
    if(!account||(!managedKey&&account.authMethod!=='claude.ai'))return []
    return listModels().filter(x=>!managedKey||!x.model.includes(managedKey)).map(x=>({
      id:reviewID(x.model,account),label:'Claude Code',provider:'claude',model:x.model,
      host:managedKey?'api.anthropic.com':'claude.ai'
    }))
  }
  const review=createEGMReview({directory,routes:reviewerRoutes,resolveRoute:async id=>{
    const selected=(await reviewerRoutes()).find(x=>x.id===id)
    if(!selected||runs.size||authChanging||accountLogin.busy())return null
    return {...selected,native:true,...(managedKey?{key:managedKey}:{})}
  },run:args=>nativePlugin.run(args)})
  let helpPromise
  async function checkCLI() {
    helpPromise ??= capture(binary,['--help'],options).then(({code,data})=>{
      if(code!==0 || !['--restricted','--strict-mcp-config','--tools','--session-id','--resume','--input-format','--system-prompt-snapshot'].every(x=>data.includes(x)))throw Error('Claude Code is outdated. Update the server CLI to a release supporting restricted mode and streaming sessions.')
      return data
    }).catch(e=>{helpPromise=null;throw e})
    return helpPromise
  }
  async function auth() {
    if(managedKey)return {loggedIn:true,account:{type:'claude',authMethod:'api_key',planType:'API'}}
    const {code,data}=await capture(binary,['auth','status'],options)
    let a
    try { a=JSON.parse(data) } catch { throw Error('Cannot read Claude authentication status; run claude auth login in the server terminal.') }
    const loggedIn=code===0 && a.loggedIn===true
    return {loggedIn,account:loggedIn?{type:'claude',email:typeof a.email==='string'?a.email:undefined,planType:typeof a.subscriptionType==='string'?a.subscriptionType:undefined,authMethod:a.authMethod}:null}
  }
  async function changeAPIKey(params,remove=false){
    if(params?.confirmed!==true)throw Error('Confirm Claude API key change on iPhone')
    if(authChanging||accountLogin.busy()||runs.size||review.busy()||nativePlugin.busy())throw Error('Wait for Claude Code to finish before changing authentication')
    if(!remove&&!validApiKey(params?.key))throw Error('Enter an Anthropic API key')
    authChanging=true
    try{
      if(remove){
        try{unlinkSync(keyFile)}catch(e){if(e.code!=='ENOENT')throw Error('Could not remove the Claude API key')}
        managedKey=''
      }else{
        await checkCLI()
        try{await verifyAPIKey(params.key)}catch(e){
          // The built-in validator emits fixed safe diagnostics; never propagate a secret.
          throw Error(String(e.message).split(params.key).join('[REDACTED]'))
        }
        if(runs.size)throw Error('Wait for Claude Code to finish before changing authentication')
        const temp=keyFile+'.'+randomUUID()+'.tmp'
        try{
          writeFileSync(temp,JSON.stringify({key:params.key}),{mode:0o600,flag:'wx'})
          renameSync(temp,keyFile)
        }catch{try{unlinkSync(temp)}catch{};throw Error('Could not save the Claude API key')}
        managedKey=params.key
      }
      return {configured:!!managedKey}
    }finally{authChanging=false}
  }
  function inputBlocks(input) {
    if(!Array.isArray(input)||!input.length)throw Error('Empty Claude Code request')
    return input.map(block=>{
      if(block.type==='text'&&typeof block.text==='string')return {type:'text',text:block.text}
      if(block.type==='image'&&typeof block.url==='string') {
        const match=/^data:(image\/(?:jpeg|png|gif|webp));base64,([A-Za-z0-9+/=]+)$/.exec(block.url)
        if(match)return {type:'image',source:{type:'base64',media_type:match[1],data:match[2]}}
      }
      throw Error('Unsupported Claude Code attachment')
    })
  }
  function notify(t,turn) {
    try { onTurnCompleted?.({threadId:t.id,turn:copy(turn)}) } catch {}
  }
  async function start(t,params) {
    if(authChanging||accountLogin.busy()||review.busy()||nativePlugin.busy())throw Error('Claude authentication, plugin installation or review is in progress')
    if(runs.has(t.id))throw Error('Claude Code turn already running')
    if(directory(params.cwd||t.cwd)!==t.cwd)throw Error('A Claude Code conversation cannot be moved to another project')
    const model=validateModel(params.model||t.model||'default')
    const capability=listModels().find(x=>x.model===model)
    if(params.effort && !capability.supportedReasoningEfforts.some(x=>x.reasoningEffort===params.effort))throw Error('This Claude Code model has no verified support for the requested effort')
    if(params.serviceTierForTurn==='fast')throw Error('Fast mode is not available through this Claude Code adapter')
    const blocks=inputBlocks(params.input)
    const writable=params.sandboxPolicy?.type==='workspaceWrite'
    if(params.sandboxPolicy?.type && !['readOnly','workspaceWrite'].includes(params.sandboxPolicy.type))throw Error('Unsupported permission mode')
    const help=await checkCLI()
    if(authChanging||accountLogin.busy()||review.busy()||nativePlugin.busy())throw Error('Claude authentication, plugin installation or review is in progress')
    if(runs.has(t.id))throw Error('Claude Code turn already running')
    // Only the explicit integration names supplied by the trusted gateway are
    // granted unattended permission, not the MCP server wildcard.
    const config=typeof mcpConfig==='function' ? await mcpConfig({threadId:t.id,cwd:t.cwd,writable}) : (mcpConfig || env.OPENED_CLAUDE_MCP_CONFIG)
    const explicitMcp=config?mcpTools.filter(x=>/^mcp__[A-Za-z0-9_-]+__[A-Za-z0-9_-]+$/.test(x)&&(writable||x==='mcp__agent_skills__opened_development_skill')):[]
    const instructions=typeof toolInstructions==='function' ? await toolInstructions({threadId:t.id,cwd:t.cwd,writable,browserNative:explicitMcp.includes('mcp__steel__opened_browser')}) : toolInstructions
    if(authChanging||accountLogin.busy()||review.busy()||nativePlugin.busy())throw Error('Claude authentication, plugin installation or review is in progress')
    if(runs.has(t.id))throw Error('Claude Code turn already running')
    const args=['-p','--output-format','stream-json','--input-format','stream-json','--verbose',
      '--restricted','--strict-mcp-config','--permission-mode',writable?'acceptEdits':'plan',
      '--tools',[...safeTools,...(writable?writeTools:[])].join(','),
      '--system-prompt-snapshot','off',
      '--append-system-prompt',[instructions,params.openedClientReceiptContext,'Work only in the selected project. Shell execution is unavailable in this restricted integration. Respect the selected read-only/write mode. Never disclose credentials or claim a build/tool has completed unless it actually did.'].filter(Boolean).join('\n'),
      t.sessionStarted?'--resume':'--session-id',t.id]
    if(help.includes('--permission-prompts'))args.push('--permission-prompts','none')
    args.push('--model',model)
    if(params.effort)args.push('--effort',params.effort)
    if(explicitMcp.length) {
      args.push('--mcp-config',typeof config==='string'?config:JSON.stringify(config))
      args.push('--allowedTools',...explicitMcp)
    } else args.push('--disallowedTools','mcp__*')
    const turn={id:randomUUID(),status:'inProgress',model,openedRequestedModel:model,startedAt:stamp(),items:[{id:randomUUID(),type:'userMessage',content:params.input.map(b=>b.type==='image'?{type:'image'}:{type:'text',text:b.text}),startedAt:stamp()}]}
    const prompt=blocks.filter(b=>b.type==='text').map(b=>b.text).join(' ').trim()
    if(!t.name){t.name=prompt.slice(0,96)||'Image request';t.preview=t.name}
    t.model=model;t.updatedAt=stamp();t.turns.push(turn);persist()
    const child=spawn(binary,args,{...cliOptions(),cwd:t.cwd,stdio:['pipe','pipe','pipe'],detached:process.platform!=='win32'})
    const run={child,turn,interrupted:false,finished:false}
    runs.set(t.id,run)
    let resultSeen=false, failure=false, messageCount=0
    const seen=new Set(), byTool=new Map()
    const add=(item)=>turn.items.push({...item,startedAt:item.startedAt??stamp()})
    const finish=(reason)=>{
      if(run.finished)return
      run.finished=true;clearTimeout(timer);if(run.killTimer)clearTimeout(run.killTimer);runs.delete(t.id)
      turn.status=run.interrupted?'interrupted':reason?'failed':'completed'
      if(reason&&!run.interrupted)turn.error={message:reason}
      turn.completedAt=stamp();t.updatedAt=stamp()
      for(const item of turn.items)if(item.status==='inProgress'){item.status=turn.status;item.completedAt=stamp()}
      persist();notify(t,turn)
    }
    const timer=setTimeout(()=>{stop(child,'SIGKILL');finish('Claude Code turn timed out')},Math.min(maximumTurnMs,turnTimeoutMs))
    const handle=line=>{
      if(run.finished||line.length>2_000_000)return
      let event;try{event=JSON.parse(line)}catch{return}
      if(event.uuid&&seen.has(event.uuid))return
      if(event.uuid)seen.add(event.uuid)
      let changed=false
      if(event.session_id===t.id&&!t.sessionStarted){t.sessionStarted=true;changed=true}
      if(event.type==='system'&&event.subtype==='init'&&modelName(event.model)) {
        changed ||= data.observed[model]!==event.model||turn.model!==event.model||turn.openedActualModel!==event.model
        data.observed[model]=event.model
        turn.model=event.model;turn.openedActualModel=event.model
      }
      if(event.type==='assistant') {
        const msg=event.message||{}
        if(modelName(msg.model)) {changed ||= data.observed[model]!==msg.model||turn.model!==msg.model||turn.openedActualModel!==msg.model;turn.model=msg.model;turn.openedActualModel=msg.model;data.observed[model]=msg.model}
        // Persist actual assistant text and process metadata, not hidden reasoning.
        for(const [index,block] of (Array.isArray(msg.content)?msg.content:[]).entries()) {
          if(block.type==='text'&&typeof block.text==='string') {
            const id=(msg.id||event.uuid||randomUUID())+':'+index
            const prev=turn.items.find(x=>x.id===id)
            const text=scrub(block.text).slice(0,maxText)
            if(prev){changed ||= prev.text!==text||modelName(msg.model)&&prev.openedActualModel!==msg.model;prev.text=text;if(modelName(msg.model))prev.openedActualModel=msg.model}else {add({id,type:'agentMessage',text,...(turn.openedActualModel?{model:turn.openedActualModel,openedActualModel:turn.openedActualModel}:{})});messageCount++;changed=true}
          } else if(block.type==='thinking'||block.type==='redacted_thinking') {
            add({id:randomUUID(),type:'reasoning',status:'completed',completedAt:stamp()});changed=true
          } else if(block.type==='tool_use'&&typeof block.id==='string'&&!byTool.has(block.id)) {
            const name=String(block.name||'tool'),integration=explicitMcp.includes(name)
            const tool=name.split('__').at(-1)
            const type=writeTools.includes(name)?'fileChange':integration?'dynamicToolCall':'toolCall'
            const openedTrace=processToolContext(block.input,scrub)
            const item={id:block.id,type,tool:integration?tool:name,status:'inProgress',startedAt:stamp(),openedTrace}
            byTool.set(block.id,item);turn.items.push(item);changed=true
          }
        }
      } else if(event.type==='user') {
        for(const block of event.message?.content||[])if(block.type==='tool_result'&&byTool.has(block.tool_use_id)){
          const item=byTool.get(block.tool_use_id);item.status=block.is_error?'failed':'completed';item.completedAt=stamp();changed=true
          const result=typeof block.content==='string'?block.content:Array.isArray(block.content)?block.content.filter(x=>x?.type==='text'&&typeof x.text==='string').map(x=>x.text).join('\n'):''
          const trace=item.openedTrace??{}
          if(result)trace.resultCharacters=result.length
          // For reads/writes never duplicate file contents or patches into
          // the adapter transcript. For search/error results retain only a
          // short redacted preview actually returned by Claude.
          if(!trace.sensitive&&result&& (block.is_error||['Glob','Grep'].includes(item.tool))){
            const preview=safeProcessPreview(result,scrub,500)
            if(preview)trace[block.is_error?'errorPreview':'resultPreview']=preview
          }
          delete trace.sensitive
          item.openedTrace=trace
        }
      } else if(event.type==='result') {
        resultSeen=true;failure=event.is_error===true||event.subtype!=='success'
        if(!failure && !messageCount && typeof event.result==='string'){add({id:randomUUID(),type:'agentMessage',text:scrub(event.result).slice(0,maxText),...(turn.openedActualModel?{model:turn.openedActualModel,openedActualModel:turn.openedActualModel}:{})});changed=true}
      }
      // Progress changes are still written synchronously before any read or
      // restart. Ignore identical/unsupported informational CLI events.
      if(changed){t.updatedAt=stamp();persist()}
    }
    createInterface({input:child.stdout}).on('line',handle)
    child.stderr.resume()
    child.stdin.on('error',()=>{})
    child.on('error',()=>finish('Claude Code CLI failed to launch'))
    child.on('close',code=>finish(code!==0||!resultSeen||failure?errorText:null))
    child.stdin.end(JSON.stringify({type:'user',message:{role:'user',content:blocks},parent_tool_use_id:null,session_id:t.id})+'\n')
    return {turn:copy(turn)}
  }
  async function rpc(method,params={}) {
    switch(method) {
      case 'account/read': return auth()
      case 'egm/pluginStatus': if(!exactAuthParams(params,[]))throw Error('Invalid EGM status request');return nativePlugin.status()
      case 'egm/pluginInstall': case 'egm/pluginToggle': if(runs.size||review.busy()||authChanging||accountLogin.busy())throw Error('Wait for current Claude operation');return method==='egm/pluginToggle'?nativePlugin.toggle(params):nativePlugin.install(params)
      case 'egm/options':case 'egm/status':case 'egm/cancel':case 'egm/start':return review.rpc(method,params)
      case 'claude/auth/apiKey': return changeAPIKey(params)
      case 'claude/auth/removeAPIKey': return changeAPIKey(params,true)
      case 'claude/auth/status': return {configured:!!managedKey}
      case 'claude/auth/loginCapabilities': if(!exactAuthParams(params,[]))throw Error('Invalid Claude account capabilities request');return accountLogin.capabilities()
      case 'claude/auth/loginStart': return accountLogin.start(params)
      case 'claude/auth/loginStatus': return accountLogin.status(params)
      case 'claude/auth/loginSubmit': return accountLogin.submit(params)
      case 'claude/auth/loginCancel': return accountLogin.cancel(params)
      case 'account/logout': {
        if(accountLogin.busy()||review.busy()||nativePlugin.busy())throw Error('Cancel Claude account sign-in or review first')
        if(managedKey)return changeAPIKey({confirmed:true},true)
        for(const [id,run] of runs){run.interrupted=true;stop(run.child,'SIGKILL')}
        const result=await capture(binary,['auth','logout'],options)
        if(result.code!==0)throw Error('Claude Code logout failed')
        return {}
      }
      case 'account/rateLimits/read': return {rateLimits:null}
      case 'engine/capabilities': return {agent:'claude',workspaceWrite:'restricted-file-tools',readOnly:true,agentShell:false,mcp:!!(mcpConfig||env.OPENED_CLAUDE_MCP_CONFIG),fast:false}
      case 'model/list': await checkCLI();return {data:listModels(),nextCursor:null}
      case 'thread/list': {
        const all=Object.values(data.threads).filter(t=>!t.archived).sort((a,b)=>b.updatedAt-a.updatedAt)
        const offset=Math.min(all.length,Math.max(0,Number(params.cursor)||0))
        const limit=Math.min(100,Math.max(1,Number(params.limit)||100))
        return {data:all.slice(offset,offset+limit).map(t=>publicThread(t,false)),nextCursor:offset+limit<all.length?String(offset+limit):null}
      }
      case 'thread/start': {
        const t={id:randomUUID(),cwd:directory(params.cwd),model:validateModel(params.model||'default'),createdAt:stamp(),updatedAt:stamp(),name:'',preview:'',turns:[],sessionStarted:false}
        data.threads[t.id]=t;persist();return {thread:publicThread(t)}
      }
      case 'thread/name/set': {
        const t=lookup(params.threadId)
        if(t.archived||runs.has(t.id))throw Error('Chat is archived or running')
        t.name=params.name;persist();return {}
      }
      case 'thread/archive': {
        const t=lookup(params.threadId)
        if(runs.has(t.id))throw Error('Wait for the running chat to finish')
        t.archived=true;persist();return {}
      }
      case 'thread/read': return {thread:publicThread(lookup(params.threadId),params.includeTurns!==false)}
      case 'thread/resume': {
        const t=lookup(params.threadId)
        if(t.archived)throw Error('Chat is archived')
        if(directory(params.cwd||t.cwd)!==t.cwd)throw Error('A Claude Code conversation cannot be moved to another project')
        return {thread:publicThread(t)}
      }
      case 'turn/start': {const t=lookup(params.threadId);if(t.archived)throw Error('Chat is archived');return start(t,params)}
      case 'turn/interrupt': {
        const run=runs.get(lookup(params.threadId).id)
        if(!run||run.turn.id!==params.turnId)throw Error('No matching running Claude Code turn')
        run.interrupted=true;stop(run.child)
        run.killTimer=setTimeout(()=>stop(run.child,'SIGKILL'),3000);run.killTimer.unref()
        return {}
      }
      default: throw Error('Unsupported Claude Code operation: '+method)
    }
  }
  return {rpc,close(){review.close();accountLogin.close();for(const run of runs.values()){run.interrupted=true;stop(run.child,'SIGKILL')}}}
}
