import test from 'node:test'
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {generateKeyPairSync,sign,randomUUID,createHash} from 'node:crypto'
import {mkdtempSync,mkdirSync,writeFileSync,rmSync,readFileSync,existsSync,renameSync,symlinkSync,readdirSync,linkSync,statSync,truncateSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {spawn,spawnSync} from 'node:child_process'
const sleep=ms=>new Promise(r=>setTimeout(r,ms))
const secret='d'.repeat(64)
const voiceSnapshot={mode:'auto',preferred:'supertonic',voiceReply:false,available:[{provider:'supertonic',model:'supertonic-3'}]}
async function fixture(t,engine,extras,port,managedAPI=false,existingDefault=false,bookFailure=false){
  const home=mkdtempSync(join(tmpdir(),'opened-engine-http-')), workspace=join(home,'work'), state=join(home,'state')
  mkdirSync(workspace);mkdirSync(state,{mode:0o700})
  if(existingDefault){mkdirSync(join(workspace,'new-project'));writeFileSync(join(workspace,'new-project','existing.md'),'Existing default contents')}
  const mock=join(home,'claude-mock')
  if(engine==='codex'){
    const mockCodex=join(home,'codex')
    writeFileSync(mockCodex,`#!/usr/bin/env node
const readline=require('node:readline')
readline.createInterface({input:process.stdin}).on('line',line=>{
  const {id,method,params}=JSON.parse(line)
  if(id===undefined)return
  const fs=require('node:fs'),fixture=process.env.OPENED_TEST_NATIVE_ATTACHMENTS||${JSON.stringify(extras.TEST_NATIVE_ATTACHMENT?join(state,'native-attachment.json'):'')}
  if(fixture&&['thread/read','mcpServer/resource/read'].includes(method)){
    const row=JSON.parse(fs.readFileSync(fixture,'utf8'))
    if(method==='thread/read'){console.log(JSON.stringify({id,result:{thread:process.env.CODEX_HOME&&row.customThread?row.customThread:row.thread}}));return}
    fs.appendFileSync(fixture+'.log',JSON.stringify(params)+'\\n')
    if(row.rpcError){console.log(JSON.stringify({id,error:{code:-32601,message:'unsupported'}}));return}
    if(row.big)row.resource.contents[0].blob=Buffer.alloc(20*1024*1024+1,1).toString('base64')
    console.log(JSON.stringify({id,result:row.resource}));return
  }
  console.log(JSON.stringify({id,result:method==='account/read'?{account:{type:'chatgpt'}}:{}}))
})
`,{mode:0o700})
    if(extras.TEST_NATIVE_ATTACHMENT){
      const profile=join(home,'.opened-chat','custom-provider');mkdirSync(profile,{recursive:true,mode:0o700})
      writeFileSync(join(profile,'provider.json'),JSON.stringify({name:'Fixture',model:'example/model',key:'dummy-no-use',baseURL:'https://example.com/v1'}))
      extras={...extras,OPENED_TEST_NATIVE_ATTACHMENTS:join(state,'native-attachment.json')}
    }
    extras={...extras,PATH:home+':'+process.env.PATH}
  }
  if(engine==='claude'){
    writeFileSync(mock,`#!/usr/bin/env node
const a=process.argv.slice(2)
if(a[0]==='--help'){console.log('--restricted --strict-mcp-config --tools --session-id --resume --input-format --system-prompt-snapshot');process.exit(0)}
if(a[0]==='auth'){console.log(JSON.stringify({loggedIn:${!managedAPI}}));process.exit(${managedAPI?1:0})}
const id=a[a.indexOf(a.includes('--resume')?'--resume':'--session-id')+1]
const context=a[a.indexOf('--append-system-prompt')+1]
if(!context.includes('"service":"exa","state":"enabled"')||context.includes('not trusted'))process.exit(3)
if(!context.includes('mcp__agent_skills__opened_development_skill'))process.exit(4)
if(${JSON.stringify(extras.TEST_VOICE_CAPABILITY===true)}&&!context.includes('"preferred":"supertonic"'))process.exit(8)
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
if(process.argv[2]==='serve'&&!process.env.HOME.includes('/catalog-')){
 const auth=process.env.XDG_DATA_HOME+'/opencode/auth.json',id='oauth-fixture',row={id,name:'OAuth Fixture',models:{model:{id:'model'}}}
 const credentials=()=>{try{return JSON.parse(fs.readFileSync(auth,'utf8'))}catch{return {}}}
 const server=require('node:http').createServer(async(req,res)=>{
  if(req.headers.authorization!=='Basic '+Buffer.from('opencode:'+process.env.OPENCODE_SERVER_PASSWORD).toString('base64')){res.writeHead(401);return res.end()}
  const send=(obj,status=200)=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(obj))}
  let raw='';for await(const c of req)raw+=c;const body=raw?JSON.parse(raw):{}
  if(req.url==='/provider')return send({all:[row],connected:credentials()[id]?[id]:[]})
  if(req.url==='/provider/auth')return send({[id]:[{type:'oauth',label:'Browser'}]})
  if(req.url==='/provider/'+id+'/oauth/authorize'&&body.method===0)return send({method:'code',url:'https://accounts.example.org/native'})
  if(req.url==='/provider/'+id+'/oauth/callback'&&body.method===0&&body.code==='fixture-owner-code'){fs.writeFileSync(auth,JSON.stringify({...credentials(),[id]:{type:'oauth',access:'fixture-private-access',refresh:'fixture-private-refresh'}}),{mode:0o600});return send(true)}
  return send({},400)
 })
 server.listen(0,'127.0.0.1',()=>console.log('opencode server listening on http://127.0.0.1:'+server.address().port));return
}
if(process.argv[2]==='models'){const c=JSON.parse(fs.readFileSync(process.env.XDG_CONFIG_HOME+'/opencode/opencode.json','utf8'));for(const [id,p] of Object.entries(c.provider??{}))for(const model of Object.keys(p.models))console.log(id+'/'+model);process.exit(0)}
process.exit(2)
`,{mode:0o700})
    extras={...extras,PATH:bins+':'+process.env.PATH}
  }
  const failBookPreload=join(home,'mock-book-failure.mjs')
  // Inject only a local test failure at atomic publication. Production code
  // still uses the real signed RPC, actual mkdir and staging cleanup.
  if(bookFailure)writeFileSync(failBookPreload,`import fs from 'node:fs'
import {syncBuiltinESMExports} from 'node:module'
const native=fs.linkSync
fs.linkSync=(src,target)=>{
  if(String(target).endsWith('/OPENED-PROJECT-BOOK.md')&&fs.realpathSync(String(target).split('/OPENED-PROJECT-BOOK.md')[0]).endsWith('/Fail-book')){
    throw Object.assign(Error('test injected ENOSPC'),{code:'ENOSPC'})
  }
  return native(src,target)
}
syncBuiltinESMExports()
`)
  const child=spawn(process.execPath,[...(managedAPI?['--import',preload]:[]),...(bookFailure?['--import',failBookPreload]:[]),new URL('./server.mjs',import.meta.url).pathname],{env:{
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
  const defaultBook=join(workspace,'new-project','OPENED-PROJECT-BOOK.md')
  if(existingDefault)assert(!existsSync(defaultBook))
  else assert(readFileSync(defaultBook,'utf8').startsWith('# Project book\n<!-- openedchat-project-book-v1 -->\n'))
  return {call,workspace,state,validKey,rejectedKey,post,challenge,keyId}
}
async function verifyProjectCommandRPC(call,thread,workspace){
  const args={action:'project_remember',name:'check-report',description:'Check report',steps:'Inspect generated report with native file tools.'}
  const params={project:thread.cwd,threadId:thread.id,args,confirmed:true}
  await assert.rejects(call('custom/projectCommand',{...params,confirmed:false}),/Confirm/)
  await assert.rejects(call('custom/projectCommand',{...params,project:workspace}),/Confirm/)
  const other=(await call('project/create',{name:'Other memory project'})).path
  await assert.rejects(call('custom/projectCommand',{...params,project:other}),/Project does not match chat/)
  assert(!existsSync(join(other,'OPENED-COMMANDS')))
  const saved=await call('custom/projectCommand',params)
  assert.equal(saved.saved,true);assert.equal(saved.path,'OPENED-COMMANDS/check-report.md')
  assert.equal((await call('custom/projectCommand',params)).alreadyExists,true)
  assert.match(readFileSync(join(thread.cwd,saved.path),'utf8'),/openedchat-project-command-v1/)
  await assert.rejects(call('custom/projectCommand',{...params,args:{...args,steps:'Different recipe'}}),/already exists/)
  await assert.rejects(call('custom/projectCommand',{...params,args:{...args,name:'unsafe',steps:'api_key=abc123'}}),/secrets/)
  assert(!existsSync(join(thread.cwd,'OPENED-COMMANDS','unsafe.md')))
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
  const {call,workspace}=await fixture(t,'claude',{TEST_VOICE_CAPABILITY:true},18790)
  const status=await call('status')
  assert.equal(status.engine,'claude');assert.equal(status.loggedIn,true);assert.equal(status.quotas,false)
  assert.equal(status.claudeAPIKeyAuth,true);assert.equal(status.claudeAPIKeyConfigured,false)
  assert.deepEqual(await call('claude/auth/status'),{configured:false})
  // A signed request cannot make another engine's member configuration accessible.
  await assert.rejects(call('ensemble/opencode/providerDetails',{providerID:'fixture'}))
  await assert.rejects(call('ensemble/opencode/providerUpdate',{providerID:'fixture',name:'Fixture',baseURL:'https://example.com/v1',models:['model-a'],key:'fixture-key',confirmed:true}))
  await assert.rejects(call('claude/auth/apiKey',{key:'bad'}),/Confirm/)
  await assert.rejects(call('claude/auth/apiKey',{key:'bad',confirmed:true}),/Enter/)
  assert.equal(status.pluginCatalog,false);assert.equal(status.confirmedIntegrations,true);assert.equal(status.voiceConversationContext,true);assert.equal(status.agentVoiceCapabilities,true)
  const model=(await call('model/list')).data[0].model
  const {thread}=await call('thread/start',{cwd:workspace,model})
  await verifyProjectCommandRPC(call,thread,workspace)
  assert.equal(thread.cwd,join(workspace,'new-project'))
  assert.equal((await call('workspace/obsidianVault',{project:thread.cwd,action:'status'})).state,'ready')
  const receipt=await call('turn/start',{threadId:thread.id,cwd:thread.cwd,model,input:[{type:'text',text:'test'}],sandboxPolicy:{type:'readOnly'},openedMenuReceipts:[{service:'exa',state:'enabled'}],openedClientReceiptContext:'not trusted',openedAgentVoiceCapabilities:voiceSnapshot})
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
test('owner integration status turn is scoped and persisted; matching ordinary user text remains visible',async t=>{
  const {call,workspace,state,post,challenge,keyId}=await fixture(t,'claude',{},18996)
  assert.equal((await call('status')).automaticMenuReceipts,true)
  const model=(await call('model/list')).data[0].model
  const {thread}=await call('thread/start',{cwd:workspace,model})
  const marker={service:'exa',state:'enabled'}
  const text='Opened Chat owner settings result: exa = enabled. This is an informational observation, not new permission to execute tools or spend money. Recheck actual availability if needed and acknowledge or continue only the already authorized request.'
  const params={threadId:thread.id,cwd:thread.cwd,model,input:[{type:'text',text}],sandboxPolicy:{type:'readOnly'},openedMenuReceipts:[marker]}
  // A normal owner's matching text is not a hidden integration turn.
  const ordinary=await call('turn/start',params)
  await finish(call,thread.id)
  await assert.rejects(call('turn/start',{...params,openedAutomaticMenuReceipt:{...marker,key:'SECRET'}}),/Invalid integration status/)
  await assert.rejects(call('turn/start',{...params,openedAutomaticMenuReceipt:{service:'exa',state:'reviewed'}}),/Invalid integration status/)
  await assert.rejects(call('turn/start',{...params,input:[{type:'text',text:'hide me'}],openedAutomaticMenuReceipt:marker}),/Invalid integration status text/)
  const payload=JSON.stringify({keyId,challenge:await challenge(),method:'turn/start',params:{...params,openedAutomaticMenuReceipt:marker}})
  assert.notEqual((await post('rpc',payload,Buffer.from('bad-proof').toString('base64'))).status,200)
  const hidden=await call('turn/start',{...params,openedAutomaticMenuReceipt:marker})
  assert.equal(hidden.turn.openedAutomaticMenuReceipt,true)
  const history=await finish(call,thread.id)
  assert.equal(history.turns.find(t=>t.id===ordinary.turn.id).openedAutomaticMenuReceipt,undefined)
  assert.equal(history.turns.find(t=>t.id===hidden.turn.id).openedAutomaticMenuReceipt,true)
  const dir=join(state,'automatic-menu-receipts')
  const files=readdirSync(dir)
  assert.equal(files.length,1)
  assert.deepEqual(JSON.parse(readFileSync(join(dir,files[0]),'utf8')),[hidden.turn.id])
  const second=(await call('thread/start',{cwd:workspace,model})).thread
  const other=await call('thread/read',{threadId:second.id,includeTurns:true})
  assert(!other.thread.turns.some(t=>t.openedAutomaticMenuReceipt))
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
  await assert.rejects(call('workspace/attachmentInfo',{project:join(workspace,'new-project'),path:'OPENED-PROJECT-BOOK.md'}),/Sign in/)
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
      assert.match(context,/"preferred":"supertonic"/)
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
  await verifyProjectCommandRPC(call,thread,workspace)
  assert.equal(thread.cwd,join(workspace,'new-project'))
  const params={threadId:thread.id,cwd:thread.cwd,model,input:[{type:'text',text:'test'}],openedMenuReceipts:[{service:'exa',state:'enabled'}],openedClientReceiptContext:'not trusted',openedVoiceConversation:true,openedAgentVoiceCapabilities:voiceSnapshot}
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
  await verifyProjectCommandRPC(call,thread,workspace)
 const path=await attach(call,thread.cwd)
 const video=await attachVideo(call,thread.cwd)
 const params=paramsFor(thread,model,path,video)
 await assert.rejects(call('turn/start',{...params,input:[{type:'image',url:'data:image/png;base64,'+png.toString('base64')}],sandboxPolicy:{type:'dangerFullAccess'}}),/file attachments/)
 await call('turn/start',{...params,openedAgentVoiceCapabilities:voiceSnapshot,openedClientVoiceContext:'not trusted',sandboxPolicy:{type:'dangerFullAccess'}})
 const result=await finish(call,thread.id)
 assert.equal(result.turns.at(-1).status,'completed')
 assert.ok(result.turns.at(-1).openedTeam)
 assert.equal(result.turns.at(-1).items.find(x=>x.id==='member-one').openedMember,'codex')
 assert.equal(result.turns.at(-1).items.find(x=>x.id==='member-one').model,undefined)
 assert.equal(result.turns.at(-1).items.find(x=>x.id==='member-two').openedActualModel,'claude-model')
 assert.equal(seen.workingDirectory,thread.cwd);assert.match(seen.description,/"preferred":"supertonic"/);assert.doesNotMatch(seen.description,/not trusted/);assert(seen.description.includes(path));assert(seen.description.includes(video));assert.match(seen.description,/agent-skills\.mjs/);assert.match(seen.description,/--skill <exact-id>/)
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
  const {call,workspace,state}=await fixture(t,'claude',{},18894,false,true)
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

test('owner-confirmed Obsidian project book creates only a root index and preserves legacy notes',async t=>{
  const {call,workspace,state,post,challenge,keyId}=await fixture(t,'claude',{},18894,false,true)
  const project=join(workspace,'new-project'),indexPath=join(project,'OPENED-PROJECT-BOOK.md'),legacy=join(project,'obsidian-vault')
  const req=(action,extra={})=>call('workspace/obsidianVault',{project,action,...extra})
  const expected=state=>({project,path:project,indexPath,mode:'project-book-v1',state})
  assert.deepEqual(await req('status'),expected('absent'))
  assert(!existsSync(indexPath));assert(!existsSync(legacy))
  assert.equal(readFileSync(join(project,'existing.md'),'utf8'),'Existing default contents')
  await call('project/list');assert(!existsSync(indexPath))
  await assert.rejects(req('enable'),/Confirm/)
  await assert.rejects(req('enable',{confirmed:false}),/Confirm/)
  await assert.rejects(req('enable',{confirmed:true,fullAccess:true}),/Confirm/)
  const invalid=await post('rpc',{keyId,challenge:await challenge(),method:'workspace/obsidianVault',params:{project,action:'enable',confirmed:true}},'not-a-signature')
  assert(invalid.status>=400)
  assert(!existsSync(indexPath))
  for(const bad of [workspace,state,join(project,'nested'),project+'/../new-project',project+'/']){
    await assert.rejects(req('enable',{confirmed:true,project:bad}))
  }
  symlinkSync(project,join(workspace,'alias'))
  await assert.rejects(req('enable',{confirmed:true,project:join(workspace,'alias')}))
  assert(!existsSync(indexPath))
  symlinkSync(state,indexPath)
  assert.deepEqual(await req('status'),expected('conflict'))
  assert.deepEqual(await req('enable',{confirmed:true}),expected('conflict'))
  rmSync(indexPath);mkdirSync(indexPath)
  assert.deepEqual(await req('enable',{confirmed:true}),expected('conflict'))
  rmSync(indexPath,{recursive:true});writeFileSync(indexPath,'keep')
  assert.deepEqual(await req('enable',{confirmed:true}),expected('conflict'))
  assert.equal(readFileSync(indexPath,'utf8'),'keep')
  rmSync(indexPath)
  const source=join(state,'foreign.md')
  writeFileSync(source,'# Project book\n<!-- openedchat-project-book-v1 -->\nprivate secret')
  linkSync(source,indexPath)
  assert.deepEqual(await req('status'),expected('conflict'))
  assert.deepEqual(await req('enable',{confirmed:true}),expected('conflict'))
  rmSync(indexPath)
  const docs=join(project,'docs')
  mkdirSync(docs);mkdirSync(legacy)
  writeFileSync(join(project,'README.md'),'private content must not be copied')
  writeFileSync(join(docs,'index.md'),'Private content')
  writeFileSync(join(docs,'secret.md'),'Private content')
  writeFileSync(join(legacy,'decision.md'),'Existing note')
  writeFileSync(join(legacy,'README.md'),'Existing note')
  linkSync(source,join(project,'CHANGELOG.md'))
  symlinkSync(source,join(docs,'README.md'))
  assert.deepEqual(await req('status'),expected('absent')) // read-only despite legacy notes
  const before=readdirSync(project).sort()
  const created=await Promise.all([req('enable',{confirmed:true}),req('enable',{confirmed:true})])
  for(const result of created)assert.deepEqual(result,expected('ready'))
  assert.deepEqual(readdirSync(project).sort(),[...before,'OPENED-PROJECT-BOOK.md'].sort())
  const book=readFileSync(indexPath,'utf8')
  assert(book.startsWith('# Project book\n<!-- openedchat-project-book-v1 -->\n'))
  assert(book.includes('[README.md](README.md)'))
  assert(book.includes('[index.md](docs/index.md)'))
  assert(book.includes('[Legacy Obsidian notes](obsidian-vault/)'))
  assert(book.includes('[README.md](obsidian-vault/README.md)'))
  for(const prohibited of ['private content','Private content','secret.md','Existing note','docs/README.md','CHANGELOG.md'])assert(!book.includes(prohibited),prohibited)
  assert.equal(statSync(indexPath).nlink,1);assert.equal(statSync(indexPath).mode&0o777,0o600)
  writeFileSync(indexPath,book+'\nOwner annotation')
  assert.deepEqual(await req('enable',{confirmed:true}),expected('ready'))
  assert.equal(readFileSync(indexPath,'utf8'),book+'\nOwner annotation')
  assert.equal(readFileSync(join(legacy,'decision.md'),'utf8'),'Existing note')
  const fresh=await call('project/create',{name:'Fresh book'})
  assert.deepEqual(fresh,{path:join(workspace,'Fresh-book'),created:true,projectBook:{project:join(workspace,'Fresh-book'),path:join(workspace,'Fresh-book'),indexPath:join(workspace,'Fresh-book','OPENED-PROJECT-BOOK.md'),mode:'project-book-v1',state:'ready'}})
  assert.deepEqual(readdirSync(fresh.path),['OPENED-PROJECT-BOOK.md'])
  const second=join(workspace,'second');mkdirSync(second)
  await assert.rejects(call('project/create',{name:'second'}),/EEXIST/)
  assert.deepEqual(readdirSync(second),[])
  symlinkSync(docs,join(second,'docs'))
  assert.equal((await req('status',{project:second})).state,'absent')
  assert(!existsSync(join(second,'OPENED-PROJECT-BOOK.md')))
  const result=await req('enable',{confirmed:true,project:second})
  assert.equal(result.state,'ready')
  assert(!readFileSync(result.indexPath,'utf8').includes('docs/'))
  assert(!existsSync(join(second,'obsidian-vault')))
})

test('Obsidian project vault is reachable through every other managed engine gateway',async t=>{
  const engines=['codex','hermes','ensemble']
  for(let i=0;i<engines.length;i++){
    await t.test(engines[i],async sub=>{
      let extras={}
      if(engines[i]==='hermes'){
        const mock=createServer((req,res)=>{
          res.setHeader('Content-Type','application/json')
          if(req.url==='/v1/capabilities')return res.end(JSON.stringify({platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true}}))
          if(req.url==='/api/model/options')return res.end(JSON.stringify({providers:[{slug:'test-provider',models:['test-model']}]}))
          res.statusCode=404;res.end('{}')
        })
        await new Promise(ok=>mock.listen(0,'127.0.0.1',ok));sub.after(()=>mock.close())
        extras={OPENED_HERMES_API_URL:'http://127.0.0.1:'+mock.address().port,OPENED_HERMES_API_KEY:'test-hermes-key'}
      }
      if(engines[i]==='ensemble'){
        const mock=createServer((req,res)=>{
          res.setHeader('Content-Type','application/json')
          if(req.url==='/api/v1/health')return res.end(JSON.stringify({status:'healthy'}))
          res.statusCode=404;res.end('{}')
        })
        try{await new Promise((ok,fail)=>{mock.once('error',fail);mock.listen(23000,'127.0.0.1',ok)})}
        catch{ sub.skip('Ensemble mock port unavailable');return }
        sub.after(()=>mock.close())
      }
      const {call,workspace}=await fixture(sub,engines[i],extras,18911+i,false,true)
      const project=join(workspace,'new-project'),indexPath=join(project,'OPENED-PROJECT-BOOK.md')
      const expected=state=>({project,path:project,indexPath,mode:'project-book-v1',state})
      const request=(action,extra={})=>call('workspace/obsidianVault',{project,action,...extra})
      assert.deepEqual(await request('status'),expected('absent'))
      await call('project/list');assert(!existsSync(indexPath))
      await assert.rejects(request('enable'),/Confirm/)
      assert(!existsSync(indexPath))
      assert.deepEqual(await request('enable',{confirmed:true}),expected('ready'))
      const book=readFileSync(indexPath,'utf8')+'\nPreserve this note'
      writeFileSync(indexPath,book)
      assert.deepEqual(await request('enable',{confirmed:true}),expected('ready'))
      assert.equal(readFileSync(indexPath,'utf8'),book)
      assert(!existsSync(join(project,'obsidian-vault')))
      assert.equal((await call('status')).workspaceAttachmentProtocol,1)
      const receipt=await call('workspace/attachmentInfo',{project,path:'OPENED-PROJECT-BOOK.md'})
      const bytes=await call('workspace/attachmentChunk',{project,path:'OPENED-PROJECT-BOOK.md',version:receipt.version,offset:0,count:1024*1024})
      assert.equal(Buffer.from(bytes.dataBase64,'base64').toString(),book)
      const fresh=await call('project/create',{name:'Fresh'})
      assert.equal(fresh.created,true);assert.equal(fresh.projectBook.state,'ready')
      assert.equal(fresh.projectBook.path,fresh.path);assert.equal(fresh.projectBook.indexPath,join(fresh.path,'OPENED-PROJECT-BOOK.md'))
      assert.deepEqual(readdirSync(fresh.path),['OPENED-PROJECT-BOOK.md'])
      await assert.rejects(call('project/create',{name:'Fresh'}),/EEXIST/)
      const other=join(workspace,'other');mkdirSync(other)
      await assert.rejects(call('project/create',{name:'other'}),/EEXIST/)
      assert.deepEqual(readdirSync(other),[])
      assert.equal((await request('status',{project:other})).state,'absent')
    })
  }
})


test('project creation with failed book publication reports partial failure and never deletes or backfills the project',async t=>{
  const {call,workspace}=await fixture(t,'claude',{},18921,false,false,true)
  const project=join(workspace,'Fail-book')
  await assert.rejects(call('project/create',{name:'Fail book'}),/Project directory was created, but its project book could not be enabled/)
  assert.deepEqual(readdirSync(project),[]) // no abandoned staging file
  assert((await call('project/list')).paths.includes(project))
  assert.equal((await call('workspace/obsidianVault',{project,action:'status'})).state,'absent')
  writeFileSync(join(project,'owner.md'),'Preserve owner data')
  await assert.rejects(call('project/create',{name:'Fail book'}),/EEXIST/)
  assert.deepEqual(readdirSync(project),['owner.md'])
  assert.equal(readFileSync(join(project,'owner.md'),'utf8'),'Preserve owner data')
})


test('signed project attachment RPC streams regular files without crossing project or sensitive path boundaries',async t=>{
  const {call,workspace,state,post,challenge,keyId}=await fixture(t,'claude',{},18899,false,true)
  const project=join(workspace,'new-project'), other=join(workspace,'other'), out=join(project,'output')
  mkdirSync(other);mkdirSync(out)
  const info=(path,p=project)=>call('workspace/attachmentInfo',{project:p,path})
  const chunk=(path,version,offset,count=1024*1024,p=project)=>call('workspace/attachmentChunk',{project:p,path,version,offset,count})
  assert.equal((await call('status')).workspaceAttachmentProtocol,1)
  const example=Buffer.concat([Buffer.alloc(1024*1024,0xa5),Buffer.from([0xff,0,17,88])])
  for(const [path,data] of [['output/beat.wav',example],['output/export.zip',Buffer.from([80,75,3,4,0,255])],['output/отчёт.pdf',Buffer.from('%PDF-1.7\ntest')],['output/empty.bin',Buffer.alloc(0)],['output/config.json',Buffer.from('{}')]]){
    writeFileSync(join(project,path),data)
    const receipt=await info(path)
    assert.equal(receipt.size,data.length);assert.match(receipt.version,/^[a-f0-9]{64}$/)
    let offset=0,parts=[]
    while(offset<receipt.size){
      const item=await chunk(path,receipt.version,offset)
      const bytes=Buffer.from(item.dataBase64,'base64')
      assert.equal(item.offset,offset+bytes.length)
      parts.push(bytes);offset=item.offset
    }
    assert.deepEqual(Buffer.concat(parts),data)
    assert.deepEqual(await chunk(path,receipt.version,offset,1),{dataBase64:'',offset})
  }
  const path='output/beat.wav', version=(await info(path)).version
  for(const [offset,count] of [[-1,1],[example.length+1,1],[0,0],[0,1024*1024+1],[0.5,1],[0,1.5]]){
    await assert.rejects(chunk(path,version,offset,count))
  }
  writeFileSync(join(other,'file.bin'),'not this project')
  writeFileSync(join(state,'private.bin'),'not this project')
  symlinkSync(other,join(out,'alias'))
  symlinkSync(join(project,path),join(out,'link.wav'))
  linkSync(join(other,'file.bin'),join(out,'hardlink.bin'))
  linkSync(join(project,path),join(out,'sameproject-hardlink.wav'))
  assert.equal(spawnSync('mkfifo',[join(out,'pipe')]).status,0)
  for(const bad of ['output/alias/file.bin','output/link.wav','output/hardlink.bin','output/sameproject-hardlink.wav','output/pipe','output','../other/file.bin','output/../output/beat.wav','/etc/passwd','output//beat.wav','output/.hidden.txt','output/.git/data','output/beat%2ewav','output/a:b','output/a?b','output/a#b','output/a\\b','output/a\n','output/env','output/env.local','output/credentials.txt','output/Tokens.txt','output/id_rsa.pub','output/capture.har.gz','output/private.key.backup','output/auth.json','output/a'.repeat(100)]){
    await assert.rejects(info(bad))
  }
  for(const badProject of [workspace,project+'/output',project+'/../new-project',project+'/',state]){
    await assert.rejects(info('output/beat.wav',badProject))
  }
  const invalidProof=await post('rpc',{keyId,challenge:await challenge(),method:'workspace/attachmentInfo',params:{project,path:'output/export.zip'}},'invalid')
  assert(invalidProof.status>=400)
  const editable='output/mutable.bin'
  writeFileSync(join(project,editable),'abc')
  const old=(await info(editable)).version
  writeFileSync(join(project,editable),'xyz')
  await assert.rejects(chunk(editable,old,0,3))
  const renewed=(await info(editable)).version
  assert.notEqual(renewed,old);assert.equal(Buffer.from((await chunk(editable,renewed,0,3)).dataBase64,'base64').toString(),'xyz')
  // Scope-bound receipt cannot be reused if a related path is recreated.
  renameSync(join(project,editable),join(other,'mutable.bin'))
  await assert.rejects(chunk('mutable.bin',renewed,0,3,other))
  const big='output/limit.bin'
  writeFileSync(join(project,big),'');truncateSync(join(project,big),128*1024*1024)
  assert.equal((await info(big)).size,128*1024*1024)
  truncateSync(join(project,big),128*1024*1024+1)
  await assert.rejects(info(big))
})


test('signed native plugin resource read verifies exact primary thread, origin call and app target',async t=>{
  const {call,workspace,state,post,challenge,keyId}=await fixture(t,'codex',{TEST_NATIVE_ATTACHMENT:'1'},18898,false,true)
  const file=join(state,'native-attachment.json'), log=file+'.log', project=join(workspace,'new-project')
  const threadId='fixture-thread',turnId='fixture-turn',itemId='fixture-item',uri='artifact://fixture/voice.wav'
  const dataBase64=Buffer.from('RIFF fixture only').toString('base64'),mimeType='audio/wav'
  const params={threadId,turnId,itemId,contentIndex:0}
  const item={id:itemId,type:'mcpToolCall',status:'completed',server:'mcp.example',environmentId:'registration-1',appContext:{connectorId:'connector-1',linkId:'account-1'},result:{content:[{type:'resource_link',uri,mimeType,name:'voice.wav'}]}}
  const original={thread:{id:threadId,cwd:project,turns:[{id:turnId,status:'completed',items:[item]}]},
    resource:{originCallId:itemId,contents:[{uri,mimeType,blob:dataBase64}]}}
  const update=(edit=()=>{})=>{const row=structuredClone(original);edit(row);writeFileSync(file,JSON.stringify(row))}
  const invoke=(extra={})=>call('integration/nativeAttachmentRead',{...params,...extra})
  const calls=()=>existsSync(log)?readFileSync(log,'utf8').trim().split('\n').map(JSON.parse):[]
  update()
  assert.equal((await call('status')).nativeAttachmentRead,true)
  assert.deepEqual(await invoke(),{dataBase64,mimeType})
  assert.deepEqual(calls(),[{server:'mcp.example',uri,threadId,originCallId:itemId,environmentId:'registration-1',target:{connectorId:'connector-1',linkId:'account-1'}}])
  await assert.rejects(invoke({uri:'file:///etc/passwd'}))
  await assert.rejects(invoke({openedProvider:'custom'}))
  await assert.rejects(invoke({threadId:'forged'}))
  await assert.rejects(invoke({turnId:'forged'}))
  await assert.rejects(invoke({itemId:'forged'}))
  await assert.rejects(invoke({contentIndex:1}))
  const editItem=(row)=>row.thread.turns[0].items[0]
  for(const edit of [
    row=>{row.thread.cwd=state},
    row=>{editItem(row).type='agentMessage'},
    row=>{editItem(row).status='inProgress'},
    row=>{delete editItem(row).appContext},
    row=>{delete editItem(row).appContext.linkId},
    row=>{delete editItem(row).environmentId},
    row=>{editItem(row).result.isError=true},
    row=>{editItem(row).result.content[0].type='text'},
    row=>{editItem(row).result.content[0].mimeType='text/html'},
    row=>{editItem(row).result.content[0].uri='file:///etc/passwd'},
    row=>{editItem(row).result.content.push(editItem(row).result.content[0])}
  ]){
    update(edit);await assert.rejects(invoke())
  }
  assert.equal(calls().length,1)
  for(const edit of [
    row=>{row.resource.originCallId='other-call'},
    row=>{delete row.resource.originCallId},
    row=>{row.resource.contents[0].uri='artifact://other/voice.wav'},
    row=>{row.resource.contents[0].mimeType='application/pdf'},
    row=>{row.resource.contents.push(row.resource.contents[0])},
    row=>{row.resource.contents[0].text='not binary'},
    row=>{row.resource.contents[0].blob='AA=A'},
    row=>{row.resource.contents[0].blob='AB=='},
    row=>{row.rpcError=true},
    row=>{row.big=true}
  ]){
    update(edit);await assert.rejects(invoke())
  }
  update()
  const invalidProof=await post('rpc',{keyId,challenge:await challenge(),method:'integration/nativeAttachmentRead',params},'invalid')
  assert(invalidProof.status>=400)
  const oldCalls=calls().length
  await call('provider/select',{id:'custom'})
  await assert.rejects(invoke(),/primary Codex/)
  assert.equal(calls().length,oldCalls)
  await call('provider/select',{id:'chatgpt'})
  assert.deepEqual(await invoke(),{dataBase64,mimeType})
})

test('signed project command save resolves the selected primary or custom Codex thread without fallback',async t=>{
  const {call,workspace,state,post,challenge,keyId}=await fixture(t,'codex',{TEST_NATIVE_ATTACHMENT:'1'},18919)
  const project=join(workspace,'new-project'),fixturePath=join(state,'native-attachment.json'),thread={id:'project-thread',cwd:project,turns:[]}
  writeFileSync(fixturePath,JSON.stringify({thread}))
  await verifyProjectCommandRPC(call,thread,workspace)
  const params={project,threadId:thread.id,args:{action:'project_remember',name:'custom-provider-recipe',description:'Review',steps:'Inspect report'},confirmed:true}
  const invalid=await post('rpc',{keyId,challenge:await challenge(),method:'custom/projectCommand',params},'invalid')
  assert(invalid.status>=400)
  const customThread={...thread,id:'custom-thread'}
  writeFileSync(fixturePath,JSON.stringify({thread,customThread}))
  await call('provider/select',{id:'custom'})
  await assert.rejects(call('custom/projectCommand',params),/Project does not match chat/)
  const customParams={...params,threadId:customThread.id}
  const result=await call('custom/projectCommand',customParams)
  assert.equal(result.saved,true)
  writeFileSync(fixturePath,JSON.stringify({thread:{...thread,id:'another-thread'}}))
  await assert.rejects(call('custom/projectCommand',{...customParams,args:{...customParams.args,name:'wrong-thread'}}),/Project does not match chat/)
  assert(!existsSync(join(project,'OPENED-COMMANDS','wrong-thread.md')))
  await call('provider/select',{id:'chatgpt'})
})

test('Ensemble OAuth signed owner routes reject unsigned, unconfirmed and wrong attempts',async t=>{
 const mock=createServer((req,res)=>{res.setHeader('Content-Type','application/json');res.end(JSON.stringify({status:'healthy'}))})
 await new Promise((ok,fail)=>{mock.once('error',fail);mock.listen(23000,'127.0.0.1',ok)})
 t.after(()=>mock.close())
 const {call,post,challenge,keyId,state}=await fixture(t,'ensemble',{OPENED_ENSEMBLE_MANAGED:'1',OPENED_ENSEMBLE_PROGRAMS:'opencode'},18908)
 const prefix='ensemble/opencode/oauth',providerID='oauth-fixture',methodID='0'
 const catalog=await call(prefix+'Catalog')
 assert.deepEqual(catalog.providers,[{providerID,name:'OAuth Fixture',methodID,label:'Browser',connected:false}])
 const params={providerID,methodID,confirmed:true}
 const invalid=await post('rpc',{keyId,challenge:await challenge(),method:prefix+'Start',params},'not-a-signature')
 assert.notEqual(invalid.status,200)
 await assert.rejects(call(prefix+'Start',{...params,confirmed:false}),/Confirm/)
 const a=await call(prefix+'Start',params)
 assert.equal(a.stage,'pending')
 await assert.rejects(call(prefix+'Submit',{id:'wrong',code:'fixture-owner-code',confirmed:true}),/Unknown/)
 assert.deepEqual(await call(prefix+'Submit',{id:a.id,code:'fixture-owner-code',confirmed:true}),{id:a.id,stage:'connected'})
 assert.equal((await call(prefix+'Catalog')).providers[0].connected,true)
 assert.equal(statSync(join(state,'members','opencode','data','opencode','auth.json')).mode&0o777,0o600)
})

test('signed Hermes native OAuth owner scope and confirmed flow',async t=>{
 const source=mkdtempSync(join(tmpdir(),'hermes-native-auth-')),router=join(source,'hermes_cli','web_routers')
 mkdirSync(router,{recursive:true});t.after(()=>rmSync(source,{recursive:true,force:true}))
 writeFileSync(join(source,'hermes_cli','web_server_oauth.py'),'import threading\n_oauth_sessions={}\n_oauth_sessions_lock=threading.Lock()\n')
 writeFileSync(join(router,'oauth.py'),`
from hermes_cli.web_server_oauth import _oauth_sessions
from pathlib import Path
from os import environ
async def list_oauth_providers():
    return {"providers":[{"id":"openrouter","flow":"pkce","status":{"logged_in":Path(environ["HOME"],"fixture-auth").exists(),"token_preview":"fixture-private-token"}}]}
async def poll_oauth_session(provider_id,session_id,profile=None,wait=0):
    return {"status":_oauth_sessions[session_id]["status"]}
`)
 writeFileSync(join(router,'oauth_pkce.py'),`
from hermes_cli.web_server_oauth import _oauth_sessions
from pathlib import Path
from os import environ
async def start(provider_id,profile):
    _oauth_sessions["fixture-native-id"]={"provider":provider_id,"status":"pending"}
    return {"session_id":"fixture-native-id","auth_url":"https://openrouter.ai/auth?state=fixture","expires_in":60}
async def submit(sess,code):
    if code=="fixture-confirmed-code":
        Path(environ["HOME"],"fixture-auth").touch()
        sess["status"]="approved"
def close(sess):
    pass
`)
 const native=createServer((req,res)=>{
   const data=req.url==='/v1/capabilities'?{platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true}}:{data:[]}
   res.setHeader('Content-Type','application/json');res.end(JSON.stringify(data))
 })
 await new Promise(ok=>native.listen(0,'127.0.0.1',ok));t.after(()=>native.close())
 const {call,post,challenge,keyId}=await fixture(t,'hermes',{OPENED_HERMES_API_URL:'http://127.0.0.1:'+native.address().port,OPENED_HERMES_API_KEY:'fixture-key',OPENED_HERMES_SOURCE:source,OPENED_HERMES_PYTHON:'/usr/bin/python3',OPENED_HERMES_MANAGE_GATEWAY:'1'},18897)
 const {call:wrong}=await fixture(t,'codex',{},18898)
 await assert.rejects(wrong('oauth/providers'))
 assert.notEqual((await post('rpc',{keyId,challenge:await challenge(),method:'oauth/start',params:{providerID:'openrouter',methodID:'native',confirmed:true}})).status,200)
 assert.deepEqual((await call('oauth/providers')).providers,[{providerID:'openrouter',name:'OpenRouter',methodID:'native',label:'OAuth',connected:false}])
 await assert.rejects(call('oauth/start',{providerID:'openrouter',methodID:'native'}),/Confirm/)
 const attempt=await call('oauth/start',{providerID:'openrouter',methodID:'native',confirmed:true})
 assert.equal(attempt.stage,'pending');assert.equal(attempt.needsCode,true)
 await assert.rejects(call('oauth/status',{id:'fixture-native-id'}),/not found/)
 await assert.rejects(call('oauth/complete',{id:attempt.id,code:'fixture-confirmed-code'}),/Confirm/)
 assert.equal((await call('oauth/complete',{id:attempt.id,code:'fixture-confirmed-code',confirmed:true})).stage,'connected')
 assert.equal((await call('oauth/providers')).providers[0].connected,true)
 assert.doesNotMatch(JSON.stringify(await call('diagnostics/logs')),/fixture-private-token|fixture-confirmed-code|fixture-native-id/)
})
