import test from 'node:test'
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {generateKeyPairSync,sign,randomUUID,createHash} from 'node:crypto'
import {mkdtempSync,mkdirSync,writeFileSync,rmSync,readFileSync,existsSync,renameSync,symlinkSync,readdirSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {spawn} from 'node:child_process'
const sleep=ms=>new Promise(r=>setTimeout(r,ms))
const secret='d'.repeat(64)
async function fixture(t,engine,extras,port,managedAPI=false){
  const home=mkdtempSync(join(tmpdir(),'opened-engine-http-')), workspace=join(home,'work'), state=join(home,'state')
  mkdirSync(workspace);mkdirSync(state,{mode:0o700})
  const mock=join(home,'claude-mock')
  if(engine==='claude'){
    writeFileSync(mock,`#!/usr/bin/env node
const a=process.argv.slice(2)
if(a[0]==='--help'){console.log('--restricted --strict-mcp-config --tools --session-id --resume --input-format --system-prompt-snapshot');process.exit(0)}
if(a[0]==='auth'){console.log(JSON.stringify({loggedIn:${!managedAPI}}));process.exit(${managedAPI?1:0})}
const id=a[a.indexOf(a.includes('--resume')?'--resume':'--session-id')+1]
const context=a[a.indexOf('--append-system-prompt')+1]
if(!context.includes('"service":"exa","state":"enabled"')||context.includes('not trusted'))process.exit(3)
if(!context.includes('mcp__agent_skills__opened_development_skill'))process.exit(4)
const config=JSON.parse(a[a.indexOf('--mcp-config')+1]).mcpServers
if(!config.agent_skills)process.exit(5)
if(a.includes('plan')&&config.steel)process.exit(6)
const req=JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/call',params:{name:'opened_development_skill',arguments:{skill:'security-and-hardening'}}})+'\\n'
const result=require('node:child_process').spawnSync(config.agent_skills.command,config.agent_skills.args,{input:req,encoding:'utf8'})
if(result.status!==0||JSON.parse(JSON.parse(result.stdout).result.content[0].text).id!=='security-and-hardening')process.exit(7)

process.stdin.resume();process.stdin.on('end',()=>{
console.log(JSON.stringify({type:'system',subtype:'init',model:'claude-sonnet-5-6',session_id:id}))
console.log(JSON.stringify({type:'assistant',uuid:'a',session_id:id,message:{id:'m',model:'claude-sonnet-5-6',content:[{type:'text',text:'hi'}]}}))
console.log(JSON.stringify({type:'result',subtype:'success',result:'hi',session_id:id}))
})
`,{mode:0o700})
  }
  const preload=join(home,'mock-anthropic.mjs')
  const validKey='sk-ant-api03-TEST_API_DUMMY_KEY_abcdefghijk'
  const rejectedKey='sk-ant-api03-REJECTED_API_DUMMY_abcdefghijk'
  if(managedAPI)writeFileSync(preload,`import https from 'node:https'
import {EventEmitter} from 'node:events'
https.request=(url,options,callback)=>{
  if(url!=='https://api.anthropic.com/v1/models?limit=1'||options.method!=='GET'||options.rejectUnauthorized!==true||options.headers['anthropic-version']!=='2023-06-01')throw Error('Unexpected validation request')
  const req=new EventEmitter()
  req.destroy=()=>req.emit('close')
  req.end=()=>queueMicrotask(()=>{callback({statusCode:options.headers['x-api-key']===${JSON.stringify(validKey)}?200:401,destroy(){}});req.emit('close')})
  return req
}
`)
  if(engine==='ensemble'&&extras.OPENED_ENSEMBLE_MANAGED==='1'){
    const bins=join(home,'bin');mkdirSync(bins,{mode:0o700})
    mkdirSync(join(state,'ensemble-data'),{mode:0o700});mkdirSync(join(state,'ensemble-runtime'),{mode:0o700})
    writeFileSync(join(state,'ensemble-runtime','agents.json'),JSON.stringify({opencode:{command:'opencode',flags:[]}}),{mode:0o600})
    writeFileSync(join(bins,'opencode'),`#!/usr/bin/env node
const fs=require('node:fs');if(process.argv[2]==='--version'){console.log('1.19.6');process.exit(0)}
if(process.argv[2]==='models'){const c=JSON.parse(fs.readFileSync(process.env.XDG_CONFIG_HOME+'/opencode/opencode.json','utf8'));for(const [id,p] of Object.entries(c.provider??{}))for(const model of Object.keys(p.models))console.log(id+'/'+model);process.exit(0)}
process.exit(2)
`,{mode:0o700})
    extras={...extras,PATH:bins+':'+process.env.PATH}
  }
  const child=spawn(process.execPath,[...(managedAPI?['--import',preload]:[]),new URL('./server.mjs',import.meta.url).pathname],{env:{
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
  return {call,workspace,state,validKey,rejectedKey,post,challenge,keyId}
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
  assert.equal(status.claudeAPIKeyAuth,true);assert.equal(status.claudeAPIKeyConfigured,false)
  assert.deepEqual(await call('claude/auth/status'),{configured:false})
  // A signed request cannot make another engine's member configuration accessible.
  await assert.rejects(call('ensemble/opencode/providerDetails',{providerID:'fixture'}))
  await assert.rejects(call('ensemble/opencode/providerUpdate',{providerID:'fixture',name:'Fixture',baseURL:'https://example.com/v1',models:['model-a'],key:'fixture-key',confirmed:true}))
  await assert.rejects(call('claude/auth/apiKey',{key:'bad'}),/Confirm/)
  await assert.rejects(call('claude/auth/apiKey',{key:'bad',confirmed:true}),/Enter/)
  assert.equal(status.pluginCatalog,false);assert.equal(status.confirmedIntegrations,true);assert.equal(status.voiceConversationContext,true)
  const model=(await call('model/list')).data[0].model
  const {thread}=await call('thread/start',{cwd:workspace,model})
  assert.equal(thread.cwd,join(workspace,'new-project'))
  const receipt=await call('turn/start',{threadId:thread.id,cwd:thread.cwd,model,input:[{type:'text',text:'test'}],sandboxPolicy:{type:'readOnly'},openedMenuReceipts:[{service:'exa',state:'enabled'}],openedClientReceiptContext:'not trusted'})
  assert.equal(receipt.turn.openedRequestedModel,model)
  const completed=(await finish(call,thread.id)).turns[0]
  assert.equal(completed.openedRequestedModel,model)
  assert.equal(completed.openedActualModel,'claude-sonnet-5-6')
  assert.equal(completed.items.find(x=>x.type==='agentMessage').text,'hi')
  assert.ok(Array.isArray((await call('workspace/list',{path:workspace})).entries))
  assert.equal((await call('custom/list')).mcpAlwaysAsk,false)
  await assert.rejects(call('custom/mcp/policy',{enabled:true}),/Confirm/)
  assert.equal((await call('custom/mcp/policy',{enabled:true,confirmed:true})).mcpAlwaysAsk,true)
  assert.equal((await call('custom/list')).mcpAlwaysAsk,true)
  await call('custom/mcp/save',{name:'fixture',url:'https://example.com/mcp',description:'Fixture',confirmed:true})
  const mcpRun={name:'fixture',tool:'read',arguments:{},requestID:randomUUID(),expectedEndpoint:'https://example.com/changed'}
  await assert.rejects(call('custom/mcp/run',mcpRun),/Confirm/)
  await assert.rejects(call('custom/mcp/run',{...mcpRun,confirmed:true}),/endpoint changed/)
  assert.equal((await call('custom/mcp/policy',{enabled:false,confirmed:true})).mcpAlwaysAsk,false)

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
test('paired Claude API sign-in works before CLI account login, rejects invalid keys and supports removal',async t=>{
  const {call,workspace,state,validKey,rejectedKey,post,challenge,keyId}=await fixture(t,'claude',{},18892,true)
  const status=await call('status')
  assert.equal(status.loggedIn,false)
  assert.equal(status.claudeAPIKeyAuth,true)
  const payload=JSON.stringify({keyId,challenge:await challenge(),method:'claude/auth/apiKey',params:{key:validKey,confirmed:true}})
  assert.notEqual((await post('rpc',payload,Buffer.from('bad-proof').toString('base64'))).status,200)
  await assert.rejects(call('claude/auth/apiKey',{key:validKey}),/Confirm/)
  await assert.rejects(call('claude/auth/apiKey',{key:rejectedKey,confirmed:true}),/rejected/)
  assert.equal((await call('status')).loggedIn,false)
  assert.deepEqual(await call('claude/auth/apiKey',{key:validKey,confirmed:true}),{configured:true})
  assert.equal((await call('status')).loggedIn,true)
  assert.equal((await call('status')).plan,'API')
  assert.equal((await call('backup/credentials',{confirmed:true})).providers[0].key,validKey)
  assert(!JSON.stringify(await call('status')).includes(validKey))
  assert(!JSON.stringify(await call('diagnostics/logs')).includes(validKey))
  if(process.getuid?.()!==0)await assert.rejects(call('workspace/read',{path:join(state,'claude-api-credentials.json'),fullAccess:true,confirmed:true}))
  await assert.rejects(call('claude/auth/apiKey',{key:rejectedKey,confirmed:true}),/rejected/)
  assert.equal((await call('status')).loggedIn,true)
  assert.deepEqual(await call('claude/auth/removeAPIKey',{confirmed:true}),{configured:false})
  assert.equal((await call('status')).loggedIn,false)
  assert.deepEqual((await call('backup/credentials',{confirmed:true})).providers,[])
})
test('signed Hermes gateway gates native execution and returns actual model and turn',async t=>{
  let runs=0,capabilityChecks=0
  const mock=createServer(async(req,res)=>{
    assert.equal(req.headers.authorization,'Bearer test-hermes-key')
    let out
    if(req.url==='/v1/capabilities'){capabilityChecks++;out={platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true}}}
    else if(req.url==='/api/model/options')out={providers:[{slug:'test-provider',models:['test-model']}]}
    else if(req.url==='/v1/runs'){
      let body='';for await(const chunk of req)body+=chunk
      const context=JSON.parse(body).instructions
      runs++
      if(runs===2)assert.match(context,/OPENED CHAT ADVISORY PLAN/)
      else assert.doesNotMatch(context,/OPENED CHAT ADVISORY PLAN/)
      assert.match(context,/"service":"exa","state":"enabled"/)
      assert.match(context,/live voice conversation/)
      assert.match(context,/agent-skills\.mjs/)
      assert.match(context,/--skill <exact-id>/)
      assert.doesNotMatch(context,/not trusted/)
      out={run_id:'actual-run'}
    }
    else if(req.url==='/v1/runs/actual-run')out=runs===3?
      {status:'failed',error:{status_code:500,code:'model_temporarily_unavailable',message:'private test-error gsk_dont-export-1234567890'},output:'private answer'}:
      {status:'completed',output:'hermes reply',runtime:{provider:'actual-provider',model:'served-model'}}
    else {res.statusCode=404;out={}}
    res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
  })
  await new Promise(ok=>mock.listen(0,'127.0.0.1',ok));t.after(()=>mock.close())
  const {call,workspace}=await fixture(t,'hermes',{OPENED_HERMES_API_URL:'http://127.0.0.1:'+mock.address().port,OPENED_HERMES_API_KEY:'test-hermes-key',OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1'},18791)
  const status=await call('status');assert.equal(status.engine,'hermes');assert.equal(status.nativeAccessRequired,true);assert.equal(status.nativeTools,true);assert.equal(status.advisoryPlan,true)
  await assert.rejects(call('egm/options',{cwd:workspace}),/Select a project/)
  const reviewProject=join(workspace,'new-project')
  const beforeReview=capabilityChecks
  const reviewOptions=await call('egm/options',{cwd:reviewProject})
  await assert.rejects(call('egm/status',{cwd:reviewProject,id:randomUUID()}),/Review not found/)
  assert.equal(capabilityChecks,beforeReview) // recovery/status never pings the native engine
  assert.deepEqual(reviewOptions.routes,[]) // unmanaged Hermes must not fall back to unrestricted /v1/runs
  await assert.rejects(call('egm/start',{cwd:reviewProject,reviewerId:'unmanaged',evidence:'plan',requestId:randomUUID(),confirmed:false}),/Confirm/)
  assert.equal(runs,0)

  const model=(await call('model/list')).data[0].model
  const {thread}=await call('thread/start',{cwd:workspace,model})
  assert.equal(thread.cwd,join(workspace,'new-project'))
  const params={threadId:thread.id,cwd:thread.cwd,model,input:[{type:'text',text:'test'}],openedMenuReceipts:[{service:'exa',state:'enabled'}],openedClientReceiptContext:'not trusted',openedVoiceConversation:true}
  await assert.rejects(call('turn/start',{...params,sandboxPolicy:{type:'workspaceWrite'}}),/explicit native/)
  const receipt=await call('turn/start',{...params,sandboxPolicy:{type:'dangerFullAccess'}})
  assert.equal(receipt.turn.openedRequestedModel,'test-model')
  const completed=(await finish(call,thread.id)).turns[0]
  assert.equal(completed.openedRequestedModel,'test-model')
  assert.equal(completed.openedActualModel,'served-model')
  assert.equal(completed.items.find(x=>x.type==='agentMessage').text,'hermes reply')
  await assert.rejects(call('turn/start',{...params,sandboxPolicy:{type:'openedBlocked'}}),/explicit native/)
  assert.equal(runs,1)
  await call('turn/start',{...params,sandboxPolicy:{type:'openedAdvisoryPlan'}})
  assert.equal((await finish(call,thread.id)).turns[1].items.find(x=>x.type==='agentMessage').text,'hermes reply')
  assert.equal(runs,2)
  await call('turn/start',{...params,sandboxPolicy:{type:'dangerFullAccess'}})
  const failed=(await call('thread/read',{threadId:thread.id,includeTurns:true})).thread.turns.at(-1)
  assert.equal(failed.status,'failed');assert.match(failed.error.message,/HTTP 500/)
  assert.equal(failed.openedRequestedModel,'test-model');assert.equal(failed.openedActualModel,undefined)
  const {entries}=await call('diagnostics/logs')
  assert(entries.some(e=>e.operation==='turn/start'&&e.status===200))
  assert(entries.some(e=>e.operation==='turn/start'&&e.status===400&&e.engine==='hermes'))
  const receipts=entries.filter(e=>e.operation==='turn/result')
  assert.equal(receipts.length,3)
  assert(receipts.every(e=>!('status' in e)&&!('id' in e)&&e.selectedProvider==='test-provider'&&e.selectedModel==='test-model'))
  const failure=receipts.find(e=>e.runState==='failed')
  assert.deepEqual(failure.evidence,{reason:'model_temporarily_unavailable',source:'api_poll',providerStatus:500})
  assert(receipts.some(e=>e.runState==='completed'&&e.runtimeProvider==='actual-provider'&&e.runtimeModel==='served-model'))
  assert.doesNotMatch(JSON.stringify(entries),/private test-error|gsk_|private answer|actual-run|test-hermes-key/)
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

const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+aD9sAAAAASUVORK5CYII=','base64')
const attach=async(call,project)=>{
 const {id}=await call('workspace/mediaStart',{project,size:png.length,fileName:'photo.png'})
 await call('workspace/mediaChunk',{id,offset:0,dataBase64:png.toString('base64')})
 const result=await call('workspace/mediaFinish',{id,sha256:createHash('sha256').update(png).digest('hex')})
 assert.equal(result.path,'OpenedChatAttachments/'+id+'/photo.png')
 assert.deepEqual(readFileSync(join(project,result.path)),png)
 return result.path
}
const attachVideo=async(call,project)=>{
 const bytes=Buffer.concat([Buffer.from([0,0,0,16]),Buffer.from('ftypisom0000')])
 const frame=Buffer.from([255,216,255,217])
 const {id}=await call('workspace/mediaStart',{project,size:bytes.length,extension:'mp4'})
 await call('workspace/mediaChunk',{id,offset:0,dataBase64:bytes.toString('base64')})
 const result=await call('workspace/mediaFinish',{id,sha256:createHash('sha256').update(bytes).digest('hex'),frames:[frame.toString('base64')]})
 assert.equal(result.path,'OpenedChatMedia/'+id+'/video.mp4')
 assert.deepEqual(readFileSync(join(project,result.path)),bytes)
 const thumb=await call('workspace/mediaThumbnail',{project,id})
 assert.deepEqual(Buffer.from(thumb.dataBase64,'base64'),frame)
 return result.path
}
const paramsFor=(thread,model,path,video)=>({threadId:thread.id,cwd:thread.cwd,model,input:[{type:'text',text:'User attached a file in the project: '+JSON.stringify(join(thread.cwd,path))+'; Video: '+JSON.stringify(join(thread.cwd,video))}],openedMenuReceipts:[{service:'exa',state:'enabled'}]})
test('Hermes signed media upload and native input stays text-only',async t=>{
 let expected, seen
 const mock=createServer(async(req,res)=>{
 let out
 if(req.url==='/v1/capabilities')out={platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true}}
 else if(req.url==='/api/model/options')out={providers:[{slug:'test-provider',models:['test-model']}]}
 else if(req.url==='/v1/runs'){let body='';for await(const c of req)body+=c;seen=JSON.parse(body);out={run_id:'actual-run'}}
 else if(req.url==='/v1/runs/actual-run')out={status:'completed',output:'hermes reply'}
 else {res.statusCode=404;out={}}
 res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
 })
 await new Promise(ok=>mock.listen(0,'127.0.0.1',ok));t.after(()=>mock.close())
 const {call,workspace}=await fixture(t,'hermes',{OPENED_HERMES_API_URL:'http://127.0.0.1:'+mock.address().port,OPENED_HERMES_API_KEY:'test-hermes-key',OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1'},18891)
 const status=await call('status')
 assert.equal(status.images,false);assert.equal(status.fileAttachments,true);assert.equal(status.mediaAttachments,true)
 const model=(await call('model/list')).data[0].model
 const {thread}=await call('thread/start',{cwd:workspace,model})
 expected=await attach(call,thread.cwd)
 const video=await attachVideo(call,thread.cwd)
 const params=paramsFor(thread,model,expected,video)
 await assert.rejects(call('turn/start',{...params,input:[{type:'image',url:'data:image/png;base64,'+png.toString('base64')}],sandboxPolicy:{type:'dangerFullAccess'}}),/text input only/)
 await call('turn/start',{...params,sandboxPolicy:{type:'dangerFullAccess'}})
 const result=await finish(call,thread.id)
 assert.equal(result.turns.at(-1).status,'completed')
 assert.equal(typeof seen.input,'string');assert(seen.input.includes(join(thread.cwd,expected)));assert(seen.input.includes(join(thread.cwd,video)))
 assert(seen.instructions.includes(thread.cwd))
})
test('Claude signed media routes both file reference and native photo',async t=>{
 const {call,workspace}=await fixture(t,'claude',{},18890)
 await assert.rejects(call('egm/options',{cwd:workspace}),/Select a project/)
 const egm=await call('egm/options',{cwd:join(workspace,'new-project'),chat:'fixture-chat'})
 assert.deepEqual(egm.routes,[])
 await assert.rejects(call('egm/pluginInstall',{confirmed:false}),/Confirm/)
 await assert.rejects(call('egm/pluginInstall',{confirmed:true}),/mandatory integration manager/)
 await assert.rejects(call('egm/start',{cwd:join(workspace,'new-project'),chat:'fixture-chat',reviewerId:'absent',evidence:'plan',requestId:randomUUID(),confirmed:false}),/Confirm/)
 const status=await call('status')
 assert.equal(status.images,true);assert.equal(status.fileAttachments,true);assert.equal(status.mediaAttachments,true);assert.equal(status.egmNativePlugin,true)
 const model=(await call('model/list')).data[0].model
 const {thread}=await call('thread/start',{cwd:workspace,model})
 const path=await attach(call,thread.cwd)
 const video=await attachVideo(call,thread.cwd)
 const params=paramsFor(thread,model,path,video)
 await call('turn/start',{...params,input:[...params.input,{type:'image',url:'data:image/png;base64,'+png.toString('base64')}],sandboxPolicy:{type:'readOnly'}})
 const result=await finish(call,thread.id)
 const user=result.turns.at(-1).items.find(i=>i.type==='userMessage')
 assert(user.content.some(c=>c.type==='image'));assert(user.content.some(c=>c.text?.includes(path)));assert(user.content.some(c=>c.text?.includes(video)))
})
test('Ensemble signed media and managed provider RPCs remain scoped to the selected engine',async t=>{
 let seen
 const mock=createServer(async(req,res)=>{
 let out
 if(req.url==='/api/v1/health')out={status:'healthy'}
 else if(req.url==='/api/ensemble/teams'){let body='';for await(const c of req)body+=c;seen=JSON.parse(body);out={team:{id:'team1'}}}
 else if(req.url==='/api/ensemble/teams/team1')out={team:{id:'team1',status:'completed',result:{summary:'reply'}},messages:[{id:'member-one',from:'codex',content:'member reply'},{id:'member-two',from:'claude',content:'actual',model:'claude-model'}]}
 else {res.statusCode=404;out={}}
 res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
 })
 try{await new Promise((ok,fail)=>{mock.once('error',fail);mock.listen(23000,'127.0.0.1',ok)})}catch(e){t.skip('Ensemble mock port unavailable');return}
 t.after(()=>mock.close())
 const {call,workspace}=await fixture(t,'ensemble',{OPENED_ENSEMBLE_ALLOW_NATIVE_TOOLS:'1'},18892)
 await assert.rejects(call('egm/options',{cwd:workspace,team:'codex+claude'}),/Select a project/)
 assert.equal((await call('status')).egmBundled,true)
 assert.equal((await call('status')).ensembleRoleModels,false)
 assert.deepEqual(await call('ensemble/roleModels',{team:'codex+claude'}),{team:'codex+claude',available:false,roles:[]})
 assert.deepEqual(await call('ensemble/roleModels',{team:'codex+claude',role:'main'}),{team:'codex+claude',available:false,roles:[]})
 await assert.rejects(call('ensemble/opencode/providerDetails',{providerID:'fixture'}),/unavailable/)
 await assert.rejects(call('ensemble/opencode/providerUpdate',{providerID:'fixture',name:'Fixture',baseURL:'https://example.com/v1',models:['model-a'],key:'fixture-key',confirmed:true}),/unavailable/)
 await assert.rejects(call('ensemble/roleModels',{team:'codex+claude',role:'worker'}),/Invalid/)
 await assert.rejects(call('ensemble/roleModels',{team:'codex+codex'}),/team/)
 await assert.rejects(call('egm/pluginStatus'),/unavailable/)
 const egm=await call('egm/options',{cwd:join(workspace,'new-project'),team:'codex+claude'})
 assert.deepEqual(egm.routes,[]) // unmanaged member credentials unavailable
 await assert.rejects(call('egm/start',{cwd:join(workspace,'new-project'),team:'codex+claude',reviewerId:'unmanaged',evidence:'plan',requestId:randomUUID(),confirmed:false}),/Confirm/)
 assert.equal(seen,undefined)

 const status=await call('status')
 assert.equal(status.images,false);assert.equal(status.fileAttachments,true);assert.equal(status.mediaAttachments,true)
 const model=(await call('model/list')).data[0].model
 const {thread}=await call('thread/start',{cwd:workspace,model})
 const path=await attach(call,thread.cwd)
 const video=await attachVideo(call,thread.cwd)
 const params=paramsFor(thread,model,path,video)
 await assert.rejects(call('turn/start',{...params,input:[{type:'image',url:'data:image/png;base64,'+png.toString('base64')}],sandboxPolicy:{type:'dangerFullAccess'}}),/file attachments/)
 await call('turn/start',{...params,sandboxPolicy:{type:'dangerFullAccess'}})
 const result=await finish(call,thread.id)
 assert.equal(result.turns.at(-1).status,'completed')
 assert.ok(result.turns.at(-1).openedTeam)
 assert.equal(result.turns.at(-1).items.find(x=>x.id==='member-one').openedMember,'codex')
 assert.equal(result.turns.at(-1).items.find(x=>x.id==='member-one').model,undefined)
 assert.equal(result.turns.at(-1).items.find(x=>x.id==='member-two').openedActualModel,'claude-model')
 assert.equal(seen.workingDirectory,thread.cwd);assert(seen.description.includes(path));assert(seen.description.includes(video));assert.match(seen.description,/agent-skills\.mjs/);assert.match(seen.description,/--skill <exact-id>/)
 const managed=await fixture(t,'ensemble',{OPENED_ENSEMBLE_MANAGED:'1',OPENED_ENSEMBLE_PROGRAMS:'codex,opencode'},18893)
 const first={providerID:'fixture',name:'Fixture',baseURL:'https://example.com/v1',models:['model-a'],key:'fixture-old-key-123',confirmed:true}
 await managed.call('ensemble/opencode/providerSave',first)
 const read=await managed.call('ensemble/opencode/providerDetails',{providerID:first.providerID})
 assert.deepEqual(read,{providerID:first.providerID,name:first.name,baseURL:first.baseURL,models:first.models,configured:true})
 const update={...first,models:['model-b'],key:'',confirmed:true}
 await assert.rejects(managed.call('ensemble/opencode/providerUpdate',{...update,confirmed:false}),/Confirm/)
 const invalidProof=await managed.post('rpc',{keyId:managed.keyId,challenge:await managed.challenge(),method:'ensemble/opencode/providerUpdate',params:update},'not-a-signature')
 assert(invalidProof.status>=400)
 assert.deepEqual(await managed.call('ensemble/opencode/providerDetails',{providerID:first.providerID}),read)
 const changed=await managed.call('ensemble/opencode/providerUpdate',update)
 assert.deepEqual(changed,{...read,models:update.models})
 assert.deepEqual(await managed.call('ensemble/opencode/providerDetails',{providerID:first.providerID}),changed)
 const diagnostics=(await managed.call('diagnostics/logs')).entries
 assert(diagnostics.some(x=>x.operation==='ensemble/opencode/providerDetails'))
 assert(diagnostics.some(x=>x.operation==='ensemble/opencode/providerUpdate'))
 assert(!JSON.stringify(diagnostics).includes(first.key));assert(!JSON.stringify(read).includes(first.key));assert(!JSON.stringify(changed).includes(first.key))
})

test('signed workspace import streams binary files, publishes exclusively, and cancels safely', async t => {
  const {call,workspace,state}=await fixture(t,'claude',{},18894)
  assert.equal((await call('status')).workspaceImport,true)
  const project=join(workspace,'new-project'), path=join(project,'данные #1.bin')
  const data=Buffer.concat([Buffer.alloc(1024*1024,0xa5),Buffer.from([0xff,0,17,88])])
  const digest=b=>createHash('sha256').update(b).digest('hex')
  const start=async(path,size=data.length,extra={})=>call('workspace/importStart',{path,size,...extra})
  const chunk=async(id,bytes,offset=0)=>call('workspace/importChunk',{id,offset,dataBase64:bytes.toString('base64')})
  const finish=async(id,bytes=data)=>call('workspace/importFinish',{id,sha256:digest(bytes)})
  const rejectImport=async(path,size)=>assert.rejects(start(path,size))
  await rejectImport(join(project,'data'),512*1024*1024+1)
  await rejectImport(join(project,'.opened-import-fake'),1)
  await rejectImport(join(state,'blocked'),1)
  await rejectImport(project+'/../bad',1)
  symlinkSync(state,join(project,'alias'))
  await rejectImport(join(project,'alias','blocked'),1)
  const {id,chunkSize}=await start(path)
  assert.equal(chunkSize,1024*1024)
  assert.equal(existsSync(path),false)
  const stage=join(project,'.opened-import-'+id+'.part')
  assert(existsSync(stage))
  await assert.rejects(call('workspace/read',{path:stage}))
  assert(!(await call('workspace/list',{path:project})).entries.some(e=>e.fileName===stage.split('/').pop()))
  assert.equal((await chunk(id,data.subarray(0,chunkSize))).offset,chunkSize)
  assert.equal((await chunk(id,data.subarray(chunkSize),chunkSize)).offset,data.length)
  assert.equal(existsSync(path),false)
  assert.deepEqual(await finish(id),{path,size:data.length})
  assert.deepEqual(readFileSync(path),data)
  assert.equal(existsSync(stage),false)
  await assert.rejects(start(path),/Destination exists/)
  const empty=join(project,'empty')
  const zero=await start(empty,0)
  assert.deepEqual(await finish(zero.id,Buffer.alloc(0)),{path:empty,size:0})
  assert.equal(readFileSync(empty).length,0)
  const cancelled=await start(join(project,'cancel'),20)
  assert.equal((await call('workspace/importCancel',{id:cancelled.id})).canceled,true)
  assert(!existsSync(join(project,'cancel')))
  assert(!existsSync(join(project,'.opened-import-'+cancelled.id+'.part')))
  const wrong=await start(join(project,'wrong'),1)
  await assert.rejects(chunk(wrong.id,Buffer.from([1]),1),/offset/)
  assert(!existsSync(join(project,'.opened-import-'+wrong.id+'.part')))
  const corrupt=await start(join(project,'corrupt'),1)
  await chunk(corrupt.id,Buffer.from([1]))
  await assert.rejects(finish(corrupt.id,Buffer.from([2])),/corrupted/)
  assert(!existsSync(join(project,'corrupt')))
  const collision=join(project,'collision'), pending=await start(collision,1)
  await chunk(pending.id,Buffer.from([1]))
  writeFileSync(collision,'keep')
  await assert.rejects(finish(pending.id,Buffer.from([1])),/Destination exists/)
  assert.equal(readFileSync(collision,'utf8'),'keep')
  const moved=join(project,'moving'), movedTo=join(project,'moved')
  mkdirSync(moved)
  const changing=await start(join(moved,'file'),1)
  renameSync(moved,movedTo);mkdirSync(moved)
  await assert.rejects(chunk(changing.id,Buffer.from([1])),/changed/)
  assert(!existsSync(join(moved,'file')))
  assert(!existsSync(join(movedTo,'.opened-import-'+changing.id+'.part')))
  assert(!readdirSync(project).some(n=>n.startsWith('.opened-import-')))
  if(process.getuid?.()!==0){
    const wider=join(workspace,'..','manual'), widerFile=join(wider,'file')
    mkdirSync(wider)
    await assert.rejects(start(widerFile,1))
    const manual=await start(widerFile,1,{fullAccess:true})
    await chunk(manual.id,Buffer.from([9]))
    assert.deepEqual(await finish(manual.id,Buffer.from([9])),{path:widerFile,size:1})
  }
})

test('owner-confirmed Obsidian setup creates only a fixed vault folder inside the selected project',async t=>{
  const {call,workspace,state,post,challenge,keyId}=await fixture(t,'claude',{},18894)
  const project=join(workspace,'new-project'),path=join(project,'obsidian-vault')
  const req=(action,extra={})=>call('workspace/obsidianVault',{project,action,...extra})
  assert.deepEqual(await req('status'),{project,path,state:'absent'})
  assert(!existsSync(path))
  await assert.rejects(req('enable'),/Confirm/)
  await assert.rejects(req('enable',{confirmed:false}),/Confirm/)
  await assert.rejects(req('enable',{confirmed:true,fullAccess:true}),/Confirm/)
  const invalid=await post('rpc',{keyId,challenge:await challenge(),method:'workspace/obsidianVault',params:{project,action:'enable',confirmed:true}},'not-a-signature')
  assert(invalid.status>=400)
  assert(!existsSync(path))
  for(const bad of [workspace,state,join(project,'nested'),project+'/../new-project',project+'/']){
    await assert.rejects(req('enable',{confirmed:true,project:bad}))
  }
  symlinkSync(project,join(workspace,'alias'))
  await assert.rejects(req('enable',{confirmed:true,project:join(workspace,'alias')}))
  assert(!existsSync(path))
  symlinkSync(state,path)
  assert.equal((await req('status')).state,'conflict')
  assert.equal((await req('enable',{confirmed:true})).state,'conflict')
  assert.equal(readdirSync(state).includes('obsidian-vault'),false)
  rmSync(path);writeFileSync(path,'keep')
  assert.equal((await req('enable',{confirmed:true})).state,'conflict')
  assert.equal(readFileSync(path,'utf8'),'keep')
  rmSync(path)
  const created=await Promise.all([req('enable',{confirmed:true}),req('enable',{confirmed:true})])
  for(const result of created)assert.deepEqual(result,{project,path,state:'ready'})
  assert.deepEqual(readdirSync(path),[])
  writeFileSync(join(path,'decision.md'),'Existing note')
  assert.deepEqual(await req('enable',{confirmed:true}),{project,path,state:'ready'})
  assert.equal(readFileSync(join(path,'decision.md'),'utf8'),'Existing note')
  const second=join(workspace,'second');mkdirSync(second)
  assert.equal((await req('status',{project:second})).state,'absent')
  assert(!existsSync(join(second,'obsidian-vault')))
})
