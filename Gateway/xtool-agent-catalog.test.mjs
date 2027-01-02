import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtemp, mkdir, writeFile, readFile, rm, unlink } from 'node:fs/promises'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { spawn, execFileSync } from 'node:child_process'
import { createInterface } from 'node:readline'
import { openedMenuCatalogScoped, xtoolCatalogStatus } from './agent-instructions.mjs'

const engines=['opencode','opencode-free','codex','claude','hermes','ensemble']
const fixture=async t=>{
  const home=await mkdtemp(join(tmpdir(),'xtool-catalog-')),ios=join(home,'.opened-chat/personal/ios'),bin=join(ios,'bin')
  t.after(()=>rm(home,{recursive:true,force:true}))
  await mkdir(bin,{recursive:true})
  const exe=async(name,body)=>writeFile(join(bin,name),'#!/bin/sh\n'+body,{mode:0o700})
  const sdk=join(ios,'mock-sdk')
  await exe('swift','[ "$1" = --version ] || exit 21\necho "Swift version 6.4.4"\n')
  await exe('opened-native-check','[ "$#" = 0 ] && [ ! -e "$HOME/.opened-chat/personal/ios/stale" ]\n')
  await exe('xtool',`
    if [ "$1" = --version ]; then echo "xtool 1.26.0"; exit 0; fi
    if [ "$1" = sdk ] && [ "$2" = status ] && [ "$#" = 2 ]; then
      [ ! -e "$HOME/.opened-chat/personal/ios/error" ] || { echo "PRIVATE_ERROR" >&2; exit 1; }
      if [ -e "$HOME/.opened-chat/personal/ios/mock-sdk" ]; then
        echo "Installed under PRIVATE_SDK_PATH"
      else
        echo "Not installed"
      fi
      exit
    fi
    touch "$HOME/unexpected-execution"
    exit 27`)
  await writeFile(sdk,'present')
  const marker=async engine=>{
    const folder=join(home,'.local/share/openedchat/integration-state',engine)
    await mkdir(folder,{recursive:true})
    return join(folder,'xtool.disabled')
  }
  return {home,ios,bin,sdk,marker,env:{HOME:home,PATH:'/usr/bin:/bin',OPENED_CATALOG_FLAGS:'{"xtool":false}'}}
}
test('the live xtool detail and Builds row use actual installation status for all six engines, not credential flags', async t=>{
  const f=await fixture(t)
  const mod=new URL('./agent-instructions.mjs',import.meta.url).href
  const catalog=async(engine,query,flags={})=>JSON.parse(execFileSync(process.execPath,['--input-type=module','-e',
    `import {openedMenuCatalogLive} from ${JSON.stringify(mod)}; console.log(JSON.stringify(await openedMenuCatalogLive(${JSON.stringify(engine)},${JSON.stringify(query)},${JSON.stringify(flags)})))`],{env:f.env,encoding:'utf8'}))
  for(const engine of engines){
    assert.equal(openedMenuCatalogScoped(engine,{service:'xtool'},{xtool:true}).configured,null)
    const detail=await catalog(engine,{service:'xtool'},{xtool:false})
    assert.equal(detail.configured,true)
    assert.equal(detail.enabled,true)
    assert.equal(detail.status,'ready')
    assert.equal(detail.toolsReady,true)
    assert.equal(detail.sdkReady,true)
    assert.doesNotMatch(JSON.stringify(detail),/PRIVATE_SDK_PATH|mock-sdk/)
    const row=(await catalog(engine,{category:'builds'})).services.find(r=>r.id==='xtool')
    assert.equal(row.configured,true)
    assert.equal(row.status,'ready')
  }
  const marker=await f.marker('opencode-free')
  await writeFile(marker,'disabled')
  const disabled=await catalog('opencode-free',{service:'xtool'},{xtool:true})
  assert.equal(disabled.configured,false);assert.equal(disabled.enabled,false);assert.equal(disabled.status,'disabled')
  assert.equal(disabled.commands,undefined)
  assert.equal((await catalog('opencode',{service:'xtool'})).status,'ready')
  const disabledRow=(await catalog('opencode-free',{category:'builds'})).services.find(r=>r.id==='xtool')
  assert.equal(disabledRow.enabled,false);assert.equal(disabledRow.status,'disabled')
  await unlink(marker)
  assert.equal((await catalog('opencode-free',{service:'xtool'})).status,'ready')
  await unlink(f.sdk)
  const missing=await catalog('opencode',{service:'xtool'},{xtool:true})
  assert.equal(missing.status,'sdk-missing');assert.equal(missing.configured,false);assert.equal(missing.enabled,true);assert.equal(missing.toolsReady,true);assert.equal(missing.sdkReady,false)
  await writeFile(join(f.ios,'error'),'failed')
  const uncertain=await catalog('opencode',{service:'xtool'})
  assert.equal(uncertain.status,'unverified');assert.equal(uncertain.configured,null)
  assert.doesNotMatch(JSON.stringify(uncertain),/PRIVATE_ERROR/)
  await rm(join(f.ios,'error'))
  await writeFile(join(f.ios,'stale'),'changed')
  assert.equal((await catalog('codex',{service:'xtool'})).status,'unverified')
  await rm(join(f.bin,'xtool'))
  const missingTools=await xtoolCatalogStatus('codex',{home:f.home,path:'/usr/bin:/bin'})
  assert.equal(missingTools.status,'tools-missing');assert.equal(missingTools.configured,false);assert.equal(missingTools.enabled,true)
  await assert.rejects(readFile(join(f.home,'unexpected-execution')),e=>e.code==='ENOENT')
})
test('a running installation is busy, not ready or disabled',async t=>{
  const f=await fixture(t)
  const lock=join(f.home,'.opened-chat/personal/ios.lock')
  await writeFile(lock,'')
  const child=spawn('/usr/bin/flock',['-x',lock,'/bin/sh','-c','echo locked; sleep 30'],{stdio:['ignore','pipe','ignore'],detached:true})
  t.after(()=>{try{process.kill(-child.pid,'SIGKILL')}catch{}})
  const reader=createInterface({input:child.stdout})
  for await(const line of reader){if(line==='locked')break}
  const busy=await xtoolCatalogStatus('codex',{home:f.home,path:'/usr/bin:/bin'})
  assert.equal(busy.status,'busy');assert.equal(busy.configured,null);assert.equal(busy.enabled,true)
})
test('actual OpenCode bundled MCP reports current owner changes without reconnecting or resending stale flags',async t=>{
  const f=await fixture(t)
  const swift=await readFile(new URL('../Sources/Views/OpenCodeAgentMemoryTool.swift',import.meta.url),'utf8')
  const quotes='"'.repeat(3)
  const shell=swift.split('#'+quotes)[1].split(quotes+'#')[0]
  const [memory,skills,rawInstructions]=await Promise.all(['agent-memory.mjs','agent-skills.mjs','agent-instructions.mjs'].map(name=>readFile(new URL(name,import.meta.url),'utf8')))
  const instructions=rawInstructions.replace("import { agentSkillsLookup, obsidianSkillsLookup, referenceIntegrationDisabled, projectBookGuidance } from './agent-skills.mjs'\n",'')
  const module=join(f.home,'catalog.mjs'),config=join(f.home,'config.json')
  await writeFile(config,'{}')
  await writeFile(module,[memory,skills,instructions,shell].join('\n'))
  const child=spawn(process.execPath,[module],{env:{...f.env,OPENED_ACCOUNT_ENGINE:'opencode-free',OPENED_CATALOG_CONFIG:config},stdio:['pipe','pipe','pipe']})
  t.after(()=>child.kill())
  const io=createInterface({input:child.stdout}), iterator=io[Symbol.asyncIterator]()
  t.after(()=>io.close())
  let id=0
  async function call(args){
    child.stdin.write(JSON.stringify({jsonrpc:'2.0',id:++id,method:'tools/call',params:{name:'opened_list_actions',arguments:args}})+'\n')
    const next=await iterator.next()
    assert.equal(next.done,false)
    const msg=JSON.parse(next.value)
    assert.equal(msg.id,id);assert.equal(msg.result.isError,false)
    return JSON.parse(msg.result.content[0].text)
  }
  assert.equal((await call({service:'xtool'})).status,'ready')
  const other=await f.marker('opencode')
  await writeFile(other,'disabled')
  assert.equal((await call({service:'xtool'})).status,'ready')
  const own=await f.marker('opencode-free')
  await writeFile(own,'disabled')
  assert.equal((await call({service:'xtool'})).status,'disabled')
  await unlink(own)
  assert.equal((await call({category:'builds'})).services.find(r=>r.id==='xtool').status,'ready')
  await unlink(f.sdk)
  assert.equal((await call({service:'xtool'})).status,'sdk-missing')
  await writeFile(f.sdk,'present')
  assert.equal((await call({service:'xtool'})).configured,true)
})
