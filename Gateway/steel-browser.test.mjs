import test from 'node:test'
import assert from 'node:assert/strict'
import { SteelBrowser, steelViewerURL } from './steel-browser.mjs'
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
