import https from 'node:https'
import { createPublicKey, verify, X509Certificate } from 'node:crypto'
import http from 'node:http'
import { randomBytes, timingSafeEqual } from 'node:crypto'
import { spawn } from 'node:child_process'
import { createInterface } from 'node:readline'
import { readFileSync, writeFileSync, renameSync } from 'node:fs'
import { mkdirSync, realpathSync, statSync } from 'node:fs'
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
delete env.PAIR_SECRET
delete env.DEVICE_FILE
delete env.OPENED_TLS
const child = spawn('codex', ['app-server'], { cwd, env, stdio: ['pipe','pipe','inherit'] })
child.on('exit', () => process.exit(1))
let next = 0
const pending = new Map()
const send = msg => child.stdin.write(JSON.stringify(msg) + '\n')
function rpc(method, params) {
  return new Promise((ok, fail) => {
    const id = ++next
    const timer = setTimeout(() => { pending.delete(id); fail(Error('Codex timeout')) }, 45000)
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
  if (msg.id == null) return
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

function startXtool(params) {
  if (build?.state === 'running') throw Error('Сборка уже запущена')
  const folder = realpathSync(params.cwd || cwd)
  const root = realpathSync(cwd)
  if ((folder !== root && !folder.startsWith(root+'/')) || !statSync(folder).isDirectory())
    throw Error('Выберите папку рабочего пространства')
  const configuration = params.configuration
  if (!['debug','release'].includes(configuration)) throw Error('Неизвестная конфигурация')
  const job = {id:randomBytes(12).toString('hex'),folder,configuration,state:'running',log:''}
  const task = spawn('xtool',['dev','build','--ipa','--configuration',configuration],{
    cwd:folder,env,stdio:['ignore','pipe','pipe'],timeout:3600000
  })
  build = job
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

async function dispatch(method, params) {
  const { account } = await rpc('account/read', {refreshToken:false})
  const loggedIn = account?.type === 'chatgpt'
  if (method === 'status') return { loggedIn, cwd, email:account?.email, plan:account?.planType, projects:true, quotas:true, xtool:true }
  if (method === 'login' && !loggedIn) return rpc('account/login/start',{type:'chatgptDeviceCode'})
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
  if (!loggedIn || !allowed.has(method)) throw Error('Требуется вход через ChatGPT')
  if (['thread/start','thread/resume','turn/start'].includes(method)) {
    const folder = realpathSync(params.cwd || cwd)
    const root = realpathSync(cwd)
    if ((folder !== root && !folder.startsWith(root+'/')) || !statSync(folder).isDirectory())
      throw Error('Выберите папку рабочего пространства')
    params = { ...params, cwd:folder }
    if (method !== 'turn/start') params = { ...params, sandbox:'workspace-write', approvalPolicy:'never' }
  }
  if (method === 'command/exec') params = { command:params.command, cwd, timeoutMs:30000 }
  return rpc(method, params)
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
