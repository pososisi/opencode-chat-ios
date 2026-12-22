import { openSync, closeSync, constants, fstatSync, readSync, createReadStream } from 'node:fs'
import https from 'node:https'
import { createPublicKey, verify, X509Certificate } from 'node:crypto'
import http from 'node:http'
import { randomBytes, timingSafeEqual, createHash } from 'node:crypto'
import { spawn } from 'node:child_process'
import { createInterface } from 'node:readline'
import { readFileSync, writeFileSync, renameSync } from 'node:fs'
import { mkdirSync, realpathSync, statSync, chmodSync, unlinkSync } from 'node:fs'
import { lookup } from 'node:dns/promises'
import { isIP } from 'node:net'
import { homedir } from 'node:os'
import { resolve } from 'node:path'
const personal = process.env.OPENED_MODE === 'personal'
const { verifyAttestation, verifyAssertion } = personal ? {} : await import('node-app-attest')

const { TEAM_ID, PAIR_SECRET, DEVICE_FILE, WORKSPACE } = process.env
if ((!personal && !TEAM_ID) || !DEVICE_FILE || !WORKSPACE || !/^[a-f0-9]{64}$/.test(PAIR_SECRET ?? ''))
  throw Error('Configure TEAM_ID, PAIR_SECRET, DEVICE_FILE and WORKSPACE')
const app = { teamIdentifier: TEAM_ID, bundleIdentifier: 'com.openedchat.ios' }
let device
try { device = JSON.parse(readFileSync(DEVICE_FILE)) }
catch (e) { if (e.code !== 'ENOENT') throw e }
function save(value) {
  writeFileSync(DEVICE_FILE + '.tmp', JSON.stringify(value), { mode: 0o600 })
  renameSync(DEVICE_FILE + '.tmp', DEVICE_FILE)
  device = value
}

const mode = personal ? 'personal' : 'attest'
if (device && (device.mode ?? 'attest') !== mode) throw Error('Wrong device profile')
const cwd = resolve(WORKSPACE)
const env = { ...process.env }
env.PATH = [env.PATH, ...['.local/bin','.local/share/swiftly/bin','.swiftly/bin','bin'].map(p=>resolve(homedir(),p)), '/usr/local/bin'].filter(Boolean).join(':')
delete env.OPENED_SETUP
delete env.PAIR_SECRET
delete env.DEVICE_FILE
delete env.OPENED_TLS
const writableTurns = new Map(), activeTurns = new Set(), completedTurns = new Set()
const buildTool = {
  type:'function', name:'xtool_build',
  description:'Build the current iOS project into an IPA with xtool when the user requests a build. Returns the build log. Requires workspace write access.',
  inputSchema:{type:'object',properties:{configuration:{type:'string',enum:['debug','release']}},required:['configuration'],additionalProperties:false}
}
async function startWorker(args,workerEnv,primary=false) {
  const child=spawn('codex',args,{cwd,env:workerEnv,stdio:['pipe','pipe',primary?'inherit':'ignore']})
  const pending=new Map(); let next=0
  const worker={child,send(msg){child.stdin.write(JSON.stringify(msg)+'\n')},rpc(method,params,timeout=45000){
    return new Promise((ok,fail)=>{
      const id=++next
      const timer=setTimeout(()=>{pending.delete(id);fail(Error('Codex timeout'))},timeout)
      pending.set(id,msg=>{clearTimeout(timer);if(msg.error)fail(Error(primary?msg.error.message:'Ошибка совместимости Responses API или модели'));else ok(msg.result)})
      worker.send({id,method,params})
    })
  }}
  child.on('exit',()=>{for(const fn of pending.values())fn({error:{message:'Codex stopped'}});pending.clear();if(primary)process.exit(1)})
  child.on('error',()=>child.kill())
  createInterface({input:child.stdout}).on('line',line=>{
    let msg;try{msg=JSON.parse(line)}catch{return}
    if(msg.method==='turn/completed'){
      const id=msg.params?.turn?.id
      if(id&&!activeTurns.delete(id)){completedTurns.add(id);if(completedTurns.size>256)completedTurns.delete(completedTurns.values().next().value)}
      writableTurns.delete(id)
    }
    if(msg.id==null)return
    if(msg.method==='item/tool/call'&&msg.params?.tool==='xtool_build'){handleBuild(msg,worker);return}
    if(msg.method){worker.send({id:msg.id,error:{code:-32601,message:'Interactive approval unavailable'}});return}
    pending.get(msg.id)?.(msg);pending.delete(msg.id)
  })
  await worker.rpc('initialize',{clientInfo:{name:'opened_chat',title:'Opened Chat',version:'1.0'},capabilities:{experimentalApi:true}})
  worker.send({method:'initialized'})
  return worker
}
const primaryWorker=await startWorker(['app-server'],env,true)
const rpc=(...args)=>primaryWorker.rpc(...args)

