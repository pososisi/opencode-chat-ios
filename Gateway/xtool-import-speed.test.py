"""XIP OpenCode transfer window and exact server-side shell regression."""
from pathlib import Path
import hashlib, json, math, os, re, shlex, subprocess, tempfile

root = Path(__file__).resolve().parents[1]
src = (root/'Sources/Network/OpenCodeClient.swift').read_text()
body = src.split('func resumeXcodeArchive(stage:',1)[1].split('func cancelXcodeArchive(stage:',1)[0]
raw = src.split('private func performRaw(',1)[1].split('func fetchConfigDocuments',1)[0]
assert 'detectXcodeChunkLimit && http.statusCode == 413' in raw
assert 'timeout: 240,\n            detectXcodeChunkLimit: true' in src
assert 'String((size + 16 * 1024 * 1024 + 1023) / 1024)' in src
assert 'let minimumChunk = 4 * 1024 * 1024' in body
assert 'var chunkLimit = 16 * 1024 * 1024' in body
fallback = body.split('catch XcodeChunkUploadError.payloadTooLarge where count > minimumChunk',1)[1].split('let append =',1)[0]
assert 'chunkLimit = max(minimumChunk, min(chunkLimit / 2, count / 2))' in fallback
assert 'try handle.seek(toOffset: UInt64(offset))' in fallback
assert 'continue' in fallback and 'offset +=' not in fallback
assert body.index('let append =') < body.index('offset += Int64(bytes.count)')
assert 'try await ensureActive()' in body
assert 'sha256sum -c --status; ln -T' in body

# Measured work reduction in the request schedule, not an Internet speed claim.
size = 2_070_000_000
old, new = math.ceil(size/(4*1024**2)), math.ceil(size/(16*1024**2))
assert (old,new) == (494,124)
print(f'2.07 GB: {old} -> {new} chunks; {old*2} -> {new*2} shell jobs (without fallback)')

# Execute the actual XIP command strings on Linux. A fake upload creates the
# same private chunk a raw API request would create. Simulate an interrupted,
# oversized request, verify old confirmed bytes survive, then re-upload a
# smaller part and exclusively publish only after checksum validation.
def render(expr, vals):
    tokens=[]; start=0; quote=escaped=False; depth=0
    for i,c in enumerate(expr):
        if quote:
            if escaped: escaped=False
            elif c=='\\': escaped=True
            elif c=='"': quote=False
        elif c=='"': quote=True
        elif c=='(': depth+=1
        elif c==')': depth-=1
        elif c=='+' and depth==0: tokens.append(expr[start:i].strip());start=i+1
    tokens.append(expr[start:].strip())
    return ''.join(json.loads(t) if t.startswith('"') else str(vals[t]) for t in tokens)

def declaration(name):
    lines=body.splitlines()
    i=next(i for i,line in enumerate(lines) if line.strip().startswith('let '+name+' = '))
    expr=lines[i].split(' = ',1)[1]
    while expr.rstrip().endswith('+'):
        i+=1; expr+=' '+lines[i].strip()
    return expr

def run(cmd, env, ok=True):
    result=subprocess.run(['bash','-c',cmd],env=env,capture_output=True,text=True)
    assert (result.returncode==0)==ok,(result.returncode,result.stdout,result.stderr)
    return result.stdout.strip()

with tempfile.TemporaryDirectory(prefix='opened-xip-speed-') as d:
    home=Path(d); downloads=home/'Downloads'; downloads.mkdir()
    stage=downloads/'.opened-xip.Ab123456'; stage.mkdir(mode=0o700)
    part=stage/'archive.part'; chunk=stage/'chunk'; target=downloads/'Xcode.xip'
    q=shlex.quote
    env={**os.environ,'HOME':str(home)}
    vals={'stage':q(str(stage)), 'paths.folder':q(str(stage)), 'qChunk':q(str(chunk)), 'qPart':q(str(part)), 'qTarget':q(str(target))}
    guard=src.split('private func xipStageGuard(_ stage: String) -> String {',1)[1].split('\n    }',1)[0].strip()
    vals['prefix']=render(guard,vals)
    vals['partGuard']=render(declaration('partGuard'),vals)
    prep=body.split('command: prefix + partGuard + "if test -e "',1)[1].split(')\n',1)[0]
    prep=render('prefix + partGuard + "if test -e "'+prep,vals)
    first=b'xar!'+b'a'*8192; second=b'\x00\xff'*8192; expected=first+second
    part.write_bytes(first)
    chunk.write_bytes(b'incomplete old upload')
    run(prep,env)
    assert part.read_bytes()==first and not chunk.exists()
    chunk.write_bytes(second)
    vals['String(offset)']=len(first);vals['String(bytes.count)']=len(second)
    run(render(declaration('append'),vals),env)
    assert part.read_bytes()==expected and not target.exists() and not chunk.exists()
    vals['String(size)']=len(expected);vals['workspaceQuote(sha256)']=q(hashlib.sha256(expected).hexdigest())
    finish=render(declaration('finish'),vals)
    target.write_bytes(b'existing archive')
    run(finish,env,ok=False)
    assert target.read_bytes()==b'existing archive' and part.read_bytes()==expected
    target.unlink()
    run(finish,env)
    assert target.read_bytes()==expected and not stage.exists()
print('XIP: fallback preserves confirmed offset; source shell guards, checksum and no-overwrite publish pass')
