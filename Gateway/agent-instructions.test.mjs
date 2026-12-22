import test from 'node:test'
import assert from 'node:assert/strict'
import { buildAgentInstructions } from './agent-instructions.mjs'

test('only real enabled flags appear, no credential-bearing records', () => {
  const text=buildAgentInstructions({ dynamicTools:true, enabled:{ exa:true, openai:true, juice:false, brave:{key:'secret'}, tavily:true } })
  assert.match(text,/opened_web_search/)
  assert.match(text,/opened_generate_image/)
  assert.match(text,/provider one of openai/)
  assert.match(text,/provider one of tavily/)
  assert.match(text,/\[\[xtool-setup\]\]/)
  assert.doesNotMatch(text,/opened_design|\bbrave\b|\bsecret\b/)
})
test('no tools advertised when not available; markers only for real configured tool',()=>{
  const alt=buildAgentInstructions({confirmedTools:true,enabled:{juice:true}})
  assert.match(alt,/\[\[opened-tool: {"tool":"opened_design","arguments":/)
  assert.doesNotMatch(alt,/opened_web_search/)
  assert.doesNotMatch(buildAgentInstructions({confirmedTools:true}),/\[\[opened-tool:/)
  assert.doesNotMatch(buildAgentInstructions({enabled:{exa:true}}),/opened_web_search/)
})