// User-approved provider, fixed HTTPS endpoint. No redirects, no forwarded
// credentials or headers. Pin a checked public IPv4 address per request.
const profileDir=resolve(homedir(),'.opened-chat','custom-provider')
const profileFile=resolve(profileDir,'provider.json')
let provider
try{provider=JSON.parse(readFileSync(profileFile,'utf8'))}catch(e){if(e.code!=='ENOENT')throw e}
let customWorker,proxy,providerID='chatgpt'
const profilePublic=()=>provider?{name:provider.name,model:provider.model,baseURL:provider.baseURL,keyConfigured:true}:null
function parsedProvider(input){
  const name=input?.name,model=input?.model,key=input?.key
  if(typeof name!=='string'||!name.trim()||name.length>80||typeof model!=='string'||!model.trim()||model.length>128||
     !/^[a-zA-Z0-9._:/-]+$/.test(model)||typeof key!=='string'||!key.trim()||key.length>4096||/[\x00-\x20\x7f]/.test(key))
    throw Error('Проверьте имя, ID модели и API-ключ')
  let url;try{url=new URL(input.baseURL)}catch{throw Error('Введите HTTPS URL Responses API')}
  if(url.protocol!=='https:'||url.port||url.username||url.password||url.search||url.hash||isIP(url.hostname)||
    !/^[a-z0-9.-]+\.[a-z]{2,}$/i.test(url.hostname)||url.hostname.endsWith('.local')||
    !/^\/[A-Za-z0-9._/-]*$/.test(url.pathname))throw Error('Нужен публичный HTTPS URL без ключа, порта или параметров')
  return{name:name.trim(),model,key,baseURL:url.origin+url.pathname.replace(/\/$/,'')}
}
function publicIPv4(address){
  if(isIP(address)!==4)return false
  const[a,b,c]=address.split('.').map(Number)
  return !(a===0||a===10||a===127||a>=224||a===169&&b===254||a===172&&b>=16&&b<=31||
    a===192&&(b===168||b===0||b===88&&c===99)||a===100&&b>=64&&b<=127||
    a===198&&(b===18||b===19||b===51&&c===100)||a===203&&b===0&&c===113)
}
async function stopCustom(){
  if(customWorker)customWorker.child.kill()
  customWorker=undefined
  if(proxy){proxy.closeAllConnections();proxy.close();proxy=undefined}
}
async function startCustom(){
  if(!provider)throw Error('Добавьте API-провайдера')
  const root=realpathSync(cwd),storage=realpathSync(profileDir)
  if(storage===root||storage.startsWith(root+'/'))throw Error('Хранилище ключей должно находиться вне рабочей папки')
  if(customWorker&&customWorker.child.exitCode===null)return customWorker
  await stopCustom()
  const selected=provider,token=randomBytes(32).toString('hex'),url=new URL(selected.baseURL+'/responses')
  proxy=http.createServer(async(req,res)=>{
    const reject=code=>{res.writeHead(code,{'Content-Type':'application/json'});res.end(JSON.stringify({error:{message:'Responses API request failed'}}))}
    if(req.method!=='POST'||req.url!=='/responses'||req.headers.authorization!=='Bearer '+token)return reject(403)
    try{
      const records=await lookup(url.hostname,{family:4,all:true})
      if(!records.length||records.some(r=>!publicIPv4(r.address)))return reject(403)
      const address=records[0].address
      const upstream=https.request(url,{method:'POST',headers:{Authorization:'Bearer '+selected.key,'Content-Type':'application/json',Accept:'text/event-stream'},
        family:4,lookup:(_host,opts,cb)=>opts.all?cb(null,[{address,family:4}]):cb(null,address,4),timeout:300000},response=>{
        if(response.statusCode<200||response.statusCode>=300){response.resume();return reject(response.statusCode>=400?response.statusCode:502)}
        res.writeHead(response.statusCode,{'Content-Type':response.headers['content-type']||'text/event-stream','Cache-Control':'no-store'});response.pipe(res)
      })
      upstream.on('timeout',()=>upstream.destroy());upstream.on('error',()=>{if(!res.headersSent)reject(502);else res.destroy()})
      res.on('close',()=>upstream.destroy());req.pipe(upstream)
    }catch{if(!res.headersSent)reject(502);else res.destroy()}
  })
  await new Promise((ok,fail)=>{proxy.once('error',fail);proxy.listen(0,'127.0.0.1',ok)})
  const home=resolve(profileDir,'codex-'+createHash('sha256').update(selected.baseURL+'\n'+selected.model).digest('hex'))
  mkdirSync(home,{recursive:true,mode:0o700});chmodSync(home,0o700)
  const workerEnv={PATH:env.PATH,HOME:homedir(),CODEX_HOME:home,LANG:env.LANG||'C.UTF-8',OPENED_PROXY_TOKEN:token}
  const cfg=['model_provider="opened_custom"','model='+JSON.stringify(selected.model),
    'model_providers.opened_custom.name="Opened Chat API"',
    'model_providers.opened_custom.base_url='+JSON.stringify('http://127.0.0.1:'+proxy.address().port),
    'model_providers.opened_custom.env_key="OPENED_PROXY_TOKEN"','model_providers.opened_custom.requires_openai_auth=false',
    'model_providers.opened_custom.wire_api="responses"','model_providers.opened_custom.supports_websockets=false',
    'shell_environment_policy.inherit="none"','shell_environment_policy.exclude=["OPENED_PROXY_TOKEN"]']
  try{customWorker=await startWorker(['app-server',...cfg.flatMap(x=>['-c',x])],workerEnv)}
  catch{await stopCustom();throw Error('Не удалось инициализировать API-провайдера')}
  return customWorker
}
async function providerCommand(method,params){
  if(method==='provider/status')return{active:providerID,custom:profilePublic()}
  if(activeTurns.size||writableTurns.size||build?.state==='running')throw Error('Дождитесь завершения текущей задачи')
  if(method==='provider/save'){
    const next=parsedProvider(params),records=await lookup(new URL(next.baseURL).hostname,{family:4,all:true})
    if(!records.length||records.some(r=>!publicIPv4(r.address)))throw Error('Нужен публичный HTTPS адрес')
    mkdirSync(profileDir,{recursive:true,mode:0o700});chmodSync(profileDir,0o700)
    const root=realpathSync(cwd),storage=realpathSync(profileDir)
    if(storage===root||storage.startsWith(root+'/'))throw Error('Хранилище ключей должно находиться вне рабочей папки')
    await stopCustom()
    const tmp=profileFile+'.'+randomBytes(8).toString('hex')+'.tmp'
    const fd=openSync(tmp,constants.O_WRONLY|constants.O_CREAT|constants.O_EXCL,0o600)
    try{writeFileSync(fd,JSON.stringify(next))}finally{closeSync(fd)}
    renameSync(tmp,profileFile);provider=next;providerID='chatgpt'
  }else if(method==='provider/delete'){
    await stopCustom();providerID='chatgpt';provider=undefined
    try{unlinkSync(profileFile)}catch(e){if(e.code!=='ENOENT')throw e}
  }else if(method==='provider/select'){
    if(params?.id==='custom'){await startCustom();providerID='custom'}
    else if(params?.id==='chatgpt'){await stopCustom();providerID='chatgpt'}
    else throw Error('Неизвестный провайдер')
  }else throw Error('Неизвестная операция')
  return{active:providerID,custom:profilePublic()}
}

