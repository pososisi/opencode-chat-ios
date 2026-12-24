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
