import test from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {createHash,randomBytes} from 'node:crypto'
import {isAbsolute} from 'node:path'
import {setTimeout as sleep} from 'node:timers/promises'
import vm from 'node:vm'

const source=readFileSync(new URL('./server.mjs',import.meta.url),'utf8')
const block=source.slice(source.indexOf('const pluginCatalog ='),source.indexOf('let workspaceAccount,'))
function fixture(name,installed=false){
  return {id:name+'@fixture',name,interface:{displayName:name,developerName:'Fixture Author',shortDescription:'Fixture',longDescription:'Detailed',brandColor:'#26cc88',capabilities:['search']},
    source:{type:'git',url:'https://user:secret@example.com/repo'},installed,enabled:installed,installPolicy:'AVAILABLE',availability:'AVAILABLE',authPolicy:'ON_USE'}
}
const marketplace=(name,path,plugins)=>({marketplaces:[{name,path,plugins}],marketplaceLoadErrors:[]})
function setup(rpc){
  const context=vm.createContext({rpc,createHash,randomBytes,isAbsolute,URL,Date})
  vm.runInContext(block+'\nmanagedIsolationPresent=()=>true;globalThis.command=pluginCommand;globalThis.nativeInventory=nativePluginToolResult;globalThis.details=pluginDetails',context)
  context.command.nativeInventory=context.nativeInventory
  context.command.details=context.details
  return context.command
}
test('catalog returns quickly, preserves local list while remote is loading, and uses actual app-server schema',async()=>{
  let remoteResolve,installed=false
  const calls=[]
  const command=setup(async(method,params)=>{
    calls.push([method,params])
    if(method==='plugin/list'&&params.marketplaceKinds[0]==='local')return marketplace('local','/fixture/marketplace.json',[fixture('local',true)])
    if(method==='plugin/list'&&params.marketplaceKinds[0]==='vertical')return await new Promise(r=>{remoteResolve=r})
    if(method==='plugin/install'){installed=true;return {authPolicy:'ON_INSTALL',appsNeedingAuth:[{id:'app',name:'Example App'}]}}
    if(method==='plugin/uninstall')return {}
    throw Error('Unexpected request')
  })
  const snapshot=command('plugin/catalog',{})
  assert.equal(snapshot.remote.state,'loading')
  await sleep(5)
  const partial=command('plugin/catalog',{})
  assert.equal(partial.local.state,'ready')
  assert.equal(partial.remote.state,'loading')
  assert.equal(partial.local.entries[0].developer,'Fixture Author')
  assert.equal(partial.local.entries[0].source,'git · example.com')
  assert.ok(!JSON.stringify(partial).includes('secret'))
  remoteResolve(marketplace('remote',null,[fixture('remote'),{...fixture('restricted'),installPolicy:'NOT_AVAILABLE'},{...fixture('interstitial'),mustShowInstallationInterstitial:true}]))
  await sleep(5)
  const ready=command('plugin/catalog',{})
  assert.equal(ready.remote.state,'ready')
  assert.equal(ready.remote.entries.length,3)
  const item=ready.remote.entries.find(p=>p.name==='remote')
  const restricted=ready.remote.entries.find(p=>p.name==='restricted')
  assert.equal(restricted.canInstall,false)
  const interstitial=ready.remote.entries.find(p=>p.name==='interstitial')
  assert.equal(interstitial.canInstall,false)
  assert.throws(()=>command('plugin/action',{key:interstitial.key,confirmed:true,action:'install'}),/unavailable/)
  assert.throws(()=>command('plugin/action',{key:restricted.key,confirmed:true,action:'install'}),/unavailable/)
  assert.throws(()=>command('plugin/action',{key:item.key,confirmed:false,action:'install'}),/confirm/)
  assert.throws(()=>command('plugin/action',{key:'arbitrary',confirmed:true,action:'install'}),/catalog/)
  const job=command('plugin/action',{key:item.key,confirmed:true,action:'install',remoteMarketplaceName:'attacker'})
  await sleep(5)
  assert.equal(command('plugin/actionStatus',{job:job.id}).state,'ready')
  assert.equal(command('plugin/actionStatus',{job:job.id}).appsNeedingAuth[0],'Example App')
  assert.equal(installed,true)
  const request=calls.find(([method])=>method==='plugin/install')[1]
  assert.equal(request.remoteMarketplaceName,'remote')
  assert.equal(request.pluginName,'remote')
  assert.equal(request.marketplacePath,undefined)
  assert.ok(request.installAttemptId)
})
test('remote timeout does not hide local; unsupported local listing uses installed fallback',async()=>{
  const command=setup(async(method,params)=>{
    if(method==='plugin/list'&&params.marketplaceKinds[0]==='local')throw Object.assign(Error('Invalid RPC parameters'),{rpcCode:-32602})
    if(method==='plugin/list')throw Error('Codex timeout')
    if(method==='plugin/installed')return marketplace('local','/fixture/marketplace.json',[fixture('installed',true)])
    throw Error('Unexpected request')
  })
  command('plugin/catalog',{})
  await sleep(5)
  const result=command('plugin/catalog',{})
  assert.equal(result.local.state,'ready')
  assert.equal(result.remote.state,'timeout')
  assert.equal(result.local.entries[0].installed,true)
})
test('local uninstall sends only exact cached plugin id',async()=>{
  let uninstall
  const command=setup(async(method,params)=>{
    if(method==='plugin/list')return params.marketplaceKinds[0]==='local'?marketplace('local','/fixture/marketplace.json',[fixture('installed',true)]):marketplace('remote',null,[])
    if(method==='plugin/uninstall'){uninstall=params;return {}}
    throw Error('Unexpected')
  })
  command('plugin/catalog',{})
  await sleep(5)
  const item=command('plugin/catalog',{}).local.entries[0]
  const job=command('plugin/action',{key:item.key,confirmed:true,action:'uninstall',pluginId:'injected'})
  await sleep(5)
  assert.equal(command('plugin/actionStatus',{job:job.id}).state,'ready')
  assert.equal(uninstall.pluginId,'installed@fixture')
})