const allowed = new Set(['model/list','thread/list','thread/read','thread/start','thread/resume',
  'turn/start','turn/interrupt','account/logout','plugin/list','command/exec','fs/readDirectory','fs/readFile'])
function quotaWindows(snapshot) {
  const buckets = new Map(Object.entries(snapshot.rateLimitsByLimitId ?? {}))
  const main = snapshot.rateLimits
  if (main && !buckets.has(main.limitId || 'codex')) buckets.set(main.limitId || 'codex',main)
  const windows = []
  for (const [id,bucket] of buckets) {
    for (const slot of ['primary','secondary']) {
      const window = bucket?.[slot]
      if (!Number.isFinite(window?.usedPercent) || window.usedPercent < 0) continue
      windows.push({
        id:id+':'+slot, bucket:id, name:bucket.limitName || (id === 'codex' ? 'Codex' : id),
        remaining:Math.max(0,100-window.usedPercent),
        minutes:Number.isInteger(window.windowDurationMins) ? window.windowDurationMins : null,
        reset:Number.isFinite(window.resetsAt) ? window.resetsAt : null
      })
    }
  }
  return { windows }
}

let build
function buildState() {
  if (!build) return {state:'idle'}
  const {id,state,log,folder,configuration} = build
  return {id,state,log,folder,configuration}
}

