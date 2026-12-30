import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtempSync,mkdirSync,rmSync,writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {createEnsembleEngine} from './ensemble-engine.mjs'

test('Ensemble retains terminal messages and reconciles a late summary without resubmitting',async t=>{
 const dir=mkdtempSync(tmpdir()+'/ensemble-final-'),project=dir+'/work',state=dir+'/state'
 mkdirSync(project);mkdirSync(state)
 const originalFetch=globalThis.fetch
 let status='running',rows=[],summary,submissions=0,reads=0
 globalThis.fetch=async(input,options)=>{
   const url=new URL(input),method=options?.method||'GET'
   assert.equal(url.origin,'http://127.0.0.1:23000')
   let body
   if(url.pathname==='/api/ensemble/teams'&&method==='POST'){submissions++;body={team:{id:'team-one'}}}
   else if(url.pathname==='/api/ensemble/teams/team-one'){reads++;body={team:{id:'team-one',status,result:summary===undefined?{}:{summary}},messages:rows}}
   else throw Error('Unexpected fixture endpoint')
   return new Response(JSON.stringify(body),{status:200,headers:{'content-type':'application/json'}})
 }
 t.after(()=>{globalThis.fetch=originalFetch;rmSync(dir,{recursive:true,force:true})})
 const engine=createEnsembleEngine({cwd:project,stateDir:state,env:{OPENED_ENSEMBLE_PROGRAMS:'codex,claude',OPENED_ENSEMBLE_ALLOW_NATIVE_TOOLS:'1'}})
 t.after(()=>engine.close())
 const {thread}=await engine.rpc('thread/start',{cwd:project,model:'codex+claude'})
 await engine.rpc('turn/start',{threadId:thread.id,cwd:project,model:'codex+claude',input:[{type:'text',text:'test'}],sandboxPolicy:{type:'dangerFullAccess'}})
 status='completed'
 const early=(await engine.rpc('thread/read',{threadId:thread.id})).thread.turns[0]
 assert.equal(early.status,'completed');assert.equal(early.openedFinalPending,true);assert.equal(early.items.some(x=>x.type==='agentMessage'),false)
 rows=[{id:'message-one',from:'codex',content:'late agent answer'}]
 const late=(await engine.rpc('thread/read',{threadId:thread.id})).thread.turns[0]
 assert.equal(late.items.find(x=>x.id==='message-one').text,'late agent answer');assert.equal(late.openedFinalPending,true)
 rows=[];summary='final team summary'
 const merged=(await engine.rpc('thread/read',{threadId:thread.id})).thread.turns[0]
 assert.equal(merged.items.find(x=>x.id==='message-one').text,'late agent answer')
 assert.equal(merged.items.find(x=>x.id.endsWith('-summary')).text,'final team summary')
 assert.equal(merged.status,'completed');assert.equal(merged.openedFinalPending,undefined)
 const count=reads
 await engine.rpc('thread/read',{threadId:thread.id})
 assert.equal(reads,count);assert.equal(submissions,1)
})

test('Old completed Ensemble chats do not expose persisted system messages or control markers',async t=>{
 const dir=mkdtempSync(tmpdir()+'/ensemble-old-feed-'),project=dir+'/work',state=dir+'/state'
 mkdirSync(project);mkdirSync(state)
 const turn={id:'old-turn',status:'completed',model:'codex+claude',items:[
  {id:'system-old',type:'agentMessage',openedMember:'ensemble',text:'joined /private/internal/path'},
  {id:'real-old',type:'agentMessage',openedMember:'codex-1',text:'Real reply'},
  {id:'marker-old',type:'agentMessage',openedMember:'claude-2',text:'<<COLLAB_DONE>>'}
 ]}
 writeFileSync(state+'/ensemble-threads.json',JSON.stringify({'old-thread':{id:'old-thread',cwd:project,model:'codex+claude',turns:[turn]}}))
 const engine=createEnsembleEngine({cwd:project,stateDir:state,requestOverride:async()=>assert.fail('Completed history should stay local')})
 t.after(()=>{engine.close();rmSync(dir,{recursive:true,force:true})})
 const result=await engine.rpc('thread/read',{threadId:'old-thread'})
 assert.deepEqual(result.thread.turns[0].items.map(x=>x.id),['real-old'])
})
