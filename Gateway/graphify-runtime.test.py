"""Execute the exact client scripts against isolated fake Python, no network."""
import os
import re
import subprocess
import tempfile
from pathlib import Path

root = Path(__file__).resolve().parents[1]
source = (root / "Sources/Models/GraphifyRuntime.swift").read_text()
probe, install = re.findall(r'#"""\n(.*?)\n    """#', source, flags=re.S)
probe, install = ['ENGINE=codex\n'+re.sub(r'^    ', '', s, flags=re.M).replace('[ -x /usr/bin/python3 ]','command -v python3 >/dev/null').replace('/usr/bin/python3','python3') for s in (probe, install)]
assert 'graphifyy==0.9.134' in install and '--only-binary=:all:' in install
assert 'https://pypi.org/simple' in install
assert 'graphify install' not in install and 'sudo' not in install
for script in (probe, install):
    subprocess.run(['bash', '-n', '-c', script], check=True)

with tempfile.TemporaryDirectory() as temp:
    temp = Path(temp)
    fakebin = temp / 'bin'
    fakebin.mkdir()
    fake = fakebin / 'python3'
    fake.write_text("""#!/bin/bash
set -eu
if [ "$1" = -I ]; then shift; fi
if [[ "$1" = */host-profile.py ]]; then
  shift
  [ "$1" = python ] && [ "$2" = graphify ]
  command -v python3
  exit
fi
if [[ "$1" = */integration-isolator.py ]]; then
  shift
  if [ "$1" = status ]; then
    if [ -x "$HOME/.local/share/openedchat/graphify/current/bin/graphify" ]; then echo OPENED_INTEGRATION_INSTALLED=1; echo OPENED_INTEGRATION_ENABLED=1
    else echo OPENED_INTEGRATION_INSTALLED=0; fi
    echo OPENED_ISOLATION=ready; exit 0
  fi
  [ "$1" = stage ]; shift 6
  exec "$@"
fi
if [ "$1" = -c ]; then
  [[ "$2" != *'join(map'* ]] || echo '3.12.1'
  exit 0
fi
if [[ "$1 $2" == '-m venv' ]]; then
  mkdir -p "$3/bin"
  cat > "$3/bin/python" <<'SH'
#!/bin/bash
set -eu
if [ "$1" = -I ]; then shift; fi
if [[ "$1 $2" == '-m pip' ]]; then
  [ "${FAIL_INSTALL:-0}" != 1 ] || exit 8
  cat > "$(dirname "$0")/graphify" <<'CLI'
#!/bin/bash
[ "$1" = --help ]
CLI
  chmod +x "$(dirname "$0")/graphify"
fi
SH
  chmod +x "$3/bin/python"
fi
""")
    fake.chmod(0o755)
    home = temp / 'home'
    home.mkdir()
    env = {**os.environ, 'HOME': str(home), 'PATH': str(fakebin) + ':' + os.environ['PATH']}
    def run(script, fail=False):
        return subprocess.run(['bash','-c',script],env={**env,'FAIL_INSTALL':'1' if fail else '0'},capture_output=True,text=True)
    base = home / '.local/share/openedchat/graphify'
    first = run(probe)
    assert first.returncode == 0 and 'OPENED_GRAPHIFY_PYTHON=3.12.1' in first.stdout
    assert 'OPENED_GRAPHIFY_INSTALLED' not in first.stdout
    failed = run(install, True)
    assert failed.returncode != 0 and not (base/'current').exists()
    assert not list(base.glob('runtime.*'))
    success = run(install)
    assert success.returncode == 0 and 'OPENED_GRAPHIFY_INSTALLED' in success.stdout, success.stderr
    assert (base/'current/bin/graphify').exists()
    verified = run(probe)
    assert 'OPENED_GRAPHIFY_INSTALLED' in verified.stdout
    prior = (base/'current').resolve()
    assert run(install, True).returncode == 0
    assert (base/'current').resolve() == prior
print('Graphify: probe, failure cleanup, atomic publication, live verification and repeat installation passed')
