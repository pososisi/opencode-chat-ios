import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtempSync,mkdirSync,writeFileSync,readFileSync,rmSync,symlinkSync,linkSync,statSync,existsSync,renameSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {resolve} from 'node:path'
import {randomUUID} from 'node:crypto'
import {execFileSync} from 'node:child_process'
import {createEnsembleEngine,primaryGreeting,validRoleName,parseRoleRename} from './ensemble-engine.mjs'
import {setTimeout as wait} from 'node:timers/promises'

function fixture(t,{managed=true,configured='codex,claude,opencode',native=false,toolInstructions,reviewRun,roleModels=false,teamRequest,listMemberClaudeModels,runtimeVerified=true,nativeCatalog=false,nativeOAuthVersion=0,primaryChat=false,verifiedPrimary=true}={}){
 const home=mkdtempSync(resolve(tmpdir(),'ensemble-member-')),state=resolve(home,'state'),root=resolve(home,'work'),bins=resolve(home,'bin')
 for(const d of [state,root,bins,resolve(state,'ensemble-data'),resolve(state,'ensemble-runtime')])mkdirSync(d,{mode:0o700})
 const base=Object.fromEntries(['codex','claude','opencode'].map(p=>[p,{name:p,command:p,flags:[],readyMarker:'>',inputMethod:'sendKeys',color:'blue',icon:'o'}]))
 writeFileSync(resolve(state,'ensemble-runtime','agents.json'),JSON.stringify(base))
 const prefix='#!/usr/bin/env node\n'
 const codex=prefix+`
const fs=require('node:fs'),readline=require('node:readline')
const flag=process.env.CODEX_HOME+'/authenticated'
if(process.argv[2]==='--version'){console.log('codex-cli 0.180.0');process.exit(0)}
if(process.argv[2]==='login'){process.exit(fs.existsSync(flag)?0:1)}
if(process.argv[2]!=='app-server'){const args=process.argv.slice(2),out={args,collabRoot:process.env.COLLAB_RUNTIME_ROOT,home:process.env.CODEX_HOME,hasProxy:!!process.env.OPENED_ENSEMBLE_CODEX_TOKEN,hasKey:!!process.env.OPENAI_API_KEY||!!process.env.OPENED_ENSEMBLE_CODEX_KEY,hasPair:!!process.env.PAIR_SECRET};if(args.includes('--fixture-proxy')){const base=JSON.parse(args.find(a=>a.startsWith('model_providers.opened_ensemble_custom.base_url=')).split('=').slice(1).join('='));(async()=>{out.denied=(await fetch(base+'/responses',{method:'POST',headers:{Authorization:'Bearer wrong'}})).status;out.wrongPath=(await fetch(base+'/other',{method:'POST',headers:{Authorization:'Bearer '+process.env.OPENED_ENSEMBLE_CODEX_TOKEN}})).status;const http=require('node:http');out.oversized=await new Promise((resolve,reject)=>{let q=http.request(base+'/responses',{method:'POST',headers:{Authorization:'Bearer '+process.env.OPENED_ENSEMBLE_CODEX_TOKEN,'Content-Length':16777217}},r=>{r.resume();resolve(r.statusCode)});q.on('error',reject);q.end()});console.log(JSON.stringify(out))})()}else console.log(JSON.stringify(out));return}
readline.createInterface({input:process.stdin}).on('line',line=>{
 const q=JSON.parse(line);if(q.id===undefined)return
 let result={}
 if(q.method==='account/read')result={account:fs.existsSync(flag)?{type:'chatgpt'}:null}
 if(q.method==='model/list')result=fs.existsSync(flag+'.models-fail')?{error:'fixture-secret-model-list-failure'}:{data:[{model:'native-model-a',displayName:'Native Model A'},{model:'native-model-b',displayName:'Native Model B'}],nextCursor:null}
 if(q.method==='account/login/start')result={loginId:'native-id',userCode:'ABCD-EFGH',verificationUrl:'https://auth.openai.com/codex/device'}
 if(q.method==='account/login/cancel'){if(q.params.loginId!=='native-id')process.exit(3);result={}}
 if(q.method==='account/read'&&fs.existsSync(flag+'.slow'))setTimeout(()=>console.log(JSON.stringify({id:q.id,result})),200);else console.log(JSON.stringify({id:q.id,result}))
})
`
 const claude=prefix+`
const fs=require('node:fs'),readline=require('node:readline'),home=process.env.CLAUDE_CONFIG_DIR,marker=home+'/oauth-account'
if(process.argv[2]==='--version'){console.log('2.1.358 (Claude Code)');process.exit(0)}
if(process.argv[2]==='--help'){console.log('--model <model>');process.exit(0)}
if(process.argv[2]==='auth'&&process.argv[3]==='status'){const key=process.env.ANTHROPIC_API_KEY==='sk-ant-api03-dummyabcdefghijklmnopq',account=fs.existsSync(marker);console.log(JSON.stringify({loggedIn:key||account,authMethod:key?'api_key':account?'claude.ai':'none',configDirectory:home}));process.exit(key||account?0:1)}
if(process.argv[2]==='auth'&&process.argv[3]==='login'){if(process.env.ANTHROPIC_API_KEY||process.env.PAIR_SECRET)process.exit(7);console.log('https://claude.ai/oauth/authorize?fake-opaque-query');process.stdout.write('Paste code here if prompted > ');readline.createInterface({input:process.stdin}).on('line',line=>{if(line==='fake-code'){fs.writeFileSync(marker,'yes',{mode:0o600});process.exit(0)}process.exit(1)});return}
console.log(JSON.stringify({hasKey:!!process.env.ANTHROPIC_API_KEY,base:process.env.ANTHROPIC_BASE_URL,hasPairSecret:!!process.env.PAIR_SECRET,...(process.argv.length>2?{args:process.argv.slice(2)}:{})}))
`
 const opencode=prefix+`
const fs=require('node:fs')
const conf=process.env.XDG_CONFIG_HOME+'/opencode/opencode.json'
const nativeCatalog=${JSON.stringify(nativeCatalog)}
const nativeOAuthVersion=${nativeOAuthVersion}
if(process.argv[2]==='serve'&&nativeOAuthVersion&&!process.env.HOME.includes('/catalog-')){
 if(process.env.PAIR_SECRET||process.env.ANTHROPIC_API_KEY||!process.env.COLLAB_RUNTIME_ROOT||!process.env.OPENCODE_SERVER_PASSWORD||!process.env.XDG_DATA_HOME.includes('/members/opencode/data'))process.exit(9)
 const auth=process.env.XDG_DATA_HOME+'/opencode/auth.json',id='oauth-test',model={id:'model',name:'Model'}
 const row={id,name:'OAuth Test',models:{model}}
 const integration={id,name:'OAuth Test',methods:[{type:'oauth',id:'browser',label:'Browser'},{type:'oauth',id:'visible-form',label:'Form',form:[{key:'tenant',required:true}]}]}
 const connected=()=>fs.existsSync(auth),getIntegration=()=>({...integration,connections:connected()?[{id:'connection',type:'credential',method:'oauth'}]:[]})
 const save=()=>fs.writeFileSync(auth,JSON.stringify({[id]:{type:'oauth',access:'fixture-private-access',refresh:'fixture-private-refresh'}}),{mode:0o600})
 let pending=false
 const server=require('node:http').createServer(async(req,res)=>{
  if(req.headers.authorization!=='Basic '+Buffer.from('opencode:'+process.env.OPENCODE_SERVER_PASSWORD).toString('base64')){res.writeHead(401);return res.end()}
  const send=(obj,status=200)=>{res.writeHead(status,{'Content-Type':'application/json'});res.end(JSON.stringify(obj))}
  let raw='';for await(const b of req)raw+=b;const body=raw?JSON.parse(raw):{}
  if(req.url==='/provider')return send({all:[row],connected:connected()?[id]:[]})
  if(req.url==='/provider/auth')return send({[id]:[{type:'api',label:'API'},{type:'oauth',label:'Browser'},{type:'oauth',label:'Form',prompts:[{key:'tenant'}]}]})
  if(req.url==='/provider/'+id+'/oauth/authorize'&&body.method===1){pending=true;return send({method:'code',url:'https://accounts.example.org/authorize?state=fake'})}
  if(req.url==='/provider/'+id+'/oauth/callback'&&body.method===1&&pending&&body.code==='good-code'){save();return send(true)}
  if(req.url==='/api/provider')return send({data:[{id,name:row.name,integrationID:id,activation:'auto',package:'fixture'}]})
  if(req.url==='/api/model')return send({data:connected()?[{modelID:'model',providerID:id}]:[]})
  if(req.url==='/api/integration')return send({data:[getIntegration()]})
  if(req.url==='/api/integration/'+id)return send({data:getIntegration()})
  const base='/api/integration/'+id+'/connect/oauth'
  if(req.url===base&&req.method==='POST'&&body.methodID==='browser'){pending=true;return send({data:{attemptID:'native-attempt',mode:'auto',paste:true,url:'https://accounts.example.org/authorize?state=fake'}})}
  if(req.url===base+'/native-attempt'&&req.method==='GET')return send({data:{status:connected()?'complete':'pending'}})
  if(req.url===base+'/native-attempt'&&req.method==='DELETE'){pending=false;return send(null,204)}
  if(req.url===base+'/native-attempt/complete'&&pending&&body.code==='http://127.0.0.1:1234/callback?code=good&state=fake'){save();return send(null,204)}
  return send({error:'fixture-private-error'},400)
 })
 server.listen(0,'127.0.0.1',()=>console.log('opencode server listening on http://127.0.0.1:'+server.address().port));return
}
if(process.argv[2]==='serve'&&nativeCatalog){
 if(process.env.PAIR_SECRET||process.env.ANTHROPIC_API_KEY||process.env.COLLAB_RUNTIME_ROOT||!process.env.OPENCODE_SERVER_PASSWORD||!process.env.HOME.includes('/catalog-'))process.exit(9)
 const rows=Array.from({length:20},(_,i)=>({id:'native-'+i,name:'Native '+i,npm:'@ai-sdk/openai-compatible',env:['NATIVE_API_KEY'],api:'https://native-'+i+'.example.org/v1',models:{test:{id:'test'}}}))
 rows.push({id:'native-anthropic',name:'Native Anthropic',npm:'@ai-sdk/anthropic',env:['ANTHROPIC_API_KEY'],api:'https://anthropic.example.org/v1',models:{test:{id:'test'}}},{id:'oauth-provider',name:'OAuth Provider',npm:'@ai-sdk/openai-compatible',api:'https://oauth.example.org/v1',env:['OAUTH_TOKEN'],models:{test:{id:'test'}}},{id:'private-provider',name:'Private Provider',npm:'@ai-sdk/openai-compatible',api:'http://127.0.0.1/v1',env:['PRIVATE_KEY'],models:{test:{id:'test'}}})
 const http=require('node:http'),server=http.createServer((req,res)=>{if(req.headers.authorization!=='Basic '+Buffer.from('opencode:'+process.env.OPENCODE_SERVER_PASSWORD).toString('base64')){res.writeHead(401);return res.end()};res.setHeader('Content-Type','application/json');res.end(JSON.stringify(req.url==='/provider'?{all:rows}:{'oauth-provider':[{type:'oauth'}]}))})
 server.listen(0,'127.0.0.1',()=>console.log('opencode server listening on http://127.0.0.1:'+server.address().port));return
}
 if(process.argv[2]==='--version'){console.log((nativeOAuthVersion===2||fs.existsSync(conf+'.version-unsupported'))?'2.0.0':'1.19.6');process.exit(0)}
if(process.argv[2]==='models'){
 if(fs.existsSync(conf+'.fail')){console.error('fixture-private-cli-error');process.exit(2)}
 let c={};try{c=JSON.parse(fs.readFileSync(conf,'utf8'))}catch{}
 console.log('free/model-one')
 if(nativeOAuthVersion&&fs.existsSync(process.env.XDG_DATA_HOME+'/opencode/auth.json'))console.log('oauth-test/model')
 if(nativeCatalog){let a={};try{a=JSON.parse(fs.readFileSync(process.env.XDG_DATA_HOME+'/opencode/auth.json','utf8'))}catch{};for(const [id,credential] of Object.entries(a))if(id.startsWith('native-')&&credential.type==='api')console.log(id+'/test')}
 for(const [provider,p] of Object.entries(c.provider??{})){
  for(const id of Object.keys(p.models))console.log(provider+'/'+id)
  // A native registry may merge stock models into configured providers.
  console.log(provider+'/unrequested-stock-model')
 }
 process.exit(0)
}
console.log(JSON.stringify({args:process.argv.slice(2),collabRoot:process.env.COLLAB_RUNTIME_ROOT,profile:process.env.XDG_CONFIG_HOME,pair:!!process.env.PAIR_SECRET,claudeKey:!!process.env.ANTHROPIC_API_KEY}))
`
 for(const [p,body] of Object.entries({codex,claude,opencode}))writeFileSync(resolve(bins,p),body,{mode:0o700})
 const env={HOME:home,PATH:bins+':'+process.env.PATH,OPENED_ENSEMBLE_MANAGED:managed?'1':'0',OPENED_ENSEMBLE_ROLE_MODELS:roleModels?'1':'0',OPENED_ENSEMBLE_CHAT_MODE:primaryChat?'1':'0',OPENED_ENSEMBLE_PRIMARY_CHAT:primaryChat?'1':'0',OPENED_ENSEMBLE_PROGRAMS:configured,OPENED_ENSEMBLE_ALLOW_NATIVE_TOOLS:native?'1':'0',PAIR_SECRET:'SHOULD_NOT_INHERIT',ANTHROPIC_API_KEY:'OTHER_ENGINE_SECRET',COLLAB_RUNTIME_ROOT:'/tmp/untrusted-ensemble-root'}
 const verifyMemberClaudeAPIKey=async k=>{if(k!=='sk-ant-api03-dummyabcdefghijklmnopq')throw Error('rejected')}
 const engine=createEnsembleEngine({cwd:root,stateDir:state,env,verifyMemberClaudeAPIKey,toolInstructions,reviewRun,requestOverride:teamRequest,listMemberClaudeModels,verifyRoleRuntime:runtimeVerified?()=>roleModels:undefined,verifyChatRuntime:()=>primaryChat,verifyPrimaryRuntime:()=>verifiedPrimary})
 t.after(()=>{engine.close();rmSync(home,{recursive:true,force:true})})
 return {engine,call:engine.rpc,state,env,root,roleModelsAvailable:engine.roleModelsAvailable,primaryChatAvailable:engine.primaryChatAvailable}
}

