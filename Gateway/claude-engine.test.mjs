import { test } from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync, symlinkSync, statSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { createClaudeEngine, claudeAPIKeyPath } from './claude-engine.mjs'
const sleep=ms=>new Promise(r=>setTimeout(r,ms))
async function wait(engine,id,status) {
  for(let i=0;i<100;i++){
    const {thread}=await engine.rpc('thread/read',{threadId:id})
    if(thread.turns.at(-1)?.status===status)return thread
    await sleep(20)
  }
  throw Error('timed out waiting for '+status)
}
function fixture(t) {
  const tmp=mkdtempSync(join(tmpdir(),'claude-engine-'))
  const root=join(tmp,'projects'), stateDir=join(tmp,'state'), project=join(root,'app')
  mkdirSync(root);mkdirSync(project);symlinkSync(tmp,join(root,'escape'))
  const cli=join(tmp,'claude-mock'), log=join(tmp,'calls')
  writeFileSync(cli,`#!/usr/bin/env node
const fs=require('node:fs')
const args=process.argv.slice(2)
if(args[0]==='--help'){console.log('--restricted --strict-mcp-config --tools --session-id --resume --input-format --system-prompt-snapshot --permission-prompts');process.exit(0)}
if(args[0]==='auth'){console.log(JSON.stringify({loggedIn:true,email:'test@example.com',authMethod:'claude.ai'}));process.exit(0)}
const id=args[args.indexOf(args.includes('--resume')?'--resume':'--session-id')+1]
let input='';process.stdin.on('data',x=>input+=x)
process.stdin.on('end',()=>{
 fs.appendFileSync(process.env.MOCK_LOG, JSON.stringify({args, cwd:process.cwd(), input:JSON.parse(input), secrets:!!process.env.OPENED_TOKEN,apiKey:process.env.ANTHROPIC_API_KEY,baseURL:process.env.ANTHROPIC_BASE_URL,hasToken:!!process.env.ANTHROPIC_AUTH_TOKEN})+'\\n')
 const prompt=JSON.parse(input).message.content[0].text
 const emit=x=>console.log(JSON.stringify({...x,session_id:id}))
 emit({type:'system',subtype:'init',model:'claude-sonnet-5-6'})
 if(prompt==='heartbeat'){
   const timer=setInterval(()=>{
     if(!fs.existsSync(process.env.MOCK_LOG+'.pulse'))return
     clearInterval(timer)
     for(let i=0;i<100;i++)emit({type:'system',subtype:'informational_status',uuid:'heartbeat-'+i})
     emit({type:'system',subtype:'init',model:'claude-sonnet-5-6'})
     fs.writeFileSync(process.env.MOCK_LOG+'.pulsed','done')
     setInterval(()=>{},1000)
   },10)
   return
 }
 if(prompt==='wait'){setInterval(()=>{},1000);return}
 emit({type:'assistant',uuid:'a',message:{id:'m',model:'claude-sonnet-5-6',content:[{type:'thinking',thinking:'private'},{type:'tool_use',id:'toolu_x',name:'Edit',input:{file_path:'test'}},{type:'text',text:'hello'}]}})
 emit({type:'user',message:{content:[{type:'tool_result',tool_use_id:'toolu_x',content:'ok'}]}})
 emit({type:'result',subtype:prompt==='fail'?'error_during_execution':'success',is_error:prompt==='fail',result:'hello'})
})
`,{mode:0o700})
  const config={cwd:root,stateDir,env:{...process.env,MOCK_LOG:log,OPENED_TOKEN:'secret'},claudeBinary:cli,mcpConfig:{mcpServers:{opened:{command:'test'}}},mcpTools:['mcp__opened__xtool_build'],toolInstructions:()=> 'xtool marker'}
  t.after(()=>rmSync(tmp,{force:true,recursive:true}))
  return {config,project,root,stateDir,log,tmp}
}
test('real session UUID/resume, history, process stages, auth, restricted CLI arguments and restart',async t=>{
  const f=fixture(t), engine=await createClaudeEngine(f.config)
  assert.equal((await engine.rpc('account/read')).account.type,'claude')
  const models=await engine.rpc('model/list')
  assert.deepEqual(models.data.find(x=>x.model==='sonnet').supportedReasoningEfforts,[])
  await assert.rejects(engine.rpc('thread/start',{cwd:join(f.root,'escape')}),/workspace/)
  const {thread}=await engine.rpc('thread/start',{cwd:f.project,model:'sonnet'})
  const id=thread.id
  const send=(text,opts={})=>engine.rpc('turn/start',{threadId:id,cwd:f.project,input:[{type:'text',text}],model:'sonnet',sandboxPolicy:{type:'workspaceWrite'},...opts})
  await assert.rejects(send('bad',{effort:'max'}),/verified/)
  assert.equal((await send('hello')).turn.status,'inProgress')
  const done=await wait(engine,id,'completed')
  assert.equal(done.turns[0].items.find(x=>x.type==='agentMessage').text,'hello')
  assert.equal(done.turns[0].items.find(x=>x.type==='fileChange').status,'completed')
  assert(!JSON.stringify(done).includes('private'))
  let entries=readFileSync(f.log,'utf8').trim().split('\n').map(JSON.parse)
  assert(entries[0].args.includes('--session-id'));assert(entries[0].args.includes(id))
  assert(entries[0].args.includes('--restricted'));assert(entries[0].args.includes('acceptEdits'))
  assert(entries[0].args.includes('mcp__opened__xtool_build'));assert(!entries[0].secrets)
  assert(!entries[0].args.includes('--dangerously-skip-permissions'))
  const engine2=await createClaudeEngine(f.config)
  assert.equal((await engine2.rpc('thread/read',{threadId:id})).thread.turns.length,1)
  const discovered=await engine2.rpc('model/list')
  assert(discovered.data.find(x=>x.model==='sonnet').supportedReasoningEfforts.some(x=>x.reasoningEffort==='high'))
  await engine2.rpc('thread/resume',{threadId:id,cwd:f.project})
  await engine2.rpc('turn/start',{threadId:id,input:[{type:'text',text:'again'}],effort:'high',sandboxPolicy:{type:'readOnly'}})
  const next=await wait(engine2,id,'completed')
  assert.equal(next.turns.length,2)
  entries=readFileSync(f.log,'utf8').trim().split('\n').map(JSON.parse)
  assert(entries[1].args.includes('--resume'));assert(entries[1].args.includes(id))
  assert(entries[1].args.includes('plan'));assert(entries[1].args.includes('mcp__*'));assert(!entries[1].args.includes('--mcp-config'))
  assert(entries[1].args.includes('high'))
})
test('cancellation and honest failure are persisted',async t=>{
  const f=fixture(t), engine=await createClaudeEngine(f.config)
  const {thread:{id}}=await engine.rpc('thread/start',{cwd:f.project})
  const send=text=>engine.rpc('turn/start',{threadId:id,input:[{type:'text',text}]})
  const {turn}=await send('wait')
  await assert.rejects(send('racing'),/already running/)
  await engine.rpc('turn/interrupt',{threadId:id,turnId:turn.id})
  await wait(engine,id,'interrupted')
  await send('fail')
  const done=await wait(engine,id,'failed')
  assert.match(done.turns.at(-1).error.message,/failed/)
})

