"""Source route coverage and execution of the actual OpenCode vault shell."""
from pathlib import Path
import os, tempfile, subprocess, sys
r=Path(__file__).resolve().parents[1]
read=lambda f:(r/f).read_text()
ui=read('Sources/Views/ObsidianSettings.swift')
catalog=read('Sources/Views/CodexIntegrations.swift')
swift=read('Sources/Network/OpenCodeClient.swift')
assert 'case .development:' in catalog and 'ObsidianSettings(api: api, directory: directory)' in catalog
assert 'case "obsidian": ObsidianSettings' in catalog
assert '"obsidian"' in read('Sources/Models/OpenedMenuRequest.swift')
assert 'case "obsidian"' in read('Sources/Views/IntegrationServiceRow.swift')
assert '"obsidian": "Obsidian"' in read('Sources/Views/OpenedMenuCard.swift')
assert 'confirmationScope = scope' in ui
assert 'confirmedScope == expected && status == "absent"' in ui
assert 'api.nativeAuthScope == auth' in ui and 'allowWakeRetry: false' in ui
assert 'params["confirmed"] = true' in ui
assert 'ProjectLayout.isDirectChild(directory, root: api.cwd)' in ui
assert 'visibleProjects.first(where: { $0.canonical == directory })' in ui
assert 'MEGA' in ui and 'secret' in ui
assert 'method == "workspace/obsidianVault") ? nativeAuthScope' in read('Sources/Network/CodexGateway.swift')
assert 'workspace/obsidianVault' in read('Sources/Stores/DiagnosticsStore.swift')
assert 'OPENED_CATALOG_REVISION"] = "16"' in read('Sources/Stores/AppStore.swift')
assert 'import { agentSkillsLookup, obsidianSkillsLookup, referenceIntegrationDisabled }' in read('Sources/Views/OpenCodeAgentMemoryTool.swift')
assert 'Copyright (c) 2026 Steph Ango (@kepano)' in read('ThirdParty/OBSIDIAN-SKILLS-LICENSE.txt')
if sys.platform.startswith('linux'):
    script=swift.split('func obsidianVault(project:',1)[1].split('#"""',1)[1].split('"""#',1)[0]
    with tempfile.TemporaryDirectory(prefix='opened-obsidian-') as temp:
        root=Path(temp)/'work';root.mkdir()
        project=root/'selected';project.mkdir()
        other=root/'other';other.mkdir();target=project/'obsidian-vault'
        env={**os.environ,'HOME':temp,'OPENED_PROJECTS_ROOT':str(root)}
        def run(action,where=project,ok=True):
            done=subprocess.run(['bash','-c',script,'sh',str(where),action],env=env,capture_output=True,text=True)
            assert (done.returncode==0)==ok,(done.returncode,done.stdout,done.stderr)
            return done.stdout.strip()
        assert run('status')=='absent' and not target.exists()
        assert run('enable',root,ok=False)==''
        alias=root/'alias';alias.symlink_to(other,target_is_directory=True)
        run('enable',alias,ok=False)
        target.symlink_to(other,target_is_directory=True)
        assert run('enable')=='conflict' and not list(other.iterdir())
        target.unlink();target.write_text('keep')
        assert run('enable')=='conflict' and target.read_text()=='keep'
        target.unlink()
        assert run('enable')=='ready'
        assert not list(target.iterdir())
        note=target/'note.md';note.write_text('keep')
        assert run('enable')=='ready' and note.read_text()=='keep'
        assert run('status',other)=='absent'
print('Obsidian: Development routes, fixed vault, selected project, explicit creation, safe collision refusal, scoped receipts, ordinary backup policy')