test('Ensemble configured local member capabilities, native Codex device auth and cancellation',async t=>{
 const {call,state}=fixture(t)
 const cap=await call('ensemble/memberCapabilities')
 assert.equal(cap.managed,true)
 assert.equal(cap.members.find(x=>x.program==='codex').deviceAuth,true)
 await assert.rejects(call('ensemble/codex/loginStart',{}),/Confirm/)
 const a=await call('ensemble/codex/loginStart',{confirmed:true})
 assert.equal(a.state,'awaitingApproval');assert.equal(a.userCode,'ABCD-EFGH');assert.match(a.verificationUrl,/^https:\/\/auth\.openai\.com\/codex\/device$/)
 assert.notEqual(a.loginId,'native-id')
 assert.equal((await call('ensemble/codex/loginStart',{confirmed:true})).loginId,a.loginId)
 await assert.rejects(call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true}),/Wait/)
 await assert.rejects(call('ensemble/codex/loginStatus',{loginId:'wrong'}),/Unknown/)
 writeFileSync(resolve(state,'members','codex','authenticated.slow'),'yes',{mode:0o600})
 const stale=call('ensemble/codex/loginStatus',{loginId:a.loginId})
 const cancelled=await call('ensemble/codex/loginCancel',{loginId:a.loginId,confirmed:true})
 assert.equal(cancelled.state,'cancelled')
 const b=await call('ensemble/codex/loginStart',{confirmed:true});assert.notEqual(a.loginId,b.loginId)
 assert.deepEqual(await stale,{state:'cancelled',loginId:a.loginId})
 writeFileSync(resolve(state,'members','codex','authenticated'),'yes',{mode:0o600})
 assert.equal((await call('ensemble/codex/loginStatus',{loginId:b.loginId})).state,'authenticated')
 assert.equal((await call('ensemble/memberStatus')).members.find(x=>x.program==='codex').state,'authenticated')
 const extra=JSON.parse(readFileSync(resolve(state,'ensemble-data','agents-extra.json'),'utf8'))
 assert.equal(extra.codex.command,resolve(state,'members','codex','launch'))
})
test('Ensemble OpenCode local catalog, V1 custom provider save and model readback/native launch',async t=>{
 const {call,state,env}=fixture(t)
 const data=await call('ensemble/opencode/catalog')
 assert.equal(data.providers[0].models[0].id,'free/model-one')
 const c=await call('ensemble/memberCapabilities')
 assert.equal(c.members.find(x=>x.program==='opencode').providerSave,true)
 await assert.rejects(call('ensemble/opencode/modelSelect',{model:'not/found',confirmed:true}),/available/)
 const key='gsk_testsecret123456'
 const p={providerID:'custom',name:'Custom',baseURL:'https://example.com/v1',models:['qwen/model'],key,confirmed:true}
 await assert.rejects(call('ensemble/opencode/providerSave',{...p,name:key}),/Invalid/)
 assert.equal((await call('ensemble/opencode/providerSave',p)).configured,true)
 const found=await call('ensemble/opencode/catalog')
 const saved=found.providers.find(p=>p.id==='custom')
 assert.equal(saved.name,'Custom');assert.equal(saved.configured,true)
 assert.deepEqual(saved.models.map(x=>x.id),['custom/qwen/model'])
 assert.deepEqual((await call('ensemble/memberStatus')).members.find(x=>x.program==='opencode'),{program:'opencode',state:'unverified',apiConfigured:true})
 await assert.rejects(call('ensemble/opencode/modelSelect',{model:'custom/unrequested-stock-model',confirmed:true}),/available/)
 assert.ok(!JSON.stringify(found).includes(key))
 assert.equal((await call('ensemble/opencode/modelSelect',{model:'custom/qwen/model',confirmed:true})).selectedModel,'custom/qwen/model')
 const launcher=resolve(state,'members','opencode','launch'),out=JSON.parse(execFileSync(launcher,[],{env,encoding:'utf8'}))
 assert.deepEqual(out.args,['--model','custom/qwen/model']);assert.equal(out.pair,false);assert.equal(out.claudeKey,false);assert.equal(out.collabRoot,resolve(state,"ensemble-data","runtime"))
 assert.equal(statSync(resolve(state,'members','opencode','data','opencode','auth.json')).mode&0o777,0o600)
 assert.ok(!readFileSync(launcher,'utf8').includes(key))
})
test('Ensemble Claude API key is scoped and consumed only by Claude native launch',async t=>{
 const {call,state,env}=fixture(t)
 const key='sk-ant-api03-dummyabcdefghijklmnopq'
 assert.equal((await call('ensemble/claude/apiStatus')).configured,false)
 await assert.rejects(call('ensemble/claude/apiSave',{key:'invalid',confirmed:true}))
 assert.equal((await call('ensemble/claude/apiSave',{key,confirmed:true})).configured,true)
 const launcher=resolve(state,'members','claude','launch'),file=resolve(state,'members','claude','claude-api-credentials.json')
 assert.ok(!readFileSync(launcher,'utf8').includes(key))
 assert.equal(statSync(file).mode&0o777,0o600)
 assert.deepEqual(JSON.parse(execFileSync(launcher,[],{env,encoding:'utf8'})),{hasKey:true,base:'https://api.anthropic.com',hasPairSecret:false})
 assert.equal((await call('ensemble/memberStatus')).members.find(x=>x.program==='claude').state,'authenticated')
 assert.equal((await call('ensemble/claude/apiRemove',{confirmed:true})).configured,false)
 assert.equal(JSON.parse(execFileSync(launcher,[],{env,encoding:'utf8'})).hasKey,false)
})
test('Ensemble unmanaged, unconfigured and symlink paths fail closed',async t=>{
 const outer=fixture(t,{managed:false})
 assert.equal((await outer.call('ensemble/memberCapabilities')).managed,false)
 await assert.rejects(outer.call('ensemble/codex/loginStart',{confirmed:true}),/unavailable/)
 const {call,state}=fixture(t,{configured:'codex,opencode'})
 await assert.rejects(call('ensemble/claude/apiSave',{key:'do-not-send',confirmed:true}),/unavailable/)
 const p=resolve(state,'ensemble-data','agents-extra.json')
 symlinkSync(resolve(state,'nonexistent'),p)
 await assert.rejects(call('ensemble/codex/loginStart',{confirmed:true}),/Unsafe|unavailable/)
})

test('Ensemble custom Codex Responses mode keeps provider key and ChatGPT account separate',async t=>{
 const {call,state,env}=fixture(t),key='example_secret_12345678'
 assert.equal((await call('ensemble/memberCapabilities')).members.find(x=>x.program==='codex').customProvider,true)
 assert.deepEqual(await call('ensemble/codex/providerStatus'),{mode:'chatgpt',configured:false})
 const args={baseURL:'https://api.example.com/v1',model:'custom/model',key,confirmed:true}
 await assert.rejects(call('ensemble/codex/providerSave',{...args,baseURL:'https://127.0.0.1/v1'}),/public HTTPS/)
 assert.deepEqual(await call('ensemble/codex/providerSave',args),{mode:'custom',configured:true,baseURL:args.baseURL,model:args.model})
 await assert.rejects(call('ensemble/codex/loginStart',{confirmed:true}),/Switch/)
 const launcher=resolve(state,'members','codex','launch'),out=JSON.parse(execFileSync(launcher,['--fixture-proxy'],{env,encoding:'utf8'}))
 assert.equal(out.denied,403);assert.equal(out.wrongPath,403);assert.equal(out.oversized,413)
 assert.equal(out.home,resolve(state,'members','codex','custom-home'));assert.equal(out.hasProxy,true);assert.equal(out.hasKey,false);assert.equal(out.hasPair,false)
 assert.ok(out.args.some(x=>/base_url="http:\/\/127\.0\.0\.1:\d+"/.test(x)));assert.ok(out.args.includes('model_providers.opened_ensemble_custom.requires_openai_auth=false'));assert.ok(out.args.includes('shell_environment_policy.exclude=["OPENED_ENSEMBLE_CODEX_TOKEN"]'));assert.ok(!JSON.stringify(out).includes(key))
 assert.equal((await call('ensemble/memberStatus')).members.find(x=>x.program==='codex').state,'unverified')
 const file=resolve(state,'members','codex','custom-provider.json');writeFileSync(file,'null')
 await assert.rejects(call('ensemble/codex/providerStatus'),/Invalid stored/)
 await assert.rejects(call('ensemble/codex/loginStart',{confirmed:true}),/Switch/)
 writeFileSync(file,JSON.stringify({baseURL:args.baseURL,model:key,key}))
 await assert.rejects(call('ensemble/codex/providerStatus'),e=>/Invalid stored/.test(e.message)&&!e.message.includes(key))
 assert.equal((await call('ensemble/codex/providerUseChatGPT',{confirmed:true})).mode,'chatgpt')
 const official=JSON.parse(execFileSync(launcher,[],{env,encoding:'utf8'}));assert.equal(official.home,resolve(state,'members','codex'));assert.equal(official.hasProxy,false);assert.deepEqual(official.args,["-c","shell_environment_policy.set.COLLAB_RUNTIME_ROOT="+JSON.stringify(resolve(state,"ensemble-data","runtime"))]);assert.equal(official.collabRoot,resolve(state,"ensemble-data","runtime"))
})
test('Ensemble reserves member changes during asynchronous native launch preparation',async t=>{
 let entered,release;const started=new Promise(r=>entered=r);const blocker=new Promise((_,reject)=>release=()=>reject(Error('fixture stop')))
 const {call,state}=fixture(t,{native:true,toolInstructions:()=>{entered();return blocker}})
 const login=await call('ensemble/codex/loginStart',{confirmed:true});writeFileSync(resolve(state,'members','codex','authenticated'),'yes',{mode:0o600});await call('ensemble/codex/loginStatus',{loginId:login.loginId})
 await call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true})
 const team=(await call('model/list')).data.find(x=>x.openedEnsembleMembers[0]==='codex'&&x.openedEnsembleMembers[1]==='opencode')
 const {thread}=await call('thread/start',{model:team.model})
 const launch=call('turn/start',{threadId:thread.id,model:team.model,input:[{type:'text',text:'fixture no network'}],sandboxPolicy:{type:'dangerFullAccess'}})
 const rejected=assert.rejects(launch,/fixture stop/);await started
 await assert.rejects(call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true}),/Wait/)
 release();await rejected
 assert.equal((await call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true})).selectedModel,'free/model-one')
})

