import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, mkdirSync, rmSync, readFileSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { spawn, execFileSync } from 'node:child_process'
import { createServer } from 'node:http'
import https from 'node:https'
import { connect } from 'node:net'
import { generateKeyPairSync, sign } from 'node:crypto'

for(const scenario of ['direct','proxy-denied','proxy-tls'])test('custom Responses '+scenario+' uses pinned public destination and safe diagnostics', async t => {
  const home=mkdtempSync(join(tmpdir(),'opened-provider-diagnostic-')), workspace=join(home,'workspace')
  mkdirSync(workspace)
  let source=readFileSync(new URL('server.mjs',import.meta.url),'utf8')
    .replace("import { lookup } from 'node:dns/promises'", "const lookup=async()=>[{address:'93.184.216.34',family:4}]")
  if(scenario==='direct')source=source.replace("import https from 'node:https'", "import https from './fake-https.mjs'")
  const extraEnv={},connectTargets=[]
  let upstreamRequests=0
  if(scenario!=='direct'){
    let upstream
    if(scenario==='proxy-tls'){
      const key=join(home,'key.pem'), cert=join(home,'cert.pem')
      execFileSync('openssl',['req','-newkey','rsa:2048','-nodes','-x509','-days','1','-subj','/CN=api.example.org','-addext','subjectAltName=DNS:api.example.org','-keyout',key,'-out',cert],{stdio:'ignore'})
      extraEnv.NODE_EXTRA_CA_CERTS=cert
      upstream=https.createServer({key:readFileSync(key),cert:readFileSync(cert)},(req,res)=>{
        upstreamRequests++
        assert.equal(req.url,'/v1/responses')
        assert.equal(req.headers.authorization,'Bearer diagnostic_test_key')
        req.resume()
        res.writeHead(429,{'Content-Type':'application/json'});res.end('diagnostic_test_key upstream private payload')
      })
      await new Promise(ok=>upstream.listen(0,'127.0.0.1',ok));t.after(()=>upstream.close())
    }
    const proxy=createServer()
    proxy.on('connect',(req,socket,head)=>{
      connectTargets.push(req.url)
      assert.equal(req.headers.authorization,undefined)
      assert.equal(req.url,'93.184.216.34:443')
      if(scenario==='proxy-denied'){
        socket.end('HTTP/1.1 403 Forbidden\r\nConnection: close\r\n\r\n');return
      }
      const transport=connect(upstream.address().port,'127.0.0.1',()=>{
        socket.write('HTTP/1.1 200 Connection established\r\n\r\n')
        if(head.length)transport.write(head)
        transport.pipe(socket);socket.pipe(transport)
      })
      transport.on('error',()=>socket.destroy())
      socket.on('error',()=>transport.destroy())
    })
    await new Promise(ok=>proxy.listen(0,'127.0.0.1',ok));t.after(()=>proxy.close())
    extraEnv.HTTPS_PROXY='http://127.0.0.1:'+proxy.address().port
  }
  writeFileSync(join(home,'server.mjs'),source)
  writeFileSync(join(home,'agent-instructions.mjs'),readFileSync(new URL('agent-instructions.mjs',import.meta.url)))
  writeFileSync(join(home,'agent-skills.mjs'),readFileSync(new URL('agent-skills.mjs',import.meta.url)))
  writeFileSync(join(home,'steel-browser.mjs'),readFileSync(new URL('steel-browser.mjs',import.meta.url)))
  writeFileSync(join(home,'agent-memory.mjs'),readFileSync(new URL('agent-memory.mjs',import.meta.url)))
  writeFileSync(join(home,'fake-https.mjs'),`
    import {Writable,Readable} from 'node:stream'
    export default {request(url,opts,callback){
      if(url.hostname!=='api.example.org'||url.pathname!=='/v1/responses'||opts.headers.Authorization!=='Bearer diagnostic_test_key')throw Error('invalid upstream')
      return new Writable({write(chunk,enc,cb){cb()},final(cb){
        const r=Readable.from(['diagnostic_test_key upstream private payload'])
        r.statusCode=429;r.headers={'content-type':'application/json'}
        callback(r);cb()
      }})
    }}
  `)
  writeFileSync(join(home,'codex'),`#!/usr/bin/env node
    const api=process.argv.find(x=>x.startsWith('model_providers.opened_custom.base_url='))
    const url=api&&JSON.parse(api.split('=').slice(1).join('='))
    require('readline').createInterface({input:process.stdin}).on('line',async l=>{
      const {id,method}=JSON.parse(l)
      if(method==='account/read')return console.log(JSON.stringify({id,result:{account:{type:'chatgpt'}}}))
      if(method==='thread/start'&&url){
        const r=await fetch(url+'/responses',{method:'POST',headers:{Authorization:'Bearer '+process.env.OPENED_PROXY_TOKEN},body:'{}'})
        const body=await r.json()
        if(r.status!==${scenario==='proxy-denied'?502:429}||!body.error.message.includes('HTTP ${scenario==='proxy-denied'?403:429}'))process.exit(19)
        return console.log(JSON.stringify({id,error:{code:-1,message:'diagnostic_test_key must not leak'}}))
      }
      if(id)console.log(JSON.stringify({id,result:{}}))
    })`,{mode:0o700})
  const secret='b'.repeat(64)
  const port=19882+['direct','proxy-denied','proxy-tls'].indexOf(scenario)
  const child=spawn(process.execPath,[join(home,'server.mjs')],{env:{HOME:home,PATH:home+':'+process.env.PATH,OPENED_MODE:'personal',PAIR_SECRET:secret,WORKSPACE:workspace,DEVICE_FILE:join(home,'device'),GATEWAY_PORT:String(port),...extraEnv},stdio:'ignore'})
  t.after(()=>{child.kill();rmSync(home,{recursive:true,force:true})})
  const origin='http://127.0.0.1:'+port
  for(let i=0;i<100;i++){try{if((await fetch(origin+'/health')).ok)break}catch{}await new Promise(r=>setTimeout(r,25))}
  const post=(path,body='',assertion='')=>fetch(origin+'/'+path,{method:'POST',headers:{Authorization:'Bearer '+secret,'X-Assertion':assertion},body:typeof body==='string'?body:JSON.stringify(body)})
  const challenge=async()=>(await(await post('challenge')).json()).challenge
  const {privateKey,publicKey}=generateKeyPairSync('ec',{namedCurve:'prime256v1'})
  const keyId=publicKey.export({type:'spki',format:'der'}).toString('base64'), nonce=await challenge()
  assert.equal((await post('pair',{keyId,challenge:nonce,attestation:sign('sha256',Buffer.from(nonce),privateKey).toString('base64')})).status,200)
  const call=async(method,params={})=>{const body=JSON.stringify({keyId,challenge:await challenge(),method,params});return post('rpc',body,sign('sha256',Buffer.from(body),privateKey).toString('base64'))}
  assert.equal((await call('provider/save',{name:'Example',model:'example-model',baseURL:'https://api.example.org/v1',key:'diagnostic_test_key'})).status,200)
  assert.equal((await call('provider/select',{id:'custom'})).status,200)
  const failed=await call('thread/start',{cwd:workspace})
  assert.equal(failed.status,400)
  const body=await failed.text()
  if(scenario==='proxy-denied')assert.match(body,/Configured HTTPS proxy refused pinned public destination: HTTP 403/)
  else assert.match(body,/Responses API upstream returned HTTP 429/)
  if(scenario!=='direct')assert.deepEqual(connectTargets,['93.184.216.34:443'])
  if(scenario==='proxy-tls')assert.equal(upstreamRequests,1)
  assert.doesNotMatch(body,/diagnostic_test_key|private payload/)
})

