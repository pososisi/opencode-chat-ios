import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, writeFileSync, readFileSync, rmSync, mkdirSync, symlinkSync, linkSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { createHash } from 'node:crypto'
import { spawn, spawnSync } from 'node:child_process'
import { setTimeout as sleep } from 'node:timers/promises'

// Exercise the HTTP and RPC boundaries with stand-ins for Apple and Codex.
test('single-device pairing, signed RPC, replay rejection and account gate', async t => {
  const dir = mkdtempSync(tmpdir() + '/opened-')
  const source = readFileSync(new URL('server.mjs',import.meta.url),'utf8')
  writeFileSync(dir+'/agent-instructions.mjs',readFileSync(new URL('agent-instructions.mjs',import.meta.url)))
  writeFileSync(dir+'/agent-skills.mjs',readFileSync(new URL('agent-skills.mjs',import.meta.url)))
  writeFileSync(dir+'/steel-browser.mjs',readFileSync(new URL('steel-browser.mjs',import.meta.url)))
  writeFileSync(dir+'/agent-memory.mjs',readFileSync(new URL('agent-memory.mjs',import.meta.url)))
  writeFileSync(dir+'/test.mjs', source.replace("'node-app-attest'", "'./mock.mjs'"))
  writeFileSync(dir+'/mock.mjs', `
    export function verifyAttestation({attestation}) {
      if (attestation.toString() !== 'test') throw Error()
      return {publicKey:'mock'}
    }
    export function verifyAssertion({assertion,signCount}) {
      if (assertion.toString() !== 'test') throw Error()
      return {signCount:signCount+1}
    }`)
  writeFileSync(dir+'/codex', `#!/usr/bin/env node
    require('readline').createInterface({input:process.stdin}).on('line', l => {
      const {id,method}=JSON.parse(l)
      if (id) console.log(JSON.stringify({id,result:method==='account/read'?{account:null}:{}}))
    })`, {mode:0o700})
  const secret = 'a'.repeat(64)
  mkdirSync(dir+'/home')
  mkdirSync(dir+'/workspace')
  const broker=spawnSync('/usr/bin/python3',['-I',new URL('integration-isolator.py',import.meta.url).pathname,'install','codex','--workspace-root',dir+'/workspace'],
    {env:{HOME:dir+'/home',PATH:'/usr/bin:/bin'},encoding:'utf8'})
  assert.equal(broker.status,0,broker.stderr)
  const child = spawn(process.execPath,[dir+'/test.mjs'],{env:{
    PATH:dir+':'+process.env.PATH,TEAM_ID:'test',PAIR_SECRET:secret,
    HOME:dir+'/home',WORKSPACE:dir+'/workspace',DEVICE_FILE:dir+'/state',GATEWAY_PORT:'18787'
  },stdio:'inherit'})
  t.after(()=>{child.kill();rmSync(dir,{recursive:true,force:true})})
  const url='http://127.0.0.1:18787'
  const proof=Buffer.from('test').toString('base64')
  const post=(route,body={},extra={})=>fetch(url+'/'+route,{method:'POST',
    headers:{Authorization:'Bearer '+secret,...extra},body:JSON.stringify(body)})
  for(let i=0;i<60;i++){
    try { await fetch(url);break } catch { await sleep(50) }
  }
  assert.equal((await fetch(url)).status,403)
  assert.equal((await post('challenge',{}, {Origin:'https://example.org'})).status,403)
  assert.equal((await post('challenge',{}, {Authorization:'invalid'})).status,403)
  const request=async()=>({keyId:'device',challenge:(await (await post('challenge')).json()).challenge})
  assert.equal((await post('pair',{...await request(),attestation:proof})).status,200)
  assert.equal((await post('pair',{...await request(),attestation:proof})).status,403)
  assert.equal((await post('rpc',{...await request(),method:'status'})).status,403)
  const headers={'X-Assertion':proof}
  const body={...await request(),method:'status'}
  assert.equal((await (await post('rpc',body,headers)).json()).loggedIn,false)
  assert.equal((await post('rpc',body,headers)).status,403)
  assert.equal((await post('rpc',{...await request(),method:'xtool/start'},headers)).status,400)
  assert.equal((await post('rpc',{...await request(),method:'xtool/status'},headers)).status,400)
  assert.equal((await post('rpc',{...await request(),method:'command/exec'},headers)).status,400)
  assert.equal((await post('rpc',{...await request(),method:'provider/status'},headers)).status,400)
  assert.equal((await post('rpc',{...await request(),method:'plugin/catalog'},headers)).status,400)
  assert.equal((await post('rpc',{...await request(),method:'plugin/action'},headers)).status,400)
  const rpc=async(method,params,proofHeaders=headers)=>post('rpc',{...await request(),method,params},proofHeaders)
  const cliKey='fixture-api-secret-non-production'
  assert.equal((await rpc('cli/credentialSave',{tool:'exa',key:cliKey,confirmed:true},{})).status,403)
  assert.equal((await rpc('cli/credentialSave',{tool:'exa',key:cliKey})).status,400)
  assert.equal((await rpc('cli/credentialSave',{tool:'../exa',key:cliKey,confirmed:true})).status,400)
  assert.equal((await rpc('cli/credentialSave',{tool:'blender',key:cliKey,confirmed:true})).status,400)
  assert.deepEqual(await (await rpc('cli/credentialStatus',{tool:'exa'})).json(),{variable:'EXA_API_KEY',configured:false})
  assert.deepEqual(await (await rpc('cli/credentialSave',{tool:'exa',key:cliKey,confirmed:true})).json(),{variable:'EXA_API_KEY',configured:true})
  const path=dir+'/home/.opened-chat/cli-credentials/codex/exa/key'
  assert.equal(readFileSync(path,'utf8'),cliKey)
  assert.deepEqual(await (await rpc('cli/credentialStatus',{tool:'exa'})).json(),{variable:'EXA_API_KEY',configured:true})
  const logs=await (await rpc('diagnostics/logs',{})).text()
  assert(!logs.includes(cliKey))
  const backup=await (await rpc('backup/credentials',{confirmed:true})).text()
  assert(!backup.includes(cliKey))
  assert.deepEqual(await (await rpc('cli/credentialDelete',{tool:'exa',confirmed:true})).json(),{variable:'EXA_API_KEY',configured:false})

})