test('refresh failure preserves previously loaded remote metadata but disables stale actions',async()=>{
  let online=true
  const command=setup(async(method,params)=>{
    if(params.marketplaceKinds[0]==='local')return marketplace('local','/fixture/marketplace.json',[])
    if(!online)throw Error('Codex timeout')
    return marketplace('remote',null,[fixture('cached')])
  })
  command('plugin/catalog',{})
  await sleep(5)
  const cached=command('plugin/catalog',{}).remote.entries[0]
  assert.equal(cached.canInstall,true)
  online=false
  command('plugin/catalog',{refresh:true})
  await sleep(5)
  const failed=command('plugin/catalog',{}).remote
  assert.equal(failed.state,'timeout')
  assert.equal(failed.entries[0].name,'cached')
  assert.equal(failed.entries[0].canInstall,false)
  assert.throws(()=>command('plugin/action',{key:cached.key,confirmed:true,action:'install'}),/catalog/)
})

test('plugin enablement writes only the catalog plugin config and rejects uninstalled/injected paths',async()=>{
  let enabled=true
  const calls=[]
  const command=setup(async(method,params)=>{
    if(method==='plugin/list')return params.marketplaceKinds[0]==='local'?marketplace('local','/fixture/marketplace.json',[
      {...fixture('good',true),enabled},fixture('not-installed'),{...fixture('bad',true),id:'bad.path@fixture'},
      {...fixture('admin',true),availability:'DISABLED_BY_ADMIN'}]):marketplace('remote',null,[])
    if(method==='config/value/write'){ calls.push(params);enabled=params.value.enabled;return {} }
    throw Error('Unexpected')
  })
  command('plugin/catalog',{})
  await sleep(5)
  const entries=command('plugin/catalog',{}).local.entries
  for(const x of entries.filter(e=>e.name!=='good')){
    assert.equal(x.canToggle,false)
    assert.throws(()=>command('plugin/action',{key:x.key,confirmed:true,action:'disable'}),/unavailable/)
  }
  const good=entries.find(e=>e.name==='good')
  assert.equal(good.canToggle,true)
  const job=command('plugin/action',{key:good.key,confirmed:true,action:'disable',keyPath:'attacker'})
  await sleep(5)
  assert.equal(command('plugin/actionStatus',{job:job.id}).state,'ready')
  assert.equal(command('plugin/actionStatus',{job:job.id}).enabled,false)
  assert.equal(calls[0].keyPath,'plugins.good@fixture')
  assert.equal(calls[0].value.enabled,false)
  assert.equal(command('plugin/catalog',{}).local.entries.find(e=>e.name==='good').enabled,false)
})

