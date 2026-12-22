import {test} from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import vm from 'node:vm'
const source=readFileSync(new URL('./server.mjs',import.meta.url),'utf8')
const mobile=readFileSync(new URL('../Sources/Views/OpenCodeResearchTool.swift',import.meta.url),'utf8').split('\n').map(l=>l.replace(/^    /,'')).join('\n')
const body=source.slice(source.indexOf('const researchNames ='),source.indexOf('const imageNames='))
assert.ok(mobile.includes(body),'MCP and Codex API implementations are identical')
const context=vm.createContext({URLSearchParams,AbortSignal,Buffer,fetch:()=>{throw Error('Live networking disabled')}})
vm.runInContext(body+'\nglobalThis.search = researchSearch',context)
const key='fixture-key',query='Swift & iOS'
for(const [provider,endpoint,header,fixture,field] of [
  ['brave','https://api.search.brave.com/res/v1/web/search','X-Subscription-Token',{web:{results:[{title:'A',url:'https://example.com',description:'brave'}]}},'brave'],
  ['tavily','https://api.tavily.com/search','Authorization',{results:[{title:'A',url:'https://example.com',content:'tavily'}]},'tavily'],
  ['perplexity','https://api.perplexity.ai/search','Authorization',{results:[{title:'A',url:'https://example.com',snippet:'perplexity'}]},'perplexity'],
  ['firecrawl','https://api.firecrawl.dev/v2/search','Authorization',{success:true,data:{web:[{title:'A',url:'https://example.com',description:'firecrawl'}]}},'firecrawl']
]){
  test(provider+' request and normalized response',async()=>{
    let calls=0
    const result=await context.search(provider,key,query,async(url,options)=>{
      calls++
      assert.ok(url.startsWith(endpoint))
      assert.equal(options.redirect,'error')
      assert.equal(options.headers[header],header==='Authorization'?'Bearer '+key:key)
      if(provider==='brave'){
        assert.equal(options.method,'GET')
        assert.equal(new URL(url).searchParams.get('q'),query)
      }else{
        assert.equal(options.method,'POST')
        assert.equal(JSON.parse(options.body).query,query)
      }
      return new Response(JSON.stringify(fixture))
    })
    assert.equal(calls,1)
    assert.equal(result[0].text,field)
    assert.equal(result[0].url,'https://example.com')
  })
}
test('unknown API, oversized query and invalid HTTP fail closed',async()=>{
  await assert.rejects(context.search('evil',key,query),/Invalid/)
  await assert.rejects(context.search('brave',key,'x'.repeat(601)),/Invalid/)
  await assert.rejects(context.search('brave',key,query,async()=>new Response('',{status:401})),/HTTP 401/)
  await assert.rejects(context.search('brave',key,query,async()=>new Response('{}')),/Invalid search response/)
  await assert.rejects(context.search('brave',key,query,async()=>new Response('x'.repeat(2*1024*1024+1))),/too large/)
})
