"""Offline host runtime fixtures; never imported by production code."""
import os
from pathlib import Path
import shlex
import shutil
import subprocess

def managed_fixture_node(home: Path) -> Path:
    """Use the real cached-profile and exact-pair validation path.

    Only physical distro detection is replaced in this temporary fixture (the
    virtual filesystem does not expose trusted root-owned /etc metadata).
    The Node program executes the existing host Node; npm/npx are local JS
    fixtures with deterministic version checks and no network side effects.
    """
    real = shutil.which("node")
    assert real, "Node required for the installer shell fixture"
    assert not home.joinpath(".local/share/openedchat/host-profile.py").exists()
    base=home/".opened-chat/node-v24.24.0"
    bin_dir=base/"bin";bin_dir.mkdir(parents=True,mode=0o700)
    cli=base/"lib/node_modules/npm/bin";cli.mkdir(parents=True,mode=0o700)
    for directory in (home/".opened-chat",base,bin_dir,cli):
        directory.chmod(0o700)
    node=bin_dir/"node"
    node.write_text("#!/bin/sh\nexec "+shlex.quote(real)+' "$@"\n')
    node.chmod(0o700)
    for name in ("npm","npx"):
        script=cli/(name+"-cli.js")
        script.write_text('''#!/usr/bin/env node
if(process.argv[2]==='--version'){console.log('11.21.3');process.exit(0)}
require('node:fs').appendFileSync(process.env.HOME+'/npm-calls','install\\n')
process.exit(88)
''')
        script.chmod(0o700)
        (bin_dir/name).symlink_to(script)
    helper=(Path(__file__).with_name("host-profile.py")).read_text()
    fixture='''
def detect():
    arch=normalized_arch(os.uname().machine)
    return make_profile({"ID":"debian","VERSION_ID":"13","VERSION_CODENAME":"trixie"},"Linux",arch,4,("glibc","2.41"),
                        command=lambda n:Path("/usr/bin")/n if n in ("apt-get","dpkg") else None,
                        runner=lambda p,args:NATIVE_ARCH[arch])
'''
    source=home/"fixture-host.py"
    source.write_text(helper.replace('if __name__ == "__main__":',fixture+'\nif __name__ == "__main__":'))
    env={**os.environ,"HOME":str(home)}
    subprocess.run(["/usr/bin/python3","-I",str(source),"refresh"],env=env,check=True,stdout=subprocess.DEVNULL)
    installed=home/".local/share/openedchat/host-profile.py"
    pair=subprocess.check_output(["/usr/bin/python3","-I",str(installed),"node","omniroute","opencode-free","--verify","--selected",str(node)],env=env,text=True)
    assert pair.splitlines()==[str(node),str(cli/"npm-cli.js"),str(cli/"npx-cli.js")],pair
    return node