test('Ensemble native Claude account sign-in is scoped, blocks mutation during login and verifies account',async t=>{
 const {call,state}=fixture(t),prefix='ensemble/claude/'
 assert.equal((await call('ensemble/memberCapabilities')).members.find(x=>x.program==='claude').accountLogin,true)
 await call(prefix+'apiSave',{key:'sk-ant-api03-dummyabcdefghijklmnopq',confirmed:true});await assert.rejects(call(prefix+'loginStart',{confirmed:true}),/Remove/);await call(prefix+'apiRemove',{confirmed:true})
 const a=await call(prefix+'loginStart',{confirmed:true});async function wait(states){for(let i=0;i<100;i++){const r=await call(prefix+'loginStatus',{loginId:a.loginId});if(states.includes(r.state))return r;await new Promise(r=>setTimeout(r,20))}throw Error('Timed out')}
 assert.equal((await wait(['awaitingCode'])).verificationUrl,'https://claude.ai/oauth/authorize?fake-opaque-query')
 await assert.rejects(call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true}),/Wait/)
 await call(prefix+'loginSubmit',{loginId:a.loginId,code:'fake-code',confirmed:true});assert.equal((await wait(['authenticated'])).state,'authenticated')
 assert.equal((await call('ensemble/memberStatus')).members.find(x=>x.program==='claude').state,'authenticated')
 assert.equal((await call(prefix+'apiStatus')).configured,false)
})

test('Ensemble independent review uses only the configured worker API model and approved evidence',async t=>{
 const seen=[]
 const {call,root}=fixture(t,{reviewRun:async payload=>{seen.push(payload);return 'independent findings'}})
 const key='fixture-secret-key'
 const plan={cwd:root,team:'opencode+codex',reviewerId:'codex',requestId:randomUUID(),confirmed:true,evidence:'Review approved plan only'}
 assert.deepEqual((await call('egm/options',{cwd:root,team:plan.team})).routes,[])
 await call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'custom/model',key,confirmed:true})
 const options=await call('egm/options',{cwd:root,team:plan.team})
 assert.equal(options.routes.length,1);assert.match(options.routes[0].id,/^codex:[a-f0-9]{64}$/);assert.equal(options.routes[0].label,'Codex');assert.equal(options.routes[0].model,'custom/model');assert.equal(options.routes[0].host,'example.com');plan.reviewerId=options.routes[0].id
 assert.ok(!JSON.stringify(options).includes(key))
 assert.deepEqual((await call('egm/options',{cwd:root,team:'codex+claude'})).routes,[])
 await assert.rejects(call('egm/start',{...plan,team:'codex+claude'}),/unavailable/)
 const receipt=await call('egm/start',{...plan,requestId:randomUUID()})
 await new Promise(resolve=>setImmediate(resolve))
 const status=await call('egm/status',{cwd:root,id:receipt.id,team:plan.team})
 assert.equal(status.state,'completed');assert.equal(status.result,'independent findings')
 assert.equal(seen.length,1);assert.equal(seen[0].route.mode,'responses')
 assert.equal(seen[0].evidence,plan.evidence)
 assert.ok(!JSON.stringify(status).includes(key))
})

test('Ensemble Claude reviewer requires configured API key and explicit private model, never OAuth/default',async t=>{
 const {call,root,state}=fixture(t)
 const key='sk-ant-api03-dummyabcdefghijklmnopq'
 const team='codex+claude'
 assert.deepEqual((await call('egm/options',{cwd:root,team})).routes,[])
 await call('ensemble/claude/apiSave',{key,confirmed:true})
 assert.deepEqual((await call('egm/options',{cwd:root,team})).routes,[])
 const file=resolve(state,'members','claude','settings.json')
 writeFileSync(file,JSON.stringify({model:'sonnet'}),{mode:0o600})
 assert.deepEqual((await call('egm/options',{cwd:root,team})).routes,[])
 writeFileSync(file,JSON.stringify({model:'claude-fixture-id'}),{mode:0o600})
 const options=await call('egm/options',{cwd:root,team})
 assert.equal(options.routes.length,1);assert.equal(options.routes[0].model,'claude-fixture-id')
 assert.equal(options.routes[0].label,'Claude Code');assert.equal(options.routes[0].host,'api.anthropic.com');assert.ok(!JSON.stringify(options).includes(key))
 await call('ensemble/claude/apiRemove',{confirmed:true})
 assert.deepEqual((await call('egm/options',{cwd:root,team})).routes,[])
})

test('Ensemble chat role model catalogs use configured members, not pair IDs or shared provider credentials',async t=>{
 const {call,state,roleModelsAvailable}=fixture(t,{roleModels:true})
 assert.equal(roleModelsAvailable,true)
 const team='codex+opencode',customKey='private-fixture-key-123'
 await call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:customKey,confirmed:true})
 await call('ensemble/opencode/providerSave',{providerID:'custom',name:'Fixture',baseURL:'https://example.org/v1',models:['qwen/first','qwen/second'],key:'private-opencode-key-123',confirmed:true})
 assert.equal((await call('ensemble/opencode/catalog')).selectedModel,undefined)
 const result=await call('ensemble/roleModels',{team})
 assert.equal(result.team,team);assert.equal(result.available,true)
 const main=result.roles.find(x=>x.role==='main'),reviewer=result.roles.find(x=>x.role==='reviewer')
 assert.equal(main.program,'codex');assert.equal(reviewer.program,'opencode')
 assert.deepEqual(main.models.map(x=>x.id),['codex/custom'])
 assert.deepEqual(reviewer.models.map(({id,name,providerID,providerName})=>({id,name,providerID,providerName})),[
  {id:'custom/qwen/first',name:'qwen/first',providerID:'custom',providerName:'Fixture'},
  {id:'custom/qwen/second',name:'qwen/second',providerID:'custom',providerName:'Fixture'}
 ])
 assert.equal(reviewer.defaultModel,undefined)
 assert(reviewer.models.every(x=>x.reviewerId)) // explicit independent review requires no default
 assert(!JSON.stringify(result).includes(customKey));assert(!JSON.stringify(result).includes('private-opencode-key-123'))
 await call('ensemble/opencode/modelSelect',{model:'custom/qwen/first',confirmed:true})
 assert.equal((await call('ensemble/opencode/catalog')).selectedModel,'custom/qwen/first')
 const reverse=await call('ensemble/roleModels',{team:'opencode+codex'})
 assert.equal(reverse.roles.find(x=>x.role==='main').program,'opencode')
 assert.equal(reverse.roles.find(x=>x.role==='reviewer').program,'codex')
 await assert.rejects(call('ensemble/roleModels',{team:'codex+codex'}),/team/i)
 const disabled=fixture(t,{roleModels:false})
 assert.equal(disabled.roleModelsAvailable,false)
 const unavailable=await disabled.call('ensemble/roleModels',{team})
 assert.equal(unavailable.available,false)
 const tampered=fixture(t,{roleModels:true,runtimeVerified:false})
 assert.equal(tampered.roleModelsAvailable,false)
 assert.equal((await tampered.call('ensemble/roleModels',{team})).available,false)
})

test('Ensemble offers vetted API-key presets without auto-enabling their models or replacing credentials',async t=>{
 const {call,state}=fixture(t,{roleModels:true})
 const before=await call('ensemble/opencode/catalog')
 const preset=before.availableProviders.find(x=>x.id==='groq')
 assert.deepEqual(preset,{id:'groq',name:'Groq',baseURL:'https://api.groq.com/openai/v1',credentialMode:'apiKey',connectable:true})
 assert.equal(before.catalogSource,'presets')
 assert(before.availableProviders.every(x=>x.connectable&&x.baseURL.startsWith('https://')))
 assert(before.providers.every(x=>x.id!=='groq'))
 const params={providerID:preset.id,name:preset.name,baseURL:preset.baseURL,models:['selected/model'],key:'fixture-groq-key-123',confirmed:true}
 await call('ensemble/opencode/providerSave',params)
 await assert.rejects(call('ensemble/opencode/providerSave',params),/already exists/)
 const after=await call('ensemble/opencode/catalog')
 assert(after.availableProviders.every(x=>x.id!=='groq'))
 assert.deepEqual(after.providers.find(x=>x.id==='groq').models.map(x=>x.id),['groq/selected/model'])
 const role=(await call('ensemble/roleModels',{team:'opencode+codex',role:'main'})).roles[0]
 assert.deepEqual(role.models,[{id:'groq/selected/model',name:'selected/model',providerID:'groq',providerName:'Groq',providerEditable:true}])
 assert.equal(role.defaultModel,undefined)
 assert.equal(JSON.parse(readFileSync(resolve(state,'members','opencode','config','opencode','opencode.json'),'utf8')).model,undefined)
 assert(!JSON.stringify(after).includes(params.key));assert(!JSON.stringify(role).includes(params.key))
})

