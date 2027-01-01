// Copy to tests/opened-chat-completion.test.ts in pinned/patched upstream
// Ensemble checkout (8865e43). Run with npm test -- --run <test>.
// Mock setup derives from the upstream MIT-licensed explicit-done-contract test.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { afterEach, beforeEach, expect, it, vi } from 'vitest'
import type { BrainEvent } from '../lib/brain-hooks'

let root: string
let service: typeof import('../services/ensemble-service')
let registry: typeof import('../lib/ensemble-registry')
const events = vi.fn(async (_event: BrainEvent) => {})
const mocked = ['agent-runtime', 'agent-spawner', 'agent-watchdog', 'hosts-config', 'memory-export', 'brain-hooks']
beforeEach(async () => {
  vi.resetModules()
  vi.useFakeTimers()
  root = fs.mkdtempSync(path.join(os.tmpdir(), 'done-contract-'))
  vi.stubEnv('ENSEMBLE_DATA_DIR', root)
  vi.stubEnv('COLLAB_RUNTIME_ROOT', path.join(root, 'runtime'))
  vi.stubEnv('ENSEMBLE_CONFIG', path.join(root, 'missing'))
  vi.stubEnv('ENSEMBLE_MAX_TEAM_MINUTES', '')
  vi.stubEnv('ENSEMBLE_CREATED_BY', 'test')
  events.mockClear()
  vi.doMock('../lib/brain-hooks', () => ({ emitEvent: events, runPlan: vi.fn(), runRoster: vi.fn() }))
  vi.doMock('../lib/agent-watchdog', () => ({ AgentWatchdog: class { stop() {} } }))
  vi.doMock('../lib/agent-runtime', () => ({ getRuntime: () => ({ sessionExists: async () => false }) }))
  vi.doMock('../lib/agent-spawner', () => ({ spawnLocalAgent: vi.fn(), spawnRemoteAgent: vi.fn(), postRemoteSessionCommand: vi.fn(), isRemoteSessionReady: vi.fn(), killLocalAgent: vi.fn(), killRemoteAgent: vi.fn(), getAgentTokenUsage: async () => 'unknown' }))
  vi.doMock('../lib/hosts-config', () => ({ isSelf: () => true, getSelfHostId: () => 'local', getHostById: () => undefined }))
  vi.doMock('../lib/memory-export', () => ({ checkMemoryEndpoint: async () => ({ ok: true }), exportObservation: async () => ({ ok: true }) }))
  service = await import('../services/ensemble-service')
  registry = await import('../lib/ensemble-registry')
})
afterEach(() => {
  vi.clearAllTimers()
  vi.useRealTimers()
  vi.unstubAllEnvs()
  for (const name of mocked) vi.doUnmock(`../lib/${name}`)
  fs.rmSync(root, { recursive: true, force: true })
})

const teamName = 'opened-chat-8f613f1d-8e32-4e80-a7bd-8aa51ace899c'
function team(name = teamName) {
  const created = registry.createTeam({ name, description: 'Completion contract', agents: [{ program: 'codex' }, { program: 'mimo' }] })
  registry.updateTeam(created.id, { status: 'active', agents: created.agents.map(a => ({ ...a, status: 'active' })) })
  return created
}
function say(teamId: string, from: string, to: string, content: string) {
  registry.appendMessage(teamId, { id: String(registry.getMessages(teamId).length), teamId, from, to, content, type: 'chat', timestamp: new Date().toISOString() })
}
it('small talk does not force plan, greetings between agents, or tool calls', () => {
  const make = (agentIndex: number, team = teamName) => service.buildPromptPreview({
    teamId: 'team-id', teamName: team, description: 'Привет', agentName: agentIndex === 0 ? 'codex-1' : 'mimo-2',
    teammateNames: [agentIndex === 0 ? 'mimo-2' : 'codex-1'], agentIndex
  })
  expect(make(0)).toContain("Answer greetings, small talk, and simple questions directly")
  expect(make(1)).toContain("send only your own completion marker")
  expect(make(0)).not.toContain("After EVERY")
  expect(make(0)).toContain("codex-1 user")
  expect(make(1)).toContain("mimo-2 user")
  expect(make(0, 'general-team')).not.toContain("in Opened Chat.")
})
it('user-addressed final needs no repeat marker; concurrent snapshots clean up exactly once', async () => {
  const t = team(), [lead, worker] = t.agents.map(a => a.name)
  say(t.id, worker, 'user', '<<COLLAB_DONE>>')
  say(t.id, lead, 'user', 'Привет! Как ты?')
  say(t.id, lead, 'user', '<<COLLAB_DONE>>')
  service.getEnsembleTeam(t.id)
  service.getEnsembleTeam(t.id)
  await vi.advanceTimersByTimeAsync(100)
  expect(registry.getTeam(t.id)?.status).toBe('disbanded')
  expect(events.mock.calls.filter(([e]) => e.event === 'team_finished')).toHaveLength(1)
})
it('private follow-up after a marker requires its intended recipient to complete again', async () => {
  const t = team(), [lead, worker] = t.agents.map(a => a.name)
  say(t.id, worker, 'user', '<<COLLAB_DONE>>')
  say(t.id, lead, worker, 'Investigate the new failure')
  say(t.id, lead, 'user', '<<COLLAB_DONE>>')
  service.getEnsembleTeam(t.id)
  await vi.advanceTimersByTimeAsync(100)
  expect(registry.getTeam(t.id)?.status).toBe('active')
  say(t.id, worker, 'user', '<<COLLAB_DONE>>')
  service.getEnsembleTeam(t.id)
  await vi.advanceTimersByTimeAsync(100)
  expect(registry.getTeam(t.id)?.status).toBe('disbanded')
})
it('user final does not replace the lead completion marker', async () => {
  const t = team(), [lead, worker] = t.agents.map(a => a.name)
  say(t.id, worker, 'user', '<<COLLAB_DONE>>')
  say(t.id, lead, 'user', 'Привет!')
  service.getEnsembleTeam(t.id)
  await vi.advanceTimersByTimeAsync(100)
  expect(registry.getTeam(t.id)?.status).toBe('active')
})
