import test from 'node:test'
import assert from 'node:assert/strict'
import { buildAgentInstructions, openedMenuCatalog, openedMenuCatalogScoped, openedMenuProposal, menuTools, openedMenuReceiptContext } from './agent-instructions.mjs'

test('integration context is compact and scoped catalog has actual status',()=>{
  const text=buildAgentInstructions({dynamicTools:true,enabled:{exa:true,openai:true,tavily:true}})
  assert(text.length<1800)
  assert.match(text,/opened_list_actions/)
  assert.doesNotMatch(text,/Semantic web search|provider one of/)
  const category=openedMenuCatalogScoped('codex',{category:'search'},{exa:true})
  assert(category.services.find(x=>x.id==='exa').configured)
  assert(!category.services.find(x=>x.id==='brave').configured)
  assert.match(openedMenuCatalogScoped('codex',{service:'exa'},{exa:true}).commands,/opened_web_search/)
  assert.match(openedMenuCatalogScoped('opencode',{service:'exa'},{}).commands,/web_search_exa/)
})
test('custom key and MCP proposals are read on demand',()=>{
  const text=buildAgentInstructions({dynamicTools:true})
  assert.doesNotMatch(text,/opened-key|opened-command|opened-mcp/)
  assert.match(openedMenuCatalogScoped('codex',{service:'custom'}).keyExample,/opened-key/)
  for(const engine of ['codex','claude','hermes','opencode'])assert.match(openedMenuCatalogScoped(engine,{service:'mcp'}).connectExample,/opened-mcp/)
})
test('menu discovery is fixed, read-only and free of integration credentials',()=>{
  const text=buildAgentInstructions({dynamicTools:true,enabled:{exa:{key:'private-token'},codemagic:{token:'private-cm'}}})
  assert(!text.includes('private-token'))
  assert(!text.includes('private-cm'))
  assert.match(text,/opened_list_actions/)
  assert.doesNotMatch(text,/Semantic web search/)
  assert.deepEqual(menuTools.map(x=>x.name),['opened_list_actions','opened_propose_menu'])
  const catalog=openedMenuCatalog()
  assert(catalog.actions.some(a=>a.action==='github-bind'))
  assert(catalog.actions.find(a=>a.action==='connect').services.includes('codemagic'))
})
test('menu proposals allow only known actions, services and validated repository identifiers',()=>{
  const examples=[
    {action:'list'},{action:'connect',service:'codemagic'},
    {action:'settings',service:'exa'},{action:'connect',service:'steel'},{action:'settings',service:'models'},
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
    assert.doesNotMatch(context,/Independent web index|Cloud CI for mobile applications/)
    assert.match(openedMenuCatalogScoped(engine,{service:'brave'}).description,/Independent web index/)
    assert.match(openedMenuCatalogScoped(engine,{service:'codemagic'}).description,/Cloud CI for mobile applications/)
    const categories=openedMenuCatalogScoped(engine).categories.map(c=>c.id)
    assert(categories.includes('mcp'))
    if(engine==='codex') assert.match(openedMenuCatalogScoped(engine,{service:'plugins'}).description,/Installed GPT plugins/)
    else assert(!categories.includes('plugins'))
    assert.match(openedMenuCatalogScoped(engine,{service:'mcp'}).cardConstructor.formExample,/opened-mcp-card/)
  }
})

test('all engines request a contextual title and retry a missing title marker', () => {
  for (const engine of ['codex','claude','hermes','opencode']) {
    const instructions=buildAgentInstructions({engine})
    assert.match(instructions,/first successful final answer/)
    assert.match(instructions,/\[\[opened-title:/)
    assert.match(instructions,/do not copy or concatenate messages/i)
    assert.match(instructions,/failed or incomplete replies/)
    assert.match(instructions,/retry on the next successful final answer/)
  }
})

test('Steel browser is discoverable and native bridge does not require confirmation for ordinary steps',()=>{
  assert.match(buildAgentInstructions({dynamicTools:true}),/connect","service":"steel"/)
  assert.match(buildAgentInstructions({confirmedTools:true,enabled:{steel:true},browserMode:'mcp'}),/mcp__steel__opened_list_actions/)
  assert.match(buildAgentInstructions({confirmedTools:true,enabled:{steel:true},browserMode:'cli',browserCommand:'node bridge.mjs'}),/node bridge.mjs/)
})

test('CLI-Hub exact slug, catalog and receipt work on all five engines without executing installs', () => {
  for (const engine of ['codex','opencode','claude','hermes','ensemble']) {
    assert(openedMenuCatalogScoped(engine).categories.some(x=>x.id==='cli'))
    const info=openedMenuCatalogScoped(engine,{service:'cli-hub'})
    assert.equal(info.configured,false)
    assert(info.tools.some(x=>x.slug==='shotcut'&&x.entry==='cli-anything-shotcut'))
    assert(info.tools.some(x=>x.slug==='libreoffice'))
    assert.match(info.commands,/check --help/i)
    assert.deepEqual(JSON.parse(info.example.slice('[[opened-menu: '.length,-2)), {action:'connect',service:'cli-hub',plugin:'shotcut'})
  }
  for (const bad of ['unknown', '../shotcut','shotcut;touch /tmp/file','safari','https://evil.test']) {
    assert.throws(()=>openedMenuProposal({action:'connect',service:'cli-hub',plugin:bad}))
  }
  const context=openedMenuReceiptContext([
    {service:'cli-hub',state:'installed',plugin:'shotcut'},
    {service:'cli-hub',state:'not-configured',plugin:'blender'},
    {service:'cli-hub',state:'installed',plugin:'unknown'},
    {service:'plugins',state:'verified',plugin:'shotcut'},
  ])
  assert.match(context,/"service":"cli-hub","state":"installed","plugin":"shotcut"/)
  assert.match(context,/"service":"cli-hub","state":"not-configured","plugin":"blender"/)
  assert.match(context,/"service":"plugins","state":"verified","plugin":"shotcut"/)
  assert.doesNotMatch(context,/"plugin":"unknown"/)
})

test('Telegram account catalog uses one engine-specific location and never claims authorization',()=>{
  const engines=['opencode','opencode-free','codex','claude','hermes','ensemble']
  for(const engine of engines){
    const native=engine==='opencode-free'?'opencode':engine
    const category=openedMenuCatalogScoped(native,{category:'accounts'},{},engine)
    assert.deepEqual(category.services.map(x=>x.id),['telegram'])
    const tg=openedMenuCatalogScoped(native,{service:'telegram'},{},engine)
    assert.equal(tg.configured,false)
    assert(tg.commands.includes('/accounts/'+engine+'/telegram/tg'))
    assert(tg.commands.includes('/accounts/'+engine+'/telegram/gotd.cli.yaml'))
    assert.match(tg.commands,/explicit owner confirmation/)
    assert.match(tg.commands,/create a separate Telegram account/)
    assert.match(tg.commands,/never send tdata/)
    for(const other of engines.filter(x=>x!==engine))assert(!tg.commands.includes('/accounts/'+other+'/telegram/'))
    assert.equal(tg.connect,'[[opened-menu: {"action":"connect","service":"telegram"}]]')
  }
  assert.throws(()=>openedMenuProposal({action:'connect',service:'telegram',plugin:'other'}))
  assert.match(openedMenuReceiptContext([{service:'telegram',state:'verified'}]),/"service":"telegram","state":"verified"/)
})
