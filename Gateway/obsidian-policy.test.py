"""Source route coverage and execution of the actual OpenCode vault shell."""
from pathlib import Path
import os, tempfile, subprocess, sys
r=Path(__file__).resolve().parents[1]
read=lambda f:(r/f).read_text()
ui=read('Sources/Views/ObsidianSettings.swift')
catalog=read('Sources/Views/CodexIntegrations.swift')
swift=read('Sources/Network/OpenCodeClient.swift')
assert 'case .development:' in catalog and 'ObsidianSettings(api: api, directory: directory)' in catalog
# Both OpenCode variants and all four gateway engines share this catalogue.
assert 'case .development: return "Context Mode · Graphify · Obsidian · Agent Skills · Context7"' in catalog
assert 'query.matches([title($0), detail($0), $0.title, $0.rawValue]' in catalog
assert 'IntegrationCatalogView(api: nil, directory: "")' in catalog
assert 'IntegrationCatalogView(api: api, directory: directory)' in catalog
root=read('Sources/Views/RootView.swift')
assert 'profile.kind.usesOpenCode && opened' in root and 'OpenCodeTabs()' in root
assert '!profile.kind.usesOpenCode && gateway.ready' in root and 'CodexTabs {' in root
assert 'self == .openCode || self == .openCodeFree' in read('Sources/Models/EngineProfiles.swift')
assert 'OpenCodeIntegrations()' in read('Sources/Views/SettingsView.swift')
assert 'CodexIntegrations(directory: directory)' in read('Sources/Views/CodexTabs.swift')
assert 'case "obsidian": ObsidianSettings' in catalog
assert '"obsidian"' in read('Sources/Models/OpenedMenuRequest.swift')
assert 'case "obsidian"' in read('Sources/Views/IntegrationServiceRow.swift')
assert '"obsidian": "Obsidian"' in read('Sources/Views/OpenedMenuCard.swift')
assert 'confirmationScope' not in ui and 'confirmedScope' not in ui and '.alert(' not in ui
assert 'api.nativeAuthScope == auth' in ui and 'allowWakeRetry: false' in ui
assert 'let params: CodexJSON = ["project": project, "action": "status"]' in ui
assert 'enable: false, expectedScope: auth' in ui and 'Create project book' not in ui
assert 'ProjectLayout.isDirectChild(directory, root: api.cwd)' in ui
assert 'visibleProjects.first(where: { $0.canonical == directory })' in ui
assert 'MEGA' in ui and 'secret' in ui
assert 'method == "workspace/obsidianVault") ? nativeAuthScope' in read('Sources/Network/CodexGateway.swift')
assert 'workspace/obsidianVault' in read('Sources/Stores/DiagnosticsStore.swift')
assert 'OPENED_CATALOG_REVISION"] = "20"' in read('Sources/Stores/AppStore.swift')
assert 'import { agentSkillsLookup, obsidianSkillsLookup, referenceIntegrationDisabled, projectBookGuidance }' in read('Sources/Views/OpenCodeAgentMemoryTool.swift')
assert 'Copyright (c) 2026 Steph Ango (@kepano)' in read('ThirdParty/OBSIDIAN-SKILLS-LICENSE.txt')
receipt=read('Sources/Models/ProjectBookReceipt.swift')
assert 'ProjectBookReceipt.parse(project: project, response: response)' in ui
assert 'Bundled and enabled by default on all engines' in ui and 'No separate installation needed' in ui
assert 'Built in · project as a book with an index.' in catalog
assert 'projectBookStatus:\'unverified\'' in read('Gateway/agent-instructions.mjs')
assert 'ProjectBookReceipt.indexName' in ui and 'Text(verbatim: project)' in ui
assert 'observation == .legacy' in ui and 'case .absent:' in ui
assert 'response["path"] as? String == project' in receipt
assert 'response["indexPath"] as? String == project + "/" + indexName' in receipt
assert 'response["mode"] == nil' in receipt and 'return .legacy' in receipt
assert 'ProjectBookReceipt.parseNative(result)' in swift
assert 'currentMessageClient(client), expectedScope == menuReceiptScope' in read('Sources/Stores/AppStore.swift')
if sys.platform.startswith('linux'):
    script=swift.split('func obsidianVault(project:',1)[1].split('#"""',1)[1].split('"""#',1)[0]
    # Extract Swift source indentation, just like the Swift multiline literal.
    import textwrap
    script=textwrap.dedent(script).strip()
    with tempfile.TemporaryDirectory(prefix='opened-obsidian-') as temp:
        root=Path(temp)/'work';root.mkdir()
        project=root/'selected';project.mkdir()
        other=root/'other';other.mkdir()
        target=project/'OPENED-PROJECT-BOOK.md'
        legacy=project/'obsidian-vault';legacy.mkdir()
        note=legacy/'private-note.md';note.write_text('KEEP LEGACY NOTE')
        env={**os.environ,'HOME':temp,'OPENED_PROJECTS_ROOT':str(root)}
        def run(action,where=project,ok=True):
            done=subprocess.run(['bash','-c',script,'sh',str(where),action],env=env,capture_output=True,text=True)
            assert (done.returncode==0)==ok,(done.returncode,done.stdout,done.stderr)
            return done.stdout.strip()
        assert run('status')=='project-book-v1:absent' and not target.exists()
        assert run('enable',root,ok=False)==''
        alias=root/'alias';alias.symlink_to(other,target_is_directory=True)
        run('enable',alias,ok=False)
        nested=project/'nested';nested.mkdir()
        run('enable',nested,ok=False)
        run('bogus',project,ok=False)

        # Existing foreign regular file, symlink, hardlink, directory and
        # FIFO cannot become app-owned index or be overwritten/read as ready.
        target.symlink_to(other/'outside.md')
        assert run('enable')=='project-book-v1:conflict' and not list(other.iterdir())
        target.unlink();outside=other/'outside.md';outside.write_text('keep outside')
        target.hardlink_to(outside)
        assert run('status')=='project-book-v1:conflict' and run('enable')=='project-book-v1:conflict'
        assert outside.read_text()=='keep outside'
        target.unlink();target.write_text('keep existing')
        assert run('enable')=='project-book-v1:conflict' and target.read_text()=='keep existing'
        target.unlink();target.mkdir()
        assert run('enable')=='project-book-v1:conflict' and target.is_dir()
        target.rmdir();os.mkfifo(target)
        assert run('status')=='project-book-v1:conflict' and run('enable')=='project-book-v1:conflict'
        target.unlink()

        # Only fixed, existing conventional paths; never read source contents,
        # link credentials, enumerate arbitrary files, or follow bad entries.
        (project/'README.md').write_text('SENSITIVE README BODY NOT INDEXED')
        (project/'ARCHITECTURE.md').write_text('SENSITIVE ARCHITECTURE BODY')
        (project/'CHANGELOG.md').symlink_to(outside)
        (project/'CONTRIBUTING.md').hardlink_to(outside)
        (project/'.env').write_text('SECRET=do-not-index')
        docs=project/'docs';docs.mkdir()
        (docs/'index.md').write_text('SENSITIVE DOC BODY')
        (docs/'README.md').symlink_to(outside)
        (docs/'CHANGELOG.md').hardlink_to(outside)
        (legacy/'README.md').write_text('SENSITIVE LEGACY BODY')
        before=set(project.iterdir())
        assert run('status')=='project-book-v1:absent' and set(project.iterdir())==before
        assert run('enable')=='project-book-v1:ready'
        assert set(project.iterdir())==before|{target}
        data=target.read_text()
        assert data.startswith('# Project book\n<!-- openedchat-project-book-v1 -->\n')
        assert '(README.md)' in data and '(ARCHITECTURE.md)' in data
        assert '(docs/)' in data and '(docs/index.md)' in data
        assert '(obsidian-vault/)' in data and '(obsidian-vault/README.md)' in data
        assert 'SENSITIVE' not in data and 'SECRET=' not in data and '.env' not in data
        assert 'private-note.md' not in data and 'outside.md' not in data
        assert '(CHANGELOG.md)' not in data and '(CONTRIBUTING.md)' not in data
        assert '(docs/README.md)' not in data and '(docs/CHANGELOG.md)' not in data
        assert target.stat().st_nlink==1 and target.stat().st_mode & 0o777==0o600
        assert note.read_text()=='KEEP LEGACY NOTE'
        target.write_text(data+'\nOwner additions remain intact.\n')
        preserved=target.read_bytes()
        assert run('enable')=='project-book-v1:ready' and target.read_bytes()==preserved
        assert run('status',other)=='project-book-v1:absent'

        # Even the exact marker is invalid when linked to a second file;
        # preserve the user's file and fail closed.
        second=project/'copy.md';second.hardlink_to(target)
        assert run('status')=='project-book-v1:conflict'
        assert run('enable')=='project-book-v1:conflict'
        second.unlink()
        assert run('status')=='project-book-v1:ready' and target.read_bytes()==preserved

        # Concurrent owner requests publish a single complete index.
        target.unlink()
        first=subprocess.Popen(['bash','-c',script,'sh',str(project),'enable'],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        second=subprocess.Popen(['bash','-c',script,'sh',str(project),'enable'],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
        for proc in (first,second):
            out,err=proc.communicate(timeout=10)
            assert proc.returncode==0 and out.strip() in (b'project-book-v1:ready',b'project-book-v1:conflict'),(out,err)
        assert target.read_text().startswith('# Project book\n<!-- openedchat-project-book-v1 -->\n')
        assert target.stat().st_nlink==1 and set(project.iterdir())==before|{target}

        # Explicit new project action creates directory + ready index in the
        # same native operation. An existing folder, even if empty, is never
        # turned into a vault by the automatic creation route.
        fresh=root/'fresh-project'
        assert run('create-project',fresh)=='project-created-v1:ready'
        assert sorted(x.name for x in fresh.iterdir())==['OPENED-PROJECT-BOOK.md']
        fresh_book=fresh/'OPENED-PROJECT-BOOK.md'
        assert fresh_book.read_text().startswith('# Project book\n<!-- openedchat-project-book-v1 -->\n')
        original=fresh_book.read_bytes()
        assert run('create-project',fresh)=='project-created-v1:exists' and fresh_book.read_bytes()==original
        existing=root/'preexisting-empty';existing.mkdir()
        assert run('create-project',existing)=='project-created-v1:exists'
        assert not list(existing.iterdir())
        assert run('create-project',other)=='project-created-v1:exists'
        assert (other/'outside.md').read_text()=='keep outside'
        run('create-project',alias,ok=False)
        assert not (other/'OPENED-PROJECT-BOOK.md').exists()
        run('create-project',project/'not-a-project',ok=False)
        run('ensure-default',root/'different-name',ok=False)
        default=root/'new-project'
        assert run('ensure-default',default)=='project-created-v1:ready'
        default_book=default/'OPENED-PROJECT-BOOK.md'
        default_book.unlink()
        # Default bootstrap after directory creation does not silently migrate
        # an existing default or a restored empty one.
        assert run('ensure-default',default)=='project-created-v1:existingDefault' and not default_book.exists()

        # Parallel creates of a new name: precisely one authorized creation.
        concurrent=root/'parallel-project'
        procs=[subprocess.Popen(['bash','-c',script,'sh',str(concurrent),'create-project'],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE) for _ in range(2)]
        outcomes=[]
        for p in procs:
            out,err=p.communicate(timeout=10)
            assert p.returncode==0,(out,err)
            outcomes.append(out.strip())
        assert sorted(outcomes)==[b'project-created-v1:exists',b'project-created-v1:ready']
        assert [x.name for x in concurrent.iterdir()]==['OPENED-PROJECT-BOOK.md']

        # Inject only a book-write failure into the extracted actual native
        # entry point. A partial outcome exposes the freshly created directory
        # without retrying, deleting it, or pretending the book is ready.
        partial=root/'partial-project'
        failing=script.replace('create_book(payload)\n', 'raise OSError("injected book write failure")\n')
        assert failing != script
        result=subprocess.run(['bash','-c',failing,'sh',str(partial),'create-project'],env=env,capture_output=True,text=True)
        assert result.returncode==0 and result.stdout.strip()=='project-created-v1:partial',(result.stdout,result.stderr)
        assert partial.is_dir() and not (partial/'OPENED-PROJECT-BOOK.md').exists()
        assert run('create-project',partial)=='project-created-v1:exists'
        assert not list(partial.iterdir())

        # Unsafe conventional folder cannot enter index even through children.
        target.unlink()
        for child in docs.iterdir(): child.unlink()
        docs.rmdir();docs.symlink_to(other,target_is_directory=True)
        assert run('enable')=='project-book-v1:ready' and '(docs/)' not in target.read_text()
print('Obsidian: all engine routes, exact project-root receipt, explicit creation, no-follow no-replace index, safe conventional links and legacy preservation')
