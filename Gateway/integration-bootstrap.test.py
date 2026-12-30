"""Offline signed-APT bootstrap control-flow fixture; no actual network."""
import hashlib, os, subprocess, tempfile, shutil
from pathlib import Path

root=Path(__file__).resolve().parent
source=(root/"integration-isolator-bootstrap.sh").read_text()
for flag in ('Acquire::AllowInsecureRepositories "false"','APT::Get::AllowUnauthenticated "false"','signed-by='):
    assert flag in source
with tempfile.TemporaryDirectory() as tmp:
    base=Path(tmp)
    fixture=base/"installer";fixture.mkdir()
    script=fixture/"integration-isolator-bootstrap.sh"
    script.write_text(source.replace("for candidate in /usr/bin/bwrap /bin/bwrap /usr/local/bin/bwrap; do","for candidate in /does-not-exist; do"))
    shutil.copyfile(root/"integration-isolator.py",fixture/"integration-isolator.py")
    bin_dir=base/"bin";bin_dir.mkdir()
    def executable(name,body):
        p=bin_dir/name;p.write_text("#!/bin/sh\nset -eu\n"+body);p.chmod(0o700)
    executable("dpkg","echo amd64\n")
    executable("apt-get",'''[ -f "$APT_CONFIG" ]
case "$1" in
 update) [ "$FIXTURE_MODE" != fail-update ];;
 download) echo download >> "$HOME/calls"; [ "$FIXTURE_MODE" != fail-download ]; touch package.deb;;
 *) exit 2;;
esac
''')
    executable("dpkg-deb",'''case "$1" in
 -f) case "$3" in Package) if [ "$FIXTURE_MODE" = foreign ]; then echo foreign; else echo bubblewrap; fi;; Architecture) echo amd64;; esac;;
 -x) echo extract >> "$HOME/calls"; [ "$FIXTURE_MODE" != fail-extract ]; mkdir -p "$3/usr/bin"; printf '#!/bin/sh\\n[ "$1" = --version ]\\n' > "$3/usr/bin/bwrap"; chmod 700 "$3/usr/bin/bwrap";;
 *) exit 3;;
esac
''')
    for mode in ("fail-update","fail-download","foreign","fail-extract","synthetic-ok"):
        home=base/mode;home.mkdir();workspace=home/"work";workspace.mkdir()
        p=subprocess.run(["bash",str(script),"codex",str(workspace)],env={**os.environ,"HOME":str(home),"PATH":f"{bin_dir}:{os.environ['PATH']}","FIXTURE_MODE":mode},capture_output=True,text=True,check=True)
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
