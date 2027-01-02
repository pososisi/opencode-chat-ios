import test from 'node:test'
import assert from 'node:assert/strict'
import { SteelBrowser, steelViewerURL, steelControlURL } from './steel-browser.mjs'
const id='12345678-1234-1234-1234-123456789abc'
const debug='https://api.steel.dev/v1/sessions/'+id+'/player/private-token'
test('Steel starts bounded isolated browser, acts on fresh refs and releases',async()=>{
  const seen=[]
  const fetcher=async(url,options)=>{
    const body=options.body?JSON.parse(options.body):null
    seen.push({url,body,headers:options.headers})
    if(url.endsWith('/sessions'))return Response.json({id,status:'live',debugUrl:debug},{status:201})
    if(url.endsWith('/release'))return Response.json({success:true})
    if(url.endsWith('/'+id))return Response.json({id,status:'live'})
    return Response.json({id:'x-1',next:'op_1',state:'completed',page:{tab:'t1',title:'Example',url:'https://example.com'},results:[{ok:true}],observe:{snapshot:'- link Example [ref=e1]'}})
  }
  const browser=new SteelBrowser({fetcher})
  const created=await browser.run('one','key',{action:'start'})
  assert.equal(created.sessionId,id)
  assert(!JSON.stringify(created).includes('private-token'))
  assert.equal(seen[0].body.timeout,300000)
  assert.equal(seen[0].body.debugConfig.interactive,false)
  assert.equal(seen[0].body.solveCaptcha,false)
  assert.equal(seen[0].headers['steel-api-key'],'key')
  assert.equal((await browser.view('one',id,'key')).debugUrl,debug)
  await assert.rejects(browser.run('two','key',{action:'click',sessionId:id,target:'e1'}),/Unknown browser session/)
  await assert.rejects(browser.run('one','key',{action:'navigate',sessionId:id,url:'file:///etc/passwd'}),/public website URL/)
  await assert.rejects(browser.run('one','key',{action:'click',sessionId:id,target:'arbitrary-selector'}),/fresh element ref/)
  const step=await browser.run('one','key',{action:'navigate',sessionId:id,url:'https://example.com'})
  assert.equal(step.ok,true)
  assert.match(step.snapshot,/ref=e1/)
  await browser.run('one','key',{action:'click',sessionId:id,target:'e1'})
  assert.equal(seen.at(-1).body.after,'op_1')
  assert.equal(seen.at(-1).body.commands[0].target,'e1')
  assert.equal((await browser.run('one','key',{action:'stop',sessionId:id})).status,'ended')
  assert.equal((await browser.view('one',id,'key')).debugUrl,'')
  assert(!JSON.stringify(browser.records('one')).includes('private-token'))
  assert.equal(steelViewerURL('https://example.com/v1/sessions/'+id+'/player/token',id),'')
})

test('one browser survives tab switches and viewer refresh; invalid or expired viewer never starts another browser',async()=>{
  let starts=0, commands=0, status=200, updated=debug
  const fetcher=async(url,options)=>{
    if(url.endsWith('/sessions')){starts++;return Response.json({id,status:'live',debugUrl:debug})}
    if(url.endsWith('/'+id))return status===200?Response.json({id,status:'live',debugUrl:updated}):Response.json({},{status})
    if(url.endsWith('/commands')){
      commands++
      const command=JSON.parse(options.body).commands[0]
      return Response.json({id:'x-1',state:'completed',page:{tab:command.tab||'t1'},results:[{ok:true,tabs:[{tab:'t1'},{tab:'t2'}]}]})
    }
    throw Error('Unexpected request '+url)
  }
  const browser=new SteelBrowser({fetcher})
  await browser.run('chat','key',{action:'start'})
  await browser.run('chat','key',{action:'tabs',sessionId:id})
  await browser.run('chat','key',{action:'navigate',sessionId:id,tab:'t2',url:'https://example.com'})
  await browser.run('chat','key',{action:'snapshot',sessionId:id,tab:'t1'})
  assert.equal(starts,1);assert.equal(commands,3)
  assert.equal(browser.records('chat').length,1)
  updated=debug+'-rotated'
  assert.equal((await browser.view('chat',id,'key')).debugUrl,updated)
  updated='https://example.com/private'
  assert.equal((await browser.view('chat',id,'key')).debugUrl,debug+'-rotated')
  status=404
  assert.equal((await browser.view('chat',id,'key')).status,'ended')
  assert.equal((await browser.view('chat',id,'key')).debugUrl,'')
  assert.equal(starts,1)
})

