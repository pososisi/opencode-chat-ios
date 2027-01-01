import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtempSync,mkdirSync,rmSync,writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {setTimeout as wait} from 'node:timers/promises'
import {createEnsembleEngine} from './ensemble-engine.mjs'

function fixture(t,requestOverride,initial){
 const dir=mkdtempSync(tmpdir()+'/ensemble-latency-'),project=dir+'/work',state=dir+'/state'
 mkdirSync(project);mkdirSync(state)
 if(initial)writeFileSync(state+'/ensemble-threads.json',JSON.stringify(initial(project)))
 const engine=createEnsembleEngine({cwd:project,stateDir:state,env:{OPENED_ENSEMBLE_PROGRAMS:'codex,claude',OPENED_ENSEMBLE_ALLOW_NATIVE_TOOLS:'1'},requestOverride})
 t.after(()=>{engine.close();rmSync(dir,{recursive:true,force:true})})
 return {engine,project}
}
test('synthetic launch and full-answer publication are separately timed, with no token pacing at Gateway',async t=>{
 const answer='A complete snapshot. '.repeat(585), calls=[]
 const {engine,project}=fixture(t,async(path,method='GET')=>{
  calls.push({path,method})
  if(method==='POST'){await wait(100);return {team:{id:'team-one'}}}
  await wait(150)
  return {team:{id:'team-one',status:'active'},messages:[{id:'reply',from:'codex-1',content:answer,to:'user'}]}
 })
 const {thread}=await engine.rpc('thread/start',{cwd:project,model:'codex+claude'})
 const a=performance.now()
 await engine.rpc('turn/start',{threadId:thread.id,model:'codex+claude',input:[{type:'text',text:'Hi'}],sandboxPolicy:{type:'dangerFullAccess'}})
 const launch=performance.now()-a,b=performance.now()
 const turn=(await engine.rpc('thread/read',{threadId:thread.id})).thread.turns[0]
 const publication=performance.now()-b
 assert(launch>=90);assert(publication>=140)
 assert.equal(turn.items.find(x=>x.id==='reply').text,answer)
 assert.deepEqual(calls.map(x=>x.method),['POST','GET'])
 t.diagnostic('Injected delays only: launch '+Math.round(launch)+'ms, full snapshot '+Math.round(publication)+'ms, '+answer.length+' chars')
})
test('verified direct turn shows only user replies and actual per-member evidence; no duplicate or late summary',async t=>{
 const stamp='2026-12-31T00:00:00Z',turnID='8f613f1d-8e32-4e80-a7bd-8aa51ace899c'
 const row=(id,from,to,content)=>({id,from,to,content,timestamp:stamp})
 const agents=[
  {name:'codex-1',role:'lead',program:'codex',agentId:'agent-1',status:'active',delivery:'confirmed'},
  {name:'claude-2',role:'worker',program:'claude',agentId:'agent-2',status:'active',delivery:'confirmed'}
 ]
 let reads=0
 const {engine}=fixture(t,async()=>{
  reads++
  return {team:{id:'team-one',name:'opened-chat-'+turnID,status:'disbanded',completedAt:stamp,agents,result:{summary:'duplicated summary'}},messages:[
   row('launch','ensemble','team','codex-1 (verified @ local) has joined #opened-chat-'+turnID),
   row('coord','claude-2','codex-1','private coordination'),
   row('done-worker','claude-2','user','<<COLLAB_DONE>>'),
   row('answer','codex-1','user','Привет! Как ты? <<COLLAB_DONE>>'),
   row('unverified','unknown','user','Not a team member')
  ]}
 },cwd=>({'thread-one':{id:'thread-one',cwd,model:'codex+claude',turns:[{id:turnID,model:'codex+claude',openedTeam:'Codex + Claude',teamId:'team-one',status:'inProgress',openedDirectChat:true,items:[]}]}}))
 const turn=(await engine.rpc('thread/read',{threadId:'thread-one'})).thread.turns[0]
 assert.deepEqual(turn.items.filter(x=>x.type==='agentMessage').map(x=>x.text),['Привет! Как ты?'])
 assert.equal(turn.openedFinalPending,undefined);assert.equal(turn.status,'completed')
 const events=turn.items.filter(x=>x.type==='ensembleAgentEvent')
 assert.deepEqual(new Set(events.map(x=>x.openedPhase)),new Set(['launch','delivery','coordination','reply','completion']))
 assert.deepEqual(new Set(events.map(x=>x.openedMember)),new Set(['codex-1','claude-2']))
 assert.equal(events.filter(x=>x.openedPhase==='completion').length,2)
 assert.equal(turn.items.some(x=>['commandExecution','fileChange'].includes(x.type)),false)
 await engine.rpc('thread/read',{threadId:'thread-one'});assert.equal(reads,1)
})
