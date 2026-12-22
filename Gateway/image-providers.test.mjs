import {test} from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync,mkdtempSync,writeFileSync,rmSync,symlinkSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {spawnSync} from 'node:child_process'
import vm from 'node:vm'

const source=readFileSync(new URL('./server.mjs',import.meta.url),'utf8')
const mobile=readFileSync(new URL('../Sources/Views/OpenCodeImageProviderTool.swift',import.meta.url),'utf8').split('\n').map(l=>l.replace(/^    /,'')).join('\n')
const impl=source.slice(source.indexOf('const imageNames='),source.indexOf('const integrationNames ='))
assert.ok(mobile.includes(impl),'MCP and gateway image provider implementations are identical')
const context=vm.createContext({FormData,AbortSignal,Buffer,fetch:()=>{throw Error('Live networking disabled')}})
vm.runInContext(impl+'\nglobalThis.generate = newImage',context)
const png=Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jRqsAAAAASUVORK5CYII=','base64')
const b64=png.toString('base64'),key='fixture-key',prompt='Fixture prompt'
for(const [name,url,header,fixture] of [
  ['stability','https://api.stability.ai/v2beta/stable-image/generate/core','Authorization',png],
  ['recraft','https://external.api.recraft.ai/v1/images/generations','Authorization',{data:[{b64_json:b64}]}],
  ['gemini','https://generativelanguage.googleapis.com/v1beta/interactions','x-goog-api-key',{steps:[{type:'model_output',content:[{type:'image',data:b64}]}]}],
  ['openrouter-images','https://openrouter.ai/api/v1/images','Authorization',{data:[{b64_json:b64}]}]
]){
  test(name+' image request and response',async()=>{
    const got=await context.generate(name,key,prompt,async(actual,options)=>{
      assert.equal(actual,url)
      assert.equal(options.redirect,'error')
      assert.equal(options.headers[header],header==='Authorization'?'Bearer '+key:key)
      if(name==='stability'){
        assert.equal(options.body.get('prompt'),prompt)
        assert.equal(options.body.get('output_format'),'png')
        return new Response(png)
      }
      const body=JSON.parse(options.body)
      assert.equal(name==='gemini'?body.input:body.prompt,prompt)
      return new Response(JSON.stringify(fixture))
    })
    assert.deepEqual(got,png)
  })
}
test('image request fails closed on HTTP, non-PNG and invalid provider',async()=>{
  await assert.rejects(context.generate('unknown',key,prompt),/Invalid/)
  await assert.rejects(context.generate('recraft',key,prompt,async()=>new Response('',{status:401})),/HTTP 401/)
  await assert.rejects(context.generate('gemini',key,prompt,async()=>new Response('{}')),/no image/)
  await assert.rejects(context.generate('stability',key,prompt,async()=>new Response('JPEG')),/Invalid PNG/)
})
test('MCP rejects outside project paths and existing targets before any network',()=>{
  const root=mkdtempSync(join(tmpdir(),'opened-image-test-'))
  try{
    const js=mobile.split('#"""\n')[1].split('\n"""#')[0]
    const script=join(root,'tool.mjs')
    writeFileSync(script,js)
    writeFileSync(join(root,'exists.png'),png)
    symlinkSync('/tmp',join(root,'escape'))
    const inputs=['../escape.png','exists.png','escape/file.png'].map((path,id)=>JSON.stringify({id,method:'tools/call',params:{name:'generate_image',arguments:{path,prompt,hide:true}}})).join('\n')
    const result=spawnSync(process.execPath,[script],{cwd:root,env:{OPENED_IMAGE_PROVIDER:'recraft',OPENED_IMAGE_KEY:key},input:inputs+'\n',encoding:'utf8',timeout:2000})
    assert.equal(result.status,0,result.stderr)
    const rows=result.stdout.trim().split('\n').map(JSON.parse)
    assert.equal(rows.length,3)
    assert.ok(rows.every(r=>r.result.isError))
    assert.match(rows.find(r=>r.id===0).result.content[0].text,/relative/)
    assert.match(rows.find(r=>r.id===1).result.content[0].text,/exists/)
    assert.match(rows.find(r=>r.id===2).result.content[0].text,/escapes/)
  }finally{rmSync(root,{recursive:true,force:true})}
})
