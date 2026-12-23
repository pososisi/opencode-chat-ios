import test from 'node:test'
import assert from 'node:assert/strict'
import { buildAgentInstructions, openedMenuCatalog, openedMenuProposal, menuTools, openedMenuReceiptContext } from './agent-instructions.mjs'

test('only real enabled flags appear, no credential-bearing records', () => {
  const text=buildAgentInstructions({ dynamicTools:true, enabled:{ exa:true, openai:true, juice:false, brave:{key:'secret'}, tavily:true } })
  assert.match(text,/opened_web_search/)
  assert.match(text,/opened_generate_image/)
  assert.match(text,/provider one of openai/)
  assert.match(text,/provider one of tavily/)
  assert.match(text,/\[\[xtool-setup\]\]/)
  assert.doesNotMatch(text,/opened_design|provider one of brave|\bsecret\b/)
})
test('no tools advertised when not available; markers only for real configured tool',()=>{
  const alt=buildAgentInstructions({confirmedTools:true,enabled:{juice:true}})
  assert.match(alt,/\[\[opened-tool: {"tool":"opened_design","arguments":/)
  assert.doesNotMatch(alt,/opened_web_search/)
  assert.doesNotMatch(buildAgentInstructions({confirmedTools:true}),/\[\[opened-tool:/)
  assert.doesNotMatch(buildAgentInstructions({enabled:{exa:true}}),/opened_web_search/)
})

test('menu discovery is fixed, read-only and free of integration credentials',()=>{
  const text=buildAgentInstructions({dynamicTools:true,enabled:{exa:{key:'private-token'},codemagic:{token:'private-cm'}}})
  assert(!text.includes('private-token'))
  assert(!text.includes('private-cm'))
  assert.match(text,/opened_list_actions/)
  assert.match(text,/opened_propose_menu/)
  assert.deepEqual(menuTools.map(x=>x.name),['opened_list_actions','opened_propose_menu'])
  const catalog=openedMenuCatalog()
  assert(catalog.actions.some(a=>a.action==='github-bind'))
  assert(catalog.actions.find(a=>a.action==='connect').services.includes('codemagic'))
})
test('menu proposals allow only known actions, services and validated repository identifiers',()=>{
  const examples=[
    {action:'list'},{action:'connect',service:'codemagic'},
    {action:'settings',service:'exa'},{action:'settings',service:'models'},
    {action:'connect',service:'plugins'},{action:'connect',service:'plugins',plugin:'example-plugin'},
    {action:'github-bind',repo:'owner/repo'},{action:'codemagic-bind'}
  ]
  for(const args of examples) assert.equal(openedMenuProposal(args),'[[opened-menu: '+JSON.stringify(args)+']]')
  for(const args of [
    {action:'install',service:'xtool'},{action:'connect',service:'https://notallowed'},
    {action:'connect',service:'models'},{action:'settings',service:'unknown'},
    {action:'github-bind',repo:'https://github.com/owner/repo'},
    {action:'github-bind',repo:'owner/..'},{action:'github-bind',repo:'owner/repo\nsecret'},
    {action:'list',token:'secret'},{action:'list',repo:'owner/repo'},
    {action:'connect',service:'codemagic',key:'secret'},{action:'connect',service:'exa',plugin:'example-plugin'},
    {action:'connect',service:'plugins',plugin:'https://bad.test'},{action:'connect',service:'plugins',plugin:'test\n'},null,[],{}
  ]) assert.throws(()=>openedMenuProposal(args))
})


test('catalog omits unavailable plugin and build-card destinations', () => {
  const alt = openedMenuCatalog('hermes')
  assert(!alt.actions.find(a=>a.action==='settings').services.includes('plugins'))
  assert(!alt.legacy.includes('[[start-codemagic-build]]'))
  assert(openedMenuCatalog('opencode').legacy.includes('[[start-codemagic-build]]'))
})


test('client menu statuses are bounded, allowlisted and cannot inject credentials or instructions',()=>{
  const text=openedMenuReceiptContext([
    {service:'exa',state:'configured'},
    {service:'plugins',state:'installed'},
    {service:'plugins',state:'verified',plugin:'example-plugin'},
    {service:'exa',state:'configured',plugin:'not-a-plugin'},
    {service:'github-bind',state:'verified'},
    {service:'exa',state:'enabled'},
    {service:'not allowed private secret',state:'verified'},
    {service:'github',state:'leak key'},
    {service:'xtool',state:'verified',token:'private secret'}])
  assert.match(text,/"service":"exa","state":"enabled"/)
  assert.match(text,/"service":"plugins","state":"installed"/)
  assert.match(text,/"service":"plugins","state":"verified","plugin":"example-plugin"/)
  assert.doesNotMatch(text,/not-a-plugin/)
  assert.match(text,/"service":"github-bind","state":"verified"/)
  assert.doesNotMatch(text,/private secret|leak key|"state":"configured"|"service":"xtool"/)
  assert.equal(openedMenuReceiptContext({service:'exa',state:'enabled'}),'')
  assert.equal(openedMenuReceiptContext(Array(64).fill(null).concat({service:'exa',state:'enabled'})),'')
})

test('every enabled or disabled integration is described before connection, with engine-specific plugin names', () => {
  for (const engine of ['codex','opencode','claude','hermes']) {
    const catalog = openedMenuCatalog(engine)
    const services = catalog.actions.find(a=>a.action==='connect').services
    assert.deepEqual(Object.keys(catalog.descriptions).sort(),services.slice().sort())
    for(const service of services) assert(catalog.descriptions[service].length>20)
    const context=buildAgentInstructions({engine,enabled:{}})
    assert.match(context,/Independent web index/)
    assert.match(context,/Cloud CI for mobile applications/)
    if(engine==='codex') assert.match(context,/Installed GPT plugins/)
    else if(engine==='opencode') assert.match(context,/existing OpenCode MCP tools/i)
    else {
      assert(!services.includes('plugins'))
      assert(!Object.hasOwn(catalog.descriptions,'plugins'))
    }
  }
})

test('all engines request a contextual title only in the successful first reply', () => {
  for (const engine of ['codex','claude','hermes','opencode']) {
    const instructions=buildAgentInstructions({engine})
    assert.match(instructions,/first successful final answer/)
    assert.match(instructions,/\[\[opened-title:/)
    assert.match(instructions,/do not copy or concatenate messages/i)
    assert.match(instructions,/failed, incomplete, or subsequent replies/)
  }
})
