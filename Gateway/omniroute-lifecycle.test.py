"""No external providers or private keys. Exercise owned daemon start/stop."""
import os, pathlib, signal, socket, subprocess, tempfile, time
from test_host_runtime import managed_fixture_node
SRC=pathlib.Path(__file__).resolve().parent/'omniroute-lifecycle.py'
with tempfile.TemporaryDirectory() as temp:
    home=pathlib.Path(temp)
    node=managed_fixture_node(home)
    root=home/'.opened-chat'
    state=root/'omniroute-data';state.mkdir(mode=0o700)
    prefix=root/'omniroute';prefix.mkdir(mode=0o700)
    selection=prefix/'.opened-node-path';selection.write_text(str(node)+'\n');selection.chmod(0o600)
    package=prefix/'node_modules/omniroute';package.mkdir(parents=True)
    (package/'package.json').write_text('{"version":"3.8.56"}')
    bins=prefix/'node_modules/.bin';bins.mkdir()
    with socket.socket() as sock:
        sock.bind(('127.0.0.1',0));port=sock.getsockname()[1]
    script=home/'lifecycle.py'
    script.write_text(SRC.read_text().replace('PORT = 20128',f'PORT = {port}'))
    marker='ab'*32
    for key,value in [('opened-instance',marker),('opened-admin','cd'*32),('opened-jwt','ef'*32),('opened-api-secret','12'*32),('opened-client.json','{"key":"fixture-key"}')]:
        file=state/key;file.write_text(value);file.chmod(0o600)
    server=package/'server.cjs'
    server.write_text('''const http=require("node:http"),fs=require("node:fs");
http.createServer((q,r)=>r.end("ready")).listen(Number(process.env.PORT),"127.0.0.1",()=>fs.writeFileSync(process.env.DATA_DIR+"/fixture-pid",String(process.pid),{mode:0o600}));''')
    cli=package/'cli.cjs'
    cli.write_text('''#!/usr/bin/env node
const {spawn}=require("node:child_process");
const child=spawn(process.execPath,[require("node:path").join(__dirname,"server.cjs")],{detached:true,stdio:"ignore",env:process.env});child.unref();
''')
    cli.chmod(0o700);(bins/'omniroute').symlink_to(cli)
    env={**os.environ,'HOME':str(home)}
    def run(action,ok=True):
        result=subprocess.run(['python3',str(script),action],env=env,capture_output=True,text=True,timeout=35)
        assert (result.returncode==0)==ok,(result.returncode,result.stdout,result.stderr)
        assert 'fixture-key' not in result.stdout+result.stderr and marker not in result.stdout+result.stderr
        return result.stdout
    def reachable():
        try:
            with socket.create_connection(('127.0.0.1',port),timeout=.2):return True
        except OSError:return False
    other=subprocess.Popen(['sleep','90'],env=env)
    try:
        with socket.socket() as foreign:
            foreign.setsockopt(socket.SOL_SOCKET,socket.SO_REUSEADDR,1)
            foreign.bind(('127.0.0.1',port));foreign.listen()
            run('start',False)
            assert run('stop').strip()=='Managed OmniRoute stopped.'
            assert other.poll() is None
        run('start')
        assert reachable()
        pid=(state/'fixture-pid').read_text()
        assert 'already running' in run('start')
        assert (state/'fixture-pid').read_text()==pid
        run('stop');assert not reachable()
        assert other.poll() is None
        assert (state/'opened-client.json').read_text()=='{"key":"fixture-key"}'
        run('start');assert reachable()
        run('stop');assert not reachable()
    finally:
        run('stop')
        other.terminate();other.wait()
print('Owned OmniRoute start, idempotency, stop, restart, foreign listener and key preservation: OK')
