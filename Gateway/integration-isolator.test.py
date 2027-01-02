#!/usr/bin/env python3
"""Lifecycle + actual namespace integration (safe throwaway directory only)."""
import importlib.util
import hashlib
import contextlib
import io
from unittest.mock import patch
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

MODULE = Path(__file__).with_name("integration-isolator.py")
loader = importlib.util.spec_from_file_location("isolator", MODULE)
iso = importlib.util.module_from_spec(loader)
sys.modules[loader.name] = iso
loader.loader.exec_module(iso)

class IsolationTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory(prefix="opened-isolation-test-")
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.work = self.home / "work"
        self.project = self.work / "new-project"
        self.other = self.work / "other-project"
        self.project.mkdir(parents=True)
        self.other.mkdir()
        (self.home / "key-secret").write_text("host home secret")
        (self.other / "secret").write_text("other project secret")
        self.env = dict(os.environ, HOME=str(self.home), OPENED_TEST_SECRET="sensitive")
        self.base = self.home / ".local/share/openedchat"
        for engine in iso.ENGINES:
            self.call("install", engine, "--workspace-root", str(self.work))
        self.runner = self.base / "integration-isolator.py"
        (self.base/"host-profile.py").write_text("import sys; print('"+os.uname().machine+"') if sys.argv[1]=='field' else None\n")
        self.target = self.base / "cli-hub/openrefine"
        self.target.mkdir(parents=True)
        (self.target / ".opened-ready").write_text(iso.CLI_REVISION)
        (self.target / "bin").mkdir()
        self.exe = self.target / "bin/cli-anything-openrefine"
        self.exe.write_text("""#!/bin/sh
set -eux
case "${1:-}" in
sleep) echo started; sleep 2; exit;;
inspect)
  test "${OPENED_TEST_SECRET:-}" = ""
  test "$HOME" = /sandbox-home
  test ! -e "$2"
  test ! -e "$3"
  test ! -e /var/run/docker.sock
  test ! -e /run/user/1000/bus
  test "$(readlink /proc/self/ns/pid)" != "$4"
  if touch "$5/unauthorized" 2>/dev/null; then exit 99; fi
  printf 'project-ok' > result.txt
  if [ -e "$HOME/state" ]; then cat "$HOME/state"; fi
  printf '%s' "$6" > "$HOME/state"
  echo safe
  ;;
esac
""")
        self.exe.chmod(0o700)

    def call(self,*args,ok=True):
        script = getattr(self,"runner",MODULE)
        result = subprocess.run([sys.executable,"-I",str(script),*args],env=self.env,
                                cwd=self.project,text=True,capture_output=True,timeout=20)
        if ok:
            self.assertEqual(result.returncode,0,result.stderr)
        else:
            self.assertNotEqual(result.returncode,0,result.stdout)
        return result.stdout

    def state(self,engine,enabled):
        out = self.call("status",engine,"cli-hub:openrefine")
        self.assertIn("OPENED_INTEGRATION_INSTALLED=1",out)
        self.assertIn("OPENED_INTEGRATION_ENABLED="+str(int(enabled)),out)

    def test_lifecycle_all_engines_and_restart(self):
        data = self.exe.read_bytes()
        for engine in iso.ENGINES:
            self.state(engine,True)
            self.call("disable",engine,"cli-hub:openrefine")
            self.state(engine,False)
            self.call("run",engine,"cli-hub:openrefine","--","inspect",ok=False)
            self.assertEqual(self.exe.read_bytes(),data)
            self.call("install",engine,"--workspace-root",str(self.work))
            self.state(engine,False)
            self.call("enable",engine,"cli-hub:openrefine")
            self.state(engine,True)
        self.call("disable","codex","cli-hub:openrefine")
        self.state("claude",True)
        self.call("disable","codex","isolator",ok=False)
        self.call("disable","codex","cli-hub:../blah",ok=False)

    def test_legacy_parked_non_destructive(self):
        parked = self.exe.with_name(self.exe.name+".opened-disabled")
        self.exe.rename(parked)
        self.state("codex",False)
        self.call("enable","codex","cli-hub:openrefine")
        self.state("codex",True)
        self.state("claude",False)
        self.assertTrue(parked.exists())
        self.assertFalse(self.exe.exists())

    def test_bundled_references_cannot_be_disabled_and_migrate(self):
        for engine in iso.ENGINES:
            state = self.base/"integration-state"/engine
            bundled = ("agent-skills", "obsidian", "egm-review") if engine == "ensemble" else ("agent-skills", "obsidian")
            for name in bundled:
                marker = state/(name+".disabled")
                self.call("disable",engine,name,ok=False)
                self.assertFalse(marker.exists())
                marker.write_text(iso.DISABLED+"\n")
                self.assertIn("OPENED_INTEGRATION_ENABLED=1",self.call("status",engine,name))
                self.call("disable",engine,name,ok=False)
                self.call("run",engine,name,"--",ok=False)
            # Optional xtool must keep both its switch and its old disabled state.
            self.call("disable",engine,"xtool")
            self.call("install",engine,"--workspace-root",str(self.work))
            for name in bundled:
                self.assertFalse((state/(name+".disabled")).exists())
                self.assertIn("OPENED_INTEGRATION_ENABLED=1",self.call("status",engine,name))
            self.assertIn("OPENED_ISOLATION=managed-reference",self.call("status",engine,"xtool"))
            self.assertIn("OPENED_INTEGRATION_ENABLED=0",self.call("status",engine,"xtool"))
            self.call("enable",engine,"xtool")
            self.assertIn("OPENED_INTEGRATION_ENABLED=1",self.call("status",engine,"xtool"))
            if engine != "ensemble":
                self.call("status",engine,"egm-review",ok=False)
                self.call("disable",engine,"egm-review",ok=False)

    def test_bundled_migration_does_not_touch_untrusted_marker(self):
        path = self.home/"protected"
        path.write_text(iso.DISABLED+"\n")
        marker = self.base/"integration-state/codex/agent-skills.disabled"
        marker.symlink_to(path)
        self.call("install","codex","--workspace-root",str(self.work))
        self.assertTrue(marker.is_symlink())
        self.assertEqual(path.read_text(),iso.DISABLED+"\n")
        self.assertIn("OPENED_INTEGRATION_ENABLED=1",self.call("status","codex","agent-skills"))

    def test_untrusted_paths_and_marker(self):
        original = self.exe.read_bytes()
        self.exe.unlink()
        self.exe.symlink_to("/usr/bin/true")
        self.call("status","codex","cli-hub:openrefine",ok=False)
        self.exe.unlink()
        self.exe.write_bytes(original); self.exe.chmod(0o700)
        outside=self.home/"target"
        outside.write_text("protected")
        marker=self.base/"integration-state/codex/cli-hub:openrefine.disabled"
        marker.symlink_to(outside)
        self.call("disable","codex","cli-hub:openrefine",ok=False)
        self.assertEqual(outside.read_text(),"protected")
        self.call("enable","codex","cli-hub:openrefine",ok=False)
        marker.unlink()
        self.call("run","codex","cli-hub:openrefine","--workspace",str(self.work),"--",ok=False)
        self.call("run","codex","cli-hub:openrefine","--workspace",str(self.home),"--",ok=False)
        self.call("install","codex","--workspace-root",str(self.home))
        self.assertIn("OPENED_ISOLATION=unavailable",self.call("status","codex","cli-hub:openrefine"))
        self.call("run","codex","cli-hub:openrefine","--",ok=False)
        self.call("install","codex","--workspace-root",str(self.work))
        self.call("stage","codex","cli-hub:openrefine","--stage",str(self.project),"--","python3","-c","print(1)",ok=False)

    def test_distinct_readonly_npm_configuration(self):
        # Test the exact generated bwrap protocol even on CI systems that
        # disable unprivileged user namespaces.
        captured=[]
        def run(command, **kw):
            captured.extend(kw["pass_fds"])
            settings={}
            files={}
            for i,arg in enumerate(command):
                if arg=="--setenv":
                    settings[command[i+1]]=command[i+2]
                elif arg=="--ro-bind-data":
                    fd=int(command[i+1])
                    self.assertIn(fd,kw["pass_fds"])
                    files[command[i+2]]=os.read(fd,1024)
            u=settings["NPM_CONFIG_USERCONFIG"]
            g=settings["NPM_CONFIG_GLOBALCONFIG"]
            self.assertNotEqual(u,g)
            self.assertEqual(files[u],b"")
            self.assertEqual(files[g],b"")
            self.assertEqual(kw["env"],{})
            self.assertTrue(kw["close_fds"])
            self.assertNotIn(str(self.home/"key-secret"),command)
            return subprocess.CompletedProcess(command,0)
        with patch.dict(os.environ,self.env,clear=True),patch.object(iso,"probe",return_value=True),patch.object(iso,"sandbox_base",return_value=["bwrap","--clearenv"]),patch.object(iso.subprocess,"run",side_effect=run):
            broker=iso.Broker("codex")
            self.assertEqual(broker.execute(iso.service_spec("cli-hub:openrefine"),[str(self.exe)],self.target,None,None,managed=[]),0)
        self.assertEqual(len(captured),5)
        for fd in captured:
            with self.assertRaises(OSError):
                os.fstat(fd)

    def test_cli_credentials_owner_workflow_scope_and_private_files(self):
        secret="fixture-secret-do-not-print"
        slug="cli-hub:exa"
        for engine in iso.ENGINES:
            status=self.call("credential-status",engine,slug)
            self.assertIn("OPENED_CLI_CREDENTIAL_CONFIGURED=0",status)
            stage=self.call("credential-prepare",engine,slug).splitlines()[0].split("=",1)[1]
            path=Path(stage)
            self.assertEqual(path.parent,self.home/".opened-chat"/"cli-credentials"/engine/"exa")
            self.assertEqual(path.stat().st_mode&0o777,0o600)
            self.assertEqual(path.parent.stat().st_mode&0o777,0o700)
            path.write_text(secret)
            self.assertNotIn(secret,self.call("credential-commit",engine,slug,"--staging",stage))
            self.assertFalse(path.exists())
            self.assertIn("OPENED_CLI_CREDENTIAL_CONFIGURED=1",self.call("credential-status",engine,slug))
            self.assertIn("OPENED_CLI_CREDENTIAL_CONFIGURED=0",self.call("credential-status",engine,"cli-hub:novita"))
        self.call("credential-status","codex","cli-hub:blender",ok=False)
        stage=self.call("credential-prepare","codex",slug).splitlines()[0].split("=",1)[1]
        self.call("credential-commit","claude",slug,"--staging",stage,ok=False)
        self.assertTrue(Path(stage).exists())
        abandoned=self.call("credential-prepare","codex",slug).splitlines()[0].split("=",1)[1]
        Path(abandoned).write_text(secret)
        os.utime(abandoned,(time.time()-601,time.time()-601))
        self.call("credential-status","codex",slug)
        self.assertFalse(Path(abandoned).exists())
        Path(stage).write_text(secret)
        Path(stage).chmod(0o644)
        self.call("credential-commit","codex",slug,"--staging",stage,ok=False)
        self.assertFalse(Path(stage).exists())
        self.assertIn("OPENED_CLI_CREDENTIAL_CONFIGURED=1",self.call("credential-status","codex",slug))
        target=self.home/".opened-chat"/"cli-credentials"/"codex"/"exa"/"key"
        self.assertEqual(target.read_text(),secret)
        target.unlink()
        target.symlink_to(self.home/"key-secret")
        self.call("credential-status","codex",slug,ok=False)
        self.call("credential-delete","codex",slug,ok=False)
        self.assertEqual((self.home/"key-secret").read_text(),"host home secret")
        target.unlink()
        saved=subprocess.run([sys.executable,"-I",str(self.runner),"credential-save","codex",slug],env=self.env,
                             cwd=self.project,text=True,input=secret,capture_output=True,timeout=20)
        self.assertEqual(saved.returncode,0,saved.stderr)
        self.assertNotIn(secret,saved.stdout+saved.stderr)
        self.assertIn("OPENED_CLI_CREDENTIAL_CONFIGURED=0",self.call("credential-delete","codex",slug))
        self.assertIn("OPENED_CLI_CREDENTIAL_CONFIGURED=1",self.call("credential-status","claude",slug))

    def test_cli_credential_memfd_and_split_output_redaction(self):
        key=b"fixture-secret-123"
        spec=iso.service_spec("cli-hub:exa")
        out=io.BytesIO()
        class FakeOutput:
            def __init__(self):self.data=iter([b"first fixture-",b"secret-123 last ",b"fixture-secret-123",b"!"])
            def read1(self,size):return next(self.data,b"")
        class Child:
            def __init__(self,cmd,**kwargs):
                self.stdout=FakeOutput()
                self_cmd=" ".join(cmd)
                self.assert_not_used=True
                assert key.decode() not in self_cmd
                assert kwargs["env"]=={}
                fd=int(cmd[cmd.index("--args")+1])
                assert fd in kwargs["pass_fds"]
                assert os.read(fd,4096)==b"--setenv\0EXA_API_KEY\0"+key+b"\0"
            def __enter__(self):return self
            def __exit__(self,*a):return False
            def wait(self):return 0
        with patch.dict(os.environ,self.env,clear=True),patch.object(iso,"probe",return_value=True),patch.object(iso,"sandbox_base",return_value=["bwrap","--clearenv"]),patch.object(iso.subprocess,"Popen",Child),patch.object(iso.sys,"stdout",type("Stdout",(),{"buffer":out})()):
            broker=iso.Broker("codex")
            iso.write_atomic(broker.credential_root(spec)/"key",key)
            self.assertEqual(broker.execute(spec,[str(self.exe)],self.target,None,None,managed=[]),0)
        self.assertEqual(out.getvalue(),b"first [REDACTED] last [REDACTED]!")

    def test_actual_cli_credential_injection(self):
        if not iso.probe(True):
            self.skipTest("Host blocks required namespace profile")
        root=self.base/"cli-hub/exa"
        (root/"bin").mkdir(parents=True)
        (root/".opened-ready").write_text(iso.CLI_REVISION)
        entry=root/"bin"/"cli-anything-exa"
        entry.write_text("""#!/bin/sh
        printf 'key=%s\\n' "${EXA_API_KEY-unset}"
        """)
        entry.chmod(0o700)
        key="actual-fixture-secret"
        saved=subprocess.run([sys.executable,"-I",str(self.runner),"credential-save","codex","cli-hub:exa"],env=self.env,
                             cwd=self.project,text=True,input=key,capture_output=True,timeout=20)
        self.assertEqual(saved.returncode,0,saved.stderr)
        self.assertEqual(self.call("run","codex","cli-hub:exa","--"),"key=[REDACTED]\n")
        self.assertEqual(self.call("run","claude","cli-hub:exa","--"),"key=unset\n")
        self.assertEqual(self.call("stage","codex","cli-hub:exa","--stage",str(root),"--",str(entry)),"key=unset\n")

    def test_actual_network_shared_boundary(self):
        if not iso.probe(True):
            self.skipTest("Host blocks required namespace profile")
        args=["run","codex","cli-hub:openrefine","--","inspect",
              str(self.home/"key-secret"),str(self.other/"secret"),os.readlink("/proc/self/ns/pid"),
              str(self.target),"engine-owned"]
        self.assertEqual(self.call(*args),"safe\n")
        self.assertEqual((self.project/"result.txt").read_text(),"project-ok")
        self.assertFalse((self.target/"unauthorized").exists())
        self.assertEqual(self.call(*args),"engine-ownedsafe\n")
        args[1]="claude"
        self.assertEqual(self.call(*args),"safe\n")
        # Stage install executes inside same filesystem/PID protection.
        out=self.call("stage","codex","cli-hub:openrefine","--stage",str(self.target),"--","python3","-c",
                      "import os; from pathlib import Path; assert not Path("+repr(str(self.home/"key-secret"))+").exists(); assert 'OPENED_TEST_SECRET' not in os.environ; u=Path(os.environ['NPM_CONFIG_USERCONFIG']); g=Path(os.environ['NPM_CONFIG_GLOBALCONFIG']); assert u!=g and u.read_bytes()==g.read_bytes()==b''; assert not os.access(u,os.W_OK) and not os.access(g,os.W_OK); print('isolated install')")
        self.assertEqual(out,"isolated install\n")

    def test_actual_offline_or_fail_closed(self):
        spec=iso.service_spec("cli-hub:blender")
        target=self.base/"cli-hub/blender"
        (target/"bin").mkdir(parents=True)
        (target/".opened-ready").write_text(iso.CLI_REVISION)
        entry=target/"bin/cli-anything-blender"
        entry.write_text("#!/bin/sh\necho invoked\n")
        entry.chmod(0o700)
        available=iso.probe(False)
        status=self.call("probe","codex",spec.id)
        self.assertIn("ready" if available else "unavailable",status)
        result=self.call("run","codex",spec.id,"--",ok=available)
        self.assertEqual(result,"invoked\n" if available else "")

    def test_registered_custom_external_root_and_unregistered(self):
        with tempfile.TemporaryDirectory(prefix="opened-external-workspace-") as external:
            project=Path(external)/"project";project.mkdir()
            self.call("install","codex","--workspace-root",external)
            if iso.probe(True):
                self.call("run","codex","cli-hub:openrefine","--workspace",str(project),"--")
            self.call("install","codex","--workspace-root",str(self.work))
        (self.base/"integration-state/claude/workspace-root").unlink()
        self.call("status","claude","cli-hub:openrefine",ok=False)
        self.call("enable","claude","cli-hub:openrefine",ok=False)

    def test_telegram_real_namespace_fixture(self):
        if not iso.probe(True):
            self.skipTest("Host blocks required namespace profile")
        account=self.base/"accounts/codex/telegram"
        account.mkdir(parents=True,mode=0o700)
        binary=account/"tg"
        binary.write_text("""#!/bin/sh
set -eu
[ "$1" = --config ] && [ "$2" = "$PWD/gotd.cli.yaml" ]
[ "$3" = --account ] && [ "$4" = default ] && [ "$5" = whoami ]
test ! -e "$PWD/.login-old/key.pem"
test ! -e "$PWD/../../claude/telegram/other-secret"
test ! -e "$PWD/../../../../../../key-secret"
test "${OPENED_TEST_SECRET:-}" = ""
if touch "$PWD/tg" 2>/dev/null; then exit 99; fi
printf 'fixture session' > gotd.session.default.user.fixture.json
""")
        binary.chmod(0o700)
        (account/"gotd.cli.yaml").write_text("fixture")
        (account/".login-old").mkdir(mode=0o700)
        (account/".login-old/key.pem").write_text("fixture-old-auth")
        other=account.parent.parent/"claude/telegram"
        other.mkdir(parents=True)
        (other/"other-secret").write_text("different account")
        digest=hashlib.sha256(binary.read_bytes()).hexdigest()
        spec=iso.service_spec("telegram")
        # Only the checksum value is mocked for a harmless fixture binary;
        # actual filesystem/PID/shared-net namespace and state gates execute.
        with patch.dict(os.environ,self.env,clear=True),patch.dict(iso.TELEGRAM_HASHES,{os.uname().machine:digest}),contextlib.redirect_stdout(io.StringIO()):
            broker=iso.Broker("codex")
            self.assertEqual(broker.run(spec,None,["whoami"]),0)
            self.assertTrue((account/"gotd.session.default.user.fixture.json").exists())
            self.assertEqual((account/".login-old/key.pem").read_text(),"fixture-old-auth")
            with self.assertRaises(iso.Blocked):
                broker.run(spec,None,["--config=/tmp/other","whoami"])
            with iso.file_lock(account/".login.lock",True):
                with self.assertRaises(iso.Blocked):
                    broker.run(spec,None,["whoami"])
            broker.state_status(spec,"disable")
            with self.assertRaises(iso.Blocked):
                broker.run(spec,None,["whoami"])
            self.assertTrue((account/"gotd.session.default.user.fixture.json").exists())
            broker.state_status(spec,"enable")
            self.assertEqual(broker.run(spec,None,["whoami"]),0)

    def test_inflight_disable_refused(self):
        if not iso.probe(True):
            self.skipTest("Host blocks required namespace profile")
        p=subprocess.Popen([sys.executable,"-I",str(self.runner),"run","codex","cli-hub:openrefine","--","sleep"],
                           env=self.env,cwd=self.project,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
        try:
            self.assertEqual(p.stdout.readline(),"started\n")
            self.call("disable","codex","cli-hub:openrefine",ok=False)
            self.assertEqual(p.wait(timeout=5),0)
        finally:
            if p.poll() is None:
                p.kill(); p.wait()
            p.stdout.close(); p.stderr.close()
        self.call("disable","codex","cli-hub:openrefine")
        self.state("codex",False)

if __name__=="__main__":
    unittest.main()
