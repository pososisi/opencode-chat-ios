import test from 'node:test'
import assert from 'node:assert/strict'
import { mkdtempSync, mkdirSync, readFileSync, writeFileSync, rmSync, existsSync, unlinkSync, readdirSync, symlinkSync } from 'node:fs'
import { spawn, execFileSync } from 'node:child_process'
import { createInterface } from 'node:readline'
import { tmpdir } from 'node:os'
import { request } from 'node:https'
import { generateKeyPairSync, sign, X509Certificate, createHash } from 'node:crypto'
import { once } from 'node:events'
import { fileURLToPath } from 'node:url'

test('personal installer, TLS, device binding, restart and signed calls', {timeout:35000}, async t => {
  const home = mkdtempSync(tmpdir() + '/opened-tls-')
  const dir = home + '/.opened-chat/personal'
  mkdirSync(dir+'/node_modules/.bin',{recursive:true})
  writeFileSync(dir+'/node_modules/.bin/codex', `#!/usr/bin/env node
    let reads = 0
    require('readline').createInterface({input:process.stdin}).on('line', line => {
      const {id,method,params,result:answer}=JSON.parse(line)
      if (method==='turn/start' && params.testTool) {
        console.log(JSON.stringify({id,result:{turn:{id:'t'+id}}}))
        setTimeout(()=>console.log(JSON.stringify({id:'agent',method:'item/tool/call',params:{
          threadId:params.threadId,turnId:'t'+id,tool:params.testTool===true?'xtool_build':params.testTool,arguments:params.testTool===true?{configuration:'release'}:params.testArgs
        }})),10)
        return
      }
      if (id==='agent') { global.lastAnswer=answer; return }
      if (method==='thread/read' && params.crash) {
        require('fs').appendFileSync(process.cwd()+'/crash-marker','x')
        process.exit(2)
      }
      if (method==='thread/read') { console.log(JSON.stringify({id,result:global.lastAnswer||{}})); return }
      if (method==='command/exec') {
        if (params.sandboxPolicy.type!=='workspaceWrite' || params.sandboxPolicy.networkAccess!==false) process.exit(2)
        const run=require('child_process').spawnSync(params.command[0],params.command.slice(1),{cwd:params.cwd,encoding:'utf8'})
        console.log(JSON.stringify({id,result:{exitCode:run.status,stdout:run.stdout,stderr:run.stderr}}))
        return
      }
      if (method === 'account/rateLimits/read') {
        const codex = {limitId:'codex',primary:{usedPercent:25,windowDurationMins:300,resetsAt:1920000000},secondary:{usedPercent:100,windowDurationMins:10080}}
        const other = {limitName:'Review',primary:{usedPercent:0},secondary:null}
        const result = [{rateLimits:codex,rateLimitsByLimitId:{codex,review:other}},
          {rateLimits:codex},{rateLimits:{primary:null,secondary:null}}][reads++]
        console.log(JSON.stringify({id,result}))
        return
      }
      if (id) console.log(JSON.stringify({id,result:method==='account/read'?{account:{type:'chatgpt',planType:'plus'}}:params}))
    })`, {mode:0o700})
  writeFileSync(dir+'/node_modules/.bin/xtool', `#!/usr/bin/env node
    require('fs').writeFileSync('Sample.ipa',Buffer.from('504b03040102','hex'))
    console.log(process.argv.slice(2).join(' '))
    console.log('Wrote to '+process.cwd()+'/Sample.ipa')
    setTimeout(()=>process.exit(process.argv.at(-1)==='debug'?1:0),250)
  `,{mode:0o700})
  // Use the exact staged installer rather than reconstructing shell fragments.
  // The fixture helper checks production hashes and stubs only host detection
  // and native-package downloading inside a temporary installer copy.
  const repo = fileURLToPath(new URL('..',import.meta.url))
  const fixture = home+'/installer'
  execFileSync('bash',['-c','source "$1/Gateway/installer-test-fixture.sh"; opened_installer_fixture "$1" "$2"','bash',repo,fixture],{stdio:'inherit'})
  let child
  t.after(()=>{child?.kill();rmSync(home,{recursive:true,force:true})})
  async function start() {
    child = spawn('bash',[fixture+'/Gateway/install.sh'],{env:{OPENED_FOREGROUND:'1',OPENED_IOS:'0',PATH:process.env.PATH,HOME:home,OPENED_HOST:'127.0.0.1',GATEWAY_PORT:'18789'},stdio:['pipe','pipe','inherit']})
    child.stdin.end()
    for await (const line of createInterface({input:child.stdout})) {
      if (line.startsWith('https://')) return new URL(line)
    }
    throw Error('No URL')
  }
  const url = await start()
  const ca = readFileSync(dir+'/cert.pem')
  const [version,pin,secret] = url.hash.slice(1).split('.')
  assert.equal(version,'oc1')
  assert.equal(pin,new X509Certificate(ca).fingerprint256.replaceAll(':','').toLowerCase())
  function post(path,body={},signature='') {
    return new Promise((resolve,reject)=>{
      const req = request(new URL(path,url),{method:'POST',ca,agent:false,
        headers:{Authorization:'Bearer '+secret,'X-Assertion':signature}}, res=>{
        let out=''
        res.on('data',chunk=>{out+=chunk})
        res.on('end',()=>resolve({status:res.statusCode,...JSON.parse(out)}))
      })
      req.on('error',reject)
      req.end(JSON.stringify(body))
    })
  }
  const {publicKey,privateKey} = generateKeyPairSync('ec',{namedCurve:'prime256v1'})
  const keyId = publicKey.export({type:'spki',format:'der'}).toString('base64')
  const signed = input => sign('sha256',Buffer.from(input),privateKey).toString('base64')
  const {challenge} = await post('/challenge')
  assert.equal((await post('/pair',{challenge,keyId,attestation:signed(challenge)})).status,200)
  async function status(){
    const body = {keyId,challenge:(await post('/challenge')).challenge,method:'status',params:{}}
    const signature = signed(JSON.stringify(body))
    assert.equal((await post('/rpc',body,signature)).loggedIn,true)
    assert.equal((await post('/rpc',body,signature)).status,403)
    body.challenge=(await post('/challenge')).challenge
    assert.equal((await post('/rpc',body,signature)).status,403)
  }
  await status()
  async function call(method,params) {
    const body = {keyId,challenge:(await post('/challenge')).challenge,method,params}
    return post('/rpc',body,signed(JSON.stringify(body)))
  }
  assert.equal((await call('status',{})).plan,'plus')
  assert.equal((await call('status',{})).quotas,true)
  assert.equal((await call('status',{})).toolSetup,true)
  assert.equal((await call('status',{})).xtoolEnabled,false)
  assert.equal((await call('xtool/pending',{})).id,undefined)
  assert.equal((await call('status',{})).xtoolImport,true)
  assert.equal((await call('status',{})).voiceConversationContext,true)
  assert.equal((await call('status',{})).agentVoiceCapabilities,true)
  const archive=Buffer.concat([Buffer.from('xar!'),Buffer.alloc(350000,0xa7)])
  const target=home+'/Downloads/Xcode.xip'
  assert.equal((await call('xtool/importStart',{size:archive.length})).status,400)
  assert.equal((await call('xtool/importStart',{confirmed:true,size:archive.length})).status,400)
  const scriptPath = dir+'/setup-ios.sh'
  const original = readFileSync(scriptPath,'utf8')
  mkdirSync(dir+'/ios/bin',{recursive:true});writeFileSync(dir+'/ios/bin/opened-native-check','#!/bin/sh\nexit 0\n',{mode:0o700})
  writeFileSync(scriptPath,'echo @toolsReady\necho @missing\n')
  await call('xtool/setup',{phase:'tools'})
  while ((await call('xtool/setupStatus',{})).state==='running') await new Promise(resolve=>setTimeout(resolve,50))
  let upload=await call('xtool/importStart',{confirmed:true,size:archive.length})
  assert.equal(upload.chunkSize,4*1024*1024)
  assert.equal((await call('xtool/importStart',{confirmed:true,size:4})).status,400)
  assert.equal((await call('xtool/importChunk',{id:upload.id,offset:0,dataBase64:Buffer.from('fake').toString('base64')})).status,400)
  assert.equal((await call('xtool/importChunk',{id:upload.id,offset:1,dataBase64:archive.toString('base64')})).status,400)
  assert.equal((await call('xtool/importChunk',{id:upload.id,offset:0,dataBase64:archive.toString('base64')})).offset,archive.length)
  assert.equal(existsSync(target),false)
  assert.equal((await call('xtool/importFinish',{id:upload.id,sha256:'bad'})).status,400)
  assert.equal((await call('xtool/importFinish',{id:upload.id,sha256:createHash('sha256').update(archive).digest('hex')})).imported,true)
  assert.deepEqual(readFileSync(target),archive)
  assert.equal((await call('xtool/importStart',{confirmed:true,size:4})).status,400)
  unlinkSync(target)
  const versioned=home+'/Downloads/Xcode_27.3.XIP'
  writeFileSync(versioned,archive)
  assert.equal((await call('xtool/importStart',{confirmed:true,size:4})).status,400)
  unlinkSync(versioned)
  upload=await call('xtool/importStart',{confirmed:true,size:archive.length})
  assert.equal((await call('xtool/importCancel',{id:upload.id})).canceled,true)
  assert.deepEqual(readdirSync(home+'/Downloads'),[])
  assert.equal((await call('xtool/importChunk',{id:upload.id,offset:0,dataBase64:archive.toString('base64')})).status,400)
  writeFileSync(scriptPath,`echo @swiftDownload
printf '### 42.7%%\\r' >&2
sleep 0.65
echo @verify
echo @missing
`)
  const setup = () => call('xtool/setupStatus',{})
  assert.equal((await call('xtool/enable',{})).state,'missing')
  assert.equal((await call('xtool/setup',{phase:'tools'})).state,'running')
  assert.equal((await call('xtool/enable',{})).enabled,true)
  await new Promise(resolve=>setTimeout(resolve,150))
  const progress = await setup()
  assert.equal(progress.stage,'swiftDownload')
  assert.equal(progress.percent,42)
  assert.equal((await call('xtool/setup',{})).percent,42)
  assert.equal((await call('xtool/start',{cwd:home+'/work',configuration:'release'})).status,400)
  while (['running','checking'].includes((await setup()).state)) await new Promise(resolve=>setTimeout(resolve,50))
  assert.equal((await setup()).state,'missing')
  writeFileSync(scriptPath,`echo @import
printf '\\033[2K[Extracting XIP] 66%%\\r'
sleep 0.4
printf '[Extracting XIP] 72%%\\r' >&2
sleep 0.4
echo '[Installing SDK]'
sleep 0.4
exit 1
`)
  writeFileSync(home+'/Xcode_27.1.xip','test fixture')
  // Adding Xcode never auto-unpacks. A separate explicit SDK action is required.
  await new Promise(resolve=>setTimeout(resolve,5500))
  assert.equal((await setup()).state,'missing')
  await call('xtool/setup',{phase:'sdk'})
  const waitProgress=async condition=>{
    for(let tries=0;tries<30;tries++){
      const result=await setup()
      if(condition(result))return result
      await new Promise(resolve=>setTimeout(resolve,30))
    }
    assert.fail('Missing measured XIP progress transition')
  }
  await waitProgress(r=>r.state==='running'&&r.stage==='import'&&r.percent===66)
  await waitProgress(r=>r.state==='running'&&r.stage==='import'&&r.percent===72)
  await waitProgress(r=>r.state==='running'&&r.stage==='import'&&r.percent===undefined)
  while ((await setup()).state==='running') await new Promise(resolve=>setTimeout(resolve,50))
  assert.equal((await setup()).state,'failed')
  writeFileSync(scriptPath,original)
  writeFileSync(dir+'/node_modules/.bin/swift',`#!/bin/bash
if [[ $1 == package ]]; then echo '{"name":"OpenedNativeSmoke"}'; else echo "Swift version 6.4.4"; fi
`,{mode:0o700})
  writeFileSync(dir+'/node_modules/.bin/swiftc',`#!/bin/bash
if [[ $1 == --version ]]; then echo "Swift version 6.4.4"; exit 0; fi
while (($#)); do
  if [[ "$1" == -o ]]; then printf '#!/bin/sh\\necho 42\\n' > "$2"; chmod 700 "$2"; exit 0; fi
  shift
done
exit 2
`,{mode:0o700})
  await call('xtool/setup',{})
  while ((await setup()).state==='running') await new Promise(resolve=>setTimeout(resolve,50))
  assert.equal((await setup()).state,'ready')
  const {windows} = await call('account/rateLimits/read',{})
  assert.deepEqual(windows.map(w=>w.remaining),[75,0,100])
  assert.equal(windows[0].reset,1920000000)
  assert.equal(windows[1].minutes,10080)
  assert.equal(windows[2].name,'Review')
  assert.equal(windows[2].reset,null)
  assert.equal((await call('account/rateLimits/read',{})).windows.length,2)
  assert.deepEqual((await call('account/rateLimits/read',{})).windows,[])
  const {path} = await call('project/create',{name:'Проект 1'})
  assert.equal(path,home+'/work/Проект-1')
  assert.equal((await call('thread/start',{})).cwd,home+'/work/new-project')
  const first=home+'/work/new-project'
  mkdirSync(first+'/agent-folder')
  symlinkSync(first,home+'/work/alias')
  const listing=await call('project/list')
  assert.equal(listing.root,home+'/work')
  assert.equal(listing.defaultProject,first)
  assert.deepEqual(new Set(listing.paths),new Set([first,path]))
  assert.equal((await call('thread/start',{cwd:first+'/agent-folder'})).status,400)
  assert.equal((await call('thread/start',{cwd:home+'/work/alias'})).status,400)
  const backupList=await call('workspace/backupList',{path:home+'/work'})
  assert(backupList.entries.some(entry=>entry.fileName==='new-project'&&entry.isDirectory))
  // A history exported from a different VPS keeps its project-relative path.
  const archived=Buffer.from(JSON.stringify({id:'layout-fixture',name:'Fixture',cwd:'/old/work/Проект-1',turns:[]}))
  const historyUpload=await call('backup/historyStart',{confirmed:true,source:'layout-fixture',sourceRoot:'/old/work',targetRoot:home+'/work',size:archived.length,sha256:createHash('sha256').update(archived).digest('hex')})
  await call('backup/historyChunk',{id:historyUpload.id,offset:0,dataBase64:archived.toString('base64')})
  assert.equal((await call('backup/historyFinish',{id:historyUpload.id})).imported,true)
  const restoredID='restored-'+createHash('sha256').update('layout-fixture\0layout-fixture').digest('hex').slice(0,32)
  assert.equal((await call('thread/read',{threadId:restoredID})).thread.cwd,path)

  assert.equal((await call('thread/start',{cwd:path})).cwd,path)
  assert.equal((await call('thread/resume',{cwd:path})).cwd,path)
  const turn = await call('turn/start',{cwd:path,sandboxPolicy:{type:'readOnly'},openedMenuReceipts:[{service:'exa',state:'enabled'},{service:'github',state:'secret payload'}],openedClientReceiptContext:'not trusted',openedClientVoiceContext:'not trusted voice',openedAgentVoiceCapabilities:{mode:'remembered',preferred:'supertonic',voiceReply:true,available:[{provider:'voicestudio',model:'chatterbox'},{provider:'supertonic',model:'supertonic-3'}]},openedVoiceConversation:true})
  assert.equal(turn.cwd,path)
  assert(!('openedMenuReceipts' in turn))
  assert(!('openedVoiceConversation' in turn))
  assert(!('openedAgentVoiceCapabilities' in turn));assert(!('openedClientVoiceContext' in turn))
  assert.match(turn.additionalContext['opened-chat-integrations'].value,/"mode":"remembered","preferred":"supertonic"/)
  assert.match(turn.additionalContext['opened-chat-integrations'].value,/live voice conversation/)
  assert(!('openedClientReceiptContext' in turn))
  assert.match(turn.additionalContext['opened-chat-integrations'].value,/"service":"exa","state":"enabled"/)
  assert.doesNotMatch(turn.additionalContext['opened-chat-integrations'].value,/secret payload|not trusted/)
  const logs=await call('diagnostics/logs',{})
  assert(logs.entries.some(e=>e.operation==='turn/start'&&e.engine==='codex'))
  assert.doesNotMatch(JSON.stringify(logs),/secret payload|not trusted|Проект 1/)
  assert.equal(turn.sandboxPolicy.type,'readOnly')
  assert.equal((await call('project/create',{name:'../outside'})).status,400)
  assert.equal((await call('thread/start',{cwd:home})).status,400)
  async function waitBuild() {
    let state
    do {
      await new Promise(resolve=>setTimeout(resolve,60))
      state=await call('xtool/status',{})
    } while(state.state==='running')
    return state
  }
  assert.equal((await call('xtool/status',{})).state,'idle')
  assert.equal((await call('xtool/start',{cwd:path,configuration:'release'})).state,'running')
  assert.equal((await call('xtool/start',{cwd:path,configuration:'debug'})).status,400)
  // Disable after starting: the existing build runs to completion and the
  // persisted automatic-build preference is not changed by the integration switch.
  const markerDir=home+'/.local/share/openedchat/integration-state/codex'
  mkdirSync(markerDir,{recursive:true})
  const marker=markerDir+'/xtool.disabled'
  writeFileSync(marker,'openedchat-disabled-v1\n')
  assert.equal((await call('status',{})).xtoolEnabled,false)
  const built=await waitBuild()
  assert.equal((await call('xtool/start',{cwd:path,configuration:'release'})).status,400)
  assert.equal((await call('xtool/enable',{})).status,400)
  // Keep the tool name registered so re-enabling works in existing chats,
  // but the actual handler refuses to emit a confirmation marker while off.
  assert.equal((await call('thread/start',{cwd:path})).dynamicTools.some(x=>x.name==='xtool_build'),true)
  unlinkSync(marker)
  assert.equal((await call('status',{})).xtoolEnabled,true)
  assert.equal(built.state,'finished')
  assert.ok(built.log.includes('dev build --ipa --configuration release'))
  assert.ok(!built.log.includes('--sign'))
  assert.ok(built.log.includes(path+'/Sample.ipa'))
  assert.equal((await call('xtool/start',{cwd:home,configuration:'release'})).status,400)
  assert.equal((await call('xtool/start',{cwd:path,configuration:'other'})).status,400)
  const started = await call('thread/start',{cwd:path})
  assert.equal(started.dynamicTools[0].name,'xtool_build')
  for (const type of ['readOnly','workspaceWrite']) {
    await call('turn/start',{threadId:'agent-thread',cwd:path,sandboxPolicy:{type},testTool:true})
    let answer
    for(let n=0;n<40;n++){
      await new Promise(resolve=>setTimeout(resolve,45))
      answer=await call('thread/read',{})
      if(answer.success===(type==='workspaceWrite')) break
    }
    assert.equal(answer.success,type==='workspaceWrite')
    if(type==='readOnly') assert.equal((await call('xtool/status',{})).id,built.id)
    else assert.ok(answer.contentItems[0].text.includes('[[xtool-build: release]]'))
    assert.equal((await call('xtool/status',{})).id,built.id)
  }
  // Menu discovery and proposal are allowed in read-only mode and do not start builds.
  for(const [tool,args,success,expected] of [
    ['opened_list_actions',{},true,'development'],
    ['opened_list_actions',{service:'github'},true,'github-bind'],
    ['opened_list_actions',{service:'agent-skills'},true,'security-and-hardening'],
    ['opened_list_actions',{service:'agent-skills',skill:'security-and-hardening'},true,'name: security-and-hardening'],
    ['opened_list_actions',{service:'agent-skills',skill:'all'},false,'Unknown Agent Skills entry'],
    ['opened_propose_menu',{action:'connect',service:'codemagic'},true,'[[opened-menu: {"action":"connect","service":"codemagic"}]]'],
    ['opened_propose_menu',{action:'connect',service:'codemagic',token:'private-token'},false,'Invalid menu arguments']
  ]) {
    assert(started.dynamicTools.some(x=>x.name===tool))
    await call('turn/start',{threadId:'agent-thread',cwd:path,sandboxPolicy:{type:'readOnly'},testTool:tool,testArgs:args})
    let answer
    for(let n=0;n<40;n++) {
      await new Promise(resolve=>setTimeout(resolve,45))
      answer=await call('thread/read',{})
      if(answer.success===success&&answer.contentItems?.[0]?.text?.includes(expected))break
    }
    assert.equal(answer.success,success, JSON.stringify({tool,args,answer}))
    assert(answer.contentItems[0].text.includes(expected))
    assert(!JSON.stringify(answer).includes('private-token'))
    if(args.service==='agent-skills'&&success){
      const data=JSON.parse(answer.contentItems[0].text)
      if(args.skill){assert.equal(data.id,args.skill);assert(!('skills' in data))}
      else {assert.equal(data.skills.length,29);assert(!('content' in data))}
    }
    assert.equal((await call('xtool/status',{})).id,built.id)
  }
  // Only a separately signed owner action starts compilation.
  assert.equal((await call('xtool/start',{cwd:path,configuration:'release',threadId:'agent-thread'})).state,'running')
  const current=await waitBuild()
  assert.equal((await call('thread/read',{threadId:'agent-thread'})).openedIPA.id,current.id)
  assert.equal((await call('thread/read',{threadId:'other'})).openedIPA,undefined)
  assert.equal((await call('xtool/pending',{})).id,current.id)
  const args={id:current.id,path:path+'/Sample.ipa'}
  assert.equal((await call('xtool/feather',{...args,path:home+'/other.ipa'})).status,400)
  assert.equal((await call('xtool/feather',{...args,id:built.id})).status,400)
  const {token}=await call('xtool/feather',args)
  assert.equal((await call('xtool/pending',{})).id,undefined)
  assert.match(token,/^[0-9a-f]{64}$/)
  const fetchIPA=method=>new Promise((ok,fail)=>{
    const r=request(new URL('/feather/'+token+'.ipa',url),{method,ca,agent:false},res=>{
      const chunks=[]
      res.on('data',chunk=>chunks.push(chunk))
      res.on('end',()=>ok([res.statusCode,Buffer.concat(chunks).toString('hex')]))
    })
    r.on('error',fail)
    r.end()
  })
  assert.deepEqual(await fetchIPA('HEAD'),[200,''])
  assert.deepEqual(await fetchIPA('GET'),[200,'504b03040102'])
  assert.equal((await fetchIPA('GET'))[0],403)
  await call('xtool/start',{cwd:path,configuration:'debug'})
  assert.equal((await waitBuild()).state,'failed')
  assert.equal((await call('xtool/pending',{})).id,undefined)
  writeFileSync(marker,'openedchat-disabled-v1\n')
  await call('turn/start',{threadId:'disabled-agent-thread',cwd:path,sandboxPolicy:{type:'readOnly'},testTool:true})
  let disabledReply
  for(let n=0;n<40;n++){
    await new Promise(resolve=>setTimeout(resolve,45))
    disabledReply=await call('thread/read',{})
    if(disabledReply.contentItems?.[0]?.text?.includes('xtool integration disabled'))break
  }
  assert.equal(disabledReply.success,false)
  assert.match(disabledReply.contentItems[0].text,/xtool integration disabled/)
  assert.doesNotMatch(disabledReply.contentItems[0].text,/\[\[xtool-build:/)
  unlinkSync(marker)
  assert.equal((await call('thread/read',{crash:true})).status,400)
  // The HTTP listener survives process exit, the paired device still works,
  // and no potentially side-effecting call is replayed.
  assert.equal((await post('/challenge')).enrolled,true)
  await new Promise(resolve=>setTimeout(resolve,1200))
  assert.equal((await call('status',{})).loggedIn,true)
  assert.equal(readFileSync(home+'/work/crash-marker','utf8'),'x')
  child.kill()
  await once(child,'exit')
  assert.equal((await start()).href,url.href)
  assert.equal((await post('/challenge')).enrolled,true)
  assert.equal((await call('status',{})).xtoolEnabled,true)
  assert.equal((await call('xtool/pending',{})).id,undefined)
  assert.equal((await call('xtool/disable',{})).enabled,false)
  assert.equal((await call('status',{})).xtoolEnabled,false)
  await status()
})