const control='wss://connect.steel.dev/?sessionId='+id+'&token=session-only-token'
const lease='aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'
const another='bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'
test('owner takeover is exclusive, handoff resumes same session, and scoped CDP token is never an agent result',async()=>{
  const requests=[]
  const fetcher=async(url,options)=>{
    const body=options.body?JSON.parse(options.body):null
    requests.push({url,body})
    if(url.endsWith('/sessions'))return Response.json({id,status:'live',debugUrl:debug,websocketUrl:control})
    if(url.endsWith('/'+id))return Response.json({id,status:'live',debugUrl:debug,websocketUrl:control})
    if(url.endsWith('/release'))return Response.json({success:true})
    return Response.json({state:'completed',next:'op_1',results:[{ok:true}],page:{url:'https://example.com'}})
  }
  const b=new SteelBrowser({fetcher,handoffWaitMs:1500})
  const start=await b.run('chat','key',{action:'start'})
  assert.equal(start.controller,'agent');assert(!JSON.stringify(start).includes('session-only-token'))
  assert.equal(requests[0].body.debugConfig.interactive,false)
  assert.equal(requests[0].body.debugConfig.systemCursor,false)
  assert.equal(requests[0].body.dimensions.height,1600)
  await b.run('chat','key',{action:'navigate',sessionId:id,url:'https://example.com'})
  const waiting=b.run('chat','key',{action:'handoff',sessionId:id,reason:'Please log in yourself',buttonLabel:'Open the login page'})
  assert.equal(b.ownerState('chat',id).controller,'requested')
  assert.match(b.ownerState('chat',id).handoffReason,/log in/)
  assert.equal(b.ownerState('chat',id).buttonLabel,'Open the login page')
  assert.equal(b.ownerState('chat',id).controller,'requested')
  await assert.rejects(b.run('chat','key',{action:'click',sessionId:id,target:'e1'}),/Owner controls/)
  await assert.rejects(b.ownerControl('other',id,'key','take',lease),/Unknown browser/)
  const owner=await b.ownerControl('chat',id,'key','take',lease)
  assert.equal(owner.controller,'owner');assert.equal(owner.controlURL,control)
  assert.equal(owner.pageURL,'https://example.com')
  assert(!JSON.stringify(b.records('chat')).includes('session-only-token'))
  assert(!JSON.stringify(await b.view('chat',id,'key')).includes('session-only-token'))
  await assert.rejects(b.ownerControl('chat',id,'key','take',another),/Another controller/)
  await assert.rejects(b.ownerControl('chat',id,'key','return',another),/not controlled/)
  await assert.rejects(b.run('chat','key',{action:'stop',sessionId:id}),/Owner controls/)
  assert.equal((await b.ownerControl('chat',id,'key','return',lease)).controller,'agent')
  const resumed=await waiting
  assert.equal(resumed.state,'owner_returned');assert.equal(resumed.sessionId,id)
  await assert.rejects(b.run('chat','key',{action:'click',sessionId:id,target:'e1'}),/fresh snapshot/)
  await b.run('chat','key',{action:'snapshot',sessionId:id})
  assert.equal(requests.at(-1).body.after,undefined)
  await b.run('chat','key',{action:'click',sessionId:id,target:'e8'})
  assert.equal(requests.filter(x=>x.url.endsWith('/sessions')).length,1)
  assert.equal((await b.stopByOwner('chat',id,'key')).status,'ended')
  for(const u of [control.replace('connect.steel.dev','example.com'),control+'&apiKey=account-key',control+'&sessionId='+another,control.replace(id,another),'https://connect.steel.dev/?sessionId='+id+'&token=x'])assert.equal(steelControlURL(u,id),'')
})
test('in-flight agent command remains exclusive until completion and unresolved execution blocks takeover',async()=>{
  let release, commandEntered
  const started=new Promise(r=>commandEntered=r)
  const gate=new Promise(r=>release=r)
  let pending=false, terminal=false
  const fetcher=async(url,options)=>{
    if(url.endsWith('/sessions')||url.endsWith('/'+id))return Response.json({id,status:'live',debugUrl:debug,websocketUrl:control})
    if(url.endsWith('/release'))return Response.json({success:true})
    if(url.endsWith('/commands')&&!pending){commandEntered();await gate;return Response.json({state:'completed',results:[{ok:true}]})}
    return Response.json(terminal?{state:'completed',results:[{ok:true}]}:{id:'x-wait',state:'running'})
  }
  const b=new SteelBrowser({fetcher})
  await b.run('chat','key',{action:'start'})
  const step=b.run('chat','key',{action:'snapshot',sessionId:id})
  await started
  const waiting=await b.ownerControl('chat',id,'key','take',lease)
  assert.equal(waiting.busy,true);assert.equal(waiting.controlURL,undefined)
  release();await step
  assert.equal((await b.ownerControl('chat',id,'key','take',lease)).controlURL,control)
  await b.ownerControl('chat',id,'key','return',lease)
  pending=true
  await b.run('chat','key',{action:'snapshot',sessionId:id})
  const incomplete=await b.ownerControl('chat',id,'key','take',lease)
  assert.equal(incomplete.busy,true);assert.equal(incomplete.controlURL,undefined)
  terminal=true
  await new Promise(r=>setTimeout(r,400))
  assert.equal((await b.ownerControl('chat',id,'key','take',lease)).controlURL,control)
  await b.stopByOwner('chat',id,'key')
})
test('OpenCode shared owner record fences commands and restoration requires fresh refs',async()=>{
  let state=null, saved=null, calls=0
  const fetcher=async(url,options)=>{
    if(url.endsWith('/sessions'))return Response.json({id,status:'live',debugUrl:debug,websocketUrl:control})
    calls++
    return Response.json({state:'completed',next:'op_1',results:[{ok:true}]})
  }
  const config={fetcher,readControl:()=>state,writeControl:(_,value)=>{state=value},restore:()=>saved,
    onRecord:(record,debugUrl,meta)=>{saved={...record,debugUrl,...meta}}}
  const b=new SteelBrowser(config)
  await b.run('opencode','key',{action:'start'})
  await b.run('opencode','key',{action:'snapshot',sessionId:id})
  state={controller:'owner',lease,version:'owner1',reason:''}
  await assert.rejects(b.run('opencode','key',{action:'click',sessionId:id,target:'e3'}),/Owner controls/)
  assert.equal(calls,1)
  state={controller:'agent',version:'returned1',reason:''}
  await assert.rejects(b.run('opencode','key',{action:'click',sessionId:id,target:'e3'}),/fresh snapshot/)
  const restored=new SteelBrowser(config)
  await assert.rejects(restored.run('opencode','key',{action:'click',sessionId:id,target:'e3'}),/fresh snapshot/)
  await restored.run('opencode','key',{action:'snapshot',sessionId:id})
  await restored.run('opencode','key',{action:'click',sessionId:id,target:'e4'})
  assert.equal(calls,3)
})

