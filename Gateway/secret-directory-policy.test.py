"""Exercise the real OpenCode owner browse script using only dummy files."""
import os,re,subprocess,tempfile
from pathlib import Path
source=(Path(__file__).resolve().parents[1]/'Sources/Network/OpenCodeClient.swift').read_text()
script=re.search(r'private var ownerBrowsePolicy: String \{\s*#"""(.*?)"""#',source,re.S).group(1)
if os.getuid()==0:
    print('OpenCode owner browse disabled for root (expected)')
else:
    with tempfile.TemporaryDirectory() as d:
        home=Path(d)/'home'; home.mkdir()
        regular=home/'work'/'normal.txt'; regular.parent.mkdir(); regular.write_text('ordinary')
        vault=home/'.local/share/openedchat/accounts/opencode/telegram'
        vault.mkdir(parents=True); private=vault/'fixture.session'; private.write_text('dummy')
        alias=regular.parent/'alias'; alias.symlink_to(private)
        hard=regular.parent/'hard'; os.link(private,hard)
        env={**os.environ,'HOME':str(home)}
        def allowed(p):
            return subprocess.run(['bash','-c',script+'\nowner_browse "$1"','test',str(p)],env=env).returncode==0
        assert allowed(regular)
        assert not allowed(vault) and not allowed(private)
        assert not allowed(alias) and not allowed(hard)
    print('OpenCode owner browse: regular file allowed, Telegram and linked aliases denied')