test('managed API key validation, safe key storage, official CLI endpoint, restart and removal',async t=>{
  const f=fixture(t), key='sk-ant-api03-TEST_NOT_REAL_KEY_abcdefghijk', rejected='sk-ant-api03-REJECTED_FAKE_KEY_abcdefghijk'
  let validations=0
  const config={...f.config,env:{...f.config.env,ANTHROPIC_BASE_URL:'https://fake-invalid.example',ANTHROPIC_AUTH_TOKEN:'dummy-token'},verifyAPIKey:async k=>{validations++;if(k!==key)throw Error('Rejected test credential')}}
  const engine=await createClaudeEngine(config)
  assert.deepEqual(await engine.rpc('claude/auth/status'),{configured:false})
  await assert.rejects(engine.rpc('claude/auth/apiKey',{key}),/Confirm/)
  await assert.rejects(engine.rpc('claude/auth/apiKey',{key:'bad',confirmed:true}),/Enter/)
  assert.equal(validations,0)
  assert.deepEqual(await engine.rpc('claude/auth/apiKey',{key,confirmed:true}),{configured:true})
  assert.equal(validations,1)
  const file=claudeAPIKeyPath(f.stateDir)
  assert.equal(statSync(file).mode & 0o777,0o600)
  assert.equal(JSON.parse(readFileSync(file,'utf8')).key,key)
  await assert.rejects(engine.rpc('claude/auth/apiKey',{key:rejected,confirmed:true}),/Rejected/)
  assert.equal(JSON.parse(readFileSync(file,'utf8')).key,key)
  const engine2=await createClaudeEngine(config)
  assert.equal((await engine2.rpc('account/read')).account.authMethod,'api_key')
  assert.deepEqual(await engine2.rpc('claude/auth/status'),{configured:true})
  const {thread:{id}}=await engine2.rpc('thread/start',{cwd:f.project,model:'sonnet'})
  await engine2.rpc('turn/start',{threadId:id,input:[{type:'text',text:'hello'}]})
  const result=await wait(engine2,id,'completed')
  assert(!JSON.stringify(result).includes(key))
  const calls=readFileSync(f.log,'utf8').trim().split('\n').map(JSON.parse)
  assert.equal(calls[0].apiKey,key)
  assert.equal(calls[0].baseURL,'https://api.anthropic.com')
  assert.equal(calls[0].hasToken,false)
  assert(!calls[0].args.includes(key))
  await assert.rejects(engine2.rpc('claude/auth/removeAPIKey'),/Confirm/)
  assert.deepEqual(await engine2.rpc('claude/auth/removeAPIKey',{confirmed:true}),{configured:false})
  assert.equal((await engine2.rpc('account/read')).account.authMethod,'claude.ai')
  assert.throws(()=>readFileSync(file),{code:'ENOENT'})
})