test('custom Responses provider isolates account, keys and endpoint validation', async t => {
  const dir = mkdtempSync(tmpdir() + '/opened-')
  mkdirSync(dir+'/workspace')
  const source = readFileSync(new URL('server.mjs',import.meta.url),'utf8')
  writeFileSync(dir+'/agent-instructions.mjs',readFileSync(new URL('agent-instructions.mjs',import.meta.url)))
  writeFileSync(dir+'/agent-skills.mjs',readFileSync(new URL('agent-skills.mjs',import.meta.url)))
  writeFileSync(dir+'/steel-browser.mjs',readFileSync(new URL('steel-browser.mjs',import.meta.url)))
  writeFileSync(dir+'/agent-memory.mjs',readFileSync(new URL('agent-memory.mjs',import.meta.url)))
  writeFileSync(dir+'/test.mjs', source.replace("'node-app-attest'", "'./mock.mjs'").replace("import { lookup } from 'node:dns/promises'", "const lookup=async host=>[{address:host==='private.example'?'127.0.0.1':'93.184.216.34',family:4}]"))
  writeFileSync(dir+'/mock.mjs', `
    export function verifyAttestation({attestation}) {
      if (attestation.toString() !== 'test') throw Error()
      return {publicKey:'mock'}
    }
    export function verifyAssertion({assertion,signCount}) {
      if (assertion.toString() !== 'test') throw Error()
      return {signCount:signCount+1}
    }`)
  writeFileSync(dir+'/codex', `#!/usr/bin/env node
    let loggedIn = true
    let pending
    const fs=require('node:fs')
    const reply=(id,result)=>console.log(JSON.stringify({id,result}))
    require('readline').createInterface({input:process.stdin}).on('line', l => {
      const {id,method,params}=JSON.parse(l)
      if(method==='account/read'){
        fs.appendFileSync(process.env.HOME+'/account-read-count','1')
        return reply(id,{account:loggedIn?{type:'chatgpt'}:null})
      }
      if(method==='account/logout'){loggedIn=false;return reply(id,{})}
      if(method==='command/exec'&&params.streamStdin){
        if (!Array.isArray(params.command)||params.sandboxPolicy?.type!=='workspaceWrite'||params.sandboxPolicy?.networkAccess!==false||
            !params.streamStdoutStderr||!params.processId)process.exit(9)
        pending={id, processId:params.processId}
        console.log(JSON.stringify({method:'command/exec/outputDelta',params:{processId:pending.processId,stream:'stdout',deltaBase64:Buffer.from('waiting').toString('base64'),capReached:false}}))
        return
      }
      if(method==='command/exec/write'){
        if(pending?.processId!==params.processId||Buffer.from(params.deltaBase64,'base64').toString()!=='hello\\n')process.exit(9)
        console.log(JSON.stringify({method:'command/exec/outputDelta',params:{processId:pending.processId,stream:'stdout',deltaBase64:Buffer.from(' hello').toString('base64'),capReached:false}}))
        reply(pending.id,{exitCode:0,stdout:'',stderr:''});pending=undefined;return reply(id,{})
      }
      if(method==='command/exec/terminate'){
        if(pending?.processId!==params.processId)process.exit(9)
        reply(pending.id,{exitCode:143,stdout:'',stderr:''});pending=undefined;return reply(id,{})
      }
      if(id)reply(id,{})
    })`, {mode:0o700})
  const secret = 'a'.repeat(64)
  const child = spawn(process.execPath,[dir+'/test.mjs'],{env:{
    PATH:dir+':'+process.env.PATH,TEAM_ID:'test',PAIR_SECRET:secret,
    HOME:dir,WORKSPACE:dir+'/workspace',DEVICE_FILE:dir+'/state',GATEWAY_PORT:'18788'
  },stdio:'inherit'})
  t.after(()=>{child.kill();rmSync(dir,{recursive:true,force:true})})
  const url='http://127.0.0.1:18788'
  const proof=Buffer.from('test').toString('base64')
  const post=(route,body={},extra={})=>fetch(url+'/'+route,{method:'POST',
    headers:{Authorization:'Bearer '+secret,...extra},body:JSON.stringify(body)})
  for(let i=0;i<60;i++){
    try { await fetch(url);break } catch { await sleep(50) }
  }
  assert.equal((await fetch(url)).status,403)
  assert.equal((await post('challenge',{}, {Origin:'https://example.org'})).status,403)
  assert.equal((await post('challenge',{}, {Authorization:'invalid'})).status,403)
  const request=async()=>({keyId:'device',challenge:(await (await post('challenge')).json()).challenge})
  assert.equal((await post('pair',{...await request(),attestation:proof})).status,200)
  assert.equal((await post('pair',{...await request(),attestation:proof})).status,403)
  assert.equal((await post('rpc',{...await request(),method:'status'})).status,403)
  const headers={'X-Assertion':proof}
  const call=async(method,params={})=>post('rpc',{...await request(),method,params},headers)
  assert.equal((await (await call('status')).json()).modelProviders,true)
  const options={name:'Responses test',model:'example/model',key:'sample_secret_test_only',baseURL:'https://private.example/v1'}
  assert.equal((await call('provider/save',options)).status,400)
  assert.equal((await call('provider/save',{...options,baseURL:'https://127.0.0.1/v1'})).status,400)
  assert.equal((await call('provider/save',{...options,baseURL:'https://user:pass@public.example/v1'})).status,400)
  const save=await call('provider/save',{...options,baseURL:'https://public.example/v1'})
  assert.equal(save.status,200)
  assert.ok(!(await save.text()).includes(options.key))
  const stored=dir+'/.opened-chat/custom-provider/provider.json'
  assert.equal(JSON.parse(readFileSync(stored)).key,options.key)
  const select=await call('provider/select',{id:'custom'})
  assert.equal(select.status,200)
  assert.ok(!(await select.text()).includes(options.key))
  const models=await (await call('model/list')).json()
  assert.equal(models.data[0].model,options.model)
  const update=await call('provider/save',{...options,name:'Renamed',baseURL:'https://public.example/v1',key:''})
  assert.equal(update.status,200)
  assert.equal((await update.json()).active,'custom')
  assert.equal(JSON.parse(readFileSync(stored)).key,options.key)
  assert.equal((await call('provider/save',{...options,baseURL:'https://other.example/v1',key:''})).status,400)
  const rotate=await call('provider/save',{...options,baseURL:'https://public.example/v1',key:'replacement_test_only'})
  assert.equal(rotate.status,200)
  assert.ok(!(await rotate.text()).includes('replacement_test_only'))
  assert.equal(JSON.parse(readFileSync(stored)).key,'replacement_test_only')

  await call('provider/select',{id:'chatgpt'})
  assert.equal((await call('provider/delete')).status,200)
  const project=dir+'/workspace'
  const advertised=await(await call('status')).json()
  assert.equal(advertised.workspaceProtocol,2)
  assert.equal(advertised.terminalProtocol,2)
  assert.equal(advertised.fullServerBrowsing,process.getuid()!==0)
  const count=readFileSync(dir+'/account-read-count').length
  assert.equal((await call('fs/readDirectory',{path:project})).status,200)
  assert.equal((await call('fs/readDirectory',{path:project})).status,200)
  assert.equal(readFileSync(dir+'/account-read-count').length,count)

  const write=await call('workspace/write',{path:project+'/hello.txt',dataBase64:Buffer.from('hello').toString('base64'),create:true})
  assert.equal(write.status,200)
  const listed=await (await call('workspace/list',{path:project})).json()
  assert.ok(listed.entries.some(e=>e.fileName==='hello.txt'&&e.isFile))
  const read=await(await call('workspace/read',{path:project+'/hello.txt'})).json()
  assert.equal(Buffer.from(read.dataBase64,'base64').toString(),'hello')
  assert.equal((await call('workspace/write',{path:project+'/hello.txt',dataBase64:Buffer.from('edited').toString('base64'),modifiedAt:read.modifiedAt})).status,200)
  assert.equal((await call('workspace/read',{path:stored})).status,400)
  assert.equal((await call('workspace/write',{path:dir+'/escaped.txt',dataBase64:'',create:true})).status,400)
  assert.equal(advertised.mediaAttachments,true)
  const movieBytes=Buffer.concat([Buffer.from([0,0,0,16]),Buffer.from('ftypisom0000')])
  const fixtureFrame=Buffer.from([255,216,255,217])
  const media=await(await call('workspace/mediaStart',{project,size:movieBytes.length,extension:'mp4'})).json()
  assert.match(media.id,/^[a-f0-9]{32}$/)
  assert.equal((await call('workspace/mediaChunk',{id:media.id,offset:1,dataBase64:movieBytes.toString('base64')})).status,400)
  assert.equal((await call('workspace/mediaChunk',{id:media.id,offset:0,dataBase64:movieBytes.toString('base64')})).status,200)
  assert.equal((await call('workspace/mediaFinish',{id:media.id,sha256:'bad',frames:[fixtureFrame.toString('base64')]})).status,400)
  const mediaFinish=await(await call('workspace/mediaFinish',{id:media.id,sha256:createHash('sha256').update(movieBytes).digest('hex'),frames:[fixtureFrame.toString('base64')]})).json()
  assert.equal(mediaFinish.path,'OpenedChatMedia/'+media.id+'/video.mp4')
  assert.deepEqual(readFileSync(project+'/'+mediaFinish.path),movieBytes)
  assert.equal((await(await call('workspace/mediaThumbnail',{project,id:media.id})).json()).dataBase64,fixtureFrame.toString('base64'))
  assert.equal((await call('workspace/mediaThumbnail',{project:dir,id:media.id})).status,400)
  assert.equal((await call('workspace/mediaStart',{project,size:21*1024*1024,extension:'mp4'})).status,400)
  assert.equal((await call('workspace/mediaStart',{project:dir,size:movieBytes.length,extension:'mp4'})).status,400)
  assert.equal(advertised.fileAttachments,true)
  const attachmentProject=project+'/new-project'
  const bytes=Buffer.from([0,255,42,7]),name='тест.pdf'
  const generic=await(await call('workspace/mediaStart',{project:attachmentProject,size:bytes.length,fileName:name})).json()
  assert.match(generic.id,/^[a-f0-9]{32}$/)
  assert.equal((await call('workspace/mediaChunk',{id:generic.id,offset:1,dataBase64:bytes.toString('base64')})).status,400)
  assert.equal((await call('workspace/mediaChunk',{id:generic.id,offset:0,dataBase64:bytes.toString('base64')})).status,200)
  assert.equal((await call('workspace/mediaFinish',{id:generic.id,sha256:'bad'})).status,400)
  const attachment=await(await call('workspace/mediaFinish',{id:generic.id,sha256:createHash('sha256').update(bytes).digest('hex')})).json()
  assert.equal(attachment.path,'OpenedChatAttachments/'+generic.id+'/'+name)
  assert.deepEqual(readFileSync(attachmentProject+'/'+attachment.path),bytes)
  for(const bad of ['../escape','a/b','a\\b','.attachment.part','..'])assert.equal((await call('workspace/mediaStart',{project:attachmentProject,size:4,fileName:bad})).status,400)
  assert.equal((await call('workspace/mediaStart',{project:dir,size:4,fileName:'x'})).status,400)
  assert.equal((await call('workspace/mediaStart',{project,size:4,fileName:'x'})).status,400)
  assert.equal((await call('workspace/mediaStart',{project:attachmentProject,size:21*1024*1024,fileName:'x'})).status,400)
  assert.equal((await call('workspace/createDirectory',{path:project+'/newfolder'})).status,200)
  const nested=project+'/newfolder'
  const hidden=nested+'/.profile'
  const binary=nested+'/картинка.bin'
  const binaryData=Buffer.from([0,255,128,10,42])
  assert.equal((await call('workspace/write',{path:hidden,dataBase64:'',create:true})).status,200)
  assert.equal((await call('workspace/write',{path:binary,dataBase64:binaryData.toString('base64'),create:true})).status,200)
  writeFileSync(dir+'/outside-secret.txt','do not expose')
  symlinkSync(dir+'/outside-secret.txt',nested+'/escape')
  linkSync(dir+'/outside-secret.txt',nested+'/hardlinked-secret')
  for(const method of ['workspace/read','fs/readFile','workspace/backupRead','workspace/backupReadInfo']){
    assert.equal((await call(method,{path:nested+'/hardlinked-secret'})).status,400)
  }
  const backupListing=await(await call('workspace/backupList',{path:nested})).json()
  assert.ok(Array.isArray(backupListing.entries))
  assert.ok(!backupListing.entries.some(e=>e.fileName==='hardlinked-secret'))

  // HAR files can be opened explicitly in ordinary project Files, but not backed up.
  const capture = nested+'/capture.har'
  writeFileSync(capture,'synthetic traffic fixture')
  mkdirSync(nested+'/.reverse-api')
  writeFileSync(nested+'/.reverse-api/config.json','{}')
  assert.equal((await call('workspace/read',{path:nested+'/.reverse-api/config.json'})).status,400)
  for(const method of ['workspace/backupRead','workspace/backupReadInfo','workspace/backupReadChunk']){
    assert.equal((await call(method,{path:capture})).status,400)
  }
  const capturesOmitted=await(await call('workspace/backupList',{path:nested})).json()
  assert.ok(!capturesOmitted.entries.some(e=>['capture.har','.reverse-api'].includes(e.fileName)))
  assert.equal((await call('workspace/read',{path:capture})).status,200)
  rmSync(capture)
  rmSync(nested+'/.reverse-api/config.json')
  rmSync(nested+'/.reverse-api',{recursive:true})

  const nestedList=await(await call('workspace/list',{path:nested})).json()
  assert.deepEqual(nestedList.entries.map(e=>e.fileName).sort(),['.profile','картинка.bin'].sort())
  assert.ok(nestedList.entries.every(e=>e.isFile&&!e.isDirectory))
  const nestedRead=await(await call('workspace/read',{path:binary})).json()
  assert.deepEqual(Buffer.from(nestedRead.dataBase64,'base64'),binaryData)
  const aliases=await(await call('fs/readDirectory',{path:nested})).json()
  assert.deepEqual(aliases.entries,nestedList.entries)
  const aliasRead=await(await call('fs/readFile',{path:binary})).json()
  assert.deepEqual(aliasRead,nestedRead)
  assert.equal((await call('fs/readFile',{path:nested+'/escape'})).status,400)

  assert.equal((await call('workspace/read',{path:nested+'/escape'})).status,400)
  assert.equal((await call('workspace/write',{path:binary,dataBase64:'',modifiedAt:nestedRead.modifiedAt-100})).status,400)
  assert.equal((await call('workspace/write',{path:binary,dataBase64:'',create:true})).status,400)
  assert.equal((await call('workspace/write',{path:nested+'/escape',dataBase64:'',create:true})).status,400)

  // Outside project is an explicit signed phone operation, never the default.
  assert.equal((await call('workspace/directory',{path:dir})).status,400)
  assert.equal((await call('workspace/list',{path:dir})).status,400)
  if(process.getuid()!==0){
    const scoped=await(await call('workspace/list',{path:dir,fullAccess:true})).json()
    assert.ok(scoped.entries.some(e=>e.fileName==='workspace'))
    assert.ok(!scoped.entries.some(e=>['.opened-chat','state'].includes(e.fileName)))
    assert.equal((await call('workspace/read',{path:dir+'/state',fullAccess:true})).status,400)
    assert.equal((await call('workspace/list',{path:dir+'/.opened-chat',fullAccess:true})).status,400)
    const accountDir=dir+'/.local/share/openedchat/accounts/opencode/telegram'
    mkdirSync(accountDir,{recursive:true})
    writeFileSync(accountDir+'/fixture.session','dummy')
    assert.equal((await call('workspace/list',{path:accountDir,fullAccess:true})).status,400)
    assert.equal((await call('workspace/read',{path:accountDir+'/fixture.session',fullAccess:true})).status,400)

    symlinkSync(dir+'/.opened-chat',nested+'/private-link')
    assert.equal((await call('workspace/list',{path:nested+'/private-link',fullAccess:true})).status,400)
    const approvedDirectory=await(await call('workspace/directory',{path:dir,fullAccess:true})).json()
    assert.equal(approvedDirectory.path,dir)
    writeFileSync(dir+'/approved-read.txt','do not expose')
    const approvedRead=await(await call('fs/readFile',{path:dir+'/approved-read.txt',fullAccess:true})).json()
    assert.equal(Buffer.from(approvedRead.dataBase64,'base64').toString(),'do not expose')
    assert.equal((await call('workspace/write',{path:dir+'/manual.txt',create:true,dataBase64:'',fullAccess:true})).status,200)
    assert.equal((await call('terminal/start',{command:'pwd',cwd:dir,fullAccess:true,direct:false})).status,400)
    assert.equal((await call('command/exec',{command:['pwd'],cwd:dir,fullAccess:true})).status,400)
    assert.equal((await call('thread/start',{cwd:dir,fullAccess:true})).status,400)
    const manual=await(await call('terminal/start',{command:'pwd',cwd:dir,direct:true,fullAccess:true})).json()
    assert.equal(manual.direct,true)
    let manualResult=manual
    for(let i=0;i<50&&manualResult.state==='running';i++){await sleep(20);manualResult=await(await call('terminal/status',{id:manual.id})).json()}
    assert.equal(manualResult.exitCode,0)
    assert.equal(manualResult.output.trim(),dir)
  }
  assert.equal((await call('terminal/start',{command:'pwd',cwd:dir,direct:true})).status,400)
  const started=await(await call('terminal/start',{command:'pwd; printf hello',cwd:project,direct:true})).json()
  assert.equal(started.direct,true)
  let result=started
  for(let i=0;i<50&&result.state==='running';i++){await sleep(20);result=await(await call('terminal/status',{id:started.id})).json()}
  assert.equal(result.exitCode,0)
  assert(Number.isInteger(result.durationMs)&&result.durationMs>=0)
  assert.ok(result.output.includes(project)&&result.output.includes('hello'))

  const streamed=await(await call('terminal/start',{command:'read value; printf %s "$value"',cwd:project})).json()
  assert.equal(streamed.direct,false)
  let streamState=streamed
  for(let i=0;i<30&&!streamState.output.includes('waiting');i++){await sleep(20);streamState=await(await call('terminal/status',{id:streamed.id})).json()}
  assert.equal(streamState.output,'waiting')
  assert.equal((await call('terminal/write',{id:streamed.id,input:'hello\n'})).status,200)
  for(let i=0;i<30&&streamState.state==='running';i++){await sleep(20);streamState=await(await call('terminal/status',{id:streamed.id})).json()}
  assert.equal(streamState.output,'waiting hello')
  assert.equal(streamState.exitCode,0)
  const stopped=await(await call('terminal/start',{command:'read x',cwd:project})).json()
  assert.equal((await call('terminal/stop',{id:stopped.id})).status,200)


  assert.throws(()=>readFileSync(stored))
  // Integration credentials are owner-only configuration; no paid calls.
  assert.equal((await call('integration/status')).status,200)
  assert.equal((await call('integration/save',{name:'cloudflare',key:'mock',account:'../escape'})).status,400)
  const integrationKey='unit_test_only_secret'
  const configured=await call('integration/save',{name:'openai',key:integrationKey})
  assert.equal(configured.status,200)
  const configuredText=await configured.text()
  assert.equal(JSON.parse(configuredText).openai,true)
  assert.ok(!configuredText.includes(integrationKey))
  const status=await (await call('integration/configuration')).json()
  assert.deepEqual(status.openai,{configured:true,enabled:true})
  assert.equal((await call('integration/toggle',{name:'openai',enabled:false})).status,200)
  assert.equal((await (await call('integration/status')).json()).openai,false)
  const disabled=await (await call('integration/configuration')).text()
  assert.deepEqual(JSON.parse(disabled).openai,{configured:true,enabled:false})
  assert.ok(!disabled.includes(integrationKey))
  assert.equal((await call('integration/toggle',{name:'openai',enabled:true})).status,200)
  assert.equal((await (await call('integration/status')).json()).openai,true)
  assert.equal((await call('integration/delete',{name:'openai'})).status,200)
  assert.equal((await (await call('integration/status')).json()).openai,false)
  assert.equal((await call('integration/toggle',{name:'openai',enabled:true})).status,400)
  for(const provider of ['brave','tavily','perplexity','firecrawl','stability','recraft','gemini','openrouter-images']){
    const result=await call('integration/save',{name:provider,key:integrationKey})
    assert.equal(result.status,200)
    const body=await result.text()
    assert.equal(JSON.parse(body)[provider],true)
    assert.ok(!body.includes(integrationKey))
    assert.equal((await call('integration/delete',{name:provider})).status,200)
    assert.equal((await (await call('integration/status')).json())[provider],false)
  }
  assert.equal((await call('account/logout')).status,200)
  assert.equal((await call('fs/readDirectory',{path:project})).status,400)
  assert.equal((await call('terminal/start',{command:'pwd',cwd:project})).status,400)
})
