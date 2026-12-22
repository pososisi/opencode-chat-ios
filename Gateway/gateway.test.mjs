import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, writeFileSync, readFileSync, rmSync, mkdirSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { spawn } from 'node:child_process'
import { setTimeout as sleep } from 'node:timers/promises'

// Exercise the HTTP and RPC boundaries with stand-ins for Apple and Codex.
test('single-device pairing, signed RPC, replay rejection and account gate', async t => {
  const dir = mkdtempSync(tmpdir() + '/opened-')
  const source = readFileSync(new URL('server.mjs',import.meta.url),'utf8')
  writeFileSync(dir+'/test.mjs', source.replace("'node-app-attest'", "'./mock.mjs'"))
  writeFileSync(dir+'/mock.mjs', `
    export function verifyAttestation({attestation}) {
      if (attestation.toString() !== 'test') throw Error()
      return {publicKey:'mock'}
    }
    export function verifyAssertion({assertion,signCount}) {
      if (assertion.toString() !== 'test') throw Error()
      return {signCount:signCount+1}
    }`)
  writeFileSync(dir+'/codex', `#!/usr/bin/env node
    require('readline').createInterface({input:process.stdin}).on('line', l => {
      const {id,method}=JSON.parse(l)
      if (id) console.log(JSON.stringify({id,result:method==='account/read'?{account:null}:{}}))
    })`, {mode:0o700})
  const secret = 'a'.repeat(64)
  const child = spawn(process.execPath,[dir+'/test.mjs'],{env:{
    PATH:dir+':'+process.env.PATH,TEAM_ID:'test',PAIR_SECRET:secret,
    WORKSPACE:dir,DEVICE_FILE:dir+'/state',GATEWAY_PORT:'18787'
  },stdio:'inherit'})
  t.after(()=>{child.kill();rmSync(dir,{recursive:true,force:true})})
  const url='http://127.0.0.1:18787'
  const proof=Buffer.from('test').toString('base64')
  const post=(route,body={},extra={})=>fetch(url+'/'+route,{method:'POST',
    headers:{Authorization:'Bearer '+secret,...extra},body:JSON.stringify(body)})
  for(let i=0;i<60;i++){
    try { await fetch(url);break } catch { await sleep(50) }
  }
  assert.equal((await fetch(url)).status,403)
  assert.equal((await post('challenge',{}, {Origin:'https://example.org'})).status,403)
  assert.equal((await post('challenge',{}, {Authorization:'invalid'})).status,403)
  const request=async()=>({keyId:'device',challenge:(await (await post('challenge')).json()).challenge})
  assert.equal((await post('pair',{...await request(),attestation:proof})).status,200)
  assert.equal((await post('pair',{...await request(),attestation:proof})).status,403)
  assert.equal((await post('rpc',{...await request(),method:'status'})).status,403)
  const headers={'X-Assertion':proof}
  const body={...await request(),method:'status'}
  assert.equal((await (await post('rpc',body,headers)).json()).loggedIn,false)
  assert.equal((await post('rpc',body,headers)).status,403)
  assert.equal((await post('rpc',{...await request(),method:'xtool/start'},headers)).status,400)
  assert.equal((await post('rpc',{...await request(),method:'xtool/status'},headers)).status,400)
  assert.equal((await post('rpc',{...await request(),method:'command/exec'},headers)).status,400)
  assert.equal((await post('rpc',{...await request(),method:'provider/status'},headers)).status,400)
})

test('custom Responses provider isolates account, keys and endpoint validation', async t => {
  const dir = mkdtempSync(tmpdir() + '/opened-')
  mkdirSync(dir+'/workspace')
  const source = readFileSync(new URL('server.mjs',import.meta.url),'utf8')
  writeFileSync(dir+'/test.mjs', source.replace("'node-app-attest'", "'./mock.mjs'").replace("import { lookup } from 'node:dns/promises'", "const lookup=async host=>[{address:host==='private.example'?'127.0.0.1':'93.184.216.34',family:4}]"))
  writeFileSync(dir+'/mock.mjs', `
    export function verifyAttestation({attestation}) {
      if (attestation.toString() !== 'test') throw Error()
      return {publicKey:'mock'}
    }
    export function verifyAssertion({assertion,signCount}) {
      if (assertion.toString() !== 'test') throw Error()
      return {signCount:signCount+1}
    }`)
  writeFileSync(dir+'/codex', `#!/usr/bin/env node
    require('readline').createInterface({input:process.stdin}).on('line', l => {
      const {id,method}=JSON.parse(l)
      if (id) console.log(JSON.stringify({id,result:method==='account/read'?{account:{type:'chatgpt'}}:{}}))
    })`, {mode:0o700})
  const secret = 'a'.repeat(64)
  const child = spawn(process.execPath,[dir+'/test.mjs'],{env:{
    PATH:dir+':'+process.env.PATH,TEAM_ID:'test',PAIR_SECRET:secret,
    HOME:dir,WORKSPACE:dir+'/workspace',DEVICE_FILE:dir+'/state',GATEWAY_PORT:'18788'
  },stdio:'inherit'})
  t.after(()=>{child.kill();rmSync(dir,{recursive:true,force:true})})
  const url='http://127.0.0.1:18788'
  const proof=Buffer.from('test').toString('base64')
  const post=(route,body={},extra={})=>fetch(url+'/'+route,{method:'POST',
    headers:{Authorization:'Bearer '+secret,...extra},body:JSON.stringify(body)})
  for(let i=0;i<60;i++){
    try { await fetch(url);break } catch { await sleep(50) }
  }
  assert.equal((await fetch(url)).status,403)
  assert.equal((await post('challenge',{}, {Origin:'https://example.org'})).status,403)
  assert.equal((await post('challenge',{}, {Authorization:'invalid'})).status,403)
  const request=async()=>({keyId:'device',challenge:(await (await post('challenge')).json()).challenge})
  assert.equal((await post('pair',{...await request(),attestation:proof})).status,200)
  assert.equal((await post('pair',{...await request(),attestation:proof})).status,403)
  assert.equal((await post('rpc',{...await request(),method:'status'})).status,403)
  const headers={'X-Assertion':proof}
  const call=async(method,params={})=>post('rpc',{...await request(),method,params},headers)
  assert.equal((await (await call('status')).json()).modelProviders,true)
  const options={name:'Responses test',model:'example/model',key:'sample_secret_test_only',baseURL:'https://private.example/v1'}
  assert.equal((await call('provider/save',options)).status,400)
  assert.equal((await call('provider/save',{...options,baseURL:'https://127.0.0.1/v1'})).status,400)
  assert.equal((await call('provider/save',{...options,baseURL:'https://user:pass@public.example/v1'})).status,400)
  const save=await call('provider/save',{...options,baseURL:'https://public.example/v1'})
  assert.equal(save.status,200)
  assert.ok(!(await save.text()).includes(options.key))
  const stored=dir+'/.opened-chat/custom-provider/provider.json'
  assert.equal(JSON.parse(readFileSync(stored)).key,options.key)
  const select=await call('provider/select',{id:'custom'})
  assert.equal(select.status,200)
  assert.ok(!(await select.text()).includes(options.key))
  const models=await (await call('model/list')).json()
  assert.equal(models.data[0].model,options.model)
  await call('provider/select',{id:'chatgpt'})
  assert.equal((await call('provider/delete')).status,200)
  assert.throws(()=>readFileSync(stored))
})
