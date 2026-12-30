import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtempSync,mkdirSync,writeFileSync,readFileSync,rmSync,symlinkSync,linkSync,statSync,existsSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {resolve} from 'node:path'
import {randomUUID} from 'node:crypto'
import {execFileSync} from 'node:child_process'
import {createEnsembleEngine} from './ensemble-engine.mjs'

function fixture(t,{managed=true,configured='codex,claude,opencode',native=false,toolInstructions,reviewRun,roleModels=false,teamRequest,listMemberClaudeModels,runtimeVerified=true,nativeCatalog=false}={}){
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
if(process.argv[2]==='serve'&&nativeCatalog){
 if(process.env.PAIR_SECRET||process.env.ANTHROPIC_API_KEY||process.env.COLLAB_RUNTIME_ROOT||!process.env.OPENCODE_SERVER_PASSWORD||!process.env.HOME.includes('/catalog-'))process.exit(9)
 const rows=Array.from({length:20},(_,i)=>({id:'native-'+i,name:'Native '+i,npm:'@ai-sdk/openai-compatible',env:['NATIVE_API_KEY'],api:'https://native-'+i+'.example.org/v1',models:{test:{id:'test'}}}))
 rows.push({id:'native-anthropic',name:'Native Anthropic',npm:'@ai-sdk/anthropic',env:['ANTHROPIC_API_KEY'],api:'https://anthropic.example.org/v1',models:{test:{id:'test'}}},{id:'oauth-provider',name:'OAuth Provider',npm:'@ai-sdk/openai-compatible',api:'https://oauth.example.org/v1',env:['OAUTH_TOKEN'],models:{test:{id:'test'}}},{id:'private-provider',name:'Private Provider',npm:'@ai-sdk/openai-compatible',api:'http://127.0.0.1/v1',env:['PRIVATE_KEY'],models:{test:{id:'test'}}})
 const http=require('node:http'),server=http.createServer((req,res)=>{if(req.headers.authorization!=='Basic '+Buffer.from('opencode:'+process.env.OPENCODE_SERVER_PASSWORD).toString('base64')){res.writeHead(401);return res.end()};res.setHeader('Content-Type','application/json');res.end(JSON.stringify(req.url==='/provider'?{all:rows}:{'oauth-provider':[{type:'oauth'}]}))})
 server.listen(0,'127.0.0.1',()=>console.log('opencode server listening on http://127.0.0.1:'+server.address().port));return
}
 if(process.argv[2]==='--version'){console.log(fs.existsSync(conf+'.version-unsupported')?'2.0.0':'1.19.6');process.exit(0)}
if(process.argv[2]==='models'){
 if(fs.existsSync(conf+'.fail')){console.error('fixture-private-cli-error');process.exit(2)}
 let c={};try{c=JSON.parse(fs.readFileSync(conf,'utf8'))}catch{}
 console.log('free/model-one')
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
 const env={HOME:home,PATH:bins+':'+process.env.PATH,OPENED_ENSEMBLE_MANAGED:managed?'1':'0',OPENED_ENSEMBLE_ROLE_MODELS:roleModels?'1':'0',OPENED_ENSEMBLE_PROGRAMS:configured,OPENED_ENSEMBLE_ALLOW_NATIVE_TOOLS:native?'1':'0',PAIR_SECRET:'SHOULD_NOT_INHERIT',ANTHROPIC_API_KEY:'OTHER_ENGINE_SECRET',COLLAB_RUNTIME_ROOT:'/tmp/untrusted-ensemble-root'}
 const verifyMemberClaudeAPIKey=async k=>{if(k!=='sk-ant-api03-dummyabcdefghijklmnopq')throw Error('rejected')}
 const engine=createEnsembleEngine({cwd:root,stateDir:state,env,verifyMemberClaudeAPIKey,toolInstructions,reviewRun,requestOverride:teamRequest,listMemberClaudeModels,verifyRoleRuntime:runtimeVerified?()=>roleModels:undefined})
 t.after(()=>{engine.close();rmSync(home,{recursive:true,force:true})})
 return {call:engine.rpc,state,env,root,roleModelsAvailable:engine.roleModelsAvailable}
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
