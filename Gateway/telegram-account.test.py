#!/usr/bin/env python3
"""Run the Swift-bundled installer in an isolated HOME, with no Telegram account.
Optional OPENED_TG_RELEASE_ARCHIVE is the real pinned Linux x64 archive.
"""
from pathlib import Path
import hashlib
import os
import re
import subprocess
import tarfile
import tempfile
import textwrap

root = Path(__file__).resolve().parent.parent
source = (root / 'Sources/Models/TelegramAccount.swift').read_text()
def extract(name):
    return textwrap.dedent(re.search(r'let '+name+r' = #"""\n(.*?)\n\s*"""#',source,re.S).group(1))

prelude, installer, check = map(extract,('prelude','installBody','checkBody'))
digest = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
real = os.environ.get('OPENED_TG_RELEASE_ARCHIVE')
with tempfile.TemporaryDirectory(prefix='telegram-account-test-') as tmp:
    temp=Path(tmp)
    home=temp/'home'; home.mkdir()
    binpath=temp/'bin'; binpath.mkdir()
    executable=temp/'tg'
    if real:
        archive=Path(real).resolve()
    else:
        # Test the real shell logic with an offline deterministic fake client.
        executable.write_text('#!/bin/sh\ncase "$*" in *--help*) exit 0;; *whoami*) echo PRIVATE_PHONE_AND_NAME; exit "${FAKE_AUTH_EXIT:-0}";; esac\nexit 2\n')
        executable.chmod(0o700)
        archive=temp/'release.tar.gz'
        with tarfile.open(archive,'w:gz') as t: t.add(executable,arcname='tg')
        prelude=re.sub(r'archive_hash=[0-9a-f]{64}', 'archive_hash='+digest(archive),prelude)
        prelude=re.sub(r'binary_hash=[0-9a-f]{64}', 'binary_hash='+digest(executable),prelude)
    curl=binpath/'curl'
    curl.write_text('#!/bin/sh\nwhile [ "$#" -gt 0 ]; do if [ "$1" = "-o" ]; then cp "$FIXTURE_ARCHIVE" "$2"; exit; fi; shift; done\nexit 2\n')
    curl.chmod(0o700)
    manager = home/'.local/share/openedchat/integration-isolator.py'
    manager.parent.mkdir(parents=True)
    # Fake broker transport for shell fixtures only; actual namespace and fixed
    # account parameters are exercised in integration-isolator.test.py.
    manager.write_text("""import os,sys,subprocess
from pathlib import Path
action,engine,service,*args=sys.argv[1:]
assert service=='telegram'
base=Path(os.environ['HOME'])/'.local/share/openedchat/accounts'/engine/'telegram'
if action=='status':
    print('OPENED_INTEGRATION_INSTALLED='+str(int((base/'tg').exists())))
    print('OPENED_INTEGRATION_ENABLED=1')
    print('OPENED_ISOLATION=network-shared')
elif action=='stage':
    assert args[0]=='--stage' and args[2]=='--'
    sys.exit(subprocess.call(args[3:]))
elif action=='run':
    assert args==['--','whoami']
    sys.exit(subprocess.call([str(base/'tg'),'--config',str(base/'gotd.cli.yaml'),'--account','default','whoami']))
else: sys.exit(55)
""")
    manager.chmod(0o700)
    (manager.parent/"host-profile.py").write_text("import sys\nassert sys.argv[1] in ('field','verified-field')\nprint({'arch':'x86_64','os':'Linux'}[sys.argv[2]])\n")
    env=dict(os.environ,HOME=str(home),PATH=str(binpath)+':'+os.environ['PATH'],FIXTURE_ARCHIVE=str(archive))
    def run(engine, body, **updates):
        script='base="$HOME/.local/share/openedchat/accounts/'+engine+'/telegram"\nENGINE='+engine+'\nmanager="$HOME/.local/share/openedchat/integration-isolator.py"\n'+('OPENED_TG_INSTALL=1\n' if body==installer else '')+prelude+'\n'+body
        p=subprocess.run(['bash','-c',script],env=dict(env,**updates),capture_output=True,text=True,timeout=60,check=True)
        assert 'PRIVATE_PHONE_AND_NAME' not in p.stdout+p.stderr
        return p.stdout.strip()
    def base(engine): return home/'.local/share/openedchat/accounts'/engine/'telegram'
    assert run('opencode',check)=='OPENED_TG_MISSING'
    assert run('opencode',installer)=='OPENED_TG_INSTALLED'
    assert run('opencode',installer)=='OPENED_TG_INSTALLED'
    assert run('opencode',check)=='OPENED_TG_INSTALLED'
    assert base('opencode').stat().st_mode & 0o777==0o700
    assert (base('opencode')/'tg').stat().st_mode & 0o777==0o700
    # No authorization is copied between engine types, including FREE.
    assert run('opencode-free',check)=='OPENED_TG_MISSING'
    assert run('codex',check)=='OPENED_TG_MISSING'
    assert run('opencode-free',installer)=='OPENED_TG_INSTALLED'
    assert run('opencode-free',check)=='OPENED_TG_INSTALLED'
    if real:
        # Actual upstream binary's local init (no network, fake API credentials).
        target=base('opencode')
        subprocess.run([str(target/'tg'),'--config',str(target/'gotd.cli.yaml'),'--account','default','init'],env=dict(env,APP_ID='123',APP_HASH='0'*32),check=True,capture_output=True)
        assert (target/'gotd.cli.yaml').stat().st_mode & 0o777==0o600
        assert run('opencode',check)=='OPENED_TG_INSTALLED'
    else:
        (base('opencode')/'gotd.cli.yaml').write_text('app_id: 1\n')
        (base('opencode')/'gotd.session.default.user.fixture.json').write_text('fake')
        assert run('opencode',check)=='OPENED_TG_CONNECTED'
        assert run('opencode',check,FAKE_AUTH_EXIT='1')=='OPENED_TG_UNVERIFIED'
    assert run('opencode-free',check)=='OPENED_TG_INSTALLED'
    assert not (base('opencode-free')/'gotd.cli.yaml').exists()
    # Never replace a different existing binary.
    foreign=base('codex'); foreign.mkdir(parents=True)
    (foreign/'tg').write_text('foreign runtime')
    assert run('codex',installer)=='OPENED_TG_INVALID'
    assert (foreign/'tg').read_text()=='foreign runtime'
    assert list(base('opencode').glob('.install.*'))==[]
    # A symlink cannot cause a foreign account binary to be reused or replaced.
    base('claude').parent.mkdir(parents=True)
    base('claude').symlink_to(base('opencode'),target_is_directory=True)
    assert run('claude',installer)=='OPENED_TG_INVALID'
    assert not (home/'work').exists()
print('Telegram account installer, scope and private status tests passed')