test('empty local directory cannot hide installed packages returned by installed RPC',async()=>{
  const command=setup(async(method,params)=>{
    if(method==='plugin/list')return marketplace('fixture',null,[])
    if(method==='plugin/installed')return marketplace('fixture',null,[fixture('installed',true)])
    throw Error('Unknown method')
  })
  command('plugin/catalog',{})
  await sleep(10)
  assert.equal(command('plugin/catalog',{}).local.entries[0].installed,true)
})

test('actual app runtime and MCP inventory distinguish accessibility and callable tools, strip secrets',async()=>{
  const calls=[]
  const command=setup(async(method,params)=>{
    calls.push([method,params])
    if(method==='plugin/list'||method==='plugin/installed')return marketplace('fixture',null,[])
    if(method==='app/list'){
      if(params.cursor==='next')return {data:[{id:'drive',name:'Drive',isEnabled:true,isAccessible:true}],nextCursor:null}
      return {data:[{id:'gmail',name:'Gmail',isAccessible:true,isEnabled:true,installUrl:'https://example.com/?token=secret'},
                    {id:'slack',name:'Slack',isAccessible:false,isEnabled:true},
                    {id:'notes',name:'Notes',isAccessible:true,isEnabled:true}],nextCursor:'next'}
    }
    if(method==='app/installed')return {apps:[{id:'gmail',enabled:true,callable:true},
      {id:'slack',enabled:true,callable:true},{id:'notes',enabled:true,callable:false},
      {id:'runtime-only',enabled:false,callable:true,runtimeName:'Runtime only'}]}
    if(method==='mcpServerStatus/list')return {data:[{name:'calendar',authStatus:'notLoggedIn',runtimeStatus:'authenticationRequired',
        tools:{},resources:[{uri:'file:///secret'}],httpOrigin:'https://secret.invalid'},
      {name:'local',authStatus:'unsupported',runtimeStatus:'connected',tools:{actual:{name:'actual',description:'secret'}}},
      {name:'bad;command',authStatus:'notLoggedIn',tools:{}}],
      nextCursor:null}
    throw Error('Unknown method')
  })
  command('plugin/catalog',{})
  await sleep(10)
  const result=command('plugin/catalog',{})
  assert.equal(result.apps.state,'ready')
  assert.equal(result.apps.runtimeState,'ready')
  const app=id=>result.apps.entries.find(x=>x.id===id)
  assert.equal(app('gmail').callable,true)
  assert.equal(app('slack').callable,false)
  assert.equal(app('notes').callable,false)
  assert.equal(app('runtime-only').callable,false)
  assert.equal(app('drive').verified,false)
  assert.equal(result.mcp.entries.find(x=>x.name==='calendar').canLogin,true)
  assert.equal(result.mcp.entries.find(x=>x.name==='local').toolCount,1)
  assert.equal(result.mcp.entries.find(x=>x.name==='bad;command').canLogin,false)
  assert.ok(calls.some(([method,p])=>method==='app/installed'&&p.forceRefresh===true))
  assert.ok(!JSON.stringify(result).includes('secret'))
})

test('native tool checks only requesting Codex thread, with bounded query and no catalog claims on unsupported runtime',async()=>{
  const calls=[]
  const command=setup(async()=>{throw Error('Unexpected catalog request')})
  const result=await command.nativeInventory({rpc:async(method,params,timeout)=>{
    calls.push([method,params,timeout])
    if(method==='app/list')return {data:[{id:'gmail',name:'Gmail',isAccessible:true,isEnabled:true},{id:'drive',name:'Drive',isAccessible:true}],nextCursor:null}
    if(method==='app/installed')throw Object.assign(Error('Unknown method'),{rpcCode:-32601})
    if(method==='mcpServerStatus/list')return {data:[],nextCursor:null}
    throw Error('Unknown method')
  }},'fixture-thread','gmail')
  assert.equal(result.scope,'thread')
  assert.equal(result.apps.runtimeState,'unsupported')
  assert.equal(result.apps.entries.length,1)
  assert.equal(result.apps.entries[0].verified,false)
  assert.equal(result.apps.entries[0].callable,false)
  assert.equal(result.apps.entries[0].name,'Gmail')
  assert.equal(calls.length,3)
  for(const [,params,timeout] of calls){assert.equal(params.threadId,'fixture-thread');assert.ok(timeout<=6000)}
})