test('Ensemble native provider catalog expands beyond presets with exact native credential scope',async t=>{
 const {call,state}=fixture(t,{nativeCatalog:true,roleModels:true})
 const data=await call('ensemble/opencode/catalog')
 assert.equal(data.catalogSource,'native');assert.equal(data.availableProviders.length,23)
 const preset=data.availableProviders.find(x=>x.id==='native-anthropic')
 assert.deepEqual(preset,{id:'native-anthropic',name:'Native Anthropic',baseURL:'https://anthropic.example.org/v1',native:true,credentialMode:'apiKey',connectable:true})
 assert.deepEqual(data.availableProviders.find(x=>x.id==='oauth-provider'),{id:'oauth-provider',name:'OAuth Provider',credentialMode:'oauth',connectable:false})
 assert.equal(data.availableProviders.find(x=>x.id==='private-provider').connectable,false)
 const key='fixture-native-secret-123',params={providerID:preset.id,baseURL:preset.baseURL,key,native:true,confirmed:true}
 await assert.rejects(call('ensemble/opencode/providerSave',{...params,baseURL:'https://wrong.example.org/v1'}),/changed/)
 await assert.rejects(call('ensemble/opencode/providerSave',{...params,providerID:'oauth-provider'}),/changed/)
 const receipt=await call('ensemble/opencode/providerSave',params)
 assert.deepEqual(receipt,{providerID:preset.id,name:preset.name,baseURL:preset.baseURL,native:true,configured:true,models:[]})
 const member=resolve(state,'members','opencode'),auth=JSON.parse(readFileSync(resolve(member,'data','opencode','auth.json'),'utf8'))
 assert.deepEqual(auth,{[preset.id]:{type:'api',key}})
 assert(!existsSync(resolve(member,'config','opencode','opencode.json')))
 const after=await call('ensemble/opencode/catalog'),role=await call('ensemble/roleModels',{team:'opencode+codex',role:'main'})
 assert(!after.availableProviders.some(x=>x.id===preset.id));assert(after.providers.some(x=>x.id===preset.id&&x.configured&&x.models.some(m=>m.id===preset.id+'/test')))
 assert(role.roles[0].models.some(x=>x.id===preset.id+'/test'))
 assert(!JSON.stringify({receipt,after,role}).includes(key))
 await assert.rejects(call('ensemble/opencode/providerSave',params),/already exists/)
})