test('multiple routed providers preserve separate Codex homes and never reroute an existing chat', async t=>{
  const home=mkdtempSync(join(tmpdir(),'opened-multi-provider-')), workspace=join(home,'workspace')
  mkdirSync(workspace)
  const source=readFileSync(new URL('server.mjs',import.meta.url),'utf8')
    .replace("import { lookup } from 'node:dns/promises'", "const lookup=async()=>[{address:'93.184.216.34',family:4}]")
  writeFileSync(join(home,'server.mjs'),source)
  writeFileSync(join(home,'agent-instructions.mjs'),readFileSync(new URL('agent-instructions.mjs',import.meta.url)))
  writeFileSync(join(home,'agent-skills.mjs'),readFileSync(new URL('agent-skills.mjs',import.meta.url)))
  writeFileSync(join(home,'steel-browser.mjs'),readFileSync(new URL('steel-browser.mjs',import.meta.url)))
  writeFileSync(join(home,'agent-memory.mjs'),readFileSync(new URL('agent-memory.mjs',import.meta.url)))
  writeFileSync(join(home,'codex'),`#!/usr/bin/env node
    const fs=require('node:fs'),path=require('node:path'),crypto=require('node:crypto')
    const file=path.join(process.env.CODEX_HOME||process.env.HOME,'fixture-threads.json')
    let threads=[]
    try{threads=JSON.parse(fs.readFileSync(file))}catch{}
    const custom=!!process.env.CODEX_HOME
    const reply=(id,result)=>console.log(JSON.stringify({id,result}))
    const fail=id=>console.log(JSON.stringify({id,error:{code:-1,message:'wrong thread'}}))
    require('readline').createInterface({input:process.stdin}).on('line',line=>{
      const {id,method,params}=JSON.parse(line)
      if(method==='account/read')return reply(id,{account:{type:'chatgpt'}})
      if(method==='model/list')return reply(id,{data:[{model:'gpt-fixture'}]})
      if(method==='thread/start'){
        if(params.openedProvider!==undefined)process.exit(18)
        const thread={id:crypto.randomUUID(),name: custom?'custom':'subscribed',cwd:params.cwd,turns:[{id:'old-turn',status:'completed',items:[{type:'agentMessage',text:'safe words test_first_key and test_second_key',diagnostic:{test_first_key:'prefix test_second_key suffix',safe:'untouched'}}]}]}
        threads.push(thread);fs.writeFileSync(file,JSON.stringify(threads))
        return reply(id,{thread})
      }
      if(method==='thread/list')return reply(id,{data:threads})
      if(method==='thread/read'||method==='thread/resume'){
        const thread=threads.find(x=>x.id===params.threadId)
        if(!thread)return fail(id)
        return reply(id,{thread})
      }
      if(method==='turn/start'){
        if(!threads.some(x=>x.id===params.threadId))return fail(id)
        if(custom&&params.model!=='same-model')process.exit(17)
        const turn={id:crypto.randomUUID(),status:'completed'}
        threads.find(x=>x.id===params.threadId).turns.push(turn);fs.writeFileSync(file,JSON.stringify(threads))
        if(!custom)console.log(JSON.stringify({method:'model/rerouted',params:{threadId:params.threadId,turnId:turn.id,fromModel:params.model,toModel:'gpt-served'}}))
        return reply(id,{turn})
      }
      if(id)reply(id,{})
    })`,{mode:0o700})
  const secret='f'.repeat(64),port=19889
  const launch=()=>spawn(process.execPath,[join(home,'server.mjs')],{env:{HOME:home,PATH:home+':'+process.env.PATH,OPENED_MODE:'personal',PAIR_SECRET:secret,WORKSPACE:workspace,DEVICE_FILE:join(home,'device'),GATEWAY_PORT:String(port)},stdio:'ignore'})
  let child=launch()
  t.after(()=>{child.kill();rmSync(home,{recursive:true,force:true})})
  const origin='http://127.0.0.1:'+port
  for(let i=0;i<100;i++){try{if((await fetch(origin+'/health')).ok)break}catch{}await new Promise(r=>setTimeout(r,25))}
  const post=(path,body='',assertion='')=>fetch(origin+'/'+path,{method:'POST',headers:{Authorization:'Bearer '+secret,'X-Assertion':assertion},body:typeof body==='string'?body:JSON.stringify(body)})
  const challenge=async()=>(await(await post('challenge')).json()).challenge
  const {privateKey,publicKey}=generateKeyPairSync('ec',{namedCurve:'prime256v1'})
  const keyId=publicKey.export({type:'spki',format:'der'}).toString('base64'), nonce=await challenge()
  assert.equal((await post('pair',{keyId,challenge:nonce,attestation:sign('sha256',Buffer.from(nonce),privateKey).toString('base64')})).status,200)
  const call=async(method,params={})=>{const body=JSON.stringify({keyId,challenge:await challenge(),method,params});return post('rpc',body,sign('sha256',Buffer.from(body),privateKey).toString('base64'))}
  const json=async(method,params={})=>{const response=await call(method,params);assert.equal(response.status,200);return response.json()}
  const configuration={name:'First',baseURL:'https://api.example.org/v1',model:'same-model',key:'test_first_key'}
  const legacy=await json('provider/save',configuration)
  assert.equal(legacy.providers[0].id,'custom')
  const saved=await json('provider/save',{...configuration,id:'new',name:'Second',key:'test_second_key'})
  assert.equal(saved.multiProvider,true)
  assert.equal(saved.providers.length,2)
  assert.doesNotMatch(JSON.stringify(saved),/test_first_key|test_second_key/)
  const second=saved.providers.find(x=>x.name==='Second').id
  for(const id of ['custom',second]){
    const catalog=await json('model/list',{openedProvider:id})
    assert.equal(catalog.data[0].model,'same-model')
  }
  const entries=[]
  for(const provider of ['chatgpt','custom',second]){
    const {thread}=await json('thread/start',{openedProvider:provider,cwd:workspace,model:'same-model'})
    entries.push({provider,id:thread.id})
  }
  // A second provider with identical URL/model still has an independent home.
  const list=await json('thread/list',{openedProvider:'all',limit:100})
  assert.equal(list.data.length,3)
  // Every route, including the subscribed account, must scrub both profile
  // credentials even if a downstream result unexpectedly echoes one in a key.
  assert.doesNotMatch(JSON.stringify(list),/test_first_key|test_second_key/)
  for(const {provider,id} of entries){
    assert.equal(list.data.find(x=>x.id===id).openedProvider,provider)
    assert.equal((await json('thread/read',{openedProvider:provider,threadId:id})).thread.id,id)
    assert.equal((await call('thread/read',{openedProvider:provider==='custom'?second:'custom',threadId:id})).status,400)
    const reply=await json('turn/start',{openedProvider:provider,threadId:id,model:'bogus-model',cwd:workspace,input:[]})
    assert.equal(reply.turn.status,'completed')
    assert.equal(reply.turn.openedRequestedModel,provider==='chatgpt'?'bogus-model':'same-model')
    const history=(await json('thread/read',{openedProvider:provider,threadId:id,includeTurns:true})).thread.turns
    assert.equal(history[0].openedRequestedModel,undefined)
    assert.equal(history[0].items[0].text,'safe words [REDACTED] and [REDACTED]')
    assert.deepEqual(history[0].items[0].diagnostic,{'[REDACTED]':'prefix [REDACTED] suffix',safe:'untouched'})
    assert.equal(history[1].openedRequestedModel,reply.turn.openedRequestedModel)
    assert.equal(history[1].openedActualModel,provider==='chatgpt'?'gpt-served':undefined)
  }
  // Editing another profile never changes the existing route/credential.
  const changed=await json('provider/save',{...configuration,id:second,name:'Renamed',key:''})
  assert.equal(changed.providers.length,2)
  const stored=JSON.parse(readFileSync(join(home,'.opened-chat','custom-provider',second+'.json')))
  assert.equal(stored.key,'test_second_key')
  const after=await json('thread/read',{openedProvider:second,threadId:entries[2].id})
  assert.equal(after.thread.id,entries[2].id)
  // Restart the gateway: saved keys, IDs and isolated homes survive. Resume
  // through the explicit route without selecting a global active account.
  const exited=new Promise(resolve=>child.once('exit',resolve))
  child.kill();await exited
  child=launch()
  for(let i=0;i<100;i++){try{if((await fetch(origin+'/health')).ok)break}catch{}await new Promise(r=>setTimeout(r,25))}
  const restored=await json('provider/status')
  assert.deepEqual(restored.providers.map(x=>x.id).sort(),['custom',second].sort())
  assert.equal((await json('thread/list',{openedProvider:'all'})).data.length,3)
  for(const {provider,id} of entries){
    const turn=(await json('thread/read',{openedProvider:provider,threadId:id,includeTurns:true})).thread.turns[1]
    assert.equal(turn.openedRequestedModel,provider==='chatgpt'?'bogus-model':'same-model')
    assert.equal(turn.openedActualModel,provider==='chatgpt'?'gpt-served':undefined)
  }
  assert.equal((await json('turn/start',{openedProvider:second,threadId:entries[2].id,cwd:workspace,model:'bogus-model',input:[]})).turn.status,'completed')
  await json('provider/delete',{id:second})
  assert.equal((await call('thread/read',{openedProvider:second,threadId:entries[2].id})).status,400)
  assert.equal((await json('thread/read',{openedProvider:'custom',threadId:entries[1].id})).thread.id,entries[1].id)
})
