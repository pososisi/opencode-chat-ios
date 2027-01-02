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

test('project command memory keeps inert recipes inside one verified marked book, no replacement or cross-project access',async t=>{
  if(process.platform!=='linux')return t.skip('Linux server descriptor checks')
  const fs=await import('node:fs/promises'),os=await import('node:os'),path=await import('node:path')
  const root=await fs.mkdtemp(path.join(os.tmpdir(),'opened-command-test-'))
  t.after(()=>fs.rm(root,{recursive:true,force:true}))
  const project=path.join(root,'one'),second=path.join(root,'two'),legacy=path.join(root,'legacy')
  for(const p of [project,second,legacy])await fs.mkdir(p)
  const book='# Project book\n<!-- openedchat-project-book-v1 -->\n\nOwner notes, do not modify.\n'
  for(const p of [project,second])await fs.writeFile(path.join(p,'OPENED-PROJECT-BOOK.md'),book)
  const {projectCommandMemory}=await import('./agent-memory.mjs')
  const key='synthetic-test-secret'
  let state=ownerChange(emptyMemory(),'key/save',{id:'test-api',host:'example.com',header:'Authorization',scheme:'bearer',description:'Fixture',key,confirmed:true})
  state=ownerChange(state,'command/save',{name:'fetch-api',description:'Fixture API',steps:'Inspect actual result',service:'test-api',path:'/fixture',method:'POST',confirmed:true})
  const recipe={action:'project_remember',name:'check-output',description:'Check generated result',steps:'Review the report using the native tools.',apiCommand:'fetch-api'}
  const scope={root,project}
  assert.deepEqual(projectCommandMemory(root,project,state,{action:'project_list'}).commands,[])
  await assert.rejects(useMemory(state,recipe),/not scoped/)
  let calls=0
  const saved=await useMemory(state,recipe,{projectScope:scope,resolver:async()=>{calls++;throw Error('No network allowed')}})
  assert.equal(saved.saved,true);assert.equal(saved.path,'OPENED-COMMANDS/check-output.md');assert.equal(calls,0)
  assert.deepEqual(projectCommandMemory(root,project,state,{action:'project_list'}).commands,[{name:recipe.name,description:recipe.description,apiCommand:recipe.apiCommand}])
  assert.equal(projectCommandMemory(root,project,state,{action:'project_inspect',name:recipe.name}).command.steps,recipe.steps)
  assert.equal(projectCommandMemory(root,project,state,recipe).alreadyExists,true)
  assert.throws(()=>projectCommandMemory(root,project,state,{...recipe,steps:'Different text'}),/already exists/)
  assert.equal(await fs.readFile(path.join(project,'OPENED-PROJECT-BOOK.md'),'utf8'),book)
  assert.equal(await fs.readFile(path.join(project,saved.path),'utf8'),'# check-output\n<!-- openedchat-project-command-v1 -->\n\n## Description\nCheck generated result\n\n## Steps\nReview the report using the native tools.\n\n## Registered API command\nfetch-api\n')
  assert.deepEqual(projectCommandMemory(root,second,state,{action:'project_list'}).commands,[])
  assert.throws(()=>projectCommandMemory(root,second,state,{action:'project_inspect',name:recipe.name}))
  assert.throws(()=>projectCommandMemory(root,legacy,state,recipe))
  assert.throws(()=>projectCommandMemory(root,root,state,recipe))
  assert.throws(()=>projectCommandMemory(root,project,state,{...recipe,name:'../escape'}))
  assert.throws(()=>projectCommandMemory(root,project,state,{...recipe,name:'missing',apiCommand:'unknown'}),/Register the exact/)
  for(const secret of [key,'curl -H "Authorization: Bearer actual-secret"','api_key=abc123','https://secret@host/path','https://host/path?token=abc']){
    assert.throws(()=>projectCommandMemory(root,project,state,{...recipe,name:'secret',steps:secret}),/secrets/)
  }
  const dest=path.join(project,'OPENED-COMMANDS')
  await fs.writeFile(path.join(dest,'owner.md'),'Owner notes only')
  assert.throws(()=>projectCommandMemory(root,project,state,{...recipe,name:'owner'}))
  assert.equal(await fs.readFile(path.join(dest,'owner.md'),'utf8'),'Owner notes only')
  const outside=path.join(root,'outside.md')
  await fs.writeFile(outside,'fixture')
  await fs.symlink(outside,path.join(dest,'symlink.md'))
  await fs.link(outside,path.join(dest,'hardlink.md'))
  for(const name of ['symlink','hardlink'])assert.throws(()=>projectCommandMemory(root,project,state,{action:'project_inspect',name}))
  assert.deepEqual(projectCommandMemory(root,project,state,{action:'project_list'}).commands.map(x=>x.name),['check-output'])
  await fs.symlink(dest,path.join(second,'OPENED-COMMANDS'))
  assert.throws(()=>projectCommandMemory(root,second,state,recipe))
  const expired=ownerChange(state,'command/delete',{name:'fetch-api',confirmed:true})
  assert.throws(()=>projectCommandMemory(root,project,expired,{action:'project_inspect',name:recipe.name}),/Register the exact/)
  assert.equal(calls,0)
})