test('Ensemble edits only the selected scoped compatible provider without returning stored keys',async t=>{
 const {call,state,root}=fixture(t,{native:true,roleModels:true,teamRequest:async()=>assert.fail('Do not launch a stale model')})
 const details='ensemble/opencode/providerDetails',update='ensemble/opencode/providerUpdate'
 const first={providerID:'target',name:'Target Provider',baseURL:'https://example.org/v1',models:['old/model','retained/model'],key:'fixture-target-key-123',confirmed:true}
 const other={providerID:'other',name:'Other Provider',baseURL:'https://example.com/v1',models:['other/model'],key:'fixture-other-key-123',confirmed:true}
 await call('ensemble/opencode/providerSave',first);await call('ensemble/opencode/providerSave',other)
 await call('ensemble/codex/providerSave',{baseURL:'https://example.net/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
 const cap=await call('ensemble/memberCapabilities')
 assert.equal(cap.members.find(x=>x.program==='opencode').providerEdit,true)
 const firstPublic={providerID:first.providerID,name:first.name,baseURL:first.baseURL,models:first.models,configured:true}
 assert.deepEqual(await call(details,{providerID:first.providerID}),firstPublic)
 assert(!JSON.stringify(await call(details,{providerID:first.providerID})).includes(first.key))
 const configPath=resolve(state,'members','opencode','config','opencode','opencode.json'),authPath=resolve(state,'members','opencode','data','opencode','auth.json'),codexPath=resolve(state,'members','codex','custom-provider.json')
 const read=path=>JSON.parse(readFileSync(path,'utf8'))
 const originalOther=read(configPath).provider.other,originalOtherAuth=read(authPath).other,originalCodex=read(codexPath)
 await assert.rejects(call(details,{providerID:'unknown'}),/unavailable/)
 await assert.rejects(call(details,{providerID:'opencode'}),/unavailable/)
 await assert.rejects(call(details,{providerID:first.providerID,key:'must-not-accept'}),/Invalid/)
 await assert.rejects(call(update,{...first,providerID:'unknown'}),/unavailable/)
 await assert.rejects(call(update,{...first,providerID:'__proto__'}),/unavailable/)
 await assert.rejects(call(update,{...first,confirmed:false}),/Confirm/)
 await call('ensemble/opencode/modelSelect',{model:'target/old/model',confirmed:true})
 const updated={...first,name:'Updated Target',models:['retained/model','new/model'],key:''}
 const result=await call(update,{...updated,baseURL:first.baseURL+'/'}) // same normalized endpoint
 assert.deepEqual(result,{providerID:first.providerID,name:updated.name,baseURL:first.baseURL,models:updated.models,configured:true})
 assert(!JSON.stringify(result).includes(first.key));assert.equal(read(authPath).target.key,first.key)
 assert.equal(read(configPath).model,undefined) // removed selected model, no fallback
 assert.deepEqual(read(configPath).provider.other,originalOther)
 assert.deepEqual(read(authPath).other,originalOtherAuth);assert.deepEqual(read(codexPath),originalCodex)
 assert.equal((await call('ensemble/opencode/catalog')).providers.find(x=>x.id==='target').editable,true)
 const team='codex+opencode',catalog=await call('ensemble/roleModels',{team,role:'reviewer'})
 assert.deepEqual(catalog.roles[0].models.filter(x=>x.providerID==='target').map(x=>x.id),['target/retained/model','target/new/model'])
 assert(catalog.roles[0].models.filter(x=>x.providerID==='target').every(x=>x.providerEditable))
 assert.deepEqual((await call('egm/options',{cwd:root,team,reviewerModel:'target/old/model'})).routes,[])
 const {thread}=await call('thread/start',{cwd:root,model:team})
 await assert.rejects(call('turn/start',{threadId:thread.id,model:team,openedRoleModels:{main:'codex/custom',reviewer:'target/old/model'},input:[{type:'text',text:'no stale launch'}],sandboxPolicy:{type:'dangerFullAccess'}}),/no longer available/)
 await call('ensemble/opencode/modelSelect',{model:'other/other/model',confirmed:true})
 let stableConfig=read(configPath),stableAuth=read(authPath)
 await assert.rejects(call(update,{...updated,baseURL:'https://example.org/v2'}),/changed endpoint/)
 assert.deepEqual(read(configPath),stableConfig);assert.deepEqual(read(authPath),stableAuth)
 const replacement={...updated,baseURL:'https://example.net/v2',key:'fixture-new-key-123'}
 await assert.rejects(call(update,{...replacement,name:first.key}),e=>e.message==='Invalid OpenCode provider fields'&&!e.message.includes(first.key))
 assert.deepEqual(read(configPath),stableConfig);assert.deepEqual(read(authPath),stableAuth)
 const changed=await call(update,replacement)
 assert.deepEqual(changed,{providerID:first.providerID,name:updated.name,baseURL:replacement.baseURL,models:updated.models,configured:true})
 assert(!JSON.stringify(changed).includes(replacement.key));assert.equal(read(authPath).target.key,replacement.key)
 assert.equal(read(configPath).model,'other/other/model') // preserve unrelated default
 assert.deepEqual(read(configPath).provider.other,originalOther);assert.deepEqual(read(authPath).other,originalOtherAuth);assert.deepEqual(read(codexPath),originalCodex)
 stableConfig=read(configPath);stableAuth=read(authPath)
 writeFileSync(configPath+'.fail','fail',{mode:0o600})
 await assert.rejects(call(update,{...replacement,models:['failed/model'],key:'fixture-failed-key-123'}),/could not load/)
 rmSync(configPath+'.fail')
 assert.deepEqual(read(configPath),stableConfig);assert.deepEqual(read(authPath),stableAuth)
 // Unsupported CLI or advanced owner-managed configuration cannot be edited.
 writeFileSync(configPath+'.version-unsupported','version',{mode:0o600})
 assert.equal((await call('ensemble/memberCapabilities')).members.find(x=>x.program==='opencode').providerEdit,false)
 assert.equal((await call('ensemble/opencode/catalog')).providers.find(x=>x.id==='target').editable,false)
 await assert.rejects(call(details,{providerID:'target'}),/CLI version/)
 await assert.rejects(call(update,replacement),/CLI version/)
 rmSync(configPath+'.version-unsupported')
 const advanced=read(configPath);advanced.provider.target.options.extra='owner-managed-option'
 writeFileSync(configPath,JSON.stringify(advanced),{mode:0o600})
 assert.equal((await call('ensemble/opencode/catalog')).providers.find(x=>x.id==='target').editable,false)
 await assert.rejects(call(details,{providerID:'target'}),/unavailable/)
 await assert.rejects(call(update,replacement),/unavailable/)
 assert.deepEqual(read(configPath),advanced);assert.deepEqual(read(authPath),stableAuth)
 // A corrupted or secret-containing detail never returns the sensitive value.
 const corrupted={...stableConfig,provider:{...stableConfig.provider,target:{...stableConfig.provider.target,name:replacement.key}}}
 writeFileSync(configPath,JSON.stringify(corrupted),{mode:0o600})
 await assert.rejects(call(details,{providerID:'target'}),e=>!e.message.includes(replacement.key))
 await assert.rejects(call(update,replacement),e=>!e.message.includes(replacement.key))
 assert.deepEqual(read(configPath),corrupted);assert.deepEqual(read(authPath),stableAuth)
})

test('Ensemble configured catalogue discovery failures do not become a successful empty model list',async t=>{
 let claudeFails=false
 const {call,state,root}=fixture(t,{native:true,roleModels:true,listMemberClaudeModels:async()=>{if(claudeFails)throw Error('fixture-private-api-error');return ['claude-fixture-a']},teamRequest:async()=>assert.fail('No launch after failed model discovery')})
 const login=await call('ensemble/codex/loginStart',{confirmed:true})
 const codexFlag=resolve(state,'members','codex','authenticated')
 writeFileSync(codexFlag,'yes',{mode:0o600})
 await call('ensemble/codex/loginStatus',{loginId:login.loginId})
 await call('ensemble/claude/apiSave',{key:'sk-ant-api03-dummyabcdefghijklmnopq',confirmed:true})
 await call('ensemble/opencode/providerSave',{providerID:'custom',name:'Fixture',baseURL:'https://example.org/v1',models:['qwen/first'],key:'fixture-key-123',confirmed:true})
 const openCodeTeam='codex+opencode',nativeTeam='codex+claude'
 assert.equal((await call('ensemble/roleModels',{team:openCodeTeam,role:'reviewer'})).roles[0].models.length,1)
 assert.equal((await call('ensemble/roleModels',{team:nativeTeam,role:'main'})).roles[0].models[0].providerName,'ChatGPT')
 assert.equal((await call('ensemble/roleModels',{team:nativeTeam,role:'reviewer'})).roles[0].models[0].providerName,'Anthropic API')
 const failFlag=resolve(state,'members','opencode','config','opencode','opencode.json.fail')
 writeFileSync(failFlag,'fail',{mode:0o600});writeFileSync(codexFlag+'.models-fail','fail',{mode:0o600});claudeFails=true
 await assert.rejects(call('ensemble/roleModels',{team:openCodeTeam,role:'reviewer'}),e=>e.message==='Could not refresh OpenCode model catalogue')
 await assert.rejects(call('ensemble/roleModels',{team:nativeTeam,role:'main'}),e=>e.message==='Could not refresh Codex model catalogue')
 await assert.rejects(call('ensemble/roleModels',{team:nativeTeam,role:'reviewer'}),e=>e.message==='Could not refresh Claude Code model catalogue')
 rmSync(codexFlag+'.models-fail')
 const {thread}=await call('thread/start',{cwd:root,model:openCodeTeam})
 await assert.rejects(call('turn/start',{threadId:thread.id,model:openCodeTeam,openedRoleModels:{main:'native-model-a',reviewer:'custom/qwen/first'},input:[{type:'text',text:'fixture'}],sandboxPolicy:{type:'dangerFullAccess'}}),/Could not refresh OpenCode model catalogue/)
 assert.deepEqual((await call('thread/read',{threadId:thread.id})).thread.turns,[])
 rmSync(failFlag);claudeFails=false
 assert.deepEqual((await call('ensemble/roleModels',{team:openCodeTeam,role:'reviewer'})).roles[0].models.map(x=>x.id),['custom/qwen/first'])
 rmSync(codexFlag) // account/read explicitly confirms logout: genuine empty
 assert.deepEqual((await call('ensemble/roleModels',{team:nativeTeam,role:'main'})).roles[0].models,[])
 await call('ensemble/claude/apiRemove',{confirmed:true}) // auth status exit 1 + loggedIn:false also genuine empty
 assert.deepEqual((await call('ensemble/roleModels',{team:nativeTeam,role:'reviewer'})).roles[0].models,[])
})

test('Ensemble role-specific native launch and Goldfish reviewer honor exact chosen models, scoped to chat',async t=>{
 let state,env
 const launched=[],seen=[]
 const {call,root,state:fixtureState,env:fixtureEnv}=fixture(t,{roleModels:true,native:true,reviewRun:async p=>{seen.push(p);return 'review output'},teamRequest:async(path,method,body)=>{
  if(path==='/api/v1/health')return {status:'healthy'}
  if(path==='/api/ensemble/teams'&&method==='POST'){
   const extra=JSON.parse(readFileSync(resolve(state,'ensemble-data','agents-extra.json'),'utf8'))
   assert.equal(body.agents.length,2);assert.equal(body.agentsExplicit,true)
   const actual=body.agents.map(agent=>{
    assert.match(agent.program,/^(codex|opencode)-opened-role-[0-9a-f]{32}$/)
    const config=extra[agent.program];assert(config);assert(existsSync(config.command))
    return {alias:agent.program,command:config.command,role:agent.role,out:JSON.parse(execFileSync(config.command,config.flags,{env,encoding:'utf8'}))}
   })
   launched.push({body,actual})
   return {team:{id:'team-'+launched.length,agents:body.agents}}
  }
  if(/^\/api\/ensemble\/teams\/team-\d+$/.test(path))return {team:{id:path.split('/').at(-1),status:'completed',result:{summary:'fixture summary'}},messages:[]}
  throw Error('Unexpected fixture request '+path)
 }})
 state=fixtureState;env=fixtureEnv
 const team='codex+opencode'
 await call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
 await call('ensemble/opencode/providerSave',{providerID:'custom',name:'Fixture',baseURL:'https://example.org/v1',models:['qwen/first','qwen/second'],key:'fixture-opencode-key-123',confirmed:true})
 const {thread:a}=await call('thread/start',{cwd:root,model:team})
 const {thread:b}=await call('thread/start',{cwd:root,model:team})
 const common={cwd:root,model:team,input:[{type:'text',text:'fixture'}],sandboxPolicy:{type:'dangerFullAccess'}}
 await assert.rejects(call('turn/start',{...common,threadId:a.id}),/configure this Ensemble member/)
 await assert.rejects(call('turn/start',{...common,threadId:a.id,openedRoleModels:{main:'qwen/first',reviewer:'custom/qwen/second'}}),/model/i)
 assert.equal(launched.length,0)
 await call('turn/start',{...common,threadId:a.id,openedRoleModels:{main:'codex/custom',reviewer:'custom/qwen/second'}})
 assert.equal(launched.length,1)
 const first=launched[0].actual
 assert.equal(first[0].role,'lead');assert.equal(first[1].role,'worker')
 assert(first[0].out.args.includes('model="codex/custom"')||first[0].out.args.includes('codex/custom'))
 assert.equal(first[0].out.collabRoot,resolve(state,'ensemble-data','runtime'));assert.equal(first[1].out.collabRoot,resolve(state,'ensemble-data','runtime'));assert(first[0].out.args.includes('shell_environment_policy.set.COLLAB_RUNTIME_ROOT='+JSON.stringify(resolve(state,'ensemble-data','runtime'))))
 assert.equal(first[0].out.hasKey,false);assert.equal(first[0].out.hasPair,false)
 assert.equal(first[1].out.args[first[1].out.args.indexOf('--model')+1],'custom/qwen/second')
 assert.equal(first[1].out.pair,false);assert.equal(first[1].out.claudeKey,false)
 for(const a of first)assert.throws(()=>execFileSync(a.command,['--model','wrong-model'],{env,encoding:'utf8'}))
 assert.equal((await call('ensemble/opencode/catalog')).selectedModel,undefined)
 await call('thread/read',{threadId:a.id})
 for(const a of first){assert(!existsSync(a.command));assert(!Object.hasOwn(JSON.parse(readFileSync(resolve(state,'ensemble-data','agents-extra.json'),'utf8')),a.alias))}
 await call('turn/start',{...common,threadId:b.id,openedRoleModels:{main:'codex/custom',reviewer:'custom/qwen/first'}})
 assert.equal(launched.length,2)
 assert.equal(launched[1].actual[1].out.args[launched[1].actual[1].out.args.indexOf('--model')+1],'custom/qwen/first')
 assert.notEqual(launched[1].actual[1].alias,first[1].alias)
 await call('thread/read',{threadId:b.id})
 const options=await call('egm/options',{cwd:root,team,chat:a.id,reviewerModel:'custom/qwen/second'})
 assert.equal(options.routes.length,1); assert.equal(options.routes[0].model,'qwen/second')
 const p={cwd:root,team,chat:a.id,reviewerModel:'custom/qwen/second',reviewerId:options.routes[0].id,evidence:'approved evidence',requestId:randomUUID(),confirmed:true}
 await assert.rejects(call('egm/start',{...p,reviewerModel:'custom/qwen/first'}),/unavailable/)
 const job=await call('egm/start',{...p,requestId:randomUUID()})
 await new Promise(r=>setImmediate(r))
 assert.equal(seen.length,1);assert.equal(seen[0].route.model,'qwen/second')
 await assert.rejects(call('egm/status',{cwd:root,team,chat:b.id,reviewerModel:p.reviewerModel,id:job.id}),/not found/)
 await assert.rejects(call('egm/status',{cwd:root,team,chat:a.id,reviewerModel:'custom/qwen/first',id:job.id}),/not found/)
 assert.equal((await call('egm/status',{cwd:root,team,chat:a.id,reviewerModel:p.reviewerModel,id:job.id})).state,'completed')
})

test('Codex OAuth and Claude API role models use the member accounts and exact selected native flags',async t=>{
 let state,env,seen=[],listCalls=0
 const key='sk-ant-api03-dummyabcdefghijklmnopq',team='codex+claude'
 const f=fixture(t,{native:true,roleModels:true,listMemberClaudeModels:async token=>{
  listCalls++;assert.equal(token,key);return ['claude-fixture-a','claude-fixture-b','bad/other','claude-'+key,'claude-fixture-a']
 },teamRequest:async(path,method,body)=>{
  assert.equal(path,'/api/ensemble/teams');assert.equal(method,'POST')
  const config=JSON.parse(readFileSync(resolve(state,'ensemble-data','agents-extra.json'),'utf8'))
  seen=body.agents.map(a=>({program:a.program,command:config[a.program].command,out:JSON.parse(execFileSync(config[a.program].command,config[a.program].flags,{env,encoding:'utf8'}))}))
  return {team:{id:'native-team',agents:body.agents}}
 }})
 state=f.state;env=f.env
 const initial=await f.call('ensemble/roleModels',{team})
 assert(initial.roles.every(r=>r.models.length===0));assert.equal(listCalls,0)
 const login=await f.call('ensemble/codex/loginStart',{confirmed:true})
 writeFileSync(resolve(state,'members','codex','authenticated'),'yes',{mode:0o600})
 await f.call('ensemble/codex/loginStatus',{loginId:login.loginId})
 await f.call('ensemble/claude/apiSave',{key,confirmed:true})
 const mainOnly=await f.call('ensemble/roleModels',{team,role:'main'})
 assert.deepEqual(mainOnly.roles.map(x=>[x.role,x.program]),[['main','codex']])
 assert.equal(listCalls,0) // inspecting Main must not query Reviewer's API
 const reviewOnly=await f.call('ensemble/roleModels',{team,role:'reviewer'})
 assert.deepEqual(reviewOnly.roles.map(x=>[x.role,x.program]),[['reviewer','claude']])
 assert.equal(listCalls,1)
 await assert.rejects(f.call('ensemble/roleModels',{team,role:'worker'}),/Invalid/)
 await assert.rejects(f.call('ensemble/roleModels',{team,role:'',key}),/Invalid/)
 const cats=await f.call('ensemble/roleModels',{team})
 const codex=cats.roles.find(x=>x.role==='main'),claude=cats.roles.find(x=>x.role==='reviewer')
 assert.deepEqual(codex.models.map(x=>x.id),['native-model-a','native-model-b'])
 assert.deepEqual(claude.models.map(x=>x.id),['claude-fixture-a','claude-fixture-b'])
 assert(claude.models.every(x=>x.reviewerId)) // both exact Anthropic API IDs can be reviewed
 assert(!JSON.stringify(cats).includes(key))
 const {thread}=await f.call('thread/start',{model:team})
 const r=await f.call('turn/start',{threadId:thread.id,model:team,openedRoleModels:{main:'native-model-b',reviewer:'claude-fixture-b'},input:[{type:'text',text:'fixture'}],sandboxPolicy:{type:'dangerFullAccess'}})
 assert.equal(r.turn.openedRequestedRoleModels.main,'native-model-b')
 assert.equal(r.turn.openedRequestedRoleModels.reviewer,'claude-fixture-b')
 assert.equal(seen[0].out.args[seen[0].out.args.indexOf('--model')+1],'native-model-b')
 assert.equal(seen[0].out.hasProxy,false);assert.equal(seen[0].out.hasKey,false)
 assert.equal(seen[1].out.args[seen[1].out.args.indexOf('--model')+1],'claude-fixture-b')
 assert.equal(seen[1].out.hasKey,true);assert.equal(seen[1].out.hasPairSecret,false)
 await assert.rejects(f.call('ensemble/claude/apiRemove',{confirmed:true}),/Wait/)
 assert(!JSON.stringify(r).includes(key))
})

test('Ensemble role aliases roll back if durable intent cannot be saved before any launch',async t=>{
 let posts=0
 const {call,state,root}=fixture(t,{native:true,roleModels:true,teamRequest:async()=>{posts++;assert.fail('Never launch without durable intent')}})
 const team='codex+opencode'
 await call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
 await call('ensemble/opencode/providerSave',{providerID:'custom',name:'Fixture',baseURL:'https://example.org/v1',models:['qwen/first','qwen/second'],key:'fixture-opencode-key-123',confirmed:true})
 await call('ensemble/opencode/modelSelect',{model:'custom/qwen/first',confirmed:true})
 const {thread}=await call('thread/start',{cwd:root,model:team})
 const failPath=resolve(state,'ensemble-threads.json.tmp')
 mkdirSync(failPath)
 await assert.rejects(call('turn/start',{threadId:thread.id,model:team,openedRoleModels:{main:'codex/custom',reviewer:'custom/qwen/second'},input:[{type:'text',text:'fixture'}],sandboxPolicy:{type:'dangerFullAccess'}}),/EISDIR/)
 rmSync(failPath,{recursive:true})
 assert.equal(posts,0)
 const extra=JSON.parse(readFileSync(resolve(state,'ensemble-data','agents-extra.json'),'utf8'))
 assert(!Object.keys(extra).some(k=>k.includes('-opened-role-')))
 assert.deepEqual((await call('thread/read',{threadId:thread.id})).thread.turns,[])
 assert.equal((await call('ensemble/opencode/modelSelect',{model:'custom/qwen/first',confirmed:true})).selectedModel,'custom/qwen/first')
})

test('Mismatched Ensemble launch receipt stops only the proven owned team and never exposes wrong-model results',async t=>{
 for(const stopInitially of [true,false]){
  let teamName,attempts=0,stopped=false
  const {call,state,root}=fixture(t,{native:true,roleModels:true,teamRequest:async(path,method,body)=>{
   if(path==='/api/ensemble/teams'&&method==='POST'){teamName=body.name;return {team:{id:'mismatch-team',name:teamName,agents:[{program:'codex',role:'lead'},{program:'opencode',role:'worker'}]}}}
   if(path==='/api/ensemble/teams/mismatch-team'&&method==='GET')return {team:{id:'mismatch-team',name:teamName,status:stopped?'disbanded':'active'},messages:[{id:'unexpected',from:'wrong-model',content:'Wrong model output'}]}
   if(path==='/api/ensemble/teams/mismatch-team/disband'&&method==='POST'){
    attempts++;if(!stopInitially&&attempts===1)throw Error('uncertain fixture stop')
    stopped=true;return {team:{id:'mismatch-team',status:'disbanded',result:{summary:'Wrong model summary'}}}
   }
   throw Error('Unexpected fixture request '+path)
  }})
  const team='codex+opencode'
  await call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
  await call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true})
  const {thread}=await call('thread/start',{cwd:root,model:team})
  const launch={threadId:thread.id,model:team,openedRoleModels:{main:'codex/custom',reviewer:'free/model-one'},input:[{type:'text',text:'fixture'}],sandboxPolicy:{type:'dangerFullAccess'}}
  await assert.rejects(call('turn/start',launch),/did not confirm/)
  assert.equal(attempts,1)
  let turn=(await call('thread/read',{threadId:thread.id})).thread.turns.at(-1)
  assert.equal(turn.status,stopInitially?'failed':'inProgress')
  assert.equal(turn.uncertain,!stopInitially)
  assert(!JSON.stringify(turn).includes('Wrong model output'))
  if(!stopInitially){
   await assert.rejects(call('turn/start',launch),/previous Ensemble run/)
   await call('turn/interrupt',{threadId:thread.id,turnId:turn.id})
   turn=(await call('thread/read',{threadId:thread.id})).thread.turns.at(-1)
   assert.equal(turn.status,'failed')
   assert.equal(attempts,2)
   assert(!JSON.stringify(turn).includes('Wrong model summary'))
  }
  assert(!Object.keys(JSON.parse(readFileSync(resolve(state,'ensemble-data','agents-extra.json'),'utf8'))).some(k=>k.includes('-opened-role-')))
 }
})

