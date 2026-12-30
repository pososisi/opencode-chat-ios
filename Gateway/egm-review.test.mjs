import test from 'node:test'
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { createEGMReview, reviewModel, createNativeEGMPlugin } from './egm-review.mjs'
import { mkdtempSync, mkdirSync, writeFileSync, rmSync, existsSync } from 'node:fs'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
const route={id:'worker',label:'Worker',model:'model-v1',key:'test-provider-key',baseURL:'https://example.com/v1',mode:'chat_completions'}
const params=()=>({cwd:'/project',reviewerId:'worker',requestId:randomUUID(),confirmed:true,evidence:'Plan: review only this approved excerpt.'})
const delay=()=>new Promise(resolve=>setImmediate(resolve))
function fixture(run){
  return createEGMReview({directory:cwd=>{if(!['/project','/other'].includes(cwd))throw Error('out of scope');return cwd},routes:async()=>[{id:route.id,label:route.label,model:route.model}],resolveRoute:async id=>id===route.id?route:null,run})
}
test('fresh model-only call excludes agent tools, prior history, memory and planner credentials',async()=>{
  const sent=[]
  const send=async(url,headers,body)=>{sent.push({url,headers,body});return {choices:[{message:{content:'findings '+route.key}}]}}
  const result=await reviewModel({route,evidence:params().evidence,signal:new AbortController().signal,send})
  assert.equal(result,'findings [REDACTED]')
  assert.equal(sent.length,1)
  assert.equal(sent[0].url.href,'https://example.com/v1/chat/completions')
  assert.equal(sent[0].body.messages.length,2)
  assert.equal(sent[0].body.messages[1].content,params().evidence)
  for(const field of ['tools','tool_choice','previous_response_id','session_id','conversation','history'])assert.equal(Object.hasOwn(sent[0].body,field),false)
  assert.equal(sent[0].body.stream,false)
  assert.equal(sent[0].body.max_tokens,1600)
})
test('responses transport is stateless; rejects tool outputs and malformed responses',async()=>{
  const r={...route,mode:'responses'}
  const evidence=params().evidence
  const result=await reviewModel({route:r,evidence,signal:new AbortController().signal,send:async(_u,_h,p)=>{assert.equal(p.store,false);assert.equal(p.input.length,1);assert.equal(p.input[0].content,evidence);assert.equal(p.tools,undefined);return{output:[{type:'message',content:[{type:'output_text',text:'checklist'}]}]}}})
  assert.equal(result,'checklist')
  await assert.rejects(reviewModel({route:r,evidence,signal:new AbortController().signal,send:async()=>({output:[{type:'function_call'}]})}),/tool call/)
})
test('requires approval, bound reviewer, project and text; rejects key in evidence before any model request',async()=>{
  let calls=0
  const f=fixture(async()=>{calls++;return 'verified'})
  await assert.rejects(f.rpc('egm/start',{...params(),confirmed:false}),/Confirm/)
  await assert.rejects(f.rpc('egm/start',{...params(),cwd:'/private'}),/scope/)
  await assert.rejects(f.rpc('egm/start',{...params(),reviewerId:'not-configured'}),/unavailable/)
  await assert.rejects(f.rpc('egm/start',{...params(),evidence:'a'.repeat(32001)}),/bounded/)
  await assert.rejects(f.rpc('egm/start',{...params(),evidence:'leak '+route.key}),/unavailable/)
  assert.equal(calls,0)
})
test('async receipts, same request ID no rerun, same canonical scope only, explicit cancel and no late result',async()=>{
 let calls=0,finish
 const f=fixture(({signal})=>{calls++;return new Promise(resolve=>{finish=()=>resolve('late');assert.equal(signal.aborted,false)})})
 const p=params()
 const started=await f.rpc('egm/start',p)
 assert.equal(started.state,'running')
 assert.equal(started.requestedModel,route.model)
 await delay()
 assert.equal(calls,1)
 assert.equal((await f.rpc('egm/start',p)).id,started.id)
 assert.equal((await f.rpc('egm/start',{...p,requestId:p.requestId.toUpperCase()})).id,started.id)
 await assert.rejects(f.rpc('egm/start',{...p,evidence:'changed'}),/already used/)
 assert.equal((await f.rpc('egm/options',{cwd:p.cwd})).current.id,started.id)
 assert.equal((await f.rpc('egm/options',{cwd:'/other'})).current,undefined)
 await assert.rejects(f.rpc('egm/status',{cwd:'/other',id:started.id}),/not found/)
 await assert.rejects(f.rpc('egm/cancel',{cwd:p.cwd,id:started.id,confirmed:false}),/Confirm/)
 assert.equal((await f.rpc('egm/cancel',{cwd:p.cwd,id:started.id,confirmed:true})).state,'cancelled')
 finish();await delay()
 assert.equal((await f.rpc('egm/status',{cwd:p.cwd,id:started.id})).result,undefined)
 assert.equal(calls,1)
 f.close()
})
test('private/invalid provider address and exact key in evidence are rejected',async()=>{
 for(const baseURL of ['http://example.com/v1','https://127.0.0.1/v1','https://example.com:444/v1','https://example.com/v1?a=secret','https://user@example.com/v1']){
    await assert.rejects(reviewModel({route:{...route,baseURL},evidence:'text',signal:new AbortController().signal,send:async()=>assert.fail('must not send')}))
 }
 await assert.rejects(reviewModel({route,evidence:route.key,signal:new AbortController().signal,send:async()=>assert.fail('must not send')}))
})

