import { openSync, closeSync, constants, fstatSync, readSync, createReadStream } from 'node:fs'
import https from 'node:https'
import { createPublicKey, verify, X509Certificate } from 'node:crypto'
import http from 'node:http'
import { randomBytes, timingSafeEqual } from 'node:crypto'
import { spawn } from 'node:child_process'
import { createInterface } from 'node:readline'
import { readFileSync, writeFileSync, renameSync } from 'node:fs'
import { mkdirSync, realpathSync, statSync } from 'node:fs'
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
const child = spawn('codex', ['app-server'], { cwd, env, stdio: ['pipe','pipe','inherit'] })
child.on('exit', () => process.exit(1))
let next = 0
const pending = new Map()
const writableTurns = new Map()
const buildTool = {
  type:'function', name:'xtool_build',
  description:'Build the current iOS project into an IPA with xtool when the user requests a build. Returns the build log. Requires workspace write access.',
  inputSchema:{type:'object',properties:{configuration:{type:'string',enum:['debug','release']}},
    required:['configuration'],additionalProperties:false}
}
const send = msg => child.stdin.write(JSON.stringify(msg) + '\n')
function rpc(method, params, timeout = 45000) {
  return new Promise((ok, fail) => {
    const id = ++next
    const timer = setTimeout(() => { pending.delete(id); fail(Error('Codex timeout')) }, timeout)
    pending.set(id, msg => {
      clearTimeout(timer)
      if (msg.error) fail(Error(msg.error.message))
      else ok(msg.result)
    })
    send({ id, method, params })
  })
}
createInterface({input:child.stdout}).on('line', line => {
  const msg = JSON.parse(line)
  if (msg.method === 'turn/completed') writableTurns.delete(msg.params?.turn?.id)
  if (msg.id == null) return
  if (msg.method === 'item/tool/call' && msg.params?.tool === 'xtool_build') {
    handleBuild(msg)
    return
  }
  if (msg.method) {
    // Never grant unattended approvals.
    send({ id:msg.id, error:{ code:-32601, message:'Interactive approval unavailable' } })
    return
  }
  pending.get(msg.id)?.(msg)
  pending.delete(msg.id)
})
await rpc('initialize', {clientInfo:{name:'opened_chat',title:'Opened Chat',version:'1.0'},capabilities:{experimentalApi:true}})
send({ method:'initialized' })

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

async function handleBuild({id,params}) {
  const reply = (success,text) => send({id,result:{success,contentItems:[{type:'inputText',text}]}})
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
    const result = await rpc('command/exec',{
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
  if (method === 'status') return { loggedIn, cwd, email:account?.email, plan:account?.planType, projects:true, quotas:true, xtool:true, toolSetup:!!setupScript, automaticXtool:!!setupScript, xtoolEnabled:automationEnabled() }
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
  if (loggedIn && method === 'account/rateLimits/read')
    return quotaWindows(await rpc('account/rateLimits/read'))
  if (loggedIn && method === 'project/create') {
    const name = params?.name
    if (typeof name !== 'string' || !/^[\p{L}\p{N}_-][\p{L}\p{N} ._-]{0,79}$/u.test(name)) throw Error('Проверьте имя папки')
    const path = resolve(cwd,name)
    mkdirSync(path,{mode:0o700})
    return {path}
  }
  if (method === 'account/logout') { revokeTicket(); if (build) build.auto = false }
  if (!loggedIn || !allowed.has(method)) throw Error('Требуется вход через ChatGPT')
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
      const result = await rpc(method,params)
      const turnId = result.turn?.id
      if (turnId && params.threadId && params.sandboxPolicy?.type === 'workspaceWrite')
        writableTurns.set(turnId,{folder,threadId:params.threadId})
      return result
    }
  }
  if (method === 'command/exec') params = { command:params.command, cwd, timeoutMs:30000 }
  const response = await rpc(method, params)
  if (method === 'thread/read' && build?.threadId && build.threadId === params.threadId &&
      build.state === 'finished' && artifactPath().endsWith('.ipa')) {
    return {...response,openedIPA:{id:build.id,path:artifactPath()}}
  }
  return response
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