test('missing initial viewer is recovered from documented live details without opening another browser', async()=>{
  const requests=[]
  const records=[]
  let attempt=0
  const fetcher=async (url,options)=>{
    requests.push(url)
    if(url.endsWith('/sessions'))return Response.json({id,status:'live'})
    if(url.endsWith('/live-details')){
      attempt++
      return Response.json(attempt===1
        ? {sessionViewerUrl:'https://example.com/untrusted',wsUrl:control}
        : {sessionViewerUrl:debug,wsUrl:control})
    }
    if(url.endsWith('/commands'))return Response.json({state:'completed',results:[{ok:true}],page:{url:'https://example.com'}})
    if(url.endsWith('/'+id))return Response.json({id,status:'live'})
    throw Error('Unexpected request')
  }
  const browser=new SteelBrowser({fetcher,onRecord:(record,url,progress)=>records.push({record,url,progress})})
  const created=await browser.run('chat','key',{action:'start'})
  assert.equal(created.status,'live')
  assert.equal(records[0].url,'')
  assert.equal(records[0].record.status,'live')
  assert(!JSON.stringify(created).includes('session-only-token'))
  assert.equal((await browser.run('chat','key',{action:'snapshot',sessionId:id})).ok,true)
  assert.equal((await browser.view('chat',id,'key')).debugUrl,debug)
  assert.equal(records.at(-1).progress.controlURL,control)
  assert.equal(requests.filter(url=>url.endsWith('/sessions')).length,1)
})

