import test from 'node:test'
import assert from 'node:assert/strict'
import { buildAgentInstructions, openedMenuCatalog, openedMenuCatalogScoped, openedMenuProposal, menuTools, openedMenuReceiptContext, openedMenuCatalogLive, telegramAccountStatus } from './agent-instructions.mjs'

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
    assert.equal(tg.configured,null)
    assert.equal(tg.status,'unverified')
    assert(tg.commands.includes('/accounts/'+engine+'/telegram/tg'))
    assert(tg.commands.includes('/accounts/'+engine+'/telegram/gotd.cli.yaml'))
    assert.match(tg.commands,/explicit owner confirmation/)
    const missing=openedMenuCatalogScoped(native,{service:'telegram'},{},engine,'sign-in-required')
    assert.match(missing.commands,/create a separate Telegram account/)
    assert.match(missing.commands,/never send tdata/)
    for(const other of engines.filter(x=>x!==engine))assert(!tg.commands.includes('/accounts/'+other+'/telegram/'))
    assert.equal(tg.connect,undefined)
    assert.equal(missing.connect,'[[opened-menu: {"action":"connect","service":"telegram"}]]')
  }
  assert.throws(()=>openedMenuProposal({action:'connect',service:'telegram',plugin:'other'}))
  assert.match(openedMenuReceiptContext([{service:'telegram',state:'verified'}]),/"service":"telegram","state":"verified"/)
})

test('Telegram live status distinguishes verified login, absent account and network failure',async()=>{
  const {mkdtemp,mkdir,writeFile,chmod,rm,symlink}=await import('node:fs/promises')
  const {tmpdir}=await import('node:os')
  const {join}=await import('node:path')
  const {createHash}=await import('node:crypto')
  const home=await mkdtemp(join(tmpdir(),'opened-tg-status-'))
  try{
    const base=engine=>join(home,'.local/share/openedchat/accounts',engine,'telegram')
    const script='#!/bin/sh\n[ "$3" = "--account" ] && [ "$4" = "default" ] && [ "$5" = "whoami" ] || exit 9\necho PRIVATE_ACCOUNT_ID >&2\nexit 0\n'
    const hash=createHash('sha256').update(script).digest('hex')
    const check=engine=>telegramAccountStatus(engine,{home,hash})
    assert.equal(await check('opencode'),'not-installed')
    await mkdir(base('opencode'),{recursive:true})
    await writeFile(join(base('opencode'),'tg'),script,{mode:0o700})
    assert.equal(await check('opencode'),'sign-in-required')
    await writeFile(join(base('opencode'),'gotd.cli.yaml'),'fixture')
    await writeFile(join(base('opencode'),'gotd.session.default.user.fixture.json'),'fixture')
    const connected=await openedMenuCatalogLive('opencode',{service:'telegram'},{},'opencode',check)
    assert.equal(connected.configured,true)
    assert.equal(connected.status,'connected')
    assert.equal(connected.connect,undefined)
    assert.match(connected.commands,/No new login/)
    assert.doesNotMatch(JSON.stringify(connected),/PRIVATE_ACCOUNT_ID/)
    const category=await openedMenuCatalogLive('opencode',{category:'accounts'},{},'opencode',check)
    assert.equal(category.services[0].configured,true)
    const free=await openedMenuCatalogLive('opencode',{service:'telegram'},{telegram:true},'opencode-free',check)
    assert.equal(free.status,'not-installed')
    assert.equal(free.configured,false)
    assert(free.connect)
    await mkdir(join(base('claude'),'..'),{recursive:true})
    await symlink(base('opencode'),base('claude'))
    assert.equal(await check('claude'),'unverified')
    const fail=script.replace('exit 0','exit 1')
    await writeFile(join(base('opencode'),'tg'),fail)
    const failHash=createHash('sha256').update(fail).digest('hex')
    const unverified=await openedMenuCatalogLive('opencode',{service:'telegram'},{},'opencode',
      engine=>telegramAccountStatus(engine,{home,hash:failHash}))
    assert.equal(unverified.status,'unverified')
    assert.equal(unverified.configured,null)
    assert.equal(unverified.connect,undefined)
    assert.equal(await check('opencode'),'unverified') // replaced executable rejected
    await openedMenuCatalogLive('opencode',{service:'exa'},{},'opencode',()=>{throw Error('unexpected Telegram probe')})
  }finally{await rm(home,{recursive:true,force:true})}
})

test('OpenCode bundled MCP tool reports a verified account without exposing identity',async()=>{
  const {mkdtemp,mkdir,writeFile,readFile,rm}=await import('node:fs/promises')
  const {tmpdir}=await import('node:os')
  const {join}=await import('node:path')
  const {createHash}=await import('node:crypto')
  const {spawn}=await import('node:child_process')
  const home=await mkdtemp(join(tmpdir(),'opened-tg-mcp-'))
  let child
  try{
    const base=join(home,'.local/share/openedchat/accounts/opencode/telegram')
    await mkdir(base,{recursive:true})
    const script='#!/bin/sh\necho PRIVATE_TELEGRAM_ID\nexit 0\n'
    const hash=createHash('sha256').update(script).digest('hex')
    await writeFile(join(base,'tg'),script,{mode:0o700})
    await writeFile(join(base,'gotd.cli.yaml'),'fixture')
    await writeFile(join(base,'gotd.session.default.user.fixture.json'),'fixture')
    const swift=await readFile(new URL('../Sources/Views/OpenCodeAgentMemoryTool.swift',import.meta.url),'utf8')
    const quotes=String.fromCharCode(34).repeat(3)
    const shell=swift.split('#'+quotes)[1].split(quotes+'#')[0]
    const [memory,instructions]=await Promise.all(['agent-memory.mjs','agent-instructions.mjs'].map(name=>readFile(new URL(name,import.meta.url),'utf8')))
    const module=join(home,'catalog.mjs')
    await writeFile(module,memory+'\n'+instructions.replace(/(x64:|arm64:)'[a-f0-9]{64}'/g,(_,arch)=>arch+"'"+hash+"'")+'\n'+shell)
    child=spawn(process.execPath,[module],{env:{HOME:home,PATH:process.env.PATH,OPENED_ACCOUNT_ENGINE:'opencode'},stdio:['pipe','pipe','pipe']})
    const result=await new Promise((resolve,reject)=>{
      const timer=setTimeout(()=>reject(Error('MCP fixture timed out')),10000)
      let output='',errors=''
      child.stderr.on('data',data=>{errors+=data})
      child.on('error',reject)
      child.on('exit',code=>{clearTimeout(timer);if(!output.includes('\n'))reject(Error('MCP fixture exited: '+code+' '+errors))})
      child.stdout.on('data',data=>{output+=data;if(output.includes('\n')){clearTimeout(timer);resolve(JSON.parse(output.split('\n')[0]))}})
      child.stdin.write(JSON.stringify({jsonrpc:'2.0',id:1,method:'tools/call',params:{name:'opened_list_actions',arguments:{service:'telegram'}}})+'\n')
    })
    assert.equal(result.result.isError,false)
    assert.doesNotMatch(JSON.stringify(result),/PRIVATE_TELEGRAM_ID/)
    const status=JSON.parse(result.result.content[0].text)
    assert.equal(status.status,'connected')
    assert.equal(status.configured,true)
    assert.equal(status.connect,undefined)
  }finally{child?.kill();await rm(home,{recursive:true,force:true})}
})
