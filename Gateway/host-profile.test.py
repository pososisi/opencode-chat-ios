"""Offline native-profile and signed bootstrap tests; no production mutations."""
import importlib.util
import os
import shutil
import sys
import tempfile
from pathlib import Path
from unittest import TestCase, main, skipUnless
from unittest.mock import patch
import subprocess

loader=importlib.util.spec_from_file_location("profile",Path(__file__).with_name("host-profile.py"))
profile=importlib.util.module_from_spec(loader)
sys.modules[loader.name]=profile
loader.loader.exec_module(profile)

def make(distro="debian",version="12",suite="bookworm",arch="x86_64",pkgarch="amd64",manager="apt",libc=("glibc","2.36")):
    commands={profile.manager_command(manager),{"apt":"dpkg","dnf":"rpm","yum":"rpm","apk":"apk","pacman":"pacman-conf","zypper":"rpm"}[manager]}
    return profile.make_profile({"ID":distro,"VERSION_ID":version,"VERSION_CODENAME":suite},"Linux",arch,4,libc,
                                command=lambda n:Path("/usr/bin")/n if n in commands else None,
                                runner=lambda p,args:pkgarch)

class HostTests(TestCase):
    def test_exact_native_profiles(self):
        for (distro,version),suite in profile.APT_RELEASES.items():
            for arch,pkgarch in profile.NATIVE_ARCH.items():
                p=make(distro,version,suite,arch,pkgarch)
                self.assertTrue(p["apt_supported"])
                result=profile.signed_apt_source(p)
                self.assertEqual(result[:2],(pkgarch,suite))
                self.assertTrue(result[3].startswith("https://"))
                if arch=="aarch64" and distro=="ubuntu":
                    self.assertIn("ports.ubuntu.com",result[3])
                self.assertEqual(profile.compatible_gnu_node(p),profile.NODE_ARCH[arch])
                wrong=make(distro,version,suite,arch,"arm64" if pkgarch=="amd64" else "amd64")
                self.assertFalse(wrong["apt_supported"])
                with self.assertRaises(profile.HostError): profile.signed_apt_source(wrong)
    def test_unsupported_native_hints(self):
        for distro,manager,pkg in [("fedora","dnf","aarch64"),("rhel","yum","aarch64"),("alpine","apk","aarch64"),("arch","pacman","aarch64"),("opensuse","zypper","aarch64")]:
            p=make(distro,"1","unknown","aarch64",pkg,manager)
            self.assertFalse(p["apt_supported"])
            hint=profile.package_hint(p,["bubblewrap","tmux"])
            self.assertIn(manager,hint)
            self.assertNotIn("apt-get",hint)
        with self.assertRaises(profile.HostError):
            profile.package_hint(make(),["bad;sh"])
    def test_gnu_compatibility(self):
        for libc in [("glibc","2.27"),("musl","unknown"),("unknown","unknown")]:
            with self.assertRaises(profile.HostError):profile.compatible_gnu_node(make(libc=libc))
    def test_release_is_data(self):
        self.assertEqual(profile.parse_release('ID=debian\nVERSION_ID="12"\nVERSION_CODENAME=bookworm')["ID"],"debian")
        for text in ['ID="$(touch /tmp/pwn)"','ID=ubuntu\nID=debian','ID=one two','ID="unterminated']:
            with self.assertRaises(profile.HostError):profile.parse_release(text)
    def test_cache_fails_closed(self):
        saved=make()
        with patch.object(profile,"cached",return_value=saved),patch.object(profile,"detect",side_effect=AssertionError("unwanted detect")):
            with patch("builtins.print") as out:
                profile.main(["field","arch"])
                out.assert_called_once_with("x86_64")
        with patch.object(profile,"cached",return_value=saved),patch.object(profile,"detect",return_value=make(arch="aarch64",pkgarch="arm64")):
            with self.assertRaises(profile.HostError):profile.verified()
        with patch.object(profile,"cached",return_value=saved),patch.object(profile,"detect",return_value={**saved,"cores":8}):
            self.assertEqual(profile.verified()["cores"],8)
    def test_version_profiles(self):
        for kind,good,bad in [
            ("gateway",(22,0,0),(20,19,0)),
            ("context",(24,15,0),(24,14,0)),
            ("playwright",(20,0,0),(19,10,0)),
            ("chrome",(22,12,0),(22,11,0)),
            ("reverse",(20,19,0),(20,18,0)),
            ("omniroute",(22,22,2),(22,22,1)),
        ]:
            self.assertTrue(profile.node_version_ok(kind,good))
            self.assertFalse(profile.node_version_ok(kind,bad))
    def test_profile_file_is_private_and_reused(self):
        import json
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            with patch.dict(os.environ,{"HOME":str(root)}),patch.object(profile,"detect",return_value=make()):
                p=profile.refresh()
                base=root/".local/share/openedchat"
                self.assertEqual((base/"host-profile.json").stat().st_mode&0o777,0o600)
                self.assertEqual((base/"host-profile.py").stat().st_mode&0o777,0o700)
                self.assertEqual(profile.cached(),p)
                original=(base/"host-profile.json").read_bytes()
                with patch.object(profile,"detect",side_effect=AssertionError("cached status detected live host")):
                    self.assertEqual(profile.cached(),p)
                (base/"host-profile.json").chmod(0o644)
                with self.assertRaises(profile.HostError):profile.cached()
                (base/"host-profile.json").unlink()
                (base/"host-profile.json").symlink_to(base/"host-profile.py")
                with self.assertRaises(profile.HostError):profile.cached()
    def test_node_exact_pair(self):
        p=make()
        node=Path("/usr/bin/node"); npm=Path("/usr/share/nodejs/npm/bin/npm-cli.js");npx=npm.with_name("npx-cli.js")
        def trust(path,owner,executable=False,within=None):
            return {Path("/usr/bin/node"):node,Path("/usr/bin/npm"):npm,Path("/usr/bin/npx"):npx}[path]
        def run(path,args,home):
            return '["linux","x64","24.24.0"]' if args[0]=="-e" else "10.9.0"
        with patch.object(profile,"home_dir",return_value=Path("/home/agent")),patch.object(profile,"managed_node_roots",return_value=[]),patch.object(profile,"trusted_file",side_effect=trust),patch.object(profile,"run_probe",side_effect=run):
            self.assertEqual(profile.node_runtime("context","codex",p),(node,npm,npx))
            with self.assertRaises((profile.HostError,KeyError)):
                profile.node_runtime("context","codex",p,"/tmp/node")
    def test_node_probe_uses_distinct_private_configs_and_clean_cwd(self):
        # Execute a real process, not a mocked npm version: catch environment
        # collisions without requiring any downloaded Node runtime in CI.
        with tempfile.TemporaryDirectory() as tmp:
            home=Path(tmp)
            (home/".npmrc").write_text("unsafe project configuration")
            code = r"""
import json, os, stat
from pathlib import Path
u = Path(os.environ["NPM_CONFIG_USERCONFIG"])
g = Path(os.environ["NPM_CONFIG_GLOBALCONFIG"])
assert u != g and u.read_bytes() == g.read_bytes() == b""
assert u.parent == g.parent == Path.cwd()
assert u.stat().st_mode & 0o077 == g.stat().st_mode & 0o077 == 0
assert Path.cwd().stat().st_mode & 0o077 == 0
assert (Path.cwd()/"package.json").read_text() == "{}\n"
assert not (Path.cwd()/".npmrc").exists()
assert "NODE_OPTIONS" not in os.environ and "NPM_TOKEN" not in os.environ
assert os.environ["HOME"] != str(Path.cwd())
print(json.dumps([str(u),str(g),str(Path.cwd())]))
"""
            with patch.dict(os.environ,{"NODE_OPTIONS":"--require=/bad","NPM_TOKEN":"bad-token","NPM_CONFIG_REGISTRY":"https://bad.invalid/"}):
                import json
                paths=json.loads(profile.run_probe(Path(sys.executable), ["-I","-c",code], home))
            self.assertTrue(all(not Path(item).exists() for item in paths))
    @skipUnless(os.environ.get("OPENED_TEST_NODE_RUNTIME"), "set OPENED_TEST_NODE_RUNTIME to an existing Node >=24.15 tree for real npm regression")
    def test_real_managed_node_npm_npx_after_publish(self):
        # Reproduce the final probe on an owner-private installation using
        # an already-present runtime. No downloads, global installs or server
        # mutations. Exact expected Node/npm/npx locations are verified.
        runtime=Path(os.environ["OPENED_TEST_NODE_RUNTIME"]).resolve(strict=True)
        if os.getuid() == 0:
            self.skipTest("requires non-root Linux account")
        with tempfile.TemporaryDirectory() as tmp:
            home=Path(tmp)
            stage=home/".opened-chat/stage"
            target=stage.parent/"node-v24.24.0"
            bin_dir=stage/"bin"; bin_dir.mkdir(mode=0o700, parents=True)
            shutil.copy2(runtime/"bin/node", bin_dir/"node")
            npm_root=runtime/"lib/node_modules/npm"
            shutil.copytree(npm_root, stage/"lib/node_modules/npm", symlinks=True)
            for tool in ("npm","npx"):
                (bin_dir/tool).symlink_to("../lib/node_modules/npm/bin/"+tool+"-cli.js")
            # Install a staged tree using a private mode and atomic rename.
            for parent, dirs, names in os.walk(stage.parent):
                Path(parent).chmod(0o700)
                for name in names:
                    path=Path(parent)/name
                    if not path.is_symlink():
                        path.chmod(path.stat().st_mode & 0o700)
            version=subprocess.check_output([str(bin_dir/"node"),"--version"],text=True).strip()
            self.assertTrue(version.startswith("v24."), version)
            before=subprocess.check_output([str(bin_dir/"node"),str(bin_dir/"npm"),"--version"],text=True).strip()
            self.assertRegex(before,r"^11\.")
            stage.rename(target)
            arch=profile.normalized_arch(os.uname().machine)
            p=make(arch=arch,pkgarch=profile.NATIVE_ARCH[arch])
            with patch.dict(os.environ,{"HOME":str(home),"NODE_OPTIONS":"--require=/bad","NPM_TOKEN":"bad-token","NPM_CONFIG_REGISTRY":"https://bad.invalid/"}):
                for engine in ("opencode","opencode-free","codex","claude","hermes","ensemble"):
                    node,npm,npx=profile.node_runtime("context",engine,p,selected=str(target/"bin/node"))
                    self.assertEqual(node,target/"bin/node")
                    self.assertEqual(npm,target/"lib/node_modules/npm/bin/npm-cli.js")
                    self.assertEqual(npx,target/"lib/node_modules/npm/bin/npx-cli.js")
                    self.assertEqual(profile.run_probe(node,[str(npm),"--version"],home),before)
                    self.assertEqual(profile.run_probe(node,[str(npx),"--version"],home),before)
    def test_signed_private_extract(self):
        for wrong in [False,True]:
            with tempfile.TemporaryDirectory() as tmp:
                root=Path(tmp);dest=root/"extract";dest.mkdir(mode=0o700);calls=[]
                def run(cmd,**kw):
                    calls.append(cmd)
                    if cmd[-1]=="update":
                        config=Path(kw["env"]["APT_CONFIG"])
                        text=config.read_text()
                        self.assertIn('Acquire::AllowInsecureRepositories "false"',text)
                        self.assertIn('APT::Get::AllowUnauthenticated "false"',text)
                        self.assertIn('APT::Architecture "arm64"',text)
                        source=(config.parent/"sources.list").read_text()
                        self.assertIn("signed-by=/usr/share/keyrings/ubuntu-archive-keyring.gpg",source)
                        self.assertIn("ports.ubuntu.com",source)
                    if "download" in cmd:
                        self.assertEqual(cmd[-1],"bubblewrap:arm64")
                        (kw["cwd"]/"package.deb").touch()
                    if "-x" in cmd:
                        (dest/"extracted").touch()
                    return subprocess.CompletedProcess(cmd,0)
                with patch.object(profile,"verified",return_value=make("ubuntu","24.04","noble","aarch64","arm64")),patch.object(profile,"home_dir",return_value=root),patch.object(profile,"system_command",side_effect=lambda x:Path("/usr/bin")/x),patch.object(profile,"trusted_file",return_value=Path(__file__)),patch.object(profile.subprocess,"run",side_effect=run),patch.object(profile,"run_probe",side_effect=lambda p,args:("foreign" if wrong else "bubblewrap") if args[-1]=="Package" else "arm64"):
                    if wrong:
                        with self.assertRaises(profile.HostError): profile.extract_deb("bubblewrap",str(dest))
                        self.assertFalse((dest/"extracted").exists())
                    else:
                        profile.extract_deb("bubblewrap",str(dest))
                        self.assertTrue((dest/"extracted").exists())

if __name__=="__main__": main()