test('failure status exposes only a safe reason; unknown provider details never leave server',async()=>{
 const f=fixture(async()=>{throw Error('raw secret '+route.key)})
 const p=params(),start=await f.rpc('egm/start',p)
 await delay()
 const status=await f.rpc('egm/status',{cwd:p.cwd,id:start.id})
 assert.equal(status.state,'failed')
 assert.equal(status.reason,'provider_unreachable')
 assert.ok(!JSON.stringify(status).includes(route.key))
})

test('Claude API reviewer uses explicit model with only one user message and no tools',async()=>{
 const r={...route,mode:'anthropic',model:'claude-exact-fixture',baseURL:'https://api.anthropic.com/v1'}
 const text=params().evidence
 const result=await reviewModel({route:r,evidence:text,signal:new AbortController().signal,send:async(url,headers,payload)=>{
  assert.equal(url.href,'https://api.anthropic.com/v1/messages')
  assert.equal(headers['x-api-key'],route.key)
  assert.equal(payload.model,r.model)
  assert.deepEqual(payload.messages,[{role:'user',content:text}])
  assert.equal(payload.tools,undefined)
  assert.equal(payload.max_tokens,1600)
  return {content:[{type:'text',text:'independent review'}]}
 }})
 assert.equal(result,'independent review')
})

test('bounded review timeout suppresses late result and exposes timeout reason',async()=>{
 let finish
 const f=createEGMReview({directory:x=>x,routes:async()=>[],resolveRoute:async()=>route,timeout:20,
   run:({signal})=>new Promise(resolve=>{finish=()=>resolve('late success');signal.addEventListener('abort',()=>assert.equal(signal.aborted,true),{once:true})})})
 const p=params(),start=await f.rpc('egm/start',p)
 await new Promise(resolve=>setTimeout(resolve,50))
 const status=await f.rpc('egm/status',{cwd:p.cwd,id:start.id})
 assert.equal(status.state,'failed');assert.equal(status.reason,'timeout')
 finish();await delay()
 assert.equal((await f.rpc('egm/status',{cwd:p.cwd,id:start.id})).result,undefined)
})

test('Anthropic returned tool use is rejected and no tool executes',async()=>{
 const r={...route,mode:'anthropic',baseURL:'https://api.anthropic.com/v1'}
 await assert.rejects(reviewModel({route:r,evidence:'plan',signal:new AbortController().signal,
  send:async()=>({content:[{type:'tool_use',id:'fake',name:'terminal',input:{}}]})}),/tool call/)
})

