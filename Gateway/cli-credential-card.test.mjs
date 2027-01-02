import test from 'node:test'
import assert from 'node:assert/strict'
import {mkdtemp,mkdir,writeFile,rm} from 'node:fs/promises'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {openedMenuCatalogLive,buildAgentInstructions} from './agent-instructions.mjs'

test('exact installed CLI lookups expose only catalog credential status/proposal in all six engines',async()=>{
  const home=await mkdtemp(join(tmpdir(),'opened-cli-card-')), before=process.env.HOME
  process.env.HOME=home
  try{
    const manager=join(home,'.local/share/openedchat/integration-isolator.py')
    await mkdir(join(home,'.local/share/openedchat'),{recursive:true})
    // Test manager never reads a real credential. It verifies exact engine,
    // operation and service arguments and simulates status-only output.
    await writeFile(manager,`import sys
action,engine,service=sys.argv[1:]
assert engine in ('opencode','opencode-free','codex','claude','hermes','ensemble')
assert service.startswith('cli-hub:')
slug=service.split(':')[1]
keys={'exa':'EXA_API_KEY','anygen':'ANYGEN_API_KEY','novita':'NOVITA_API_KEY','minimax':'MINIMAX_API_KEY'}
if action=='status':
    print('OPENED_INTEGRATION_INSTALLED='+('0' if slug=='blender' else '1'))
    print('OPENED_INTEGRATION_ENABLED=1')
    print('OPENED_ISOLATION=ready')
elif action=='credential-status':
    assert slug in keys
    if engine=='ensemble':
        print('OPENED_CLI_CREDENTIAL_VARIABLE=WRONG_VARIABLE')
        print('OPENED_CLI_CREDENTIAL_CONFIGURED=0')
    else:
        print('OPENED_CLI_CREDENTIAL_VARIABLE='+keys[slug])
        print('OPENED_CLI_CREDENTIAL_CONFIGURED='+('1' if engine=='hermes' else '0'))
else:
    sys.exit(2)
`,{mode:0o600})
    for(const engine of ['opencode','opencode-free','codex','claude','hermes','ensemble']){
      for(const tool of ['exa','anygen','novita','minimax']){
        const {tools:[row],commands}=await openedMenuCatalogLive(engine==='opencode-free'?'opencode':engine,{service:'cli-hub',tool},{},engine)
        assert.match(commands,/credentialProposal/)
        assert.match(commands,/Never ask for secrets in chat/)
        assert.equal(row.status,'ready')
        if(engine==='ensemble'){
          assert.equal(row.credentialStatus,'unverified')
          assert.equal(row.credentialProposal,undefined)
        }else if(engine==='hermes'){
          assert.equal(row.credentialStatus,'configured')
          assert.equal(row.credentialProposal,undefined)
        }else{
          assert.equal(row.credentialStatus,'required')
          assert.equal(row.credentialProposal,'[[opened-cli-key: '+JSON.stringify({tool})+']]')
        }
      }
      const all=await openedMenuCatalogLive(engine,{service:'cli-hub'})
      assert.ok(all.tools.every(x=>x.credentialProposal===undefined&&x.credentialStatus===undefined))
      const missing=(await openedMenuCatalogLive(engine,{service:'cli-hub',tool:'blender'})).tools[0]
      assert.equal(missing.status,'not-installed')
      assert.equal(missing.credentialProposal,undefined)
      const keyless=(await openedMenuCatalogLive(engine,{service:'cli-hub',tool:'shotcut'})).tools[0]
      assert.equal(keyless.credentialProposal,undefined)
      assert.match(buildAgentInstructions({engine}),/cli-hub for CLI\/key proposals/)
    }
    await mkdir(join(home,'.local/share/openedchat/integration-state/codex'),{recursive:true})
    await writeFile(join(home,'.local/share/openedchat/integration-state/codex/cli-hub:exa.disabled'),'disabled')
    const row=(await openedMenuCatalogLive('codex',{service:'cli-hub',tool:'exa'})).tools[0]
    assert.equal(row.status,'disabled')
    assert.equal(row.credentialProposal,undefined)
    for(const tool of ['../exa','https://evil.example','unknown','exa; ls'])await assert.rejects(()=>openedMenuCatalogLive('codex',{service:'cli-hub',tool}))
  } finally {
    if(before===undefined)delete process.env.HOME;else process.env.HOME=before
    await rm(home,{recursive:true,force:true})
  }
})