test('concurrent view requests wait for one shared recovery and never launch a replacement session', async()=>{
  let detailCalls=0, starts=0, resolveDetails, enteredDetails
  const gate=new Promise(r=>{resolveDetails=r})
  const entered=new Promise(r=>{enteredDetails=r})
  const b=new SteelBrowser({fetcher:async url=>{
    if(url.endsWith('/sessions')){starts++;return Response.json({id,status:'live'})}
    if(url.endsWith('/live-details')){
      detailCalls++
      if(detailCalls<=2)return Response.json({})
      enteredDetails()
      await gate
      return Response.json({sessionViewerUrl:debug,wsUrl:control})
    }
    if(url.endsWith('/'+id))return Response.json({id,status:'live'})
    throw Error('Unexpected request')
  }})
  const started=await b.run('chat','key',{action:'start'})
  assert.equal(detailCalls,2)
  assert.equal(started.status,'live')
  const first=b.view('chat',id,'key')
  await entered
  const second=b.view('chat',id,'key')
  // Allow both callers to reach the same in-flight details request.
  await new Promise(r=>setImmediate(r))
  assert.equal(detailCalls,3)
  resolveDetails()
  const results=await Promise.all([first,second])
  for(const result of results){
    assert.equal(result.debugUrl,debug)
    assert.equal(result.canControl,true)
    assert(!JSON.stringify(result).includes('session-only-token'))
  }
  assert.equal(starts,1)
})

test('existing preview does not prevent fresh scoped control recovery; bare documented player URL accepted',async()=>{
  const player='https://api.steel.dev/v1/sessions/'+id+'/player'
  const freshControl='wss://connect.steel.dev/?sessionId='+id+'&token=rotated-owner-token'
  let starts=0, detailCalls=0, ready=false
  const b=new SteelBrowser({fetcher:async(url,options)=>{
    assert.equal(options.headers['steel-api-key'],'test-key')
    if(url.endsWith('/sessions')){starts++;return Response.json({id,status:'live',debugUrl:player})}
    if(url.endsWith('/'+id))return Response.json({id,status:'live',debugUrl:player})
    if(url.endsWith('/live-details')) {
      detailCalls++
      return Response.json(ready?{sessionViewerUrl:'https://app.steel.dev/sessions/'+id,wsUrl:freshControl}:{})
    }
    throw Error('Unexpected endpoint')
  }})
  const started=await b.run('chat','test-key',{action:'start'})
  assert.equal(started.status,'live')
  assert.equal((await b.view('chat',id,'test-key')).debugUrl,player)
  assert.equal(b.ownerState('chat',id).canControl,false)
  ready=true
  const owner=await b.ownerControl('chat',id,'test-key','take',lease)
  assert.equal(owner.controlURL,freshControl)
  assert.equal(owner.controller,'owner')
  assert.equal(owner.canControl,true)
  assert.ok(detailCalls>=2)
  assert.equal(starts,1)
  assert.equal(steelViewerURL(player+'-wrong',id),'')
  assert(!JSON.stringify(b.records('chat')).includes('rotated-owner-token'))
  const publicView=await b.view('chat',id,'test-key')
  assert(!JSON.stringify(publicView).includes('rotated-owner-token'))
  await b.ownerControl('chat',id,'test-key','return',lease)
})

