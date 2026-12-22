import test from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {createHash,randomBytes} from 'node:crypto'
import {isAbsolute} from 'node:path'
import {setTimeout as sleep} from 'node:timers/promises'
import vm from 'node:vm'

const source=readFileSync(new URL('./server.mjs',import.meta.url),'utf8')
const block=source.slice(source.indexOf('const pluginCatalog ='),source.indexOf('async function dispatch(method, params)'))
function fixture(name,installed=false){
  return {id:name+'@fixture',name,interface:{displayName:name,developerName:'Fixture Author',shortDescription:'Fixture',longDescription:'Detailed',brandColor:'#26cc88',capabilities:['search']},
    source:{type:'git',url:'https://user:secret@example.com/repo'},installed,enabled:installed,installPolicy:'AVAILABLE',availability:'AVAILABLE',authPolicy:'ON_USE'}
}
const marketplace=(name,path,plugins)=>({marketplaces:[{name,path,plugins}],marketplaceLoadErrors:[]})
function setup(rpc){
  const context=vm.createContext({rpc,createHash,randomBytes,isAbsolute,URL,Date})
  vm.runInContext(block+'\nglobalThis.command=pluginCommand',context)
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
  assert.equal(calls[0].keyPath,'plugins.good@fixture')
  assert.equal(calls[0].value.enabled,false)
  assert.equal(command('plugin/catalog',{}).local.entries.find(e=>e.name==='good').enabled,false)
})
