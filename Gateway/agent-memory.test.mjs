import test from 'node:test'
import assert from 'node:assert/strict'
import {emptyMemory,ownerChange,memoryPublic,useMemory,memoryInstruction} from './agent-memory.mjs'
test('private credential and scoped reusable commands',async()=>{
  const key='secret-test-key'
  const input={id:'weather',host:'example.com',header:'Authorization',scheme:'bearer',description:'Forecasts',key}
  let state=emptyMemory()
  assert.throws(()=>ownerChange(state,'key/save',input),/confirmation/)
  state=ownerChange(state,'key/save',{...input,confirmed:true})
  assert(!JSON.stringify(memoryPublic(state)).includes(key))
  assert.throws(()=>ownerChange(state,'key/save',{...input,host:'other.example.com',confirmed:true}),/old credential/)
  const command={name:'forecast',description:'Forecast',steps:'Summarize the forecast.',service:'weather',path:'/forecast',method:'GET',confirmed:true}
  state=ownerChange(state,'command/save',command)
  assert(!memoryInstruction(state,'opened_custom').includes('Forecast'))
  const result=await useMemory(state,{action:'run',name:'forecast',query:{city:'Kyiv'}},{
    resolver:async()=>[{address:'93.184.215.14'}],
    fetcher:async(url,opts)=>{assert.equal(url,'https://example.com/forecast?city=Kyiv');assert.equal(opts.headers.Authorization,'Bearer '+key);assert.equal(opts.redirect,'error');return new Response(key,{status:200})}
  })
  assert.equal(result.result,'[REDACTED]')
  state=ownerChange(state,'command/save',{...command,method:'POST'})
  await assert.rejects(useMemory(state,{action:'run',name:'forecast'}),/owner/)
  assert.throws(()=>ownerChange(state,'command/save',{...command,path:'//other.example.com'}),/fixed API path/)
  state=ownerChange(state,'mcp/save',{name:'docs',url:'https://example.com/mcp',description:'Documentation',service:'weather',confirmed:true})
  assert.equal(memoryPublic(state).mcp[0].name,'docs')
  assert.throws(()=>ownerChange(state,'mcp/save',{name:'docs',url:'https://other.example.com/mcp',description:'Documentation',service:'weather',confirmed:true}),/credential/)
})

test('MCP always ask defaults off, blocks before network, and requires exact owner approval', async()=>{
  const entry={name:'docs',url:'https://example.com/mcp',description:'Documentation',confirmed:true}
  let state=ownerChange(emptyMemory(),'mcp/save',entry)
  const call={action:'mcp_call',name:'docs',tool:'delete_item',arguments:{id:'dummy'}}
  let attempts=0
  // A fake resolver proves whether the call reached the network entry point;
  // it always throws, so tests never contact a real service.
  const resolver=async()=>{attempts++;throw Error('fixture: network blocked')}
  assert.equal(memoryPublic(state).mcpAlwaysAsk,false)
  await assert.rejects(useMemory(state,call,{resolver}),/fixture/)
  assert.equal(attempts,1)
  assert.throws(()=>ownerChange(state,'mcp/policy',{enabled:true}),/confirmation/)
  assert.throws(()=>ownerChange(state,'mcp/policy',{confirmed:true,enabled:'true'}),/Invalid MCP/)
  state=ownerChange(state,'mcp/policy',{confirmed:true,enabled:true})
  assert.equal(memoryPublic(state).mcpAlwaysAsk,true)
  const pending=await useMemory(state,call,{resolver})
  assert.equal(pending.confirmationRequired,true);assert.equal(pending.ok,false)
  assert.equal(pending.endpoint,entry.url)
  assert.deepEqual(JSON.parse(pending.proposal.slice('[[opened-mcp-run: '.length,-2)),{name:call.name,tool:call.tool,arguments:call.arguments})
  assert.equal(attempts,1)
  await assert.rejects(useMemory(state,{action:'mcp_list',name:'docs'},{resolver}),/fixture/)
  await assert.rejects(useMemory(state,call,{resolver,allowMCP:true}),/fixture/)
  assert.equal(attempts,3)
  await assert.rejects(useMemory(state,{...call,tool:'bad\nname'},{resolver}),/exact tool/)
  await assert.rejects(useMemory(state,{...call,name:'missing'},{resolver}),/exact tool/)
  assert.equal(attempts,3)
  state=ownerChange(state,'mcp/policy',{confirmed:true,enabled:false})
  await assert.rejects(useMemory(state,call,{resolver}),/fixture/)
  assert.equal(attempts,4)
})

test('Context7 preset is atomic, fixed-host and explicit; preserves unrelated names and aliases without secret echo',()=>{
  const url='https://mcp.context7.com/mcp',key='synthetic-context7-install-key'
  const initial=emptyMemory()
  assert.throws(()=>ownerChange(initial,'context7/save',{useExisting:false}),/confirmation/)
  assert.throws(()=>ownerChange(initial,'context7/save',{confirmed:true,useExisting:false,url:'https://evil.example/mcp'}),/Invalid Context7/)
  const anonymous=ownerChange(initial,'context7/save',{confirmed:true,useExisting:false})
  assert.equal(anonymous.mcp.context7.url,url);assert.equal(anonymous.mcp.context7.service,undefined)
  assert.equal(initial.mcp.context7,undefined)
  const bound=ownerChange(anonymous,'context7/save',{confirmed:true,useExisting:false,key})
  assert.equal(bound.mcp.context7.service,'context7');assert.equal(bound.keys.context7.host,'mcp.context7.com')
  assert.equal(bound.keys.context7.header,'Authorization');assert.equal(bound.keys.context7.scheme,'bearer')
  assert(!JSON.stringify(memoryPublic(bound)).includes(key))
  assert.throws(()=>ownerChange(bound,'context7/save',{confirmed:true,useExisting:false,key:'a-different-key'}),/not replaced/)
  assert.equal(ownerChange(bound,'context7/save',{confirmed:true,useExisting:true}).keys.context7.key,key)
  assert.throws(()=>ownerChange(initial,'context7/save',{confirmed:true,useExisting:true}),/No compatible/)
  const conflicting=ownerChange(initial,'mcp/save',{confirmed:true,name:'context7',description:'Other tools',url:'https://example.com/mcp'})
  assert.throws(()=>ownerChange(conflicting,'context7/save',{confirmed:true,useExisting:false,key}),/conflicts/)
  assert.equal(conflicting.keys.context7,undefined);assert.equal(conflicting.mcp.context7.url,'https://example.com/mcp')
  const badAlias=ownerChange(initial,'key/save',{confirmed:true,id:'context7',host:'example.com',header:'authorization',scheme:'bearer',description:'Other key',key})
  assert.throws(()=>ownerChange(badAlias,'context7/save',{confirmed:true,useExisting:true}),/No compatible/)
  assert.equal(badAlias.mcp.context7,undefined)
  assert.throws(()=>ownerChange(initial,'context7/save',{confirmed:true,useExisting:true,key}),/Invalid Context7/)
  assert.throws(()=>ownerChange(initial,'context7/save',{confirmed:true,useExisting:false,key:'invalid\u00a0key'}),/Invalid Context7 key/)
})
