"""Run the actual Linux Python descriptor reader embedded in OpenCodeClient."""
import base64, json, os, pathlib, subprocess, tempfile, textwrap
source = (pathlib.Path(__file__).resolve().parent.parent / 'Sources/Network/OpenCodeClient.swift').read_text()
script = textwrap.dedent(source.split('private static let projectAttachmentReader = #"""\n',1)[1].split('    """#',1)[0])
with tempfile.TemporaryDirectory(prefix='opened-artifact-') as temp:
    root = pathlib.Path(temp) / 'work'
    project = root / 'project'
    project.mkdir(parents=True)
    env = dict(os.environ, HOME=temp, OPENED_PROJECTS_ROOT=str(root))
    def call(path, expected='', offset=0,count=0,directory=project):
        return subprocess.run(['/usr/bin/python3','-I','-c',script,str(directory),path,expected,str(offset),str(count)],env=env,capture_output=True,timeout=5)
    def info(path):
        v=call(path)
        assert v.returncode == 0,v.stderr
        return json.loads(v.stdout)
    v=project/'audio.wav'
    v.write_bytes(b'not real music\0'*100000)
    m=info('audio.wav')
    assert m['size']==v.stat().st_size
    r=call('audio.wav',m['version'],17,1024*1024)
    assert r.returncode == 0, r.stderr
    assert base64.b64decode(r.stdout)==v.read_bytes()[17:17+1024*1024]
    assert call('audio.wav',m['version'],0,1024*1024+1).returncode
    assert call('audio.wav',m['version'],m['size']+1,1).returncode
    for name in ['.env','env.local','token.txt','secrets.zip','foo.har.gz','id_rsa.pub','test.pem','auth.json','authorized_keys']:
        (project/name).write_bytes(b'synthetic credential-name fixture')
        assert call(name).returncode,name
    for name in ['.env','token.txt','secrets.zip','foo.har.gz','id_rsa.pub','test.pem','auth.json','authorized_keys','../audio.wav','/audio.wav','x\\audio.wav','%2e','a//b','a?b','a:b','a#b','a\x1fb']:
        assert call(name).returncode,name
    out=pathlib.Path(temp)/'outside'
    out.write_bytes(b'private')
    (project/'symlink').symlink_to(out)
    (project/'external-dir').symlink_to(pathlib.Path(temp))
    os.link(out,project/'hardlink')
    os.mkfifo(project/'fifo')
    for name in ['symlink','external-dir/outside','hardlink','fifo']:
        assert call(name).returncode,name
    assert call('outside',directory=pathlib.Path(temp)).returncode
    with (project/'huge.bin').open('wb') as f: f.truncate(128*1024*1024+1)
    assert call('huge.bin').returncode
    v.write_bytes(b'changed')
    assert call('audio.wav',m['version'],0,1).returncode
    m=info('audio.wav')
    v.rename(project/'moved.wav')
    assert call('moved.wav',m['version'],0,1).returncode
    (project/'empty.txt').touch()
    m=info('empty.txt')
    assert m['size']==0 and call('empty.txt',m['version'],0,1).returncode==0
    # Valid nested Unicode and spaces.
    nested=project/'output'
    nested.mkdir()
    (nested/'Отчёт 1.pdf').write_bytes(b'content')
    assert info('output/Отчёт 1.pdf')['size']==7
print('OpenCode project attachment descriptor checks passed')
