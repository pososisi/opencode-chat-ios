#!/usr/bin/env bash
# Test-only staged installer tree. Never override trust in a shipped script.
# The cloud test runner maps root-owned OS metadata to nobody and disallows
# native package transactions. The profile's cache/schema/atomic publication
# logic is still real; only physical host detection/apt transport are fixtures.
opened_installer_fixture() {
  local source="$1" destination="$2"
  python3 - "$source" "$destination" <<'PY'
import hashlib
from pathlib import Path
import re
import shutil
import sys
source=Path(sys.argv[1]).resolve()
dest=Path(sys.argv[2]).resolve()
assert not dest.exists() and dest != source, "Expected a fresh fixture directory"
dest.mkdir(mode=0o700)
shutil.copytree(source/"Gateway",dest/"Gateway",ignore=shutil.ignore_patterns("__pycache__"))
wrappers=("setup.sh","opencode-setup.sh","opencode-free-setup.sh","codex-setup.sh","claude-setup.sh","hermes-setup.sh","ensemble-setup.sh")
for name in wrappers:
    shutil.copyfile(source/name,dest/name)
# Check originals before creating a separate verified fixture distribution.
for name in wrappers[:3]:
    for digest,file in re.findall(r"(?m)^([a-f0-9]{64})  (\S+)$",(source/name).read_text()):
        assert hashlib.sha256((source/"Gateway"/file).read_bytes()).hexdigest()==digest, "Production hash mismatch: "+file
original=hashlib.sha256((source/"setup.sh").read_bytes()).hexdigest()
for name in wrappers[3:]:
    assert "SETUP_SHA256="+original in (source/name).read_text()
p=dest/"Gateway/host-profile.py"
code=p.read_text()
fixture='''
# This override is injected ONLY into the local test fixture copy.
def detect():
    machine=os.uname().machine
    arch=normalized_arch(machine)
    if arch not in NATIVE_ARCH:
        raise HostError("Fixture expects x86_64 or aarch64")
    return make_profile({"ID":"debian","VERSION_ID":"13","VERSION_CODENAME":"trixie"},"Linux",arch,4,("glibc","2.41"),
                        command=lambda n:Path("/usr/bin")/n if n in ("apt-get","dpkg") else None,
                        runner=lambda p,args:NATIVE_ARCH[arch])
def extract_deb(package,destination):
    raise HostError("Native package download intentionally disabled in lifecycle test fixture")
'''
assert code.count('if __name__ == "__main__":')==1
p.write_text(code.replace('if __name__ == "__main__":',fixture+'\nif __name__ == "__main__":'))
for name in wrappers[:3]:
    path=dest/name
    path.write_text(re.sub(r'(?m)^[a-f0-9]{64}  (host-profile\.py)$',
                  lambda m:hashlib.sha256(p.read_bytes()).hexdigest()+"  "+m[1],path.read_text()))
sha=hashlib.sha256((dest/"setup.sh").read_bytes()).hexdigest()
for name in wrappers[3:]:
    path=dest/name
    path.write_text(re.sub(r"SETUP_SHA256=[a-f0-9]{64}","SETUP_SHA256="+sha,path.read_text()))
PY
  cd "$destination"
  export SRC="$PWD"
}
