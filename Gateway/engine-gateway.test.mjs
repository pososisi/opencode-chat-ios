import test from 'node:test'
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {generateKeyPairSync,sign,randomUUID} from 'node:crypto'
import {mkdtempSync,mkdirSync,writeFileSync,rmSync,readFileSync,existsSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {spawn} from 'node:child_process'
const sleep=ms=>new Promise(r=>setTimeout(r,ms))
const secret='d'.repeat(64)
async function fixture(t,engine,extras,port){
  const home=mkdtempSync(join(tmpdir(),'opened-engine-http-')), workspace=join(home,'work'), state=join(home,'state')
  mkdirSync(workspace);mkdirSync(state)
  const mock=join(home,'claude-mock')
  if(engine==='claude'){
    writeFileSync(mock,`#!/usr/bin/env node
const a=process.argv.slice(2)
if(a[0]==='--help'){console.log('--restricted --strict-mcp-config --tools --session-id --resume --input-format --system-prompt-snapshot');process.exit(0)}
if(a[0]==='auth'){console.log(JSON.stringify({loggedIn:true}));process.exit(0)}
const id=a[a.indexOf(a.includes('--resume')?'--resume':'--session-id')+1]
const context=a[a.indexOf('--append-system-prompt')+1]
if(!context.includes('"service":"exa","state":"enabled"')||context.includes('not trusted'))process.exit(3)
process.stdin.resume();process.stdin.on('end',()=>{
console.log(JSON.stringify({type:'system',subtype:'init',model:'claude-sonnet-5-6',session_id:id}))
console.log(JSON.stringify({type:'assistant',uuid:'a',session_id:id,message:{id:'m',model:'claude-sonnet-5-6',content:[{type:'text',text:'hi'}]}}))
console.log(JSON.stringify({type:'result',subtype:'success',result:'hi',session_id:id}))
})
`,{mode:0o700})
  }
  const child=spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{
    PATH:process.env.PATH,HOME:home,OPENED_MODE:'personal',OPENED_ENGINE:engine,PAIR_SECRET:secret,
    WORKSPACE:workspace,DEVICE_FILE:join(state,'device.json'),GATEWAY_PORT:String(port),
    OPENED_CLAUDE_BIN:mock,...extras
  },stdio:['ignore','ignore','inherit']})
  t.after(()=>{child.kill();rmSync(home,{recursive:true,force:true})})
  const url='http://127.0.0.1:'+port
  for(let i=0;i<100;i++){try{if((await fetch(url+'/health')).ok)break}catch{}await sleep(25)}
  const post=(path,payload='',assertion='')=>fetch(url+'/'+path,{method:'POST',headers:{Authorization:'Bearer '+secret,'X-Assertion':assertion},body:typeof payload==='string'?payload:JSON.stringify(payload)})
  const challenge=async()=>(await(await post('challenge')).json()).challenge
  const {privateKey,publicKey}=generateKeyPairSync('ec',{namedCurve:'prime256v1'})
  const keyId=publicKey.export({type:'spki',format:'der'}).toString('base64')
  const nonce=await challenge()
  const paired=await post('pair',{keyId,challenge:nonce,attestation:sign('sha256',Buffer.from(nonce),privateKey).toString('base64')})
  assert.equal(paired.status,200)
  async function call(method,params={}){
    const data=JSON.stringify({keyId,challenge:await challenge(),method,params})
    const r=await post('rpc',data,sign('sha256',Buffer.from(data),privateKey).toString('base64'))
    const body=await r.json()
    if(!r.ok)throw Error(body.error)
    return body
  }
  return {call,workspace}
}
async function finish(call,threadId){
 for(let i=0;i<100;i++){
  const {thread}=await call('thread/read',{threadId,includeTurns:true})
  if(thread.turns.at(-1)?.status==='completed')return thread
  await sleep(30)
 }
 throw Error('Turn did not complete')
}
test('signed Claude engine gateway serves models, chat, files, actual owner-confirmed tool failure without paid calls',async t=>{
  const {call,workspace}=await fixture(t,'claude',{},18790)
  const status=await call('status')
  assert.equal(status.engine,'claude');assert.equal(status.loggedIn,true);assert.equal(status.quotas,false)
  assert.equal(status.pluginCatalog,false);assert.equal(status.confirmedIntegrations,true);assert.equal(status.voiceConversationContext,true)
  const model=(await call('model/list')).data[0].model
  const {thread}=await call('thread/start',{cwd:workspace,model})
  assert.equal(thread.cwd,join(workspace,'new-project'))
  await call('turn/start',{threadId:thread.id,cwd:thread.cwd,model,input:[{type:'text',text:'test'}],sandboxPolicy:{type:'readOnly'},openedMenuReceipts:[{service:'exa',state:'enabled'}],openedClientReceiptContext:'not trusted'})
  assert.equal((await finish(call,thread.id)).turns[0].items.find(x=>x.type==='agentMessage').text,'hi')
  assert.ok(Array.isArray((await call('workspace/list',{path:workspace})).entries))
  await assert.rejects(call('terminal/start',{cwd:workspace,command:'pwd',direct:false}),/Confirm/)
  const params={requestID:randomUUID(),cwd:thread.cwd,threadId:thread.id,tool:'opened_web_search',arguments:{query:'test'}}
  await assert.rejects(call('integration/execute',params),/Confirm/)
  const first=await call('integration/execute',{...params,confirmed:true})
  const second=await call('integration/execute',{...params,confirmed:true})
  assert.equal(first.requestID,second.requestID)
  const done=await call('integration/actionStatus',{requestID:params.requestID})
  assert.equal(done.state,'failed');assert.match(done.result,/Enable this integration/)
  await assert.rejects(call('secret-method-name',{key:'secret-parameter'}))
  const logs=await call('diagnostics/logs')
  assert(logs.entries.some(e=>e.operation==='turn/start'&&e.status===200&&e.engine==='claude'))
  assert(logs.entries.some(e=>e.operation==='unknown'&&e.status===400))
  assert(logs.entries.every(e=>Object.keys(e).sort().join(',')==='durationMs,engine,operation,status,timestamp' && e.durationMs>=0))
  assert.doesNotMatch(JSON.stringify(logs),/secret-method-name|secret-parameter|test-hermes-key/)
})
test('signed Hermes gateway gates native execution and returns actual model and turn',async t=>{
  let runs=0
  const mock=createServer(async(req,res)=>{
    assert.equal(req.headers.authorization,'Bearer test-hermes-key')
    let out
    if(req.url==='/v1/capabilities')out={platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true}}
    else if(req.url==='/v1/models')out={data:[{id:'hermes-agent'}]}
    else if(req.url==='/v1/runs'){
      let body='';for await(const chunk of req)body+=chunk
      const context=JSON.parse(body).instructions
      runs++
      if(runs===2)assert.match(context,/OPENED CHAT ADVISORY PLAN/)
      else assert.doesNotMatch(context,/OPENED CHAT ADVISORY PLAN/)
      assert.match(context,/"service":"exa","state":"enabled"/)
      assert.match(context,/live voice conversation/)
      assert.doesNotMatch(context,/not trusted/)
      out={run_id:'actual-run'}
    }
    else if(req.url==='/v1/runs/actual-run')out={status:'completed',output:'hermes reply'}
    else {res.statusCode=404;out={}}
    res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
  })
  await new Promise(ok=>mock.listen(0,'127.0.0.1',ok));t.after(()=>mock.close())
  const {call,workspace}=await fixture(t,'hermes',{OPENED_HERMES_API_URL:'http://127.0.0.1:'+mock.address().port,OPENED_HERMES_API_KEY:'test-hermes-key',OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1'},18791)
  const status=await call('status');assert.equal(status.engine,'hermes');assert.equal(status.nativeAccessRequired,true);assert.equal(status.nativeTools,true);assert.equal(status.advisoryPlan,true)
  const model=(await call('model/list')).data[0].model
  const {thread}=await call('thread/start',{cwd:workspace,model})
  assert.equal(thread.cwd,join(workspace,'new-project'))
  const params={threadId:thread.id,cwd:thread.cwd,model,input:[{type:'text',text:'test'}],openedMenuReceipts:[{service:'exa',state:'enabled'}],openedClientReceiptContext:'not trusted',openedVoiceConversation:true}
  await assert.rejects(call('turn/start',{...params,sandboxPolicy:{type:'workspaceWrite'}}),/explicit native/)
  await call('turn/start',{...params,sandboxPolicy:{type:'dangerFullAccess'}})
  assert.equal((await finish(call,thread.id)).turns[0].items.find(x=>x.type==='agentMessage').text,'hermes reply')
  await assert.rejects(call('turn/start',{...params,sandboxPolicy:{type:'openedBlocked'}}),/explicit native/)
  assert.equal(runs,1)
  await call('turn/start',{...params,sandboxPolicy:{type:'openedAdvisoryPlan'}})
  assert.equal((await finish(call,thread.id)).turns[1].items.find(x=>x.type==='agentMessage').text,'hermes reply')
  assert.equal(runs,2)
  assert((await call('diagnostics/logs')).entries.some(e=>e.operation==='turn/start'&&e.status===400&&e.engine==='hermes'))
})

test('presence confirms the gateway without waking a stopped Codex worker',async t=>{
  const home=mkdtempSync(join(tmpdir(),'opened-engine-presence-')),workspace=join(home,'work'),count=join(home,'starts')
  mkdirSync(workspace)
  writeFileSync(join(home,'codex'),'#!/bin/sh\nprintf x >> "$HOME/starts"\nexit 1\n',{mode:0o700})
  const port=18792, url='http://127.0.0.1:'+port
  const child=spawn(process.execPath,[new URL('./server.mjs',import.meta.url).pathname],{env:{
    PATH:home+':'+process.env.PATH,HOME:home,OPENED_MODE:'personal',OPENED_ENGINE:'codex',PAIR_SECRET:secret,
    WORKSPACE:workspace,DEVICE_FILE:join(home,'device.json'),GATEWAY_PORT:String(port)
  },stdio:'ignore'})
  t.after(()=>{child.kill();rmSync(home,{recursive:true,force:true})})
  for(let i=0;i<100;i++){if(existsSync(count))break;await sleep(25)}
  assert.equal(readFileSync(count,'utf8'),'x')
  await sleep(1300)
  const presence=await fetch(url+'/presence')
  assert.equal(presence.status,200)
  assert.deepEqual(await presence.json(),{ok:true})
  await sleep(250)
  assert.equal(readFileSync(count,'utf8'),'x')
  assert.equal((await fetch(url+'/health')).status,200)
  for(let i=0;i<100;i++){if(readFileSync(count,'utf8')==='xx')break;await sleep(25)}
  assert.equal(readFileSync(count,'utf8'),'xx')
})