test('ignored project recipes are not indexed and never overwrite or expose secrets',async t=>{
  if(process.platform!=='linux')return t.skip('Linux server descriptor checks')
  const fs=await import('node:fs/promises'),os=await import('node:os'),path=await import('node:path'),{spawnSync}=await import('node:child_process')
  if(spawnSync('/usr/bin/git',['--version']).status!==0)return t.skip('Git unavailable')
  const root=await fs.mkdtemp(path.join(os.tmpdir(),'opened-ignore-test-'));t.after(()=>fs.rm(root,{recursive:true,force:true}))
  const project=path.join(root,'repo');await fs.mkdir(project)
  assert.equal(spawnSync('/usr/bin/git',['init','-q',project]).status,0)
  await fs.writeFile(path.join(project,'OPENED-PROJECT-BOOK.md'),'# Project book\n<!-- openedchat-project-book-v1 -->\n')
  const {projectCommandMemory}=await import('./agent-memory.mjs')
  const recipe={action:'project_remember',name:'indexable',description:'Recipe',steps:'Read report'}
  projectCommandMemory(root,project,emptyMemory(),recipe)
  projectCommandMemory(root,project,emptyMemory(),{...recipe,name:'ignored'})
  await fs.writeFile(path.join(project,'.gitignore'),'OPENED-COMMANDS/ignored.md\nOPENED-COMMANDS/not-saved.md\n')
  assert.deepEqual(projectCommandMemory(root,project,emptyMemory(),{action:'project_list'}).commands.map(x=>x.name),['indexable'])
  assert.throws(()=>projectCommandMemory(root,project,emptyMemory(),{action:'project_inspect',name:'ignored'}),/ignored/)
  assert.throws(()=>projectCommandMemory(root,project,emptyMemory(),{...recipe,name:'not-saved'}),/ignored/)
})

test('OpenCode phone-scoped helper runs the actual bundled module and reads live owner vault only for validation',async t=>{
  if(process.platform!=='linux')return t.skip('Linux descriptor checks')
  const fs=await import('node:fs/promises'),os=await import('node:os'),path=await import('node:path'),{spawnSync}=await import('node:child_process')
  const root=await fs.mkdtemp(path.join(os.tmpdir(),'opened-opencode-command-'));t.after(()=>fs.rm(root,{recursive:true,force:true}))
  const project=path.join(root,'project'),config=path.join(root,'opencode.json')
  await fs.mkdir(project)
  await fs.writeFile(path.join(project,'OPENED-PROJECT-BOOK.md'),'# Project book\n<!-- openedchat-project-book-v1 -->\n')
  await fs.writeFile(config,JSON.stringify({mcp:{servers:{opened_agent_memory:{environment:{OPENED_CUSTOM_VAULT:JSON.stringify({keys:{fixture:{key:'synthetic-config-key'}},commands:{},mcp:{}})}}}}}))
  const swift=await fs.readFile(new URL('../Sources/Network/OpenCodeClient.swift',import.meta.url),'utf8')
  const source=await fs.readFile(new URL('agent-memory.mjs',import.meta.url),'utf8')
  const helper=swift.split('func saveProjectCommand(project: String, sessionID: String, configPath: String, args: CodexJSON)')[1].split(' + #"""\n')[1].split('\n        """#')[0].split('\n').map(x=>x.slice(8)).join('\n')
  assert(helper.includes("const result=projectCommandMemory(trusted,project,state,args)"))
  const recipe={action:'project_remember',name:'local-recipe',description:'Useful check',steps:'Read the current report'}
  const run=(args,selected=project)=>spawnSync(process.execPath,['--input-type=module','-e',source+'\n'+helper,'--',root,selected,config,Buffer.from(JSON.stringify(args)).toString('base64')],{env:{...process.env,OPENED_PROJECTS_ROOT:root},encoding:'utf8',timeout:5000})
  const saved=run(recipe);assert.equal(saved.status,0,saved.stderr);assert.equal(JSON.parse(saved.stdout).saved,true)
  assert(!saved.stdout.includes('synthetic-config-key'))
  assert.notEqual(run({...recipe,name:'bad',steps:'synthetic-config-key'}).status,0)
  assert.notEqual(run({...recipe,action:'project_list'}).status,0)
  assert.notEqual(run(recipe,root).status,0)
  assert(!swift.includes('OPENED_CUSTOM_VAULT:JSON.stringify(')) // credential values never embedded in shell arguments
})