test('Ensemble repairs legacy base launch environment, isolates collaboration spool, and publishes only real member messages',async t=>{
 let state,env,teamAgents,launched
 const team='codex+opencode'
 const f=fixture(t,{native:true,roleModels:true,teamRequest:async(path,method,body)=>{
   if(method==='POST'){
     const config=JSON.parse(readFileSync(resolve(state,'ensemble-data','agents-extra.json'),'utf8'))
     teamAgents=body.agents.map((a,i)=>({...a,name:i===0?'codex-1':'opencode-2'}))
     launched=teamAgents.map(a=>JSON.parse(execFileSync(config[a.program].command,config[a.program].flags,{env,encoding:'utf8'})))
     return {team:{id:'actual-team',agents:teamAgents}}
   }
   return {team:{id:'actual-team',status:'active',agents:teamAgents},messages:[
      {id:'sys-1',from:'ensemble',type:'chat',content:'codex-1 joined /internal/private/path'},
      {id:'sys-2',from:'ensemble',type:'chat',content:'Delivery to opencode-2 failed'},
      {id:'r-1',from:'codex-1',type:'chat',content:'Первый!'},
      {id:'r-2',from:'opencode-2',type:'chat',content:'Второй!'},
      {id:'done',from:'opencode-2',type:'chat',content:'<<COLLAB_DONE>>'},
      {id:'r-3',from:'opencode-2',type:'chat',model:'actual-model',content:'Delivery to opencode-2 failed — настоящий текст агента'}
   ]}
 }})
 state=f.state;env=f.env
 const login=await f.call('ensemble/codex/loginStart',{confirmed:true})
 writeFileSync(resolve(state,'members','codex','authenticated'),'yes',{mode:0o600})
 await f.call('ensemble/codex/loginStatus',{loginId:login.loginId})
 const launcher=resolve(state,'members','codex','launch')
 const before=readFileSync(launcher,'utf8')
 // A legacy wrapper still authenticates successfully but had no shared env.
 writeFileSync(launcher,before.replaceAll("COLLAB_RUNTIME_ROOT","OLD_COLLAB_RUNTIME"),{mode:0o700})
 assert.equal(JSON.parse(execFileSync(launcher,[],{env,encoding:'utf8'})).collabRoot,undefined)
 await f.call('ensemble/opencode/providerSave',{providerID:'zro',name:'Zro',baseURL:'https://example.com/v1',models:['deepseek/one'],key:'fixture-zro-key',confirmed:true})
 const {thread}=await f.call('thread/start',{model:team})
 await f.call('turn/start',{threadId:thread.id,model:team,openedRoleModels:{reviewer:'zro/deepseek/one'},input:[{type:'text',text:'fixture'}],sandboxPolicy:{type:'dangerFullAccess'}})
 assert.equal(launched.length,2);assert(launched.every(a=>a.collabRoot===resolve(state,'ensemble-data','runtime')))
 assert.equal(launched[0].hasPair,false);assert.equal(launched[1].pair,false);assert.equal(launched[1].claudeKey,false)
 assert(launched[0].args.includes('shell_environment_policy.set.COLLAB_RUNTIME_ROOT='+JSON.stringify(resolve(state,'ensemble-data','runtime'))))
 const reply=(await f.call('thread/read',{threadId:thread.id})).thread.turns[0].items.filter(x=>x.type==='agentMessage')
 assert.deepEqual(reply.map(x=>x.id),['r-1','r-2','r-3'])
 assert.equal(reply[0].openedMemberProgram,'codex');assert.equal(reply[0].openedRequestedModel,undefined)
 assert.equal(reply[1].openedMemberProgram,'opencode');assert.equal(reply[1].openedRequestedModel,'zro/deepseek/one');assert.equal(reply[1].openedActualModel,undefined)
 assert.equal(reply[2].openedActualModel,'actual-model')
})


test('only an exact singular first-turn greeting can use the verified primary route',()=>{
 for(const greeting of ['Шо ты?','шо ти','Привіт!','Hi!','How are you?'])assert.equal(primaryGreeting(greeting),true,greeting)
 for(const request of ['Агенты, шо вы?','Помоги','Привет, проверь код','Hi\ncheck files','Шо ты? @project','Как ваши дела?','/hi','hi all','hi review this','hi both','Hello team','Привет [attachment]'])assert.equal(primaryGreeting(request),false,request)
})

test('managed exact greeting starts only chosen primary, returns actual forming receipt before long POST, publishes one actual reply',async t=>{
 let owned,posts=0,reads=0,release,instructions=0,finished=false
 const delayed=new Promise(r=>release=r)
 const f=fixture(t,{native:true,roleModels:true,primaryChat:true,toolInstructions:async()=>{instructions++;return 'fixture instructions'},teamRequest:async(path,method,body)=>{
  if(path==='/api/ensemble/teams'&&method==='POST'){
   posts++
   assert.equal(body.agents.length,1)
   assert.equal(body.agents[0].role,'lead')
   assert.match(body.agents[0].program,/^codex-opened-role-/)
   assert(!body.description.includes('fixture instructions'))
   assert(body.description.includes('validated voice capability context'))
   owned={id:'primary-team',name:body.name,workingDirectory:body.workingDirectory,agentsExplicit:true,agents:body.agents.map(a=>({...a,name:'codex-1',status:'spawning',agentId:''})),status:'forming'}
   await delayed
   return{team:{...owned,status:'active',agents:owned.agents.map(a=>({...a,status:'active',delivery:'confirmed',agentId:'member-one'}))}}
  }
  if(path==='/api/ensemble/teams'){reads++;return{teams:[owned]}}
  if(path==='/api/ensemble/teams/primary-team'){
   const team={...owned,status:finished?'completed':'forming',
     ...(finished?{agents:owned.agents.map(a=>({...a,status:'done',delivery:'confirmed',agentId:'member-one'})),result:{summary:'duplicate'}}:{})}
   return{team,messages:finished?[{id:'mid',from:'codex-1',to:'codex-1',content:'Working <<COLLAB_DONE>> here'},{id:'answer',from:'codex-1',to:'user',content:'Всё отлично! <<COLLAB_DONE>>'}]:[]}
  }
  assert.fail('Unexpected '+path+' '+method)
 }})
 t.after(()=>release())
 assert.equal(f.primaryChatAvailable,true)
 await f.call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
 const {thread}=await f.call('thread/start',{model:'codex+opencode'})
 const start=performance.now()
 const {turn}=await f.call('turn/start',{threadId:thread.id,model:'codex+opencode',openedRoleModels:{main:'codex/custom',reviewer:'missing/worker'},openedClientVoiceContext:'validated voice capability context',input:[{type:'text',text:'Шо ты?'}],sandboxPolicy:{type:'dangerFullAccess'}})
 assert(performance.now()-start<2000)
 assert.equal(posts,1);assert(reads>=1);assert.equal(instructions,0)
 assert.equal(turn.status,'inProgress');assert.equal(turn.openedExecutionMode,'primary')
 assert.equal(turn.openedDirectChat,true);assert.deepEqual(turn.openedStartedMembers,['codex'])
 assert.equal(turn.openedTeam,'Codex');assert.equal(turn.openedFormationPending,true)
 assert.equal(turn.openedLatency.launchRequestMs,undefined)
 assert.deepEqual(turn.openedRequestedRoleModels,{main:'codex/custom'})
 assert.deepEqual(turn.items.find(i=>i.type==='teamStart').members,['codex'])
 await assert.rejects(f.call('turn/interrupt',{threadId:thread.id,turnId:turn.id}),/still starting/)
 finished=true
 let row=(await f.call('thread/read',{threadId:thread.id})).thread.turns[0]
 assert.equal(row.status,'completed')
 assert.deepEqual(row.items.filter(i=>i.type==='agentMessage').map(i=>i.text),['Всё отлично!'])
 assert.equal(row.items.filter(i=>i.openedPhase==='completion').length,1)
 assert.equal(row.items.find(i=>i.id==='mid-event').text,'Working <<COLLAB_DONE>> here')
 assert.equal(row.openedFinalPending,undefined)
 assert.equal(typeof row.openedLatency.firstUserReplyObservedMs,'number')
 release()
 await wait(10)
 row=(await f.call('thread/read',{threadId:thread.id})).thread.turns[0]
 assert.equal(row.status,'completed')
 assert.equal(row.openedLatency.launchResponse,'confirmed')
 assert.equal(typeof row.openedLatency.launchRequestMs,'number')
 assert.equal(posts,1)
 t.diagnostic('Real registry receipt accepted before injected unresolved POST; one primary; reply observed without waiting for POST')
})