function beginBuild(folder, configuration) {
  if (setup.state === 'running') throw Error('Дождитесь установки инструментов')
  if (build?.state === 'running') throw Error('Сборка уже запущена')
  if (!['debug','release'].includes(configuration)) throw Error('Неизвестная конфигурация')
  build = {id:randomBytes(12).toString('hex'),folder,configuration,auto:automationEnabled(),state:'running',log:''}
  return build
}

async function handleBuild({id,params},worker=primaryWorker) {
  const reply = (success,text) => worker.send({id,result:{success,contentItems:[{type:'inputText',text}]}})
  let job
  try {
    const turn = writableTurns.get(params.turnId)
    if (!turn || turn.threadId !== params.threadId)
      throw Error('Для сборки выберите «Изменения в проекте» и повторите запрос.')
    const folder = realpathSync(turn.folder)
    if (folder !== turn.folder) throw Error('Рабочая папка изменилась')
    if (automationEnabled()) {
      while (setup.state === 'running' || setup.state === 'checking') {
        await new Promise(resolve=>setTimeout(resolve,750))
        if (writableTurns.get(params.turnId) !== turn) throw Error('Запрос завершён')
      }
      if (setup.state === 'missing') throw Error('Ожидается ~/Xcode.xip на сервере для автоматического импорта SDK.')
      if (setup.state !== 'ready') throw Error('Не удалось подготовить xtool. Проверьте состояние в меню сборки.')
      if (realpathSync(folder) !== folder) throw Error('Рабочая папка изменилась')
    }
    job = beginBuild(folder,params.arguments?.configuration)
    job.threadId = turn.threadId
    const result = await worker.rpc('command/exec',{
      cwd:folder,command:['xtool','dev','build','--ipa','--configuration',job.configuration],
      sandboxPolicy:{type:'workspaceWrite',writableRoots:[folder],networkAccess:false},
      env:{PATH:env.PATH},timeoutMs:3600000,outputBytesCap:60000
    },3610000)
    job.log = [result.stdout,result.stderr].filter(Boolean).join('\n').slice(-60000)
    job.state = result.exitCode === 0 ? 'finished' : 'failed'
    reply(job.state === 'finished', 'xtool exit ' + result.exitCode + '\n' + job.log.slice(-8000))
  } catch (err) {
    if (job) { job.state='failed'; job.log=err.message }
    reply(false,err.message)
  }
}