test('review status and cancellation recover when reviewer enumeration is unavailable',async()=>{
  let resolveLater,enumerationBroken=false
  const f=createEGMReview({directory:p=>p,routes:async()=>{if(enumerationBroken)throw Error('private details');return [{id:route.id}]},resolveRoute:async()=>route,run:async()=>new Promise(resolve=>resolveLater=resolve)})
  const p=params()
  const running=await f.rpc('egm/start',p)
  enumerationBroken=true
  const recovered=await f.rpc('egm/options',{cwd:p.cwd})
  assert.equal(recovered.current.id,running.id)
  assert.equal(recovered.busy,true);assert.equal(recovered.routesUnavailable,true);assert.deepEqual(recovered.routes,[])
  assert.doesNotMatch(JSON.stringify(recovered),/private details/)
  assert.equal((await f.rpc('egm/cancel',{cwd:p.cwd,id:running.id,confirmed:true})).state,'cancelled')
  await delay();resolveLater?.('delayed output');await delay();assert.equal((await f.rpc('egm/status',{cwd:p.cwd,id:running.id})).result,undefined)
  f.close()
})

test('review is scoped to selected chat, model and request identity; no replay across chats',async()=>{
 let calls=0
 const native={id:'native-b',label:'Codex',model:'model-b',native:true}
 const review=createEGMReview({directory:x=>x,routes:async()=>[{id:native.id,model:native.model}],resolveRoute:async id=>id===native.id?native:null,
   run:async({route,evidence,signal})=>{calls++;assert.equal(route.model,'model-b');assert.equal(evidence,'approved material');return new Promise(resolve=>signal.addEventListener('abort',()=>resolve('late'),{once:true}))}})
 const p={...params(),chat:'chat-a',reviewerId:native.id,evidence:'approved material'}
 const job=await review.rpc('egm/start',p)
 assert.equal(job.requestedModel,'model-b')
 await delay();assert.equal(calls,1)
 assert.equal((await review.rpc('egm/options',{cwd:p.cwd,chat:'chat-b'})).current,undefined)
 await assert.rejects(review.rpc('egm/status',{cwd:p.cwd,chat:'chat-b',id:job.id}),/not found/)
 await assert.rejects(review.rpc('egm/cancel',{cwd:p.cwd,chat:'chat-b',id:job.id,confirmed:true}),/not found/)
 await assert.rejects(review.rpc('egm/start',{...p,chat:'chat-b'}),/already used/)
 await assert.rejects(review.rpc('egm/start',{...p,chat:'invalid/path',requestId:randomUUID()}),/Invalid review chat/)
 assert.equal((await review.rpc('egm/cancel',{cwd:p.cwd,chat:p.chat,id:job.id,confirmed:true})).state,'cancelled')
 await delay()
 assert.equal((await review.rpc('egm/status',{cwd:p.cwd,chat:p.chat,id:job.id})).result,undefined)
 assert.equal(calls,1)
})

test('native plugin status never trusts an external same-ID/version install or runs source config',async t=>{
 const folder=mkdtempSync(join(tmpdir(),'opened-egm-conflict-'))
 t.after(()=>rmSync(folder,{recursive:true,force:true}))
 const source=join(folder,'egm-native-plugin')
 mkdirSync(source,{mode:0o700});writeFileSync(join(source,'unexpected'),'not the pinned package')
 for(const engine of ['codex','claude']){
  const row={id:'egm@egm',pluginId:'egm@egm',enabled:true,installed:true,version:'0.2.0',installPath:'/unrelated/path',
   gitCommitSha:'other',marketplaceSource:{sourceType:'local',source}}
  let operations=[],marketRoot=source,rows=[row]
  const plugin=createNativeEGMPlugin({engine,stateDir:folder,binary:'fake-cli',options:()=>({env:{HOME:folder,PATH:'/usr/bin:/bin'}}),
   capture:async(binary,args)=>{operations.push({binary,args});assert.equal(binary,'fake-cli');assert.equal(args[0],'plugin');if(args[1]==='marketplace'){assert.equal(args[2],'list');return {code:0,data:JSON.stringify([{name:'egm',root:marketRoot}])}};assert.equal(args[1],'list');return {code:0,data:JSON.stringify(engine==='codex'?{installed:rows}:rows)}}})
  assert.equal((await plugin.status()).state,'external')
  await assert.rejects(plugin.install({confirmed:false}),/Confirm/)
  const count=operations.length
  await assert.rejects(plugin.install({confirmed:true}),/Remove or verify/)
  assert.equal(operations.length,count+2)
  await assert.rejects(plugin.toggle({confirmed:false,enabled:false}),/Confirm/)
  const beforeToggle=operations.length
  await assert.rejects(plugin.toggle({confirmed:true,enabled:false}),/Verified native activation unavailable/)
  assert.equal(operations.length,beforeToggle+2) // no CLI mutation, even for same-ID/version external package
  assert(!plugin.busy())
  rows=[];marketRoot='/unrelated/marketplace'
  assert.equal((await plugin.status()).state,'external')
  await assert.rejects(plugin.install({confirmed:true}),/Remove or verify/)
 }
})