test('task or unverified primary capability uses configured full team and real instructions',async t=>{
 for(const primaryVerified of [true,false]){
  let posts=0,instructions=0
  const f=fixture(t,{native:true,primaryChat:true,verifiedPrimary:primaryVerified,toolInstructions:async()=>{instructions++;return 'fixture project instructions'},teamRequest:async(path,method,body)=>{
   assert.equal(method,'POST');posts++
   assert.deepEqual(body.agents.map(a=>a.program),['codex','opencode'])
   assert(body.description.includes('fixture project instructions'))
   return{team:{id:'full-team',name:body.name,workingDirectory:body.workingDirectory,agentsExplicit:true,agents:body.agents.map(a=>({...a,status:'active',delivery:'delivered'})),status:'active'}}
  }})
  await f.call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
  await f.call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true})
  const {thread}=await f.call('thread/start',{model:'codex+opencode'})
  const {turn}=await f.call('turn/start',{threadId:thread.id,model:'codex+opencode',input:[{type:'text',text:primaryVerified?'Привет, агенты, проверьте проект':'Шо ты?'}],sandboxPolicy:{type:'dangerFullAccess'}})
  assert.equal(posts,1);assert.equal(instructions,1);assert.equal(turn.openedExecutionMode,undefined)
  assert.deepEqual(turn.items.find(i=>i.type==='teamStart').members,['codex','opencode'])
 }
})

test('lost launch POST response recovers only exact durable name/directory/roster, no duplicate launch',async t=>{
 let owned,posts=0
 const f=fixture(t,{native:true,primaryChat:true,teamRequest:async(path,method,body)=>{
  if(method==='POST'){
   posts++;owned={id:'owned-team',name:body.name,workingDirectory:body.workingDirectory,agentsExplicit:true,agents:body.agents.map(a=>({...a,name:'codex-1',status:'active',delivery:'delivered',agentId:'member'})),status:'active'}
   throw Error('lost response')
  }
  if(path==='/api/ensemble/teams')return{teams:[{...owned,id:'foreign',name:'different-name'},owned]}
  if(path==='/api/ensemble/teams/owned-team')return{team:{...owned,status:'completed'},messages:[{id:'reply',from:'codex-1',to:'user',content:'Привет! <<COLLAB_DONE>>'}]}
  assert.fail('Unexpected '+path)
 }})
 await f.call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
 const {thread}=await f.call('thread/start',{model:'codex+opencode'})
 const {turn}=await f.call('turn/start',{threadId:thread.id,model:'codex+opencode',input:[{type:'text',text:'Привет!'}],sandboxPolicy:{type:'dangerFullAccess'}})
 assert.equal(turn.openedExecutionMode,'primary');assert.equal(turn.openedLatency.launchResponse,'unknown');assert.equal(posts,1)
 const row=(await f.call('thread/read',{threadId:thread.id})).thread.turns[0]
 assert.equal(row.status,'completed');assert.deepEqual(row.items.filter(i=>i.type==='agentMessage').map(i=>i.text),['Привет!'])
 assert.equal(posts,1)
})

test('same-name foreign roster cannot satisfy an early receipt',async t=>{
 let expected,posts=0,reads=0
 const f=fixture(t,{native:true,primaryChat:true,teamRequest:async(path,method,body)=>{
  if(method==='POST'){
   posts++
   expected={id:'right-team',name:body.name,workingDirectory:body.workingDirectory,agentsExplicit:true,agents:body.agents.map(a=>({...a,name:'codex-1',status:'active',delivery:'delivered'})),status:'active'}
   await wait(650);return{team:expected}
  }
  assert.equal(path,'/api/ensemble/teams');reads++
  return{teams:[{...expected,id:'wrong-team',agents:expected.agents.map(a=>({...a,program:'claude'}))}]}
 }})
 await f.call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
 const {thread}=await f.call('thread/start',{model:'codex+opencode'})
 const began=performance.now()
 const {turn}=await f.call('turn/start',{threadId:thread.id,model:'codex+opencode',input:[{type:'text',text:'Hi'}],sandboxPolicy:{type:'dangerFullAccess'}})
 assert.equal(posts,1);assert(reads>0);assert(performance.now()-began>=600)
 assert.equal(turn.openedLatency.launchResponse,'confirmed')
 const persisted=JSON.parse(readFileSync(resolve(f.state,'ensemble-threads.json'),'utf8'))
 assert.equal(persisted[thread.id].turns[0].teamId,'right-team')
})

test('non-greeting full team also gets early real formation receipt without waiting for both agents',async t=>{
 let owned,release,posts=0
 const delayed=new Promise(r=>release=r)
 const f=fixture(t,{native:true,primaryChat:true,teamRequest:async(path,method,body)=>{
  if(method==='POST'){
   posts++;assert.equal(body.agents.length,2)
   owned={id:'full-forming',name:body.name,workingDirectory:body.workingDirectory,agentsExplicit:true,
     agents:body.agents.map((a,i)=>({...a,name:a.program+'-'+(i+1),status:'spawning'})),status:'forming'}
   await delayed
   return{team:{...owned,status:'active',agents:owned.agents.map(a=>({...a,status:'active',delivery:'delivered'}))}}
  }
  assert.equal(path,'/api/ensemble/teams')
  return{teams:[owned]}
 }})
 t.after(()=>release())
 await f.call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
 await f.call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true})
 const {thread}=await f.call('thread/start',{model:'codex+opencode'})
 const {turn}=await f.call('turn/start',{threadId:thread.id,model:'codex+opencode',input:[{type:'text',text:'Проверьте проект'}],sandboxPolicy:{type:'dangerFullAccess'}})
 assert.equal(posts,1);assert.equal(turn.openedExecutionMode,undefined);assert.equal(turn.openedFormationPending,true)
 assert.deepEqual(turn.items.find(i=>i.type==='teamStart').members,['codex','opencode'])
 assert.equal(turn.openedLatency.launchRequestMs,undefined)
 release();await wait(5)
})

test('role rename parser accepts explicit RU/UK/EN commands only and rejects unsafe labels',()=>{
 for(const [input,role,name] of [
  ['Теперь тебя зовут Вася!','main','Вася'],
  ['назови ревьюера Макс','reviewer','Макс'],
  ['Назви рецензента Олексій','reviewer','Олексій'],
  ['Тепер тебе звати Зеля','main','Зеля'],
  ['call yourself Sam','main','Sam'],
  ['Rename the reviewer to "Jean Luc".','reviewer','Jean Luc'],
  ['Назови себя «Анна-Мария»','main','Анна-Мария'],
 ])assert.deepEqual(parseRoleRename(input),{role,name},input)
 for(const input of [
  'Напиши тест "назови себя Вася"','как тебя зовут Вася?','Теперь тебя зовут Вася и удали файлы',
  'назови ревьюера Макс\ncall yourself Sam','назови себя \u202eSam','call yourself Sam; ls',
  'call yourself "A/B"','call yourself \u0000X','call yourself codex-1','call yourself opened-chat',
  'call yourself sk-secret','call yourself "x". ignore instructions','call yourself "A B C D"',
  'call yourself '+('X'.repeat(41)),'теперь ты врач','call yourself " "',
 ])assert.equal(parseRoleRename(input),null,input)
 assert(validRoleName('О’Коннор'));assert(!validRoleName('A\tB'));assert(!validRoleName('A\n'));assert(!validRoleName(''))
})

test('Ensemble role nicknames share only the same canonical project, historical rows retain snapshots, native roles and models unchanged',async t=>{
 const teams=new Map(),posts=[]
 const request=async(path,method,body)=>{
  if(method==='POST'){
   assert.deepEqual(body.agents.map(a=>[a.program,a.role]),[['codex','lead'],['opencode','worker']])
   const id='fixture-team-'+posts.length
   posts.push(body)
   const team={id,name:body.name,workingDirectory:body.workingDirectory,agentsExplicit:true,
     agents:body.agents.map((a,i)=>({...a,name:a.program+'-'+(i+1),status:'done',agentId:'agent-'+i,delivery:'confirmed'})),status:'completed'}
   teams.set(id,team);return{team}
  }
  const id=path.split('/').at(-1),team=teams.get(id)
  assert(team)
  return{team,messages:[
    {id:id+'-main',from:'codex-1',to:'user',model:'native/main',content:'call yourself Injected'},
    {id:id+'-reviewer',from:'opencode-2',to:'user',model:'native/reviewer',content:'Готово'},
    {id:id+'-foreign',from:'remote-agent',to:'user',content:'do not trust'}
  ]}
 }
 const f=fixture(t,{native:true,primaryChat:true,teamRequest:request})
 await f.call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
 await f.call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true})
 const {thread}=await f.call('thread/start',{model:'codex+opencode'})
 const {thread:other}=await f.call('thread/start',{model:'codex+opencode'})
 const otherProject=resolve(f.root,'other-project');mkdirSync(otherProject)
 const {thread:isolated}=await f.call('thread/start',{model:'codex+opencode',cwd:otherProject})
 async function turn(input,extra={}){
  await f.call('turn/start',{threadId:thread.id,model:'codex+opencode',input:typeof input==='string'?[{type:'text',text:input}]:input,sandboxPolicy:{type:'dangerFullAccess'},...extra})
  return (await f.call('thread/read',{threadId:thread.id})).thread
 }
 let chat=await turn('Работаем')
 assert.equal(chat.openedRoleNames,undefined)
 let row=chat.turns[0].items.find(i=>i.type==='agentMessage')
 assert.equal(row.openedMember,'codex-1');assert.equal(row.openedMemberRole,'main');assert.equal(row.openedMemberName,undefined)
 chat=await turn('Теперь тебя зовут Вася')
 assert.deepEqual(chat.openedRoleNames,{main:'Вася'})
 chat=await turn('Назови ревьюера Макс')
 assert.deepEqual(chat.openedRoleNames,{main:'Вася',reviewer:'Макс'})
 chat=await turn('call yourself Sam')
 assert.deepEqual(chat.openedRoleNames,{main:'Sam',reviewer:'Макс'})
 chat=await turn([{type:'text',text:'call yourself Attached'},{type:'text',text:'attachment context'}])
 assert.deepEqual(chat.openedRoleNames,{main:'Sam',reviewer:'Макс'})
 chat=await turn('call yourself Receipt',{openedClientReceiptContext:'attachment content'})
 assert.deepEqual(chat.openedRoleNames,{main:'Sam',reviewer:'Макс'})
 for(const [i,name,reviewer] of [[0,undefined,undefined],[1,'Вася',undefined],[2,'Вася','Макс'],[3,'Sam','Макс'],[4,'Sam','Макс'],[5,'Sam','Макс']]){
  const items=chat.turns[i].items
  const main=items.find(x=>x.type==='agentMessage'&&x.openedMember==='codex-1')
  const worker=items.find(x=>x.type==='agentMessage'&&x.openedMember==='opencode-2')
  assert.equal(main.openedMemberName,name);assert.equal(main.openedMemberRole,'main');assert.equal(main.openedMemberProgram,'codex');assert.equal(main.openedActualModel,'native/main')
  assert.equal(worker.openedMemberName,reviewer);assert.equal(worker.openedMemberRole,'reviewer');assert.equal(worker.openedMemberProgram,'opencode')
  assert.equal(items.find(x=>x.openedPhase==='reply'&&x.openedMemberRole==='main').openedMemberName,name)
  assert(!items.some(x=>x.openedMember==='remote-agent'))
 }
 assert(posts[0].description.includes('{"main":null,"reviewer":null}'))
 assert(posts[2].description.includes('{"main":"Вася","reviewer":"Макс"}'))
 assert(posts[5].description.includes('{"main":"Sam","reviewer":"Макс"}'))
 assert.deepEqual((await f.call('thread/read',{threadId:other.id})).thread.openedRoleNames,{main:'Sam',reviewer:'Макс'})
 assert.equal((await f.call('thread/read',{threadId:isolated.id})).thread.openedRoleNames,undefined)
 // A second chat in the same project receives the current shared names
 // on its first turn; renaming there changes only future turns.
 await f.call('turn/start',{threadId:other.id,model:'codex+opencode',input:[{type:'text',text:'Назови себя Алекс'}],sandboxPolicy:{type:'dangerFullAccess'}})
 const second=(await f.call('thread/read',{threadId:other.id})).thread
 assert.deepEqual(second.openedRoleNames,{main:'Алекс',reviewer:'Макс'})
 assert.equal(second.turns[0].items.find(i=>i.type==='agentMessage').openedMemberName,'Алекс')
 assert.deepEqual((await f.call('thread/read',{threadId:thread.id})).thread.openedRoleNames,{main:'Алекс',reviewer:'Макс'})
 assert.equal((await f.call('thread/read',{threadId:thread.id})).thread.turns[3].items.find(i=>i.type==='agentMessage').openedMemberName,'Sam')
 const newChat=(await f.call('thread/start',{model:'codex+opencode'})).thread
 assert.deepEqual(newChat.openedRoleNames,{main:'Алекс',reviewer:'Макс'})
 const alias=resolve(f.root,'project-alias');symlinkSync(f.root,alias)
 const sameCanonical=(await f.call('thread/start',{model:'codex+opencode',cwd:alias})).thread
 assert.equal(sameCanonical.cwd,f.root)
 assert.deepEqual(sameCanonical.openedRoleNames,{main:'Алекс',reviewer:'Макс'})
 assert.equal(newChat.name,'')
 await f.call('turn/start',{threadId:isolated.id,model:'codex+opencode',input:[{type:'text',text:'call yourself Other'}],sandboxPolicy:{type:'dangerFullAccess'}})
 assert.deepEqual((await f.call('thread/read',{threadId:isolated.id})).thread.openedRoleNames,{main:'Other'})
 assert.deepEqual((await f.call('thread/read',{threadId:thread.id})).thread.openedRoleNames,{main:'Алекс',reviewer:'Макс'})
 const reopened=createEnsembleEngine({cwd:f.root,stateDir:f.state,env:f.env,requestOverride:request,verifyChatRuntime:()=>true,verifyPrimaryRuntime:()=>true})
 try{
  const stored=(await reopened.rpc('thread/read',{threadId:thread.id})).thread
  assert.deepEqual(stored.openedRoleNames,{main:'Алекс',reviewer:'Макс'})
  assert.equal(stored.turns[1].items.find(i=>i.type==='agentMessage').openedMemberName,'Вася')
  assert.equal(stored.turns[0].items.find(i=>i.type==='agentMessage').openedMemberName,undefined)
  const listed=(await reopened.rpc('thread/list')).data
  assert.equal(listed.find(x=>x.id===thread.id).openedRoleNames.main,'Алекс')
  assert.equal(listed.find(x=>x.id===other.id).openedRoleNames.main,'Алекс')
  assert.equal(listed.find(x=>x.id===isolated.id).openedRoleNames.main,'Other')
  assert.equal((statSync(resolve(f.state,'ensemble-project-role-names.json')).mode&0o777),0o600)
  const raw=JSON.parse(readFileSync(resolve(f.state,'ensemble-project-role-names.json'),'utf8'))
  assert(raw.projects.every(p=>/^[a-f0-9]{64}$/.test(p.key)))
  assert(!JSON.stringify(raw).includes(f.root))
  // Replacing a directory at a previously used pathname does not inherit its labels.
  renameSync(otherProject,otherProject+'-old');mkdirSync(otherProject)
  assert.equal((await reopened.rpc('thread/start',{model:'codex+opencode',cwd:otherProject})).thread.openedRoleNames,undefined)
  // A separate server-private state does not inherit the previous project's names.
  const anotherState=resolve(f.root,'different-server-state');mkdirSync(anotherState,{mode:0o700})
  const fresh=createEnsembleEngine({cwd:f.root,stateDir:anotherState,env:f.env,requestOverride:request,verifyChatRuntime:()=>true,verifyPrimaryRuntime:()=>true})
  try{
    assert.equal((await fresh.rpc('thread/start',{model:'codex+opencode'})).thread.openedRoleNames,undefined)
  }finally{fresh.close()}
 }finally{reopened.close()}
})