test('plugin details exposes only official app install pages, not opaque ID labels or arbitrary URLs',async()=>{
  const command=setup(async(method,params)=>{
    if(method==='plugin/list')return marketplace('local','/fixture/marketplace.json',[fixture('adobe',true)])
    if(method==='plugin/read'){
      assert.equal(params.pluginName,'adobe');assert.equal(params.marketplacePath,'/fixture/marketplace.json')
      return {plugin:{apps:[
        {id:'asdk_app_example',name:'asdk_app_example',installUrl:'https://chatgpt.com/apps/adobe/asdk_app_example'},
        {id:'unsafe',name:'Unsafe',installUrl:'https://chatgpt.com.evil.example/apps/unsafe/unsafe'},
        {id:'redirect',name:'Redirect',installUrl:'https://chatgpt.com/apps/redirect/redirect?next=https://evil.example'}
      ]}}
    }
    if(method==='app/list')return {data:[{id:'asdk_app_example',name:'Adobe',isAccessible:false,isEnabled:true}],nextCursor:null}
    if(method==='app/installed')return {apps:[]}
    if(method==='mcpServerStatus/list')return {data:[],nextCursor:null}
    throw Error('Unexpected request')
  })
  command('plugin/catalog',{})
  await sleep(5)
  const key=command('plugin/catalog',{}).local.entries[0].key
  const details=await command.details({key})
  assert.equal(details.apps[0].name,'')
  assert.equal(details.apps[0].installUrl,'https://chatgpt.com/apps/adobe/asdk_app_example')
  assert.equal(details.apps[0].accessible,false)
  assert.equal(details.apps[1].installUrl,null)
  assert.equal(details.apps[2].installUrl,null)
  await assert.rejects(command.details({key:'unlisted'}),/catalog/)
})

// Exact native Context Mode identity, no raw third-party CLI fallback.
test('Context Mode lifecycle verifies exact marketplace, plugin, and readback',async()=>{
  let enabled=true,duplicate=false,spoof=false,verified=true,mutations=0,ignore=false
  const rpc=async(method,params)=>{
    if(method==='plugin/list') {
      const row={...fixture('context-mode',true),id:'context-mode@context-mode',enabled}
      return marketplace(spoof?'foreign':'context-mode','/fixture/marketplace.json',duplicate?[row,row]:[row])
    }
    if(method==='config/value/write'){
      assert.equal(params.keyPath,'plugins.context-mode@context-mode')
      mutations++
      if(!ignore)enabled=params.value.enabled
      return {}
    }
    throw Error('unexpected RPC')
  }
  const context=vm.createContext({rpc,createHash,randomBytes,isAbsolute,URL,Date,activeTurns:new Set(),writableTurns:new Set()})
  vm.runInContext(block+'\nmanagedIsolationPresent=()=>true;contextModeMarketplaceOrigin=()=>globalThis.verified;codexControlMutations=1;globalThis.native=contextModeNative;globalThis.match=contextModeMarketplaceMatches',context)
  context.verified=true
  assert(context.match({marketplaces:[{name:'context-mode',marketplaceSource:{source:'mksglu/context-mode'}}]}))
  assert(!context.match({marketplaces:[{name:'context-mode',marketplaceSource:{source:'https://github.com.example.invalid/mksglu/context-mode'}}]}))
  assert.equal((await context.native('integration/contextModeStatus',{})).enabled,true)
  assert.equal((await context.native('integration/contextModeToggle',{enabled:false})).enabled,false)
  assert.equal(mutations,1)
  context.verified=false
  await assert.rejects(context.native('integration/contextModeToggle',{enabled:true}),/identity/)
  context.verified=true;duplicate=true
  await assert.rejects(context.native('integration/contextModeToggle',{enabled:true}),/ambiguous/)
  duplicate=false;spoof=true
  await assert.rejects(context.native('integration/contextModeToggle',{enabled:true}),/ambiguous/)
  spoof=false;ignore=true
  await assert.rejects(context.native('integration/contextModeToggle',{enabled:true}),/unverified/)
  assert.equal(mutations,2)
})
