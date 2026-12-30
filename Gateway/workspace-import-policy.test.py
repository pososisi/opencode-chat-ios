"""Workspace import policy and actual Linux staging-command fixture.
The OpenCode native server is not required: run the same concatenated shell
commands the Swift client builds, substituting a local fake binary write.
"""
from pathlib import Path
import hashlib, json, re, shlex, subprocess, sys, tempfile
root = Path(__file__).resolve().parents[1]
read = lambda f: (root/f).read_text()
view = read('Sources/Views/WorkspaceFileEditor.swift')
reader = read('Sources/App/WorkspaceImportReader.swift')
oc = read('Sources/Network/OpenCodeClient.swift')
api = read('Sources/Network/CodexGateway.swift')
server = read('Gateway/server.mjs')
assert '.fileImporter(isPresented: $showingImport, allowedContentTypes: [.item], allowsMultipleSelection: true)' in view
assert 'importDestination = current' in view and 'importReceiptScope = importScope' in view
assert 'importTask?.cancel()' in view and 'await reader.close()' in view
assert 'if !cancelled { await load() }' in view
for caller in ['Sources/Views/FilesTabView.swift', 'Sources/Views/ProjectFilesView.swift', 'Sources/Views/CodexTools.swift']:
    assert 'importFile:' in read(caller) and 'expectedScope:' in read(caller)
assert 'startAccessingSecurityScopedResource()' in reader and 'stopAccessingSecurityScopedResource()' in reader
assert 'NSFileCoordinator' in reader and 'FileHandle(forReadingFrom:' in reader and 'read(upToCount:' in reader
assert 'Data(contentsOf:' not in reader and 'try fileIdentity(file) == identity' in reader
assert '512 * 1024 * 1024' in reader and '1024 * 1024' in reader
assert 'verifyImportScope()' in api and 'nativeAuthScope == expectedScope' in api
assert 'workspaceImport:true' in server and 'supportsWorkspaceImport else' in api
assert 'importJobs.size>=2' in server and 'importTTL=15*60*1000' in server
assert 'linkSync(temp,base+\'/\'+job.name)' in server and 'workspacePath(job.target' in server
assert 'ln -T --' in oc and 'workspaceParentCheck(root: directory, absolute: absolute)' in oc
assert 'lease?.isActive != false' in oc and 'writeFileData(path: chunk, data: bytes)' in oc
assert 'sha256sum' in oc and 'workspaceImportScope == expectedScope' in read('Sources/Stores/AppStore.swift')

if sys.platform.startswith('linux'):
    # Load the exact Swift string-concatenation expressions used by the
    # transport. Strings use JSON-compatible escaping; known expressions
    # receive fixture values. No shell logic is duplicated in the fixture.
    body = oc.split('func importWorkspaceFile(directory:', 1)[1].split('func createWorkspaceItem', 1)[0]
    def expr(name):
        lines = body.splitlines()
        i = next(i for i,line in enumerate(lines) if line.strip().startswith('let '+name+' = '))
        line=lines[i].split(' = ',1)[1]
        while line.rstrip().endswith('+'):
            i+=1;line+=' '+lines[i].strip()
        return line

    def render(expression, values):
        # Recognize top-level + only, not + inside quoted shell code or
        # String(...) nested arithmetic; decode Swift literal escapes.
        tokens=[]; start=0; quote=False; escaped=False; depth=0
        for i,c in enumerate(expression):
            if quote:
                if escaped: escaped=False
                elif c=='\\': escaped=True
                elif c=='"': quote=False
            elif c=='"': quote=True
            elif c=='(': depth+=1
            elif c==')': depth-=1
            elif c=='+' and depth==0: tokens.append(expression[start:i].strip());start=i+1
        tokens.append(expression[start:].strip())
        return ''.join(json.loads(token) if token.startswith('"') else str(values[token]) for token in tokens)
    def run(command, ok=True):
        receipt=subprocess.run(['bash','-c',command],capture_output=True,text=True)
        assert (receipt.returncode==0)==ok, (receipt.returncode,receipt.stdout,receipt.stderr,command)
        return receipt.stdout.strip()

    with tempfile.TemporaryDirectory(prefix='opened-workspace-import-') as temp:
        folder=Path(temp)/'project';folder.mkdir()
        name="данные '#1.bin"
        target=folder/name
        stage=folder/'.opened-import-12345678-1234-1234-1234-123456789abc'
        part=stage/'part';chunk=stage/'chunk'
        data=bytes(range(256))*5000
        q=shlex.quote
        variables={'qParent': q(str(folder)), 'qStage':q(str(stage)), 'qPart':q(str(part)),
                   'qChunk':q(str(chunk)), 'target':q(str(target))}
        # Render the real path check with a project-directory scope.
        check_body=oc.split('private func workspaceParentCheck(root:',1)[1].split('private func workspaceQuote(',1)[0]
        check_expr=' '.join(check_body.split('return ',1)[1].split('\n    }',1)[0].splitlines()).strip()
        scoped=render(check_expr,{'workspaceQuote(root)':q(str(folder)),'workspaceQuote(parent)':q(str(folder)),
                                 'workspaceQuote(absolute)':q(str(target))})
        variables['ownerBrowseCheck(parent, enabled: serverBrowsing)']=''
        variables['workspaceParentCheck(root: directory, absolute: absolute)']=scoped
        variables['scope']=render(expr('scope'),variables)
        variables['absent']=render(expr('absent'),variables)
        sweep=body.split('let sweep = """',1)[1].split('"""',1)[0]
        variables['sweep']=sweep.strip().replace('\\(qParent)',variables['qParent']).replace('\\\\','\\')
        variables['String((size + 1024 * 1024 + 1023) / 1024)']=(len(data)+1024*1024+1023)//1024
        begin=render(expr('begin'),variables)
        stamp=run(begin)
        assert re.match(r'^[0-9]+:[0-9]+$',stamp)
        variables['workspaceQuote(stamp)']=q(stamp)
        variables['stageCheck']=render(expr('stageCheck'),variables)
        variables['check']=render(expr('check'),variables)
        assert not target.exists()
        offset=0
        for payload in (data[:1024*1024],data[1024*1024:]):
            run(variables['check']+'; test ! -e '+variables['qChunk']+'; test ! -L '+variables['qChunk'])
            chunk.write_bytes(payload) # fake OpenCode /api/experimental/fs/write
            variables['String(offset)']=offset
            variables['String(bytes.count)']=len(payload)
            run(render(expr('append'),variables))
            offset+=len(payload)
            assert not target.exists()
        variables['String(size)']=len(data)
        variables['workspaceQuote(digest)']=q(hashlib.sha256(data).hexdigest())
        finish=render(expr('finish'),variables)
        # Existing file (including a directory) must never be overwritten.
        target.write_bytes(b'keep')
        run(finish,ok=False)
        assert target.read_bytes()==b'keep'
        target.unlink();target.mkdir()
        run(finish,ok=False)
        assert not list(target.iterdir())
        target.rmdir()
        run(finish)
        assert target.read_bytes()==data and not stage.exists()
        run(begin,ok=False)

print('Workspace import: picker, streaming scope, exclusive publication, and Linux command fixture')
