import test from 'node:test'
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {mkdtempSync,mkdirSync,rmSync,symlinkSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {createHermesEngine} from './hermes-engine.mjs'

test('real Hermes API contract: owner auth, native opt-in, history and stop',async t=>{
 const dir=mkdtempSync(tmpdir()+'/hermes-contract-'),project=dir+'/project';mkdirSync(project)
 let state='running',seen,rich=false,failedOutput=''
 const server=createServer(async(req,res)=>{
   assert.equal(req.headers.authorization,'Bearer owner-test-key')
   let buffer='';for await(const chunk of req)buffer+=chunk
   let out
   if(req.url==='/v1/capabilities')out={platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true,run_events_sse:true}}
   else if(req.url==='/api/model/options'&&rich)out={providers:[{slug:'openrouter',models:['actual-model'],capabilities:{'actual-model':{reasoning:true,reasoning_efforts:['low','high'],fast:true}}}]}
   else if(req.url==='/v1/models')out={data:[{id:'hermes-agent'}]}
   else if(req.url==='/v1/runs'){seen=JSON.parse(buffer);assert.ok(req.headers['idempotency-key']);out={run_id:'run-1',status:'started'}}
   else if(req.url==='/v1/runs/run-1/events'){
     res.setHeader('Content-Type','text/event-stream');return res.end('event: tool.started\ndata: {"tool":"terminal","tool_call_id":"one","preview":"secret"}\n\nevent: tool.completed\ndata: {"tool":"terminal","tool_call_id":"one","error":false}\n\n')
   }
   else if(req.url==='/v1/runs/run-1/stop'){state='cancelled';out={status:'stopping'}}
   else if(req.url==='/v1/runs/run-1')out={status:state,output:state==='failed'?failedOutput:'response'}
   else {res.statusCode=404;out={}}
   res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
 });await new Promise(ok=>server.listen(0,'127.0.0.1',ok));t.after(()=>{server.close();rmSync(dir,{recursive:true,force:true})})
 const env={OPENED_HERMES_API_KEY:'owner-test-key',OPENED_HERMES_API_URL:`http://127.0.0.1:${server.address().port}`}
 const options={cwd:project,stateDir:dir+'/state',env,toolInstructions:'[[xtool-build: release]]'}
 let engine=await createHermesEngine(options)
 assert.equal((await engine.rpc('account/read')).loggedIn,true)
 assert.deepEqual((await engine.rpc('model/list')).data,[])
 await assert.rejects(engine.rpc('thread/start',{cwd:dir}),/outside workspace/)
 symlinkSync(dir,project+'/escape');await assert.rejects(engine.rpc('thread/start',{cwd:project+'/escape'}),/outside workspace/)
 const {thread}=await engine.rpc('thread/start',{cwd:project})
 const params={threadId:thread.id,cwd:project,model:'openrouter/actual-model',input:[{type:'text',text:'hello'}],sandboxPolicy:{type:'dangerFullAccess'}}
 await assert.rejects(engine.rpc('turn/start',params),/explicit native/)
 env.OPENED_HERMES_ALLOW_NATIVE_TOOLS='1';engine.close();engine=await createHermesEngine(options)
 await assert.rejects(engine.rpc('turn/start',{...params,sandboxPolicy:{type:'readOnly'}}),/explicit native/)
 await assert.rejects(engine.rpc('turn/start',params),/Connect a model provider/)
 rich=true;engine.close();engine=await createHermesEngine(options)
 const {turn}=await engine.rpc('turn/start',params);assert.equal(turn.status,'inProgress')
 await new Promise(ok=>setTimeout(ok,50));const progress=(await engine.rpc('thread/read',{threadId:thread.id})).thread.turns[0].items.find(x=>x.type==='dynamicToolCall');assert.equal(progress.status,'completed');assert.equal(progress.preview,undefined);assert.equal(seen.session_id,thread.id);assert.equal(seen.input,'hello');assert.match(seen.instructions,/xtool-build/);assert.equal(seen.model,'actual-model');assert.equal(seen.provider,'openrouter')
 await engine.rpc('turn/interrupt',{threadId:thread.id,turnId:turn.id})
 assert.equal((await engine.rpc('thread/read',{threadId:thread.id})).thread.turns[0].status,'interrupted')
 await engine.rpc('turn/start',params);state='completed'
 engine=await createHermesEngine(options)
 const restored=(await engine.rpc('thread/read',{threadId:thread.id})).thread
 assert.equal(restored.turns[1].status,'completed');assert.equal(restored.turns[1].items.find(x=>x.type==='agentMessage').text,'response')
 rich=true;engine.close();engine=await createHermesEngine(options)
 const model=(await engine.rpc('model/list')).data[0]
 assert.equal(model.model,'openrouter/actual-model');assert.equal(model.displayName,'actual-model');assert.deepEqual(model.supportedReasoningEfforts,[{reasoningEffort:'low'},{reasoningEffort:'high'}])
 await assert.rejects(engine.rpc('turn/start',{...params,model:model.model,effort:'xhigh'}),/reasoning setting/)
 await engine.rpc('turn/start',{...params,model:model.model,effort:'high',serviceTierForTurn:'fast'})
 assert.equal(seen.model,'actual-model');assert.equal(seen.provider,'openrouter');assert.deepEqual(seen.model_options,{reasoning_effort:'high',service_tier:'priority'})
 state='failed';failedOutput='HTTP 413: provider token limit 8000; request 10987; gsk_secret123456789'
 const failed=(await engine.rpc('thread/read',{threadId:thread.id})).thread.turns.at(-1)
 assert.equal(failed.status,'failed');assert.match(failed.error.message,/HTTP 413.*8000/);assert.doesNotMatch(failed.error.message,/gsk_secret/)
 engine.close()

})