test('owner refresh replaces cached capability and rejects cross-session or org-key URLs',async()=>{
  const rotated='wss://connect.steel.dev?sessionId='+id+'&token=new-owner-token'
  const fetched=[]
  const b=new SteelBrowser({fetcher:async(url)=>{
    fetched.push(url)
    if(url.endsWith('/sessions'))return Response.json({id,status:'live',debugUrl:debug,websocketUrl:control})
    if(url.endsWith('/'+id))return Response.json({id,status:'live',websocketUrl:'wss://connect.steel.dev?sessionId='+another+'&token=wrong'})
    if(url.endsWith('/live-details'))return Response.json({wsUrl:rotated})
    throw Error('Unexpected endpoint')
  }})
  await b.run('chat','key',{action:'start'})
  assert.equal((await b.ownerControl('chat',id,'key','take',lease)).controlURL,new URL(rotated).href)
  assert.equal(fetched.filter(x=>x.endsWith('/sessions')).length,1)
  assert.equal(fetched.filter(x=>x.endsWith('/live-details')).length,1)
})

test('a late takeover callback cannot resurrect a browser stopped by its owner; replacement UUID is separate',async()=>{
  let starts=0, releaseGet, beginGet
  const began=new Promise(resolve=>{beginGet=resolve})
  const get=new Promise(resolve=>{releaseGet=resolve})
  const replacement='12345678-1234-1234-1234-123456789abd'
  const b=new SteelBrowser({fetcher:async(url)=>{
    if(url.endsWith('/sessions')){starts++;return Response.json({id:starts===1?id:replacement,status:'live',debugUrl:starts===1?debug:'',websocketUrl:starts===1?control:''})}
    if(url.endsWith('/'+id)){beginGet();return get}
    if(url.endsWith('/release'))return Response.json({success:true})
    if(url.endsWith('/live-details'))return Response.json({})
    throw Error('Unexpected endpoint')
  }})
  await b.run('chat','key',{action:'start'})
  const takeover=b.ownerControl('chat',id,'key','take',lease)
  await began
  assert.equal((await b.stopByOwner('chat',id,'key')).status,'ended')
  releaseGet(Response.json({id,status:'live',websocketUrl:control}))
  const stale=await takeover
  assert.equal(stale.status,'ended')
  assert.equal(stale.canControl,false)
  assert.equal(stale.controlURL,undefined)
  const second=await b.run('chat','key',{action:'start'})
  assert.equal(second.sessionId,replacement)
  assert.equal(second.status,'live')
  assert.deepEqual(b.records('chat').map(s=>[s.sessionId,s.status]),[[id,'ended'],[replacement,'live']])
})

test('a previous UUID may not be reused by an idempotent start or stale remote response',async()=>{
  const b=new SteelBrowser({fetcher:async(url)=>{
    if(url.endsWith('/sessions'))return Response.json({id,status:'live',debugUrl:debug,websocketUrl:control})
    if(url.endsWith('/release'))return Response.json({success:true})
    throw Error('Unexpected endpoint')
  }})
  await b.run('chat','key',{action:'start'})
  await b.run('chat','key',{action:'stop',sessionId:id})
  await assert.rejects(b.run('chat','key',{action:'start'}),/reused a previous session ID/)
  assert.equal(b.records('chat').length,1)
  assert.equal(b.records('chat')[0].status,'ended')
  assert.equal((await b.view('chat',id,'key')).canControl,false)
})

test('live-details readiness metadata is not a terminal lifecycle status',async()=>{
  const b=new SteelBrowser({fetcher:async(url)=>{
    if(url.endsWith('/sessions')||url.endsWith('/'+id))return Response.json({id,status:'live',debugUrl:debug})
    if(url.endsWith('/live-details'))return Response.json({status:'ready',wsUrl:control})
    throw Error('Unexpected endpoint')
  }})
  await b.run('chat','key',{action:'start'})
  assert.equal((await b.ownerControl('chat',id,'key','take',lease)).controlURL,new URL(control).href)
  assert.equal(b.ownerState('chat',id).status,'live')
})