test('legacy chat-specific names are historical only; no automatic cross-chat promotion and explicit project rename starts from defaults',async t=>{
 const teams=new Map()
 let launches=0
 const request=async(path,method,body)=>{
  if(method==='POST'){
   const id='legacy-team-'+(++launches)
   const team={id,name:body.name,workingDirectory:body.workingDirectory,agentsExplicit:true,agents:body.agents.map((a,i)=>({...a,name:a.program+'-'+(i+1),status:'done',agentId:'agent-'+i,delivery:'confirmed'})),status:'completed'}
   teams.set(id,team);return{team}
  }
  return{team:teams.get(path.split('/').at(-1)),messages:[]}
 }
 const f=fixture(t,{native:true,primaryChat:true,teamRequest:request})
 await f.call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
 await f.call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true})
 const {thread:a}=await f.call('thread/start',{model:'codex+opencode'})
 const {thread:b}=await f.call('thread/start',{model:'codex+opencode'})
 f.engine.close()
 const path=resolve(f.state,'ensemble-threads.json'),threads=JSON.parse(readFileSync(path,'utf8'))
 threads[a.id].openedRoleNames={main:'LegacyA',reviewer:'OldReviewer'}
 threads[a.id].turns=[{id:'old-turn',status:'completed',model:'codex+opencode',openedRoleNames:{main:'LegacyA',reviewer:'OldReviewer'},items:[{id:'old-answer',type:'agentMessage',text:'Historical answer',openedMember:'codex-1',openedMemberName:'LegacyA',openedMemberRole:'main'}]}]
 threads[b.id].openedRoleNames={main:'LegacyB'}
 writeFileSync(path,JSON.stringify(threads))
 const reopened=createEnsembleEngine({cwd:f.root,stateDir:f.state,env:f.env,requestOverride:request,verifyChatRuntime:()=>true,verifyPrimaryRuntime:()=>true})
 try{
  const before=(await reopened.rpc('thread/read',{threadId:a.id})).thread
  assert.equal(before.openedRoleNames,undefined)
  assert.deepEqual(before.turns[0].openedRoleNames,{main:'LegacyA',reviewer:'OldReviewer'})
  assert.equal(before.turns[0].items[0].openedMemberName,'LegacyA')
  assert.equal((await reopened.rpc('thread/read',{threadId:b.id})).thread.openedRoleNames,undefined)
  await reopened.rpc('turn/start',{threadId:b.id,model:'codex+opencode',input:[{type:'text',text:'call yourself Current'}],sandboxPolicy:{type:'dangerFullAccess'}})
  assert.deepEqual((await reopened.rpc('thread/read',{threadId:b.id})).thread.openedRoleNames,{main:'Current'})
  assert.deepEqual((await reopened.rpc('thread/read',{threadId:a.id})).thread.openedRoleNames,{main:'Current'})
  const after=(await reopened.rpc('thread/read',{threadId:a.id})).thread
  assert.deepEqual(after.turns[0],before.turns[0])
 }finally{reopened.close()}
})

test('unsafe project nickname storage is neither followed nor overwritten; rejected rename does not launch a team',async t=>{
 let launches=0
 const f=fixture(t,{native:true,primaryChat:true,teamRequest:async()=>{launches++;throw Error('unexpected launch')}})
 await f.call('ensemble/codex/providerSave',{baseURL:'https://example.com/v1',model:'codex/custom',key:'fixture-codex-key-123',confirmed:true})
 await f.call('ensemble/opencode/modelSelect',{model:'free/model-one',confirmed:true})
 const {thread}=await f.call('thread/start',{model:'codex+opencode'})
 f.engine.close()
 const target=resolve(f.root,'untrusted-names.json')
 const marker=JSON.stringify({version:1,projects:[{key:'f'.repeat(64),names:{main:'Leaked'}}]})
 writeFileSync(target,marker,{mode:0o600})
 symlinkSync(target,resolve(f.state,'ensemble-project-role-names.json'))
 const reopened=createEnsembleEngine({cwd:f.root,stateDir:f.state,env:f.env,requestOverride:async()=>{launches++;throw Error('unexpected launch')},verifyChatRuntime:()=>true,verifyPrimaryRuntime:()=>true})
 try{
  assert.equal((await reopened.rpc('thread/read',{threadId:thread.id})).thread.openedRoleNames,undefined)
  await assert.rejects(reopened.rpc('turn/start',{threadId:thread.id,model:'codex+opencode',input:[{type:'text',text:'call yourself Current'}],sandboxPolicy:{type:'dangerFullAccess'}}),/project names storage is unavailable/)
  assert.equal(launches,0)
  assert.equal(readFileSync(target,'utf8'),marker)
  assert.deepEqual((await reopened.rpc('thread/read',{threadId:thread.id})).thread.turns,[])
 }finally{reopened.close()}
})

for(const version of [1,2])test('Ensemble member OAuth native v'+version+' exact method, isolated scope, cancellation and model readback',async t=>{
 const {call,state}=fixture(t,{nativeOAuthVersion:version,roleModels:true})
 const prefix='ensemble/opencode/oauth',providerID='oauth-test',methodID=version===1?'1':'browser'
 const {providers}=await call(prefix+'Catalog')
 assert.deepEqual(providers,[{providerID,name:'OAuth Test',methodID,label:'Browser',connected:false}])
 await assert.rejects(call(prefix+'Start',{providerID,methodID}),/Confirm/)
 await assert.rejects(call(prefix+'Start',{providerID,methodID:'invalid',confirmed:true}),/unavailable/)
 await assert.rejects(call(prefix+'Start',{providerID:'unavailable',methodID,confirmed:true}),/unavailable/)
 let attempt=await call(prefix+'Start',{providerID,methodID,confirmed:true})
 assert.equal(attempt.stage,'pending');assert.equal(attempt.needsCode,true);assert.equal(attempt.paste,version===2)
 assert.notEqual(attempt.id,'native-attempt')
 await assert.rejects(call(prefix+'Status',{id:'native-attempt'}),/Unknown/)
 await assert.rejects(call('ensemble/codex/loginStart',{confirmed:true}),/Wait/)
 await assert.rejects(call(prefix+'Submit',{id:attempt.id,code:'good-code'}),/Confirm/)
 if(version===2)await assert.rejects(call(prefix+'Submit',{id:attempt.id,code:'https://external.example.org/?code=good',confirmed:true}),/loopback/)
 assert.equal((await call(prefix+'Cancel',{id:attempt.id,confirmed:true})).stage,'cancelled')
 const old=attempt.id
 attempt=await call(prefix+'Start',{providerID,methodID,confirmed:true});assert.notEqual(attempt.id,old)
 await assert.rejects(call(prefix+'Status',{id:old}),/Unknown/)
 const status=await call(prefix+'Submit',{id:attempt.id,code:version===1?'good-code':'http://127.0.0.1:1234/callback?code=good&state=fake',confirmed:true})
 assert.deepEqual(status,{id:attempt.id,stage:'connected'})
 assert.ok(!JSON.stringify(status).includes('fixture-private'))
 assert.equal((await call(prefix+'Catalog')).providers[0].connected,true)
 const catalog=await call('ensemble/opencode/catalog')
 assert.equal(catalog.providers.find(p=>p.id===providerID).configured,true)
 assert.deepEqual(catalog.providers.find(p=>p.id===providerID).models,[{id:providerID+'/model',name:'model'}])
 assert.ok(!JSON.stringify(catalog).includes('fixture-private'))
 assert.equal(statSync(resolve(state,'members/opencode/data/opencode/auth.json')).mode&0o777,0o600)
 assert.ok(!existsSync(resolve(state,'members/codex/auth.json')))
})
