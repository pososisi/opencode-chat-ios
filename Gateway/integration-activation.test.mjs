import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtemp,mkdir,writeFile,rm,symlink} from 'node:fs/promises'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {execFileSync} from 'node:child_process'
import {fileURLToPath} from 'node:url'
import {openedMenuCatalogLive,managedCLIIsDisabled} from './agent-instructions.mjs'
import {agentSkillsLookup,obsidianSkillsLookup} from './agent-skills.mjs'
test('live lookup removes optional disabled commands but bundled references remain available',async()=>{
  const home=await mkdtemp(join(tmpdir(),'opened-activation-')),before=process.env.HOME;process.env.HOME=home
  try{
    const root=join(home,'.local/share/openedchat'),runtime=join(root,'graphify/runtime.abcdefgh'),graph=join(runtime,'bin')
    await mkdir(join(home,'work'));execFileSync('/usr/bin/python3',['-I',fileURLToPath(new URL('integration-isolator.py',import.meta.url)),'install','codex','--workspace-root',join(home,'work')],{env:{...process.env,HOME:home}})
    await mkdir(graph,{recursive:true});await writeFile(join(graph,'graphify.opened-disabled'),'fixture',{mode:0o700})
    await writeFile(join(runtime,'pyvenv.cfg'),'fixture')
    await symlink(runtime,join(root,'graphify/current'))

    assert.equal(await managedCLIIsDisabled('graphify'),true)
    const disabled=await openedMenuCatalogLive('codex',{service:'graphify'})
    assert.equal(disabled.status,'disabled');assert.equal(disabled.commands,undefined);assert.equal(disabled.connect,undefined)
    assert.equal((await openedMenuCatalogLive('codex',{category:'development'})).services.find(x=>x.id==='graphify').status,'disabled')
    const cli=join(root,'cli-hub/blender/bin');await mkdir(cli,{recursive:true});await writeFile(join(cli,'cli-anything-blender.opened-disabled'),'fixture')
    const row=(await openedMenuCatalogLive('codex',{service:'cli-hub'})).tools.find(x=>x.slug==='blender')
    assert.equal(row.status,'check-managed-status');assert.equal(row.entry,undefined)
    await writeFile(join(root,'integration-state/codex','cli-hub:blender.disabled'),'openedchat-disabled-v1\n')
    const marked=(await openedMenuCatalogLive('codex',{service:'cli-hub'})).tools.find(x=>x.slug==='blender')
    assert.equal(marked.status,'disabled');assert.equal(marked.entry,undefined)
    const markers=join(root,'integration-state/codex');await mkdir(markers,{recursive:true})
    await writeFile(join(markers,'obsidian.disabled'),'openedchat-disabled-v1\n')
    assert.equal(obsidianSkillsLookup({skill:'obsidian-markdown'},'codex').id,'obsidian-markdown')
    assert.equal(obsidianSkillsLookup({skill:'obsidian-markdown'},'claude').id,'obsidian-markdown')
    assert.equal(agentSkillsLookup({skill:'obsidian-markdown'},'codex').id,'obsidian-markdown')
    assert.ok(agentSkillsLookup({},'codex').relatedCatalogs.obsidian.length>0)
    assert.notEqual((await openedMenuCatalogLive('codex',{service:'obsidian',skill:'obsidian-markdown'})).status,'disabled')
    await writeFile(join(markers,'xtool.disabled'),'openedchat-disabled-v1\n')
    assert.equal((await openedMenuCatalogLive('codex',{service:'xtool'})).status,'disabled')
    assert.equal((await openedMenuCatalogLive('codex',{category:'builds'})).services.find(x=>x.id==='xtool').status,'disabled')
    assert.notEqual((await openedMenuCatalogLive('hermes',{service:'xtool'})).status,'disabled')
    await writeFile(join(markers,'agent-skills.disabled'),'openedchat-disabled-v1\n')
    assert.ok(agentSkillsLookup({},'codex').skills.length>0)
    assert.equal(agentSkillsLookup({skill:'test-driven-development'},'codex').id,'test-driven-development')
    assert.equal((await openedMenuCatalogLive('codex',{service:'agent-skills',skill:'test-driven-development'})).status,'bundled')
    assert.equal(agentSkillsLookup({skill:'test-driven-development'},'hermes').id,'test-driven-development')
    const ensembleMarkers=join(root,'integration-state/ensemble')
    await mkdir(ensembleMarkers,{recursive:true})
    await writeFile(join(ensembleMarkers,'egm-review.disabled'),'openedchat-disabled-v1\n')
    const egm=await openedMenuCatalogLive('ensemble',{service:'egm-review'})
    assert.equal(egm.status,'bundled');assert.ok(egm.commands)
  }finally{
    if(before===undefined)delete process.env.HOME;else process.env.HOME=before
    await rm(home,{recursive:true,force:true})
  }
})