function startXtool(params) {
  if (setup.state === 'running') throw Error('Дождитесь установки инструментов')
  if (build?.state === 'running') throw Error('Сборка уже запущена')
  const folder = realpathSync(params.cwd || cwd)
  const root = realpathSync(cwd)
  if ((folder !== root && !folder.startsWith(root+'/')) || !statSync(folder).isDirectory())
    throw Error('Выберите папку рабочего пространства')
  const configuration = params.configuration
  const job = beginBuild(folder, configuration)
  const task = spawn('xtool',['dev','build','--ipa','--configuration',configuration],{
    cwd:folder,env,stdio:['ignore','pipe','pipe'],timeout:3600000
  })
  for (const stream of [task.stdout,task.stderr]) {
    stream.setEncoding('utf8')
    stream.on('data',part=>{job.log=(job.log+part).slice(-60000)})
  }
  task.on('error',error=>{
    job.log += error.code==='ENOENT' ? 'xtool не найден в PATH сервера' : error.message
    job.state='failed'
  })
  task.on('close',code=>{job.state=code===0?'finished':'failed'})
  return buildState()
}

// Only the paired client can mint a download for the last successful build.
let ticket
function revokeTicket() {
  if (!ticket) return
  clearTimeout(ticket.timer)
  closeSync(ticket.fd)
  ticket = undefined
}
function artifactPath() {
  const match = build.log.split(/\r?\n/).reverse().find(line=>line.includes('Wrote to '))
  return resolve(build.folder, match?.split('Wrote to ').at(-1).trim() ?? '')
}
function featherTicket({id,path}) {
  if (!build || build.id !== id || build.state !== 'finished') throw Error('Обновите результат сборки')
  const file = artifactPath()
  if (!file.endsWith('.ipa') || file !== path || !file.startsWith(build.folder+'/') || realpathSync(file)!==file)
    throw Error('Проверьте путь IPA')
  const fd = openSync(file,constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK)
  try {
    const stat = fstatSync(fd)
    const magic = Buffer.alloc(4)
    if (!stat.isFile() || readSync(fd,magic,0,4,0)!==4 || magic.toString('hex')!=='504b0304')
      throw Error('Некорректный архив IPA')
    revokeTicket()
    const token = randomBytes(32).toString('hex')
    ticket = {fd,size:stat.size,url:'/feather/'+token+'.ipa',expires:Date.now()+120000,
      timer:setTimeout(revokeTicket,120000).unref()}
    build.auto = false
    return {token}
  } catch (error) { closeSync(fd); throw error }
}

// Setup accepts no paths, commands or download URLs from clients.
const setupScript = personal && process.env.OPENED_SETUP
let setup = {state:'idle'}
const automationEnabled = () => !!setupScript && device?.autoXtool === true
function setupStatus() {
  return {...setup, enabled:automationEnabled()}
}

// Ignore incomplete transfers. A changed file gets another chance after a failed import.
function archiveStamp() {
  const paths = env.OPENED_XCODE ? [env.OPENED_XCODE] :
    ['','Downloads'].flatMap(dir=>['Xcode.xip','Xcode_27.1.xip'].map(name=>resolve(homedir(),dir,name)))
  for (const path of paths) {
    try {
      const file = statSync(path)
      if (file.isFile() && file.size > 0) return [path,file.ino,file.size,file.mtimeMs].join(':')
    } catch {}
  }
}
let observed, attempted
function checkArchive() {
  if (!automationEnabled() || build?.state === 'running' ||
      !(setup.state === 'missing' || (setup.state === 'failed' && setup.stage === 'import'))) return
  const stamp = archiveStamp()
  if (stamp && stamp === observed && stamp !== attempted) setupTools()
  observed = stamp
}
if (setupScript) {
  setInterval(checkArchive, 5000).unref()
  if (automationEnabled()) setupTools()
}

