"""Offline signed-APT bootstrap control-flow fixture; no actual network."""
import hashlib, os, subprocess, tempfile, shutil
from pathlib import Path

root=Path(__file__).resolve().parent
source=(root/"integration-isolator-bootstrap.sh").read_text()
for flag in ('Acquire::AllowInsecureRepositories "false"','APT::Get::AllowUnauthenticated "false"','signed-by='):
    assert flag in (root/"host-profile.py").read_text()
with tempfile.TemporaryDirectory() as tmp:
    base=Path(tmp)
    fixture=base/"installer";fixture.mkdir()
    script=fixture/"integration-isolator-bootstrap.sh"
    script.write_text(source.replace("for candidate in /usr/bin/bwrap /bin/bwrap /usr/local/bin/bwrap; do","for candidate in /does-not-exist; do"))
    shutil.copyfile(root/"integration-isolator.py",fixture/"integration-isolator.py")
    helper=fixture/"host-profile.py"
    helper.write_text(r"""import os,sys,shutil
from pathlib import Path
action=sys.argv[1]
base=Path(os.environ["HOME"])/".local/share/openedchat"
mode=os.environ["FIXTURE_MODE"]
if action=="refresh": shutil.copyfile(__file__,base/"host-profile.py")
elif action=="show": pass
elif action=="hint": print("Native dependency unavailable")
elif action=="extract-deb":
    assert sys.argv[2]=="bubblewrap"
    if mode=="fail-update": sys.exit(1)
    with (Path(os.environ["HOME"])/"calls").open("a") as f:f.write("download\n")
    if mode in ("fail-download","foreign"):sys.exit(1)
    with (Path(os.environ["HOME"])/"calls").open("a") as f:f.write("extract\n")
    if mode=="fail-extract":sys.exit(1)
    path=Path(sys.argv[3])/"usr/bin/bwrap";path.parent.mkdir(parents=True);path.write_text("#!/bin/sh\n[ \"$1\" = --version ]\n");path.chmod(0o700)
else:sys.exit(2)
""")
    for mode in ("fail-update","fail-download","foreign","fail-extract","synthetic-ok"):
        home=base/mode;home.mkdir();workspace=home/"work";workspace.mkdir()
        p=subprocess.run(["bash",str(script),"codex",str(workspace)],env={**os.environ,"HOME":str(home),"FIXTURE_MODE":mode},capture_output=True,text=True,check=True)
        managed=home/".local/share/openedchat"
        assert (managed/"integration-isolator.py").is_file(),p.stderr
        binary=managed/"isolation-runtime/usr/bin/bwrap"
        if mode=="synthetic-ok":
            assert binary.is_file(),p.stderr
            assert (managed/"isolation-runtime/.opened-bwrap-sha256").read_text().strip()==hashlib.sha256(binary.read_bytes()).hexdigest()
        else:
            assert not binary.exists(),(mode,p.stdout,p.stderr)
            assert "launches stay blocked" in p.stderr
        calls=(home/"calls").read_text() if (home/"calls").exists() else ""
        if mode=="fail-update":assert "download" not in calls
        if mode in ("fail-download","foreign"):assert "extract" not in calls
print("Isolation bootstrap: failed update/download/identity/extraction never publish runtime; engine manager remains installed")
