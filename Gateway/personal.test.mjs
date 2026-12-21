import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, mkdirSync, readFileSync, writeFileSync, rmSync } from 'node:fs'
import { spawn } from 'node:child_process'
import { createInterface } from 'node:readline'
import { tmpdir } from 'node:os'
import { request } from 'node:https'
import { generateKeyPairSync, sign, X509Certificate } from 'node:crypto'
import { once } from 'node:events'

test('personal installer, TLS, device binding, restart and signed calls', {timeout:15000}, async t => {
  const home = mkdtempSync(tmpdir() + '/opened-tls-')
  const dir = home + '/.opened-chat/personal'
  mkdirSync(dir+'/node_modules/.bin',{recursive:true})
  writeFileSync(dir+'/node_modules/.bin/codex', `#!/usr/bin/env node
    let reads = 0
    require('readline').createInterface({input:process.stdin}).on('line', line => {
      const {id,method,params}=JSON.parse(line)
      if (method === 'account/rateLimits/read') {
        const codex = {limitId:'codex',primary:{usedPercent:25,windowDurationMins:300,resetsAt:1920000000},secondary:{usedPercent:100,windowDurationMins:10080}}
        const other = {limitName:'Review',primary:{usedPercent:0},secondary:null}
        const result = [{rateLimits:codex,rateLimitsByLimitId:{codex,review:other}},
          {rateLimits:codex},{rateLimits:{primary:null,secondary:null}}][reads++]
        console.log(JSON.stringify({id,result}))
        return
      }
      if (id) console.log(JSON.stringify({id,result:method==='account/read'?{account:{type:'chatgpt',planType:'plus'}}:params}))
    })`, {mode:0o700})
  writeFileSync(dir+'/node_modules/.bin/xtool', `#!/usr/bin/env node
    console.log(process.argv.slice(2).join(' '))
    console.log('Wrote to '+process.cwd()+'/Sample.ipa')
    setTimeout(()=>process.exit(process.argv.at(-1)==='debug'?1:0),250)
  `,{mode:0o700})
  const script = readFileSync(new URL('install.sh',import.meta.url),'utf8')
  const server = readFileSync(new URL('server.mjs',import.meta.url),'utf8')
  const body = script.slice(0,script.indexOf('source_file='))+"cat > \"$dir/server.mjs\" <<'OPENED_JS'\n"+
    server+'\nOPENED_JS\n'+script.slice(script.indexOf('cd "$dir"'))
  let child
  t.after(()=>{child?.kill();rmSync(home,{recursive:true,force:true})})
  async function start() {
    child = spawn('bash',[],{env:{PATH:process.env.PATH,HOME:home,OPENED_HOST:'127.0.0.1',GATEWAY_PORT:'18789'},stdio:['pipe','pipe','inherit']})
    child.stdin.end("exec bash <<'OPENED_INSTALL'\n"+body+"\nOPENED_INSTALL\n")
    for await (const line of createInterface({input:child.stdout})) {
      if (line.startsWith('https://')) return new URL(line)
    }
    throw Error('No URL')
  }
  const url = await start()
  const ca = readFileSync(dir+'/cert.pem')
  const [version,pin,secret] = url.hash.slice(1).split('.')
  assert.equal(version,'oc1')
  assert.equal(pin,new X509Certificate(ca).fingerprint256.replaceAll(':','').toLowerCase())
  function post(path,body={},signature='') {
    return new Promise((resolve,reject)=>{
      const req = request(new URL(path,url),{method:'POST',ca,agent:false,
        headers:{Authorization:'Bearer '+secret,'X-Assertion':signature}}, res=>{
        let out=''
        res.on('data',chunk=>{out+=chunk})
        res.on('end',()=>resolve({status:res.statusCode,...JSON.parse(out)}))
      })
      req.on('error',reject)
      req.end(JSON.stringify(body))
    })
  }
  const {publicKey,privateKey} = generateKeyPairSync('ec',{namedCurve:'prime256v1'})
  const keyId = publicKey.export({type:'spki',format:'der'}).toString('base64')
  const signed = input => sign('sha256',Buffer.from(input),privateKey).toString('base64')
  const {challenge} = await post('/challenge')
  assert.equal((await post('/pair',{challenge,keyId,attestation:signed(challenge)})).status,200)
  async function status(){
    const body = {keyId,challenge:(await post('/challenge')).challenge,method:'status',params:{}}
    const signature = signed(JSON.stringify(body))
    assert.equal((await post('/rpc',body,signature)).loggedIn,true)
    assert.equal((await post('/rpc',body,signature)).status,403)
    body.challenge=(await post('/challenge')).challenge
    assert.equal((await post('/rpc',body,signature)).status,403)
  }
  await status()
  async function call(method,params) {
    const body = {keyId,challenge:(await post('/challenge')).challenge,method,params}
    return post('/rpc',body,signed(JSON.stringify(body)))
  }
  assert.equal((await call('status',{})).plan,'plus')
  assert.equal((await call('status',{})).quotas,true)
  const {windows} = await call('account/rateLimits/read',{})
  assert.deepEqual(windows.map(w=>w.remaining),[75,0,100])
  assert.equal(windows[0].reset,1920000000)
  assert.equal(windows[1].minutes,10080)
  assert.equal(windows[2].name,'Review')
  assert.equal(windows[2].reset,null)
  assert.equal((await call('account/rateLimits/read',{})).windows.length,2)
  assert.deepEqual((await call('account/rateLimits/read',{})).windows,[])
  const {path} = await call('project/create',{name:'Проект 1'})
  assert.equal(path,home+'/work/Проект 1')
  assert.equal((await call('thread/start',{cwd:path})).cwd,path)
  assert.equal((await call('thread/resume',{cwd:path})).cwd,path)
  const turn = await call('turn/start',{cwd:path,sandboxPolicy:{type:'readOnly'}})
  assert.equal(turn.cwd,path)
  assert.equal(turn.sandboxPolicy.type,'readOnly')
  assert.equal((await call('project/create',{name:'../outside'})).status,400)
  assert.equal((await call('thread/start',{cwd:home})).status,400)
  async function waitBuild() {
    let state
    do {
      await new Promise(resolve=>setTimeout(resolve,60))
      state=await call('xtool/status',{})
    } while(state.state==='running')
    return state
  }
  assert.equal((await call('xtool/status',{})).state,'idle')
  assert.equal((await call('xtool/start',{cwd:path,configuration:'release'})).state,'running')
  assert.equal((await call('xtool/start',{cwd:path,configuration:'debug'})).status,400)
  const built=await waitBuild()
  assert.equal(built.state,'finished')
  assert.ok(built.log.includes('dev build --ipa --configuration release'))
  assert.ok(built.log.includes(path+'/Sample.ipa'))
  assert.equal((await call('xtool/start',{cwd:home,configuration:'release'})).status,400)
  assert.equal((await call('xtool/start',{cwd:path,configuration:'other'})).status,400)
  await call('xtool/start',{cwd:path,configuration:'debug'})
  assert.equal((await waitBuild()).state,'failed')
  child.kill()
  await once(child,'exit')
  assert.equal((await start()).href,url.href)
  assert.equal((await post('/challenge')).enrolled,true)
  await status()
})
