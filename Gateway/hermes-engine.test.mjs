import test from 'node:test'
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {mkdtempSync,mkdirSync,rmSync,symlinkSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {createHermesEngine} from './hermes-engine.mjs'

test('real Hermes API contract: owner auth, native opt-in, history and stop',async t=>{
 const dir=mkdtempSync(tmpdir()+'/hermes-contract-'),project=dir+'/project';mkdirSync(project)
 let state='running',seen,rich=false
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
   else if(req.url==='/v1/runs/run-1')out={status:state,output:'response'}
   else {res.statusCode=404;out={}}
   res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
 });await new Promise(ok=>server.listen(0,'127.0.0.1',ok));t.after(()=>{server.close();rmSync(dir,{recursive:true,force:true})})
 const env={OPENED_HERMES_API_KEY:'owner-test-key',OPENED_HERMES_API_URL:`http://127.0.0.1:${server.address().port}`}
 const options={cwd:project,stateDir:dir+'/state',env,toolInstructions:'[[xtool-build: release]]'}
 let engine=await createHermesEngine(options)
 assert.equal((await engine.rpc('account/read')).loggedIn,true)
 assert.deepEqual((await engine.rpc('model/list')).data,[{model:'hermes-agent',displayName:'hermes-agent',supportedReasoningEfforts:[]}])
 await assert.rejects(engine.rpc('thread/start',{cwd:dir}),/outside workspace/)
 symlinkSync(dir,project+'/escape');await assert.rejects(engine.rpc('thread/start',{cwd:project+'/escape'}),/outside workspace/)
 const {thread}=await engine.rpc('thread/start',{cwd:project})
 const params={threadId:thread.id,cwd:project,model:'hermes-agent',input:[{type:'text',text:'hello'}],sandboxPolicy:{type:'dangerFullAccess'}}
 await assert.rejects(engine.rpc('turn/start',params),/explicit native/)
 env.OPENED_HERMES_ALLOW_NATIVE_TOOLS='1';engine=await createHermesEngine(options)
 await assert.rejects(engine.rpc('turn/start',{...params,sandboxPolicy:{type:'readOnly'}}),/explicit native/)
 const {turn}=await engine.rpc('turn/start',params);assert.equal(turn.status,'inProgress')
 await new Promise(ok=>setTimeout(ok,50));const progress=(await engine.rpc('thread/read',{threadId:thread.id})).thread.turns[0].items.find(x=>x.type==='dynamicToolCall');assert.equal(progress.status,'completed');assert.equal(progress.preview,undefined);assert.equal(seen.session_id,thread.id);assert.equal(seen.input,'hello');assert.match(seen.instructions,/xtool-build/);assert.equal(seen.model,undefined)
 await engine.rpc('turn/interrupt',{threadId:thread.id,turnId:turn.id})
 assert.equal((await engine.rpc('thread/read',{threadId:thread.id})).thread.turns[0].status,'interrupted')
 await engine.rpc('turn/start',params);state='completed'
 engine=await createHermesEngine(options)
 const restored=(await engine.rpc('thread/read',{threadId:thread.id})).thread
 assert.equal(restored.turns[1].status,'completed');assert.equal(restored.turns[1].items.find(x=>x.type==='agentMessage').text,'response')
 rich=true;engine.close();engine=await createHermesEngine(options)
 const model=(await engine.rpc('model/list')).data[0]
 assert.equal(model.model,'openrouter/actual-model');assert.deepEqual(model.supportedReasoningEfforts,[{reasoningEffort:'low'},{reasoningEffort:'high'}])
 await assert.rejects(engine.rpc('turn/start',{...params,model:model.model,effort:'xhigh'}),/reasoning setting/)
 await engine.rpc('turn/start',{...params,model:model.model,effort:'high',serviceTierForTurn:'fast'})
 assert.equal(seen.model,'actual-model');assert.equal(seen.provider,'openrouter');assert.deepEqual(seen.model_options,{reasoning_effort:'high',service_tier:'priority'})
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
 const engine=await createHermesEngine({cwd:project,stateDir:resolve(dir,'state'),env:{HOME:dir,PATH:process.env.PATH,OPENED_HERMES_MANAGE_GATEWAY:'1',OPENED_HERMES_SOURCE:source,OPENED_HERMES_PYTHON:python}})
 t.after(()=>engine.close())
 assert.equal(engine.providerManagement,true)
 const params={id:'new',name:'Test endpoint',model:'some-model',baseURL:'https://api.example.com/v1',key:'test-secret',apiMode:'chat_completions'}
 const initial=await engine.rpc('hermes/provider/status');assert.deepEqual(initial.providers,[])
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
 const external=await createHermesEngine({cwd:project,stateDir:resolve(dir,'other'),env:{HOME:dir,OPENED_HERMES_PYTHON:python}})
 t.after(()=>external.close());assert.equal(external.providerManagement,false)
 await assert.rejects(external.rpc('hermes/provider/save',params),/locally managed/)
})