async function waitLogin(call,prefix,id,states){for(let i=0;i<100;i++){const r=await call(prefix+'loginStatus',{loginId:id});if(states.includes(r.state))return r;await sleep(30)}throw Error('Timed out waiting for native account sign-in')}
test('standalone native Claude browser login, explicit code, cancellation, account verification and API conflict',async t=>{
 const f=fixture(t),home=join(f.tmp,'oauth-home'),configDir=join(home,'config'),cli=join(f.tmp,'claude-auth-mock');mkdirSync(home,{mode:0o700});mkdirSync(configDir,{mode:0o700})
 writeFileSync(cli,`#!/usr/bin/env node
const fs=require('node:fs'),readline=require('node:readline'),a=process.argv.slice(2),home=process.env.CLAUDE_CONFIG_DIR,marker=home+'/account';if(process.env.ANTHROPIC_API_KEY||process.env.ANTHROPIC_AUTH_TOKEN||process.env.OPENED_TOKEN)process.exit(8)
if(a[0]==='--version'){console.log('2.1.358 (Claude Code)');process.exit(0)}
if(a[0]==='auth'&&a[1]==='status'){const ok=fs.existsSync(marker);console.log(JSON.stringify({loggedIn:ok,authMethod:ok?'claude.ai':'none',configDirectory:home}));process.exit(ok?0:1)}
if(a[0]==='auth'&&a[1]==='login'){process.stdout.write('https://'+(fs.existsSync(home+'/bad')?'evil.example':'claude.ai'));setTimeout(()=>process.stdout.write('/oauth/authorize?opaque-test-123\\nPaste code here if prompted > '),20);readline.createInterface({input:process.stdin}).on('line',line=>{if(line==='test-authorization-code'){fs.writeFileSync(marker,'yes',{mode:0o600});process.exit(0)}else process.exit(0)});return}
process.exit(2)
`,{mode:0o700})
 const engine=await createClaudeEngine({...f.config,claudeBinary:cli,env:{HOME:home,CLAUDE_CONFIG_DIR:configDir,PATH:process.env.PATH,OPENED_TOKEN:'private-token'}});t.after(()=>engine.close())
 const call=engine.rpc,prefix='claude/auth/'
 assert.equal((await call(prefix+'loginCapabilities')).accountLogin,true)
 await assert.rejects(call(prefix+'loginStart',{}),/Confirm/)
 const first=await call(prefix+'loginStart',{confirmed:true});const ready=await waitLogin(call,prefix,first.loginId,['awaitingCode']);assert.equal(ready.verificationUrl,'https://claude.ai/oauth/authorize?opaque-test-123')
 await assert.rejects(call(prefix+'loginSubmit',{loginId:first.loginId,code:'bad\ncode',confirmed:true}),/authorization code/)
 await assert.rejects(call(prefix+'apiKey',{confirmed:true,key:'sk-ant-api03-dummyabcdefghijklmnopq'}),/Wait/)
 assert.equal((await call(prefix+'loginCancel',{loginId:first.loginId,confirmed:true})).state,'cancelled')
 writeFileSync(join(configDir,'bad'),'yes');const bad=await call(prefix+'loginStart',{confirmed:true});assert.equal((await waitLogin(call,prefix,bad.loginId,['failed'])).verificationUrl,undefined);rmSync(join(configDir,'bad'))
 await assert.rejects(call(prefix+'loginStatus',{loginId:first.loginId}),/Unknown/)
 const invalid=await call(prefix+'loginStart',{confirmed:true});await waitLogin(call,prefix,invalid.loginId,['awaitingCode']);await call(prefix+'loginSubmit',{loginId:invalid.loginId,code:'wrong-code',confirmed:true});assert.equal((await waitLogin(call,prefix,invalid.loginId,['failed'])).state,'failed')
 const real=await call(prefix+'loginStart',{confirmed:true});await waitLogin(call,prefix,real.loginId,['awaitingCode']);await call(prefix+'loginSubmit',{loginId:real.loginId,code:'test-authorization-code',confirmed:true});assert.equal((await waitLogin(call,prefix,real.loginId,['authenticated'])).verificationUrl,undefined)
 assert.equal((await call('account/read')).account.authMethod,'claude.ai')
 const external=await createClaudeEngine({...f.config,claudeBinary:cli,stateDir:join(f.tmp,'external-state'),env:{HOME:home,CLAUDE_CONFIG_DIR:configDir,PATH:process.env.PATH,ANTHROPIC_API_KEY:'conflicting'}});t.after(()=>external.close());assert.equal((await external.rpc(prefix+'loginCapabilities')).accountLogin,false);await assert.rejects(external.rpc(prefix+'loginStart',{confirmed:true}),/unavailable/)
})