function setupTools(check = false) {
  if (setup.state === 'running' || setup.state === 'checking') return setup
  if (build?.state === 'running') throw Error('Дождитесь окончания сборки')
  if (!check) attempted = archiveStamp()
  const job = setup = {state:check?'checking':'running', stage:'check'}
  const task = spawn('bash', [setupScript, check?'check':'install'], {
    env, cwd:homedir(), stdio:['ignore','pipe','pipe']
  })
  let missing = false
  const lines = createInterface({input:task.stdout})
  lines.on('line', line => {
    if (!/^@[a-zA-Z]+$/.test(line)) return
    job.stage = line.slice(1)
    delete job.percent
    if (line === '@missing') missing = true
  })
  // curl -# only prints percentages when it knows the transfer length.
  const meter = createInterface({input:task.stderr, crlfDelay:Infinity})
  meter.on('line', line => {
    const match = line.match(/(\d{1,3}(?:[.]\d+)?)%\s*$/)
    if (match && ['swiftDownload','xtoolDownload'].includes(job.stage))
      job.percent = Math.min(100, Math.floor(Number(match[1])))
    if (line.startsWith('curl:')) job.message = 'Не удалось скачать файл. Проверьте доступ сервера к Swift.org и GitHub.'
    if (/^Установите gnupg|^Освободите 5|^Установите Swift|^Для автоматической установки/.test(line))
      job.message = line.slice(0,120)
  })
  task.on('error', () => { job.state='failed' })
  task.on('close', code => {
    delete job.percent
    job.state = code === 0 ? (missing?'missing':'ready') :
      check && code === 2 ? 'idle' : check && code === 3 ? 'missing' : 'failed'
  })
  return job
}

