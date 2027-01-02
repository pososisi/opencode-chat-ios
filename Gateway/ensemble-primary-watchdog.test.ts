// Copy to tests/opened-primary-watchdog.test.ts in pinned/patched upstream.
import { expect, it, vi } from 'vitest'
import { AgentWatchdog } from '../lib/agent-watchdog'
import type { EnsembleTeam, EnsembleMessage } from '../types/ensemble'

it('solo managed greeting remains live during 5 minutes of model silence, without a second paid prompt; actual dead pane fails', async () => {
  let now = Date.parse('2026-01-01T00:00:00.000Z')
  let exists = true
  const team: EnsembleTeam = {
    id:'team-1', name:'opened-chat-8f613f1d-8e32-4e80-a7bd-8aa51ace899c',description:'Шо ты?',status:'active',
    agents:[{agentId:'a',name:'codex-1',program:'codex',role:'lead',hostId:'local',status:'active',delivery:'delivered'}],
    createdBy:'test',createdAt:new Date(now).toISOString(),feedMode:'live',agentsExplicit:true
  }
  const sendKeys=vi.fn(async()=>{}),pasteFromFile=vi.fn(async()=>{}),replaceAgent=vi.fn(async()=>false),failure=vi.fn()
  const appended: EnsembleMessage[]=[]
  const watchdog=new AgentWatchdog({
    loadTeams:()=>[team],getMessages:()=>[],appendMessage:(_,m)=>appended.push(m),
    getRuntime:()=>({sendKeys,pasteFromFile,getForegroundCommand:async()=> 'codex'}),
    resolveAgentProgram:()=>({inputMethod:'sendKeys'}),isSelf:()=>true,getHostById:()=>undefined,
    postRemoteSessionCommand:async()=>{},collabDeliveryFile:()=>'/tmp/unused',
    replacementEnabled:()=>false,sessionExists:async()=>exists,replaceAgent,
    onTeamUnreachable: failure, now:()=>now,nudgeAfterMs:90000,pollIntervalMs:60000
  })
  try {
    for(let i=0;i<10;i++){now+=30000;await watchdog.poll()}
    expect(sendKeys).not.toHaveBeenCalled()
    expect(pasteFromFile).not.toHaveBeenCalled()
    expect(replaceAgent).not.toHaveBeenCalled()
    expect(team.agents[0].status).toBe('active')
    exists=false
    await watchdog.poll()
    expect(team.agents[0].status).toBe('failed')
    expect(failure).toHaveBeenCalled()
  } finally {watchdog.stop()}
})
