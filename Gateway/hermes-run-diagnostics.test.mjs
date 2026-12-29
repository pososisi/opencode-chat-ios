import test from 'node:test'
import assert from 'node:assert/strict'
import {createServer} from 'node:http'
import {mkdtempSync,mkdirSync,rmSync,readFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {execFileSync} from 'node:child_process'
import {createHermesEngine,classifyHermesFailure} from './hermes-engine.mjs'

const pause=ms=>new Promise(r=>setTimeout(r,ms))
const fakeError='HTTP 500: model_temporarily_unavailable; attempts 17; waited 296.2s; api_key=gsk_abcdef012345678901234567; private prompt'
const expected={reason:'model_temporarily_unavailable',source:'api_sse',providerStatus:500}
test('classifier emits only known code and numeric status, never raw failure or answer text',()=>{
  assert.deepEqual(classifyHermesFailure({error:fakeError},'api_sse'),expected)
  assert.deepEqual(classifyHermesFailure({error:'Hermes run failed',output:'answer mentioning HTTP 500 and private data'}),{reason:'no_details',source:'api_poll'})
  assert.deepEqual(classifyHermesFailure({failure_reason:'arbitrary-secret-code',error:{message:'custom confidential details'}}),{reason:'no_details',source:'api_poll'})
  assert.deepEqual(classifyHermesFailure({failure_reason:'server_error',error:'Error code: 500 - {"code":"model_temporarily_unavailable", "key":"private"}'}),{reason:'model_temporarily_unavailable',source:'api_poll',providerStatus:500})
  assert.deepEqual(classifyHermesFailure({error:{message:'private prompt',code:'rate_limit',status_code:429}}),{reason:'rate_limit',source:'api_poll',providerStatus:429})
})

async function fixture(t,{managed=false,model="gemini-3.1-flash"}={}){
  const dir=mkdtempSync(join(tmpdir(),'hermes-diag88-')),project=join(dir,'project'),stateDir=join(dir,'state')
  mkdirSync(project)
  const control={status:{status:'running'},eventMode:'none',finishEvent:null,runNumber:0,submissionStatus:200}
  const mock=createServer(async(req,res)=>{
    let out={}
    if(req.url==='/v1/capabilities')out={platform:'hermes-agent',features:{run_submission:true,run_status:true,run_stop:true,run_events_sse:true}}
    else if(req.url==='/api/model/options')out={providers:[{slug:'Crazyrouter',models:[model]}]}
    else if(req.url==='/v1/runs'){
      let data='';for await(const chunk of req)data+=chunk
      control.session=JSON.parse(data).session_id;control.runNumber++
      res.statusCode=control.submissionStatus;out={run_id:'run-'+control.runNumber,status:'started'}
    }else if(/^\/v1\/runs\/run-\d+\/events$/.test(req.url)){
      const runID=req.url.split('/')[3]
      res.setHeader('Content-Type','text/event-stream')
      if(control.eventMode==='immediate')return res.end('event: run.failed\ndata: '+JSON.stringify({run_id:runID,error:fakeError})+'\n\n')
      if(control.eventMode==='late'){
        res.write(': keepalive\n\n')
        control.finishEvent=(id=runID)=>res.end('event: run.failed\ndata: '+JSON.stringify({run_id:id,error:fakeError})+'\n\n')
        return
      }
      return res.end()
    }else if(/^\/v1\/runs\/run-\d+\/stop$/.test(req.url)){control.status={status:'cancelled'};out={status:'stopping'}}
    else if(/^\/v1\/runs\/run-\d+$/.test(req.url)){out=control.status;if(control.status.http)res.statusCode=control.status.http}
    else res.statusCode=404
    res.setHeader('Content-Type','application/json');res.end(JSON.stringify(out))
  })
  await new Promise(ok=>mock.listen(0,'127.0.0.1',ok))
  const rows=new Map()
  const env={HOME:dir,PATH:process.env.PATH,OPENED_HERMES_API_URL:`http://127.0.0.1:${mock.address().port}`,OPENED_HERMES_API_KEY:'local-owner-secret',OPENED_HERMES_ALLOW_NATIVE_TOOLS:'1',...(managed?{OPENED_HERMES_MANAGE_GATEWAY:'1'}:{})}
  const options={cwd:project,stateDir,env,onRunDiagnostic:(key,row)=>rows.set(key,row)}
  const engine=await createHermesEngine(options)
  t.after(()=>{engine.close();mock.closeAllConnections();mock.close();rmSync(dir,{recursive:true,force:true})})
  const start=async()=>{
    const {thread}=await engine.rpc('thread/start',{cwd:project})
    const params={threadId:thread.id,cwd:project,model:'Crazyrouter/'+model,input:[{type:'text',text:'private prompt'}],sandboxPolicy:{type:'dangerFullAccess'}}
    const result=await engine.rpc('turn/start',params)
    const read=async()=> (await engine.rpc('thread/read',{threadId:thread.id})).thread.turns.at(-1)
    return {thread,turn:result.turn,read}
  }
  return {control,rows,start,dir,stateDir,engine,options}
}
test('generic poll cannot overwrite exact earlier SSE; terminal receipt kept separately and restored',async t=>{
  const f=await fixture(t)
  f.control.eventMode='immediate'
  const run=await f.start()
  await pause(75)
  f.control.status={status:'failed',error:'Hermes run failed'}
  const result=await run.read()
  assert.equal(result.status,'failed');assert.match(result.error.message,/HTTP 500:.*temporarily unavailable/)
  assert.equal(f.rows.size,1)
  const row=f.rows.get(run.turn.id)
  assert.equal(row.runState,'failed');assert.equal(row.stage,'runtime')
  assert.equal(row.selectedModel,'gemini-3.1-flash');assert.equal(row.selectedProvider,'Crazyrouter')
  assert.deepEqual(row.evidence,expected)
  assert.doesNotMatch(JSON.stringify(row),/private prompt|gsk_|local-owner-secret|run-1/)
  assert.doesNotMatch(JSON.stringify(result),/failureEvidence|runDiagnostic|requestedDiagnostic/)
  assert.equal((await run.read()).status,'failed');assert.equal(f.rows.size,1)
  f.engine.close();f.rows.clear()
  const restored=await createHermesEngine(f.options);restored.close()
  assert.deepEqual(f.rows.get(run.turn.id),row)
})
test('late SSE upgrades one exact failed runtime, and mismatched run id is ignored',async t=>{
  const f=await fixture(t);f.control.eventMode='late'
  const run=await f.start()
  for(let i=0;i<40&&!f.control.finishEvent;i++)await pause(10)
  f.control.status={status:'failed',error:'Hermes run failed'}
  assert.match((await run.read()).error.message,/No details/)
  const original=f.rows.get(run.turn.id)
  assert.equal(original.evidence.reason,'no_details')
  f.control.finishEvent()
  for(let i=0;i<40&&f.rows.get(run.turn.id).evidence.reason==='no_details';i++)await pause(10)
  assert.deepEqual(f.rows.get(run.turn.id).evidence,expected)
  assert.equal(f.rows.get(run.turn.id).durationMs,original.durationMs)
  assert.equal(f.rows.size,1);assert.match((await run.read()).error.message,/HTTP 500/)
  f.control.status={status:'running'};f.control.finishEvent=null
  const other=await f.start()
  for(let i=0;i<40&&!f.control.finishEvent;i++)await pause(10)
  f.control.status={status:'failed',error:'Hermes run failed'}
  await other.read();f.control.finishEvent('wrong-run')
  await pause(75)
  assert.equal(f.rows.get(other.turn.id).evidence.reason,'no_details')
})
test('distinct completed/interrupted/unknown/submission outcomes, exact runtime only when reported',async t=>{
  const f=await fixture(t)
  const completed=await f.start();f.control.status={status:'completed',output:'private output',runtime:{model:'openai/gpt-oss-20b',provider:'groq'}}
  await completed.read();const done=f.rows.get(completed.turn.id)
  assert.equal(done.runState,'completed');assert.equal(done.runtimeModel,'openai/gpt-oss-20b');assert.equal(done.runtimeProvider,'groq');assert.equal(done.selectedModel,'gemini-3.1-flash')
  assert.doesNotMatch(JSON.stringify(done),/private output/)
  f.control.status={status:'running'}
  const cancelled=await f.start();await f.engine.rpc('turn/interrupt',{threadId:cancelled.thread.id,turnId:cancelled.turn.id})
  await cancelled.read();assert.equal(f.rows.get(cancelled.turn.id).runState,'interrupted')
  f.control.status={status:'running'};const unknown=await f.start();f.control.status={http:404}
  assert.equal((await unknown.read()).status,'failed');const lost=f.rows.get(unknown.turn.id)
  assert.equal(lost.runState,'unknown');assert.equal(lost.stage,'status');assert.equal(lost.evidence.hermesStatus,404);assert.equal(lost.evidence.providerStatus,undefined)
  f.control.status={status:'running'};f.control.submissionStatus=503
  await assert.rejects(f.start(),/HTTP 503/)
  const last=[...f.rows.values()].at(-1)
  assert.equal(last.runState,'unknown');assert.equal(last.stage,'submission');assert.equal(last.evidence.hermesStatus,503);assert.equal(last.evidence.providerStatus,undefined)
})
test('managed canonical receipt reads only exact four-ID committed record; neighboring/foreign or mismatched runs never leak',async t=>{
  const f=await fixture(t,{managed:true})
  const run=await f.start()
  const home=join(f.dir,'.hermes');mkdirSync(home)
  const db=join(home,'state.db')
  const input={run:'run-1',session:run.thread.id,error:fakeError}
  execFileSync('python3',['-I','-c',`
import sqlite3,sys,json
x=json.load(sys.stdin); db=sqlite3.connect(sys.argv[1])
db.executescript("CREATE TABLE session_admissions(admission_id TEXT,request_id TEXT,principal_id TEXT,target_session_id TEXT,status TEXT,generation INTEGER); CREATE TABLE state_meta (key TEXT,value TEXT);")
for admission,run,principal,session,generation,error in [
  ('adm_exact', x['run'],'api',x['session'],3,x['error']),
  ('adm_other', 'run-2','api','different-thread',3,'HTTP 429: rate_limit_exceeded'),
  ('adm_foreign',x['run'],'cli',x['session'],3,'HTTP 401: invalid_api_key')
]:
 db.execute("INSERT INTO session_admissions VALUES(?,?,?,?,'terminal',?)",(admission,run,principal,session,generation))
 db.execute("INSERT INTO state_meta VALUES(?,?)",('gateway.admission.result.v1.'+admission,json.dumps({'result':{'failed':True,'error':error,'failure_reason':'server_error','messages':[{'content':'top secret history'}]}})))
db.commit(); db.close()
`,db],{input:JSON.stringify(input)})
  const before=readFileSync(db)
  f.control.status={status:'failed',error:'Hermes run failed',run_id:'run-1',session_id:run.thread.id,admission_id:'adm_exact',execution_generation:3}
  assert.match((await run.read()).error.message,/HTTP 500/)
  const receipt=f.rows.get(run.turn.id)
  assert.deepEqual(receipt.evidence,{...expected,source:'native_receipt'})
  assert.doesNotMatch(JSON.stringify(receipt),/top secret history|private prompt|gsk_|adm_exact|different-thread/)
  assert.deepEqual(readFileSync(db),before)
  f.control.status={status:'running'}
  const other=await f.start()
  f.control.status={status:'failed',error:'Hermes run failed',run_id:'run-2',session_id:other.thread.id,admission_id:'adm_other',execution_generation:3}
  assert.match((await other.read()).error.message,/No details/)
  assert.equal(f.rows.get(other.turn.id).evidence.reason,'no_details')
  assert.deepEqual(readFileSync(db),before)
})

test('model history retains requested and actual variant IDs without relaxing diagnostic redaction',async t=>{
  const f=await fixture(t,{model:'other/model:free'})
  const run=await f.start()
  assert.equal(run.turn.openedRequestedModel,'other/model:free')
  f.control.status={status:'completed',output:'ok',runtime:{model:'other/model:free@2026',provider:'router'}}
  const completed=await run.read()
  assert.equal(completed.openedRequestedModel,'other/model:free')
  assert.equal(completed.openedActualModel,'other/model:free@2026')
  assert.equal(completed.model,'other/model:free@2026')
  const row=f.rows.get(run.turn.id)
  assert.equal(row.selectedModel,undefined)
  assert.equal(row.runtimeModel,undefined)
  f.control.status={status:'running'}
  const second=await f.start()
  f.control.status={status:'completed',output:'ok',runtime:{model:'other/gsk_secret-key'}}
  const sanitized=await second.read()
  assert.equal(sanitized.openedRequestedModel,'other/model:free')
  assert.equal(sanitized.openedActualModel,undefined)
  assert.doesNotMatch(JSON.stringify(sanitized),/gsk_secret-key/)
})