async function dispatch(method, params) {
  // The signed idle poll needs no Codex round trip and never issues a ticket.
  if (method === 'xtool/pending' && (!automationEnabled() || !build?.auto || build.state !== 'finished'))
    return {watch:automationEnabled() && (writableTurns.size > 0 || build?.state === 'running')}
  const { account } = await rpc('account/read', {refreshToken:false})
  const loggedIn = account?.type === 'chatgpt'
  if (method === 'status') return { loggedIn, cwd, email:account?.email, plan:account?.planType, projects:true, quotas:true, xtool:true, toolSetup:!!setupScript, automaticXtool:!!setupScript, xtoolEnabled:automationEnabled(), modelProviders:true }
  if (method === 'login' && !loggedIn) return rpc('account/login/start',{type:'chatgptDeviceCode'})
  if (loggedIn && setupScript && method === 'xtool/disable') {
    save({...device,autoXtool:false})
    if (build) build.auto = false
    return setupStatus()
  }
  if (loggedIn && setupScript && method === 'xtool/enable') {
    if (build?.state === 'running') throw Error('Дождитесь окончания сборки')
    if (!automationEnabled()) save({...device,autoXtool:true})
    if (!['ready','missing'].includes(setup.state)) setupTools()
    return setupStatus()
  }
  if (loggedIn && automationEnabled() && method === 'xtool/pending') {
    if (build?.auto && build.state === 'finished') return {id:build.id,path:artifactPath(),watch:writableTurns.size>0}
    return {}
  }
  if (loggedIn && setupScript && method === 'xtool/setup') {
    setupTools()
    return setupStatus()
  }
  if (loggedIn && setupScript && method === 'xtool/setupStatus') {
    if (setup.state === 'idle' && !setup.stage && build?.state !== 'running') setupTools(true)
    return setupStatus()
  }
  if (loggedIn && method === 'xtool/feather') return featherTicket(params)
  if (loggedIn && method === 'xtool/start') return startXtool(params)
  if (loggedIn && method === 'xtool/status') return buildState()
  if (loggedIn && method === 'account/read') return {loggedIn:true}
  if (loggedIn && typeof method==='string' && method.startsWith('provider/')) return providerCommand(method,params)
  if (loggedIn && method === 'account/rateLimits/read')
    return quotaWindows(await rpc('account/rateLimits/read'))
  if (loggedIn && method === 'project/create') {
    const name = params?.name
    if (typeof name !== 'string' || !/^[\p{L}\p{N}_-][\p{L}\p{N} ._-]{0,79}$/u.test(name)) throw Error('Проверьте имя папки')
    const path = resolve(cwd,name)
    mkdirSync(path,{mode:0o700})
    return {path}
  }
  if (method === 'account/logout') { revokeTicket(); if (build) build.auto = false; await stopCustom();providerID='chatgpt' }
  if (!loggedIn || !allowed.has(method)) throw Error('Требуется вход через ChatGPT')
  const useCustom=providerID==='custom' && ['thread/list','thread/read','thread/start','thread/resume','turn/start','turn/interrupt','model/list'].includes(method)
  if(useCustom && method==='model/list') return {data:[{model:provider.model,displayName:provider.model,supportedReasoningEfforts:[]}],nextCursor:null}
  const route=useCustom ? await startCustom() : primaryWorker
  if(useCustom && ['thread/start','thread/resume','turn/start'].includes(method)) {
    const {threadId,input,sandboxPolicy}=params
    const directory=params.cwd||cwd,root=realpathSync(directory)
    const policy=sandboxPolicy?.type==='workspaceWrite'
      ?{type:'workspaceWrite',writableRoots:[root],networkAccess:false,readOnlyAccess:{type:'restricted',readableRoots:[root],includePlatformDefaults:true}}
      :{type:'readOnly',access:{type:'restricted',readableRoots:[root],includePlatformDefaults:true}}
    params=method==='turn/start'?{threadId,cwd:directory,input,sandboxPolicy:policy,model:provider.model}:{...(threadId?{threadId}:{}),cwd:directory,model:provider.model}
  }
  if (['thread/start','thread/resume','turn/start'].includes(method)) {
    const folder = realpathSync(params.cwd || cwd)
    const root = realpathSync(cwd)
    if ((folder !== root && !folder.startsWith(root+'/')) || !statSync(folder).isDirectory())
      throw Error('Выберите папку рабочего пространства')
    params = { ...params, cwd:folder }
    if (method !== 'turn/start') {
      params = { ...params, sandbox:'workspace-write', approvalPolicy:'never',
        developerInstructions:'For an iOS app build requested by the user, use xtool_build in the current project, release unless debug was requested. Produce an unsigned IPA. Opened Chat handles Feather transfer when enabled. Never request signing credentials. In older threads where this tool is absent, run xtool dev build --ipa --configuration release (or debug) in the project shell. Respect read-only mode. Report the output path or actual error.' }
      if (method === 'thread/start') params.dynamicTools = [buildTool]
    } else {
      const result = await route.rpc(method,params)
      const turnId = result.turn?.id
      if (turnId && !completedTurns.delete(turnId) && !['completed','failed','interrupted'].includes(result.turn?.status)) activeTurns.add(turnId)
      if (activeTurns.has(turnId) && params.threadId && params.sandboxPolicy?.type === 'workspaceWrite')
        writableTurns.set(turnId,{folder,threadId:params.threadId})
      return result
    }
  }
  if (method === 'command/exec') {
    const folder=realpathSync(params.cwd||cwd), root=realpathSync(cwd)
    if ((folder!==root&&!folder.startsWith(root+'/'))||!statSync(folder).isDirectory()) throw Error('Выберите папку рабочего пространства')
    params={command:params.command,cwd:folder,timeoutMs:30000}
  }
  if (['fs/readDirectory','fs/readFile'].includes(method)) {
    const path=realpathSync(params.path),root=realpathSync(cwd)
    if (path!==root&&!path.startsWith(root+'/')) throw Error('Выберите путь внутри рабочей папки')
    params={path}
  }
  const response = await route.rpc(method, params)
  if (method === 'thread/read' && build?.threadId && build.threadId === params.threadId &&
      build.state === 'finished' && artifactPath().endsWith('.ipa')) {
    return {...response,openedIPA:{id:build.id,path:artifactPath()}}
  }
  return useCustom && provider?.key ? JSON.parse(JSON.stringify(response).split(provider.key).join('[REDACTED]')) : response
}