test('managed Hermes provider RPC passes secrets only through stdin and verifies native readback',async t=>{
 const {writeFileSync}=await import('node:fs')
 const {resolve}=await import('node:path')
 const {execFileSync}=await import('node:child_process')
 const dir=mkdtempSync(tmpdir()+'/hermes-provider-');t.after(()=>rmSync(dir,{recursive:true,force:true}))
 const project=resolve(dir,'work'),source=resolve(dir,'hermes-agent'),router=resolve(source,'hermes_cli','web_routers')
 mkdirSync(project);mkdirSync(router,{recursive:true})
 writeFileSync(resolve(source,'hermes_cli','web_models.py'),'class CustomEndpointUpdate:\n def __init__(self,**kw): self.__dict__.update(kw)\n')
 writeFileSync(resolve(router,'config_env.py'),`
import json,os
from pathlib import Path
file=Path(os.environ['HOME'])/'native.json'
def list_custom_endpoints():
 return {'endpoints':json.loads(file.read_text()) if file.exists() else []}
def upsert_custom_endpoint(b):
 a=list_custom_endpoints()['endpoints']
 old=next((r for r in a if r['id']==b.id),{})
 a=[r for r in a if r['id']!=b.id]
 if b.make_default:
  for r in a:r['is_current']=False
 a.append(dict(id=b.id,name=b.name,base_url=b.base_url,model=b.model,api_mode=b.api_mode,has_api_key=bool(getattr(b,'api_key',old.get('has_api_key'))),is_current=b.make_default,api_key_preview='never-serialize'))
 file.write_text(json.dumps(a))
def activate_custom_endpoint(id):
 a=list_custom_endpoints()['endpoints']
 for r in a:r['is_current']=r['id']==id
 file.write_text(json.dumps(a))
def delete_custom_endpoint(id):
 file.write_text(json.dumps([r for r in list_custom_endpoints()['endpoints'] if r['id']!=id]))
`)
 const python=execFileSync('which',['python3']).toString().trim()
 let submitted,groqID
 const server=createServer(async(req,res)=>{
   let out
   if(req.url==='/v1/models')out={data:[{id:'hermes-agent'}]}
   else if(req.url==='/api/model/options'&&groqID)out={providers:[{slug:groqID,models:['openai/gpt-oss-20b','canopylabs/orpheus-v1-english','meta-llama/llama-prompt-guard-2-22m','whisper-large-v3','hermes-agent'],capabilities:{'openai/gpt-oss-20b':{reasoning:true,reasoning_efforts:['none','xhigh'],fast:true}}}]}
   else if(req.url==='/v1/runs'){let body='';for await(const x of req)body+=x;submitted=JSON.parse(body);out={run_id:'native-run'}}
   else {res.statusCode=404;out={}}
   res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
 })
 await new Promise(ok=>server.listen(0,'127.0.0.1',ok));t.after(()=>server.close())
 const engine=await createHermesEngine({cwd:project,stateDir:resolve(dir,'state'),env:{HOME:dir,PATH:process.env.PATH,OPENED_HERMES_MANAGE_GATEWAY:'1',OPENED_HERMES_SOURCE:source,OPENED_HERMES_PYTHON:python,OPENED_HERMES_API_KEY:'local-test-key',OPENED_HERMES_API_URL:'http://127.0.0.1:'+server.address().port,OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1'}})
 t.after(()=>engine.close())
 assert.equal(engine.providerManagement,true)
 const params={id:'new',name:'Test endpoint',model:'some-model',baseURL:'https://api.example.com/v1',key:'test-secret',apiMode:'chat_completions'}
 const initial=await engine.rpc('hermes/provider/status');assert.deepEqual(initial.providers,[])
 assert.deepEqual((await engine.rpc('model/list')).data,[])
 await assert.rejects(engine.rpc('hermes/provider/save',{...params,baseURL:'http://api.example.com/v1'}))
 const saved=await engine.rpc('hermes/provider/save',params)
 assert.match(saved.savedID,/^openedchat-[0-9a-f]{32}$/)
 assert.equal(saved.providers[0].active,true);assert.equal(saved.providers[0].hasKey,true)
 assert.doesNotMatch(JSON.stringify(saved),/test-secret|never-serialize|api_key_preview/)
 await assert.rejects(engine.rpc('hermes/provider/save',{...params,id:saved.savedID,baseURL:'https://different.example.com/v1',key:''}))
 const edited=await engine.rpc('hermes/provider/save',{...params,id:saved.savedID,name:'Edited',key:''})
 assert.equal(edited.providers[0].name,'Edited')
 assert.equal(edited.providers[0].hasKey,true)
 const second=await engine.rpc('hermes/provider/save',{...params,activate:false})
 assert.equal(second.providers.find(x=>x.id===second.savedID).active,false)
 const active=await engine.rpc('hermes/provider/select',{id:second.savedID});assert.equal(active.providers.find(x=>x.id===second.savedID).active,true)
 const deleted=await engine.rpc('hermes/provider/delete',{id:second.savedID});assert.equal(deleted.providers.length,1)
 const actual=(await engine.rpc('model/list')).data
 // Deleting the active endpoint must not leave an agent alias or stale model.
 assert.deepEqual(actual,[])
 await engine.rpc('hermes/provider/select',{id:saved.savedID})
 const model=(await engine.rpc('model/list')).data[0]
 assert.equal(model.model,saved.savedID+'/some-model')
 assert.equal(model.displayName,'some-model')
 const {thread}=await engine.rpc('thread/start',{cwd:project})
 await engine.rpc('turn/start',{threadId:thread.id,cwd:project,model:model.model,input:[{type:'text',text:'test'}],sandboxPolicy:{type:'dangerFullAccess'}})
 assert.equal(submitted.provider,undefined);assert.equal(submitted.model,undefined)
 // Use a separate test engine's state for the Groq route; no mutation during a running turn.
 const gr=await createHermesEngine({cwd:project,stateDir:resolve(dir,'groqstate'),env:{HOME:dir,PATH:process.env.PATH,OPENED_HERMES_MANAGE_GATEWAY:'1',OPENED_HERMES_SOURCE:source,OPENED_HERMES_PYTHON:python,OPENED_HERMES_API_KEY:'local-test-key',OPENED_HERMES_API_URL:'http://127.0.0.1:'+server.address().port,OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1'}})
 t.after(()=>gr.close())
 const groq=await gr.rpc('hermes/provider/save',{...params,name:'Groq',model:'gpt-oss-20b',baseURL:'https://api.groq.com/openai/v1'})
 groqID=groq.savedID
 const catalog=(await gr.rpc('model/list')).data
 assert.equal(catalog.length,1);assert.equal(catalog[0].displayName,'openai/gpt-oss-20b')
 assert.equal(catalog[0].openedProviderName,'Groq')
 assert.deepEqual(catalog[0].supportedReasoningEfforts.map(x=>x.reasoningEffort),['low','medium','high'])
 assert.equal(catalog[0].additionalSpeedTiers,undefined)
 const gt=(await gr.rpc('thread/start',{cwd:project})).thread
 const gp={threadId:gt.id,cwd:project,model:catalog[0].model,input:[{type:'text',text:'test'}],sandboxPolicy:{type:'dangerFullAccess'}}
 await assert.rejects(gr.rpc('turn/start',{...gp,effort:'none'}),/reasoning setting/)
 await gr.rpc('turn/start',gp)
 assert.equal(submitted.provider,groqID);assert.equal(submitted.model,'openai/gpt-oss-20b')
 assert.deepEqual(submitted.model_options,{reasoning_effort:'low'})
 const external=await createHermesEngine({cwd:project,stateDir:resolve(dir,'other'),env:{HOME:dir,OPENED_HERMES_PYTHON:python}})
 t.after(()=>external.close());assert.equal(external.providerManagement,false)
 await assert.rejects(external.rpc('hermes/provider/save',params),/locally managed/)
})

test('Hermes native approval is surfaced, exact once or deny only, and completed tools never remain running',async t=>{
 const dir=mkdtempSync(tmpdir()+'/hermes-approval-');t.after(()=>rmSync(dir,{recursive:true,force:true}))
 let state='waiting_for_approval', approval={request_id:'action-1',command:'printf hello',choices:['once','deny']}, decisions=[]
 const server=createServer(async(req,res)=>{
   let out={}
   if(req.url==='/v1/capabilities')out={platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true,run_events_sse:true}}
   else if(req.url==='/api/model/options')out={providers:[{slug:'openrouter',models:['test-model']}]}
   else if(req.url==='/v1/runs')out={run_id:'approval-run'}
   else if(req.url==='/v1/runs/approval-run/events'){
     res.setHeader('Content-Type','text/event-stream')
     res.write('event: tool.started\ndata: {"tool":"execute_code","tool_call_id":"tool-1"}\n\n')
     res.write('event: approval.request\ndata: '+JSON.stringify(approval)+'\n\n')
     return res.end()
   }
   else if(req.url==='/v1/runs/approval-run/approval'){
     let body='';for await(const chunk of req)body+=chunk
     decisions.push(JSON.parse(body));state='running';out={resolved:1}
   }
   else if(req.url==='/v1/runs/approval-run')out={status:state,...(state==='waiting_for_approval'?{approval}:{}),output:state==='completed'?'done':''}
   else {res.statusCode=404}
   res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
 })
 await new Promise(ok=>server.listen(0,'127.0.0.1',ok));t.after(()=>server.close())
 const engine=await createHermesEngine({cwd:dir,stateDir:dir+'/state',env:{OPENED_HERMES_API_KEY:'test-key',OPENED_HERMES_API_URL:'http://127.0.0.1:'+server.address().port,OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1'}})
 t.after(()=>engine.close())
 const {thread}=await engine.rpc('thread/start',{cwd:dir})
 const {turn}=await engine.rpc('turn/start',{threadId:thread.id,cwd:dir,model:'openrouter/test-model',input:[{type:'text',text:'test'}],sandboxPolicy:{type:'dangerFullAccess'}})
 const read=async()=> (await engine.rpc('thread/read',{threadId:thread.id})).thread.turns[0]
 const p={threadId:thread.id,turnId:turn.id,requestID:'action-1',choice:'once',confirmed:true}
 await new Promise(ok=>setTimeout(ok,50))
 let current=await read()
 assert.equal(current.status,'inProgress')
 assert.deepEqual(current.openedApproval,{requestID:'action-1',message:'printf hello',canApprove:true,canDeny:true})
 await assert.rejects(engine.rpc('turn/approval',{...p,confirmed:false}),/No active/)
 await assert.rejects(engine.rpc('turn/approval',{...p,requestID:'different'}),/no longer/)
 await assert.rejects(engine.rpc('turn/approval',{...p,choice:'always'}),/no longer/)
 assert.equal(decisions.length,0)
 await engine.rpc('turn/approval',p)
 assert.deepEqual(decisions,[{request_id:'action-1',choice:'once'}])
 assert.equal((await read()).openedApproval,undefined)
 approval={request_id:'action-2',command:'curl --token private-token',choices:['once','deny']}
 state='waiting_for_approval'
 current=await read();assert.equal(current.openedApproval.canApprove,false)
 assert.doesNotMatch(JSON.stringify(current.openedApproval),/private-token/)
 await assert.rejects(engine.rpc('turn/approval',{...p,requestID:'action-2'}),/cannot be safely/)
 await engine.rpc('turn/approval',{...p,requestID:'action-2',choice:'deny'})
 assert.deepEqual(decisions[1],{request_id:'action-2',choice:'deny'})
 state='completed';current=await read()
 assert.equal(current.status,'completed')
 assert.equal(current.openedApproval,undefined)
 assert.equal(current.items.find(x=>x.tool==='execute_code').status,'unknown')
})