test('take and return preserve the live target hint, without any navigation, resize or new session', async()=>{
  const requests=[]
  let page={tab:'t1',url:'https://example.com/game',targetId:'TARGET_A'}
  const b=new SteelBrowser({fetcher:async(url, options)=>{
    requests.push({url,method:options.method,body:options.body&&JSON.parse(options.body)})
    if(url.endsWith('/sessions')||url.endsWith('/'+id))return Response.json({id,status:'live',debugUrl:debug,wsUrl:control})
    if(url.endsWith('/commands'))return Response.json({id:'x-1',state:'completed',next:'op1',page,results:[{ok:true}]})
    throw Error('Unexpected endpoint')
  }})
  await b.run('chat','key',{action:'start'})
  await b.run('chat','key',{action:'snapshot',sessionId:id})
  const before=requests.length
  const taken=await b.ownerControl('chat',id,'key','take',lease)
  assert.equal(taken.targetID,'TARGET_A')
  assert.equal(taken.pageURL,'https://example.com/game')
  await b.ownerControl('chat',id,'key','return',lease,{targetID:'TARGET_B',pageURL:'https://example.com/game/next'})
  const again=await b.ownerControl('chat',id,'key','take',lease)
  assert.equal(again.targetID,'TARGET_B')
  assert.equal(again.pageURL,'https://example.com/game/next')
  assert.equal(requests.length-before,2)
  assert(requests.slice(before).every(r=>r.url.endsWith('/'+id)&&r.method==='GET'))
  await b.ownerControl('chat',id,'key','return',lease)
  page={tab:'t2',url:'about:blank'}
  await b.run('chat','key',{action:'snapshot',sessionId:id})
  const last=await b.ownerControl('chat',id,'key','take',lease)
  assert.equal(last.pageURL,'https://example.com/game/next','provisional blank cannot overwrite current page')
})

test('OpenCode shared return-state carries current target over a stale persisted record', async()=>{
  let persisted, controlState
  const fetcher=async(url)=>{
    if(url.endsWith('/sessions')||url.endsWith('/'+id))return Response.json({id,status:'live',debugUrl:debug,wsUrl:control})
    if(url.endsWith('/commands'))return Response.json({id:'x-1',state:'completed',next:'op1',page:{url:'https://example.com/old'},results:[{ok:true}]})
    throw Error('Unexpected endpoint')
  }
  const hooks={
    fetcher,readControl:()=>controlState,writeControl:(_,state)=>{controlState=state},
    onRecord:(record,debugUrl,progress)=>{persisted={...record,debugUrl,...progress}},
    restore:()=>persisted
  }
  const first=new SteelBrowser(hooks)
  await first.run('chat','key',{action:'start'})
  await first.run('chat','key',{action:'snapshot',sessionId:id})
  // OpenCode iOS writes owner-state independently of running MCP process.
  controlState={controller:'agent',version:'new-return',targetID:'LIVE_TARGET',pageURL:'https://example.com/current'}
  const reopened=new SteelBrowser(hooks)
  const taken=await reopened.ownerControl('chat',id,'key','take',lease)
  assert.equal(taken.pageURL,'https://example.com/current')
  assert.equal(taken.targetID,'LIVE_TARGET')
})

test('the agent can add, change or remove the duplicate browser card button without a browser operation',async()=>{
  let requests=0
  const records=new Map()
  const fetcher=async(url)=>{
    requests++
    if(url.endsWith('/sessions'))return Response.json({id,status:'live',debugUrl:debug,websocketUrl:control})
    if(url.endsWith('/release'))return Response.json({success:true})
    throw Error('Unexpected request '+url)
  }
  const options={fetcher,onRecord:(record,debugUrl,progress)=>records.set(record.sessionId,{...record,debugUrl,...progress}),restore:id=>records.get(id)}
  const first=new SteelBrowser(options)
  const start=await first.run('chat','key',{action:'start'})
  assert.equal(start.buttonLabel,'')
  assert.equal(first.ownerState('chat',id).debugUrl,debug)
  assert(!JSON.stringify(start).includes('private-token'))
  assert(!JSON.stringify(first.records('chat')).includes('private-token'))
  const added=await first.run('chat','key',{action:'card',sessionId:id,buttonLabel:'Открой сайт 🌐'})
  assert.equal(added.buttonLabel,'Открой сайт 🌐')
  assert.equal(added.controller,'agent')
  assert.equal(requests,1)
  assert(!JSON.stringify(added).includes('private-token'))
  const resumed=new SteelBrowser(options)
  assert.equal(resumed.ownerState('chat',id).buttonLabel,'Открой сайт 🌐')
  await resumed.run('chat','key',{action:'card',sessionId:id,buttonLabel:'Новый текст'})
  assert.equal(resumed.ownerState('chat',id).buttonLabel,'Новый текст')
  await resumed.run('chat','key',{action:'card',sessionId:id,buttonLabel:''})
  assert.equal(resumed.ownerState('chat',id).buttonLabel,'')
  await assert.rejects(first.run('other','key',{action:'card',sessionId:id,buttonLabel:'wrong chat'}),/Unknown browser/)
  await assert.rejects(resumed.run('chat','key',{action:'card',sessionId:id,buttonLabel:'x'.repeat(121)}),/short browser button label/)
  await assert.rejects(resumed.run('chat','key',{action:'card',sessionId:id,buttonLabel:'open',url:'https://example.com'}),/Unsupported browser action/)
  assert.equal(requests,1)
  await resumed.run('chat','key',{action:'stop',sessionId:id})
  assert.equal(resumed.ownerState('chat',id).buttonLabel,'')
  assert.equal(resumed.ownerState('chat',id).debugUrl,'')
  await assert.rejects(resumed.run('chat','key',{action:'card',sessionId:id,buttonLabel:'Reopen'}),/session has ended/)
  assert.equal(requests,2)
})

