import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtempSync,mkdirSync,rmSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {nativeAccessMode} from './agent-instructions.mjs'
import {createEnsembleEngine} from './ensemble-engine.mjs'

test('native advisory permissions must never silently fall back to full access',()=>{
  for(const policy of ['readOnly','workspaceWrite','openedBlocked','unknown',undefined])
    assert.throws(()=>nativeAccessMode({type:policy},true),/explicit native/)
  for(const policy of ['openedAdvisoryPlan','dangerFullAccess'])
    assert.throws(()=>nativeAccessMode({type:policy},false),/explicit native/)
  assert.deepEqual(nativeAccessMode({type:'openedAdvisoryPlan'},true),{planning:true})
  assert.deepEqual(nativeAccessMode({type:'dangerFullAccess'},true),{planning:false})
})
test('Ensemble advisory planning uses a native team with explicit non-isolation instructions',async t=>{
  const home=mkdtempSync(join(tmpdir(),'opened-ensemble-access-'))
  const cwd=join(home,'work'),stateDir=join(home,'state');mkdirSync(cwd);mkdirSync(stateDir)
  const originalFetch=globalThis.fetch
  let launches=0,seen,writable
  t.after(()=>{globalThis.fetch=originalFetch;rmSync(home,{recursive:true,force:true})})
  globalThis.fetch=async(url,opts)=>{
    assert.equal(url,'http://127.0.0.1:23000/api/ensemble/teams')
    assert.equal(opts.method,'POST')
    launches++;seen=JSON.parse(opts.body)
    return new Response(JSON.stringify({team:{id:'mock-team'}}))
  }
  const engine=createEnsembleEngine({cwd,stateDir,env:{OPENED_ENSEMBLE_ALLOW_NATIVE_TOOLS:'1'},toolInstructions:async o=>{writable=o.writable;return ''}})
  const model=(await engine.rpc('model/list')).data[0].model
  const {thread}=await engine.rpc('thread/start',{cwd,model})
  const params={threadId:thread.id,cwd,model,input:[{type:'text',text:'Please implement X'}]}
  for(const policy of ['openedBlocked','readOnly','workspaceWrite'])
    await assert.rejects(engine.rpc('turn/start',{...params,sandboxPolicy:{type:policy}}),/explicit native/)
  assert.equal(launches,0)
  await engine.rpc('turn/start',{...params,sandboxPolicy:{type:'openedAdvisoryPlan'}})
  assert.equal(launches,1);assert.equal(writable,false)
  assert.match(seen.description,/OPENED CHAT ADVISORY PLAN/)
  assert.match(seen.description,/not operating-system isolation/)
  assert.equal(seen.agents.length,2)
})

test('managed Ensemble reports missing agent CLIs and refuses a team before launch',async t=>{
  const home=mkdtempSync(join(tmpdir(),'opened-ensemble-preflight-'))
  const cwd=join(home,'work'),stateDir=join(home,'state');mkdirSync(cwd);mkdirSync(stateDir)
  t.after(()=>rmSync(home,{recursive:true,force:true}))
  const engine=createEnsembleEngine({cwd,stateDir,env:{OPENED_ENSEMBLE_ALLOW_NATIVE_TOOLS:'1',OPENED_ENSEMBLE_MANAGED:'1',PATH:join(home,'missing'),HOME:home}})
  const roster=await engine.rpc('ensemble/memberStatus')
  assert.equal(roster.members.find(x=>x.program==='codex').state,'missingCLI')
  assert.equal(roster.members.find(x=>x.program==='claude').state,'missingCLI')
  const {thread}=await engine.rpc('thread/start',{cwd,model:'codex+claude'})
  await assert.rejects(engine.rpc('turn/start',{threadId:thread.id,cwd,model:'codex+claude',input:[{type:'text',text:'test'}],sandboxPolicy:{type:'dangerFullAccess'}}),/install the CLI/)
})