const nonces = new Map()
const tls = process.env.OPENED_TLS
const server = tls ? https.createServer({
  key:readFileSync(tls+'/key.pem'), cert:readFileSync(tls+'/cert.pem'), minVersion:'TLSv1.2'
}) : http.createServer()
server.on('request', async (req,res) => {
  function reply(status, body) {
    res.writeHead(status, {'Content-Type':'application/json','Cache-Control':'no-store'})
    res.end(JSON.stringify(body))
  }
  if (ticket && req.url === ticket.url && Date.now() < ticket.expires &&
      !req.headers.origin && ['GET','HEAD'].includes(req.method)) {
    res.writeHead(200, {'Content-Type':'application/octet-stream','Content-Length':ticket.size,
      'Cache-Control':'private, no-store','Content-Disposition':'attachment; filename="OpenedChat.ipa"'})
    if (req.method === 'HEAD') return res.end()
    const {fd,timer} = ticket
    ticket = undefined
    clearTimeout(timer)
    const stream = createReadStream(null,{fd,start:0})
    stream.on('error',()=>res.destroy())
    res.on('close',()=>stream.destroy())
    return stream.pipe(res)
  }
  const auth = Buffer.from(req.headers.authorization ?? '')
  const expected = Buffer.from('Bearer ' + PAIR_SECRET)
  if (req.method !== 'POST' || req.headers.origin || auth.length !== expected.length ||
      !timingSafeEqual(auth,expected)) return reply(403,{error:'Доступ запрещён'})
  try {
    if (req.url === '/challenge') {
      for (const [k,v] of nonces) if (v <= Date.now()) nonces.delete(k)
      if (nonces.size >= 128) return reply(429,{error:'Повторите позже'})
      const challenge = randomBytes(32).toString('hex')
      nonces.set(challenge,Date.now()+120000)
      return reply(200,{ challenge, mode, enrolled:!!device })
    }
    let payload = ''
    req.setEncoding('utf8')
    for await (const part of req) {
      payload += part
      if (payload.length > 262144) return reply(413,{error:'Запрос слишком большой'})
    }
    const {challenge,keyId,attestation,method,params} = JSON.parse(payload)
    if (!(nonces.get(challenge) > Date.now())) throw Error()
    nonces.delete(challenge)
    if (req.url === '/pair' && !device) {
      if (personal) {
        const publicKey = createPublicKey({key:Buffer.from(keyId,'base64'),format:'der',type:'spki'})
        if (publicKey.asymmetricKeyDetails?.namedCurve !== 'prime256v1' ||
            !verify('sha256',Buffer.from(challenge),publicKey,Buffer.from(attestation,'base64'))) throw Error()
        save({mode,keyId,publicKey:publicKey.export({type:'spki',format:'pem'})})
        return reply(200,{})
      }
      const result = verifyAttestation({ ...app, keyId, challenge,
        attestation:Buffer.from(attestation,'base64'), allowDevelopmentEnvironment:false })
      save({keyId,publicKey:result.publicKey,signCount:0})
      return reply(200,{})
    }
    if (req.url !== '/rpc' || !device || device.keyId !== keyId) throw Error()
    const assertion = Buffer.from(req.headers['x-assertion'],'base64')
    if (personal) {
      if (!verify('sha256',Buffer.from(payload),device.publicKey,assertion)) throw Error()
    } else {
      const {signCount} = verifyAssertion({...app,...device,payload,assertion})
      save({...device,signCount})
    }
    try { reply(200, await dispatch(method,params)) }
    catch(e) { reply(400,{error:e.message}) }
  } catch { reply(403,{error:'Не удалось проверить устройство'}) }
})
const dockerProxy = personal && /^https:\/\/[a-z0-9-]+\.sbx\.sandboxes-cloud\.docker\.com\/?$/i.test(process.env.OPENED_URL ?? '')
const bindAddress = tls || dockerProxy ? '0.0.0.0' : '127.0.0.1'
server.listen(Number(process.env.GATEWAY_PORT || 8787), bindAddress, () => {
  console.log('Opened Chat listening on ' + bindAddress + ':' + server.address().port)
  if (personal && process.env.OPENED_URL) {
    const pin = tls ? new X509Certificate(readFileSync(tls+'/cert.pem')).fingerprint256.replaceAll(':','').toLowerCase() : 'system'
    console.log('Вставьте в Opened Chat. Не публикуйте эту ссылку.')
    console.log(process.env.OPENED_URL+'#oc1.'+pin+'.'+PAIR_SECRET)
  }
})
