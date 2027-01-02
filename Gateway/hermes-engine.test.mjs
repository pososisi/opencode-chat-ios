import test from 'node:test'
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {randomUUID} from 'node:crypto'
import {mkdtempSync,mkdirSync,rmSync,symlinkSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {createHermesEngine} from './hermes-engine.mjs'

test('real Hermes API contract: owner auth, native opt-in, history and stop',async t=>{
 const dir=mkdtempSync(tmpdir()+'/hermes-contract-'),project=dir+'/project';mkdirSync(project)
 let state='running',seen,rich=false,failedOutput='',completedOutput='response'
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
   else if(req.url==='/v1/runs/run-1')out={status:state,output:state==='failed'?failedOutput:completedOutput}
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
 await engine.rpc('turn/start',params);state='completed';completedOutput=''
 const early=(await engine.rpc('thread/read',{threadId:thread.id})).thread.turns[1]
 assert.equal(early.status,'completed');assert.equal(early.items.some(x=>x.type==='agentMessage'),false)
 engine.close();engine=await createHermesEngine(options);completedOutput='response'
 const restored=(await engine.rpc('thread/read',{threadId:thread.id})).thread
 assert.equal(restored.turns[1].status,'completed');assert.equal(restored.turns[1].items.find(x=>x.type==='agentMessage').text,'response')
 const reread=(await engine.rpc('thread/read',{threadId:thread.id})).thread
 assert.equal(reread.turns[1].items.filter(x=>x.type==='agentMessage').length,1)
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
 writeFileSync(resolve(source,'hermes_cli','web_models.py'),'class CustomEndpointUpdate:\n model_fields={"models":True,"discover_models":True}\n def __init__(self,**kw): self.__dict__.update(kw)\n')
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
 a.append(dict(id=b.id,name=b.name,base_url=b.base_url,model=b.model,api_mode=b.api_mode,has_api_key=bool(getattr(b,'api_key',old.get('has_api_key'))),is_current=b.make_default,api_key_preview='never-serialize',source='providers',models=list(dict.fromkeys([*old.get('models',[]),*getattr(b,'models',[b.model])])),discover_models=getattr(b,'discover_models',True)))
 file.write_text(json.dumps(a))
def activate_custom_endpoint(id):
 a=list_custom_endpoints()['endpoints']
 for r in a:r['is_current']=r['id']==id
 file.write_text(json.dumps(a))
def delete_custom_endpoint(id):
 file.write_text(json.dumps([r for r in list_custom_endpoints()['endpoints'] if r['id']!=id]))
`)
 // Native resolver mocks use only the exact app-managed provider and stub key.
 mkdirSync(resolve(source,'agent'),{recursive:true})
 writeFileSync(resolve(dir,'review-key.txt'),'mock-review-secret')
 writeFileSync(resolve(source,'agent','secret_scope.py'),"import os\nfrom pathlib import Path\ndef get_secret_str(name): return (Path(os.environ['HOME'])/'review-key.txt').read_text()\n")
 writeFileSync(resolve(source,'hermes_cli','config_secret_refs.py'),"def provider_name_key_env(name): return 'HERMES_PROVIDER_'+name.upper()+'_API_KEY'\n")
 writeFileSync(resolve(source,'hermes_cli','web_server_profiles.py'),"from contextlib import nullcontext\ndef _config_profile_scope(profile): return nullcontext()\n")
 writeFileSync(resolve(source,'hermes_cli','runtime_provider_custom.py'),"def named_custom_provider_config_path(name,cfg): return ('providers',name) if name in cfg['providers'] else None\n")
 writeFileSync(resolve(source,'hermes_cli','config.py'),`from hermes_cli.web_routers.config_env import list_custom_endpoints
from hermes_cli.config_secret_refs import provider_name_key_env
def read_raw_config():
 return {'providers':{r['id']:{**r,'key_env':provider_name_key_env(r['id'])} for r in list_custom_endpoints()['endpoints']}}
`)
 writeFileSync(resolve(source,'hermes_cli','runtime_provider.py'),`from hermes_cli.config import read_raw_config
def resolve_runtime_provider(requested,target_model,explicit_api_key):
 row=read_raw_config()['providers'][requested]
 return {'provider':'custom','requested_provider':requested,'source':'custom_provider:'+row['name'],'base_url':row['base_url'],'model':target_model,'api_key':explicit_api_key,'api_mode':row['api_mode']}
`)
 const python=execFileSync('which',['python3']).toString().trim()
 let submitted,effectiveRoute,groqID,inventoryCalls=0,reviewCall
 const server=createServer(async(req,res)=>{
   let out
   if(req.url==='/v1/models')out={data:[{id:'hermes-agent'}]}
   else if(req.url==='/api/model/options'){
     inventoryCalls++
     out={providers:groqID?[{slug:groqID,models:Array.from({length:150},(_,i)=>'unselected-'+i),capabilities:{}}]:[]}
   }
   else if(req.url==='/v1/runs'){
     let body='';for await(const x of req)body+=x;submitted=JSON.parse(body)
     const entries=JSON.parse((await import('node:fs')).readFileSync(resolve(dir,'native.json'),'utf8'))
     const chosen=entries.find(x=>x.id===submitted.provider)||entries.find(x=>x.is_current)
     effectiveRoute=chosen?{baseURL:chosen.base_url,model:submitted.model??chosen.model}:null
     out={run_id:'native-run'}
   }
   else {res.statusCode=404;out={}}
   res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
 })
 await new Promise(ok=>server.listen(0,'127.0.0.1',ok));t.after(()=>server.close())
 const engine=await createHermesEngine({cwd:project,stateDir:resolve(dir,'state'),egmReviewRun:async args=>{reviewCall=args;return 'mocked findings'},env:{HOME:dir,PATH:process.env.PATH,OPENED_HERMES_MANAGE_GATEWAY:'1',OPENED_HERMES_SOURCE:source,OPENED_HERMES_PYTHON:python,OPENED_HERMES_API_KEY:'local-test-key',OPENED_HERMES_API_URL:'http://127.0.0.1:'+server.address().port,OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1'}})
 t.after(()=>engine.close())
 assert.equal(engine.providerManagement,true)
 const params={id:'new',name:'Test endpoint',model:'some-model',baseURL:'https://api.example.com/v1',key:'test-secret',apiMode:'chat_completions'}
 const initial=await engine.rpc('hermes/provider/status');assert.deepEqual(initial.providers,[])
 assert.deepEqual((await engine.rpc('model/list')).data,[])
 const beforeCustom=inventoryCalls
 assert.equal(initial.multipleModels,true)
 await assert.rejects(engine.rpc('hermes/provider/save',{...params,baseURL:'http://api.example.com/v1'}))
 const saved=await engine.rpc('hermes/provider/save',{...params,models:['some-model','google/gemini-flash','some-model']})
 assert.match(saved.savedID,/^openedchat-[0-9a-f]{32}$/)
 assert.equal(saved.providers[0].active,true);assert.equal(saved.providers[0].hasKey,true)
 assert.deepEqual(saved.providers[0].models,['some-model','google/gemini-flash'])
 assert.deepEqual((await engine.rpc('model/list')).data.map(x=>x.model),[saved.savedID+'/some-model',saved.savedID+'/google/gemini-flash'])
 assert.equal(inventoryCalls,beforeCustom)
 const choices=await engine.rpc('egm/options',{cwd:project})
 assert.deepEqual(choices.routes.map(x=>x.model),['some-model','google/gemini-flash'])
 assert.doesNotMatch(JSON.stringify(choices),/https:|mock-review-secret|test-secret/)
 await assert.rejects(engine.rpc('egm/start',{cwd:project,reviewerId:choices.routes[1].id,evidence:'approved evidence',requestId:randomUUID(),confirmed:false}))
 await assert.rejects(engine.rpc('egm/start',{cwd:project,reviewerId:'unknown',evidence:'approved evidence',requestId:randomUUID(),confirmed:true}))
 assert.deepEqual(choices.routes.map(x=>x.host),['api.example.com','api.example.com'])
 // A key rotated outside Opened Chat at the same endpoint invalidates the old selection.
 writeFileSync(resolve(dir,'review-key.txt'),'rotated-review-secret')
 await assert.rejects(engine.rpc('egm/start',{cwd:project,reviewerId:choices.routes[1].id,evidence:'approved evidence',requestId:randomUUID(),confirmed:true}))
 assert.equal(reviewCall,undefined)
 const refreshedChoices=await engine.rpc('egm/options',{cwd:project})
 assert.notEqual(refreshedChoices.routes[1].id,choices.routes[1].id)
 assert.doesNotMatch(JSON.stringify(refreshedChoices),/rotated-review-secret/)
 const review=await engine.rpc('egm/start',{cwd:project,reviewerId:refreshedChoices.routes[1].id,evidence:'approved evidence',requestId:randomUUID(),confirmed:true})
 await new Promise(ok=>setImmediate(ok))
 assert.equal(reviewCall.evidence,'approved evidence')
 assert.deepEqual(reviewCall.route,{label:'Test endpoint',model:'google/gemini-flash',baseURL:'https://api.example.com/v1',key:'rotated-review-secret',mode:'chat_completions'})
 const reviewed=await engine.rpc('egm/status',{cwd:project,id:review.id})
 assert.equal(reviewed.result,'mocked findings')
 assert.doesNotMatch(JSON.stringify(reviewed),/mock-review-secret|api\.example/)
 await assert.rejects(engine.rpc('egm/status',{cwd:dir,id:review.id}))
 const nativeConfig=JSON.parse((await import('node:fs')).readFileSync(resolve(dir,'native.json'),'utf8'))
 // Native public metadata that accidentally contains the current credential
 // is never published by the review options, including sidecar models.
 const unsafeConfig=JSON.parse(JSON.stringify(nativeConfig))
 unsafeConfig[0].name='Label rotated-review-secret'
 writeFileSync(resolve(dir,'native.json'),JSON.stringify(unsafeConfig))
 const privateOptions=await engine.rpc('egm/options',{cwd:project})
 assert.deepEqual(privateOptions.routes,[])
 assert.doesNotMatch(JSON.stringify(privateOptions),/rotated-review-secret/)
 writeFileSync(resolve(dir,'native.json'),JSON.stringify(nativeConfig))

 assert.equal(nativeConfig[0].discover_models,false)
 assert.deepEqual(nativeConfig[0].models,['some-model','google/gemini-flash'])
 const {readFileSync}=await import('node:fs')
 const sidecar=readFileSync(resolve(dir,'state','hermes-provider-models.json'),'utf8')
 assert.doesNotMatch(sidecar,/test-secret|api_key/)
 const reopened=await createHermesEngine({cwd:project,stateDir:resolve(dir,'state'),env:{HOME:dir,PATH:process.env.PATH,OPENED_HERMES_MANAGE_GATEWAY:'1',OPENED_HERMES_SOURCE:source,OPENED_HERMES_PYTHON:python,OPENED_HERMES_API_KEY:'local-test-key',OPENED_HERMES_API_URL:'http://127.0.0.1:'+server.address().port,OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1'}})
 assert.deepEqual((await reopened.rpc('model/list')).data.map(x=>x.model),[saved.savedID+'/some-model',saved.savedID+'/google/gemini-flash'])
 reopened.close()
 assert.doesNotMatch(JSON.stringify(saved),/test-secret|never-serialize|api_key_preview/)
 await assert.rejects(engine.rpc('hermes/provider/save',{...params,id:saved.savedID,baseURL:'https://different.example.com/v1',key:''}))
 const edited=await engine.rpc('hermes/provider/save',{...params,id:saved.savedID,name:'Edited',key:''})
 assert.equal(edited.providers[0].name,'Edited')
 assert.equal(edited.providers[0].hasKey,true)
 // Native Hermes leaves the previous model map entry behind, but the
 // application settings must never advertise it after the owner removes it.
 assert.deepEqual(JSON.parse(readFileSync(resolve(dir,'native.json'),'utf8'))[0].models,['some-model','google/gemini-flash'])
 assert.deepEqual((await engine.rpc('model/list')).data.map(x=>x.model),[saved.savedID+'/some-model'])
 assert.equal(inventoryCalls,beforeCustom)
 const second=await engine.rpc('hermes/provider/save',{...params,name:'Second provider',activate:false,model:'vendor/model-v2'})
 assert.equal(second.providers.find(x=>x.id===second.savedID).active,false)
 assert.deepEqual((await engine.rpc('model/list')).data.map(x=>x.model),[saved.savedID+'/some-model',second.savedID+'/vendor/model-v2'])
 const active=await engine.rpc('hermes/provider/select',{id:second.savedID});assert.equal(active.providers.find(x=>x.id===second.savedID).active,true)
 const deleted=await engine.rpc('hermes/provider/delete',{id:second.savedID});assert.equal(deleted.providers.length,1)
 const actual=(await engine.rpc('model/list')).data
 // Deleting an endpoint leaves only the other exact named declaration.
 assert.deepEqual(actual.map(x=>x.model),[saved.savedID+'/some-model'])
 await engine.rpc('hermes/provider/select',{id:saved.savedID})
 const model=(await engine.rpc('model/list')).data[0]
 assert.equal(model.model,saved.savedID+'/some-model')
 assert.equal(model.displayName,'some-model')
 const {thread}=await engine.rpc('thread/start',{cwd:project})
 const tp={threadId:thread.id,cwd:project,model:model.model,input:[{type:'text',text:'test'}],sandboxPolicy:{type:'dangerFullAccess'}}
 await assert.rejects(engine.rpc('turn/start',{...tp,model:saved.savedID+'/google/gemini-flash'}),/Choose an advertised model/)
 await assert.rejects(engine.rpc('turn/start',{...tp,model:second.savedID+'/vendor/model-v2'}),/Choose an advertised model/)
 await engine.rpc('turn/start',tp)
 assert.equal(submitted.provider,saved.savedID);assert.equal(submitted.model,'some-model')
 assert.deepEqual(effectiveRoute,{baseURL:'https://api.example.com/v1',model:'some-model'})
 // Use a separate test engine's state for the Groq route; no mutation during a running turn.
 // A previous provider may have discover_models:true and a stored list
 // of automatically found IDs. The old list is never admitted as selected.
 const legacy=JSON.parse(readFileSync(resolve(dir,'native.json'),'utf8'))
 legacy[0].discover_models=true
 legacy[0].models=Array.from({length:150},(_,i)=>'unselected-'+i)
 writeFileSync(resolve(dir,'native.json'),JSON.stringify(legacy))
 const gr=await createHermesEngine({cwd:project,stateDir:resolve(dir,'groqstate'),env:{HOME:dir,PATH:process.env.PATH,OPENED_HERMES_MANAGE_GATEWAY:'1',OPENED_HERMES_SOURCE:source,OPENED_HERMES_PYTHON:python,OPENED_HERMES_API_KEY:'local-test-key',OPENED_HERMES_API_URL:'http://127.0.0.1:'+server.address().port,OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1'}})
 t.after(()=>gr.close())
 const groq=await gr.rpc('hermes/provider/save',{...params,name:'Groq',model:'gpt-oss-20b',baseURL:'https://api.groq.com/openai/v1',models:['gpt-oss-20b','openai/gpt-oss-20b','openai/gpt-oss-120b']})
 groqID=groq.savedID
 const catalog=(await gr.rpc('model/list')).data
 const groqCatalog=catalog.filter(x=>x.openedProviderID===groqID)
 assert.deepEqual(groqCatalog.map(x=>x.displayName),['openai/gpt-oss-20b','openai/gpt-oss-120b'])
 assert.equal(groqCatalog[0].openedProviderName,'Groq')
 assert.deepEqual(groqCatalog[0].supportedReasoningEfforts.map(x=>x.reasoningEffort),['low','medium','high'])
 assert.equal(groqCatalog[0].additionalSpeedTiers,undefined)
 assert.equal(inventoryCalls,beforeCustom)
 assert.deepEqual(catalog.filter(x=>x.openedProviderID===saved.savedID).map(x=>x.displayName),['some-model'])
 // Groq is globally active, but submitting the other provider must route
 // to that exact endpoint, not the global default or a same-named model.
 const otherThread=(await gr.rpc('thread/start',{cwd:project})).thread
 const ot={threadId:otherThread.id,cwd:project,model:saved.savedID+'/some-model',input:[{type:'text',text:'route test'}],sandboxPolicy:{type:'dangerFullAccess'}}
 await assert.rejects(gr.rpc('turn/start',{...ot,model:groqID+'/some-model'}),/Choose an advertised model/)
 await assert.rejects(gr.rpc('turn/start',{...ot,model:saved.savedID+'/unselected-10'}),/Choose an advertised model/)
 await gr.rpc('turn/start',ot)
 assert.equal(submitted.provider,saved.savedID)
 assert.deepEqual(effectiveRoute,{baseURL:'https://api.example.com/v1',model:'some-model'})
 const gt=(await gr.rpc('thread/start',{cwd:project})).thread
 const gp={threadId:gt.id,cwd:project,model:groqCatalog[1].model,input:[{type:'text',text:'test'}],sandboxPolicy:{type:'dangerFullAccess'}}
 await assert.rejects(gr.rpc('turn/start',{...gp,effort:'none'}),/reasoning setting/)
 await gr.rpc('turn/start',gp)
 assert.equal(submitted.provider,groqID);assert.equal(submitted.model,'openai/gpt-oss-120b')
 assert.deepEqual(effectiveRoute,{baseURL:'https://api.groq.com/openai/v1',model:'openai/gpt-oss-120b'})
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

test('Hermes native OAuth projects only verified supported device and PKCE, cancels bounded sessions, never exports secrets',async t=>{
 const {writeFileSync}=await import('node:fs')
 const {resolve}=await import('node:path')
 const dir=mkdtempSync(tmpdir()+'/hermes-oauth-'),project=resolve(dir,'work'),source=resolve(dir,'source'),router=resolve(source,'hermes_cli','web_routers')
 mkdirSync(project);mkdirSync(router,{recursive:true})
 t.after(()=>rmSync(dir,{recursive:true,force:true}))
 writeFileSync(resolve(source,'hermes_cli','web_server_oauth.py'),'import threading\n_oauth_sessions={}\n_oauth_sessions_lock=threading.Lock()\n')
 writeFileSync(resolve(router,'oauth.py'),`
from hermes_cli.web_server_oauth import _oauth_sessions
from pathlib import Path
from os import environ
def connected():
    return Path(environ["HOME"],"native-connected").exists()
async def list_oauth_providers():
    return {"providers":[{"id":p,"flow":f,"status":{"logged_in":connected() and p=="openrouter","token_preview":"secret-preview"}} for p,f in [("nous","device_code"),("openrouter","pkce"),("anthropic","external"),("unknown","pkce"),("xai-oauth","device_code")]]}
async def _start_device_code_flow(provider_id,profile=None):
    _oauth_sessions["native-session"]={"provider":provider_id,"status":"pending"}
    return {"session_id":"native-session","verification_url":"https://auth.nousresearch.com/verify" if provider_id=="nous" else "https://evil.example/","user_code":"ABCD-1234","expires_in":30,"access_token":"secret-token"}
async def poll_oauth_session(provider_id,session_id,profile=None,wait=0):
    return {"status":_oauth_sessions[session_id]["status"],"account_email":"secret@example.invalid"}
`)
 writeFileSync(resolve(router,'oauth_pkce.py'),`
from hermes_cli.web_server_oauth import _oauth_sessions
from pathlib import Path
from os import environ
async def start(provider_id,profile):
    _oauth_sessions["native-session"]={"provider":provider_id,"status":"pending"}
    return {"session_id":"native-session","auth_url":"https://openrouter.ai/auth?state=synthetic","expires_in":30,"access_token":"secret-token"}
async def submit(sess,code):
    sess["status"]="approved"
    if code=="provider-approved":Path(environ["HOME"],"native-connected").touch()
def close(sess):
    pass
`)
 const server=createServer((req,res)=>{
   const body=req.url==='/v1/capabilities'?{platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true,run_events_sse:true}}:req.url==='/api/model/options'?{providers:[{slug:'openrouter',models:['native-model']}]}:{data:[]}
   res.setHeader('Content-Type','application/json');res.end(JSON.stringify(body))
 })
 await new Promise(ok=>server.listen(0,'127.0.0.1',ok));t.after(()=>server.close())
 const engine=await createHermesEngine({cwd:project,stateDir:resolve(dir,'state'),env:{HOME:dir,OPENED_HERMES_SOURCE:source,OPENED_HERMES_PYTHON:'/usr/bin/python3',OPENED_HERMES_MANAGE_GATEWAY:'1',OPENED_HERMES_API_KEY:'test',OPENED_HERMES_API_URL:`http://127.0.0.1:${server.address().port}`}})
 t.after(()=>engine.close())
 const providers=await engine.rpc('oauth/providers')
 assert.deepEqual(providers.providers.map(p=>p.providerID),['nous','openrouter','xai-oauth'])
 assert.doesNotMatch(JSON.stringify(providers),/secret/)
 await assert.rejects(engine.rpc('oauth/start',{providerID:'nous',methodID:'native'}),/Confirm/)
 const start=p=>engine.rpc('oauth/start',{providerID:p,methodID:'native',confirmed:true})
 const proof=await start('nous')
 assert.equal(proof.stage,'pending');assert.equal(proof.userCode,'ABCD-1234');assert.equal(proof.needsCode,false)
 assert.doesNotMatch(JSON.stringify(proof),/native-session|secret/)
 assert.equal((await engine.rpc('oauth/status',{id:proof.id})).stage,'pending')
 await assert.rejects(start('openrouter'),/idle/)
 await assert.rejects(engine.rpc('oauth/cancel',{id:proof.id}),/Confirm/)
 assert.equal((await engine.rpc('oauth/cancel',{id:proof.id,confirmed:true})).stage,'cancelled')
 assert.equal((await engine.rpc('oauth/status',{id:proof.id})).stage,'cancelled')
 assert.equal((await start('xai-oauth')).stage,'failed')
 const bad=await start('openrouter')
 assert.equal(bad.needsCode,true)
 assert.equal((await engine.rpc('oauth/complete',{id:bad.id,code:'unverified',confirmed:true})).stage,'failed')
 const good=await start('openrouter')
 assert.equal((await engine.rpc('oauth/complete',{id:good.id,code:'provider-approved',confirmed:true})).stage,'connected')
 assert.equal((await engine.rpc('oauth/providers')).providers.find(p=>p.providerID==='openrouter').connected,true)
 await assert.rejects(engine.rpc('oauth/complete',{id:bad.id,code:'provider-approved',confirmed:true}),/not found/)
})

test('unchanged busy Hermes polls do not rewrite all history; actual approval/model and terminal changes do',async t=>{
  const {statSync,readFileSync}=await import('node:fs')
  const dir=mkdtempSync(tmpdir()+'/hermes-poll-writes-'),project=dir+'/project',stateDir=dir+'/state';mkdirSync(project)
  let response={status:'running'},polls=0
  const server=createServer((req,res)=>{
    let out
    if(req.url==='/v1/capabilities')out={platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true}}
    else if(req.url==='/api/model/options')out={providers:[{slug:'openrouter',models:['test-model']}]}
    else if(req.url==='/v1/runs')out={run_id:'run1'}
    else if(req.url==='/v1/runs/run1'){polls++;out=response}
    else {res.statusCode=404;out={}}
    req.resume();res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
  })
  await new Promise(ok=>server.listen(0,'127.0.0.1',ok))
  const env={OPENED_HERMES_API_KEY:'fake-test-key',OPENED_HERMES_API_URL:'http://127.0.0.1:'+server.address().port,OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1'}
  const engine=await createHermesEngine({cwd:project,stateDir,env})
  t.after(()=>{engine.close();server.close();rmSync(dir,{recursive:true,force:true})})
  const {thread}=await engine.rpc('thread/start',{cwd:project})
  await engine.rpc('turn/start',{threadId:thread.id,cwd:project,model:'openrouter/test-model',input:[{type:'text',text:'hello'}],sandboxPolicy:{type:'dangerFullAccess'}})
  const file=stateDir+'/hermes-threads.json'
  const read=()=>engine.rpc('thread/read',{threadId:thread.id})
  const stamp=()=>{const st=statSync(file,{bigint:true});return [st.ino,st.mtimeNs]}
  const before=stamp()
  for(let i=0;i<20;i++)assert.equal((await read()).thread.turns[0].status,'inProgress')
  assert(polls>=20)
  assert.deepEqual(stamp(),before,'20 identical live polls must not rewrite the archive')
  response={status:'waiting_for_approval',runtime:{model:'actual-model'},approval:{request_id:'approve1',command:'echo hello',choices:['once','deny']}}
  const approval=(await read()).thread.turns[0]
  assert.equal(approval.openedApproval.requestID,'approve1');assert.equal(approval.openedActualModel,'actual-model')
  const afterApproval=stamp()
  assert.notDeepEqual(afterApproval,before)
  for(let i=0;i<10;i++)await read()
  assert.deepEqual(stamp(),afterApproval)
  response={status:'completed',output:'final answer'}
  assert.equal((await read()).thread.turns[0].items.find(i=>i.type==='agentMessage').text,'final answer')
  const saved=JSON.parse(readFileSync(file,'utf8'))[thread.id].turns[0]
  assert.equal(saved.status,'completed');assert.equal(saved.openedApproval,undefined)
  assert.notDeepEqual(stamp(),afterApproval)
})