test('concurrent viewer status reads share one remote request, without caching subsequent revocation',async()=>{
  let calls=0,releaseStatus,enteredStatus,ended=false
  const gate=new Promise(resolve=>releaseStatus=resolve)
  const entered=new Promise(resolve=>enteredStatus=resolve)
  const browser=new SteelBrowser({fetcher:async url=>{
    if(url.endsWith('/sessions'))return Response.json({id,status:'live',debugUrl:debug,websocketUrl:control})
    if(url.endsWith('/'+id)){
      calls++
      enteredStatus()
      await gate
      return ended?Response.json({},{status:410}):Response.json({id,status:'live',debugUrl:debug,wsUrl:control})
    }
    throw Error('Unexpected request')
  }})
  await browser.run('chat','test-key',{action:'start'})
  const first=browser.view('chat',id,'test-key')
  await entered
  const others=Array.from({length:19},()=>browser.view('chat',id,'test-key'))
  await assert.rejects(browser.view('other',id,'test-key'),/Unknown browser/)
  await new Promise(resolve=>setImmediate(resolve))
  assert.equal(calls,1,'20 overlapping views must perform just one status GET')
  releaseStatus()
  const views=await Promise.all([first,...others])
  assert(views.every(v=>v.debugUrl===debug&&v.canControl&&!JSON.stringify(v).includes('session-only-token')))
  ended=true
  assert.equal((await browser.view('chat',id,'test-key')).status,'ended')
  assert.equal(calls,2,'no time-based cache hides revocation')
})

test('agent command completion is independent of a slow missing-viewer recovery',async()=>{
  let detailCalls=0,releaseDetails,enterDetails
  const gate=new Promise(resolve=>releaseDetails=resolve)
  const entered=new Promise(resolve=>enterDetails=resolve)
  const browser=new SteelBrowser({fetcher:async url=>{
    if(url.endsWith('/sessions'))return Response.json({id,status:'live',websocketUrl:control})
    if(url.endsWith('/live-details')){
      if(++detailCalls<=2)return Response.json({})
      enterDetails()
      await gate
      return Response.json({id,sessionViewerUrl:debug,wsUrl:control})
    }
    if(url.endsWith('/commands'))return Response.json({state:'completed',next:'op_1',results:[{ok:true}],observe:{snapshot:'- link Example [ref=e1]'}})
    if(url.endsWith('/release'))return Response.json({success:true})
    throw Error('Unexpected request')
  }})
  await browser.run('chat','test-key',{action:'start'})
  const command=browser.run('chat','test-key',{action:'snapshot',sessionId:id})
  await entered
  const result=await Promise.race([command,new Promise(resolve=>setTimeout(()=>resolve(null),100))])
  assert.equal(result?.ok,true,'snapshot must return before the viewer fetch finishes')
  assert.equal(browser.ownerState('chat',id).busy,false)
  await browser.stopByOwner('chat',id,'test-key')
  releaseDetails()
  await command
  await new Promise(resolve=>setImmediate(resolve))
  assert.equal(browser.ownerState('chat',id).debugUrl,'','late recovery must not resurrect a released browser')
})