test('native reviewer uses selected model, fresh isolated cwd, explicit tools disablement, no history, and key redaction',async t=>{
 const folder=mkdtempSync(join(tmpdir(),'opened-egm-review-cli-'))
 t.after(()=>rmSync(folder,{recursive:true,force:true}))
 for(const engine of ['codex','claude']){
  const testRoute={native:true,id:'chosen',label:engine,model:'review-exact-model',key:'test-secret-key'}
  let reviewDir,observed,mode='success'
  const help='--ignore-user-config --ignore-rules --ephemeral --sandbox --skip-git-repo-check --json --tools --strict-mcp-config --restricted --no-session-persistence --permission-mode --output-format --model --max-turns'
  const plugin=createNativeEGMPlugin({engine,stateDir:folder,binary:'fake-cli',options:()=>({env:{HOME:folder,PATH:'/usr/bin:/bin'}}),
   capture:async(binary,args,opts)=>{
    assert.equal(binary,'fake-cli')
    if(args.includes('--help'))return {code:0,data:mode==='old-cli'?'old help':help}
    reviewDir=opts.cwd;observed={args,opts}
    assert(reviewDir.startsWith(join(folder,'egm-native-review','request-')))
    assert(existsSync(reviewDir));assert(opts.input.includes('approved evidence'));assert(!opts.input.includes(testRoute.key))
    assert(!args.some(x=>x.includes('approved evidence')||x.includes(testRoute.key)))
    if(engine==='codex'){
     assert.equal(args[args.indexOf('-m')+1],testRoute.model)
     for(const f of ['shell_tool','unified_exec','multi_agent','multi_agent_v2','hooks','plugins','apps','image_generation','remote_plugin','skill_mcp_dependency_install'])assert(args.some((x,i)=>x==='--disable'&&args[i+1]===f),f)
     assert(args.includes('--ignore-user-config')&&args.includes('--ignore-rules')&&args.includes('--ephemeral'))
     assert.equal(args[args.indexOf('--sandbox')+1],'read-only')
     assert(args.includes('approval_policy="never"')&&args.includes('web_search="disabled"')&&args.includes('mcp_servers={}'))
     if(mode==='tool')return {code:0,data:JSON.stringify({type:'item.completed',item:{type:'command_execution'}})}
     return {code:0,data:[{type:'item.completed',item:{type:'agent_message',text:'findings '+testRoute.key}},{type:'turn.completed'}].map(x=>JSON.stringify(x)).join('\n')}
    }
    assert.equal(args[args.indexOf('--model')+1],testRoute.model)
    assert.equal(args[args.indexOf('--tools')+1],'')
    for(const flag of ['--restricted','--strict-mcp-config','--no-session-persistence'])assert(args.includes(flag))
    assert.equal(args[args.indexOf('--permission-mode')+1],'plan')
    assert.equal(args[args.indexOf('--max-turns')+1],'1')
    return {code:0,data:JSON.stringify({type:'result',subtype:'success',result:'findings '+testRoute.key})}
   }})
  assert.equal(await plugin.run({route:testRoute,evidence:'approved evidence',signal:new AbortController().signal}),'findings [REDACTED]')
  assert(observed);assert(!existsSync(reviewDir))
  if(engine==='codex'){mode='tool';await assert.rejects(plugin.run({route:testRoute,evidence:'approved evidence',signal:new AbortController().signal}),/tool action/);assert(!existsSync(reviewDir))}
  mode='old-cli';observed=null
  await assert.rejects(plugin.run({route:testRoute,evidence:'approved evidence',signal:new AbortController().signal}),/Update/)
  assert.equal(observed,null)
 }
})