test('CLI informational heartbeat burst does not rewrite durable transcript; interruption remains durable',async t=>{
  const {existsSync}=await import('node:fs')
  const f=fixture(t),engine=await createClaudeEngine(f.config)
  const {thread:{id}}=await engine.rpc('thread/start',{cwd:f.project})
  const {turn}=await engine.rpc('turn/start',{threadId:id,input:[{type:'text',text:'heartbeat'}]})
  let initiated=false
  for(let i=0;i<100;i++){
    const {thread}=await engine.rpc('thread/read',{threadId:id})
    if(thread.turns[0].openedActualModel==='claude-sonnet-5-6'){initiated=true;break}
    await sleep(10)
  }
  assert.equal(initiated,true)
  const db=join(f.stateDir,'claude-threads.json')
  const stamp=()=>{const st=statSync(db,{bigint:true});return [st.ino,st.mtimeNs]}
  const initial=stamp()
  writeFileSync(f.log+'.pulse','go')
  for(let i=0;i<100&&!existsSync(f.log+'.pulsed');i++)await sleep(10)
  assert(existsSync(f.log+'.pulsed'))
  await sleep(100)
  assert.deepEqual(stamp(),initial,'100 ignored informational events and an identical init must not rewrite the archive')
  await engine.rpc('turn/interrupt',{threadId:id,turnId:turn.id})
  await wait(engine,id,'interrupted')
  assert.notDeepEqual(stamp(),initial)
  assert.equal(JSON.parse(readFileSync(db,'utf8')).threads[id].turns[0].status,'interrupted')
})
