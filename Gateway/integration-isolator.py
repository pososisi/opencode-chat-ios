#!/usr/bin/env python3
"""Opened Chat integration lifecycle broker (Linux, non-root).

Uses distro Bubblewrap rather than custom namespaces or Docker daemon access:
https://github.com/containers/bubblewrap/blob/main/README.md
A tool is run only through an appropriate live-tested namespace profile. The
network-shared profile intentionally permits network access (including loopback);
it is not equivalent to the offline profile. A shell running as the same owner
can deliberately bypass this broker; native in-engine plugins are a separate
lifecycle problem. No third-party executable runs to discover installed state.
"""
from __future__ import annotations

import argparse
import contextlib
import dataclasses
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import time
import shutil
import stat
import subprocess
import sys
import tempfile

ENGINES = frozenset(("opencode", "opencode-free", "codex", "claude", "hermes", "ensemble"))
REFS = frozenset(("agent-skills", "obsidian", "xtool", "egm-review"))

def bundled_references(engine: str) -> frozenset[str]:
    # Reference catalogs ship with every engine. EGM is bundled only in Ensemble;
    # Codex/Claude official EGM uses a separate, optional native plugin API.
    return frozenset(("agent-skills", "obsidian", "egm-review") if engine == "ensemble" else ("agent-skills", "obsidian"))
TELEGRAM_HASHES = {
    "x86_64": "2896bb1146396e680c0268700dc122b1860316958a0bd64aaf8e100b36e379c9",
    "aarch64": "84528147849cc03269608903fffd076d027035707f965f4bb54dcafedc67098c",
    "arm64": "84528147849cc03269608903fffd076d027035707f965f4bb54dcafedc67098c",
}
CLI_REVISION = "34f519533bc175d2fe287ab8316b0dd99bb9cc43"
OFFLINE_CLI = frozenset(("audacity", "blender", "gimp", "inkscape", "kdenlive",
    "krita", "calibre", "libreoffice", "lldb", "mermaid", "obs-studio", "shotcut",
    "openscreen", "qgis", "musescore", "freecad", "videocaptioner", "cloudcompare",
    "godot", "cloudanalyzer", "3mf", "live2d", "drawio"))
NETWORK_CLI = frozenset(("reverse-api-engineer", "openrefine", "wiremock", "anygen",
    "browser", "comfyui", "ollama", "novita", "pm2", "chromadb", "exa",
    "dify-workflow", "n8n", "obsidian", "joplin", "minimax", "siyuan", "tigris"))
CLI_CREDENTIALS = {"cli-hub:exa": "EXA_API_KEY", "cli-hub:anygen": "ANYGEN_API_KEY",
                   "cli-hub:novita": "NOVITA_API_KEY", "cli-hub:minimax": "MINIMAX_API_KEY"}
BROWSER_PACKAGES = {
    "playwright-cli": ("@playwright/cli", "0.1.27", "playwright-cli.js"),
    "chrome-devtools": ("chrome-devtools-mcp", "1.17.0", "out/Default/gen/src/bin/chrome-devtools.js"),
}
BROWSER_PROOFS = {
    "playwright-cli": "@playwright/cli@0.1.27 sha512-DME+yOl1kdojXje+0sOSUUNaH+/tcRD2mfOCpvS1S0vgRf+UMuq4u8phMCUUNLcfEk/S1e+Ho47S8y4OUgFm5Q==",
    "chrome-devtools": "chrome-devtools-mcp@1.17.0 sha512-ak40ip3Q5hp9U45Dta4nKM1rmG1PhKO66JoQvR1jCdfqK8m/HWPxEhXC9LZT4VVenAUkNjkfnYCjrisX53rHPg==",
}
DISABLED, ENABLED = "openedchat-disabled-v1", "openedchat-enabled-v2"
SYSTEM_DIRS = ("/usr", "/bin", "/sbin", "/lib", "/lib64", "/lib32")
SYSTEM_PATH = "/usr/local/bin:/usr/bin:/bin"

class Blocked(Exception):
    pass

@dataclasses.dataclass(frozen=True)
class Service:
    id: str
    relative_root: str | None
    entry: str | None
    proof: str | None
    network: bool = False

def service_spec(service: str) -> Service:
    if service in REFS:
        return Service(service, None, None, None)
    if service == "telegram":
        return Service(service,"accounts/{engine}/telegram","tg",None,True)
    if service == "graphify":
        return Service(service, "graphify", "current/bin/graphify", None)
    if service in BROWSER_PROOFS:
        return Service(service, "browser-development/" + service,
                       "node_modules/.bin/" + service, BROWSER_PROOFS[service], True)
    if service.startswith("cli-hub:"):
        slug = service.removeprefix("cli-hub:")
        if slug in OFFLINE_CLI | NETWORK_CLI:
            entry = slug if slug == "reverse-api-engineer" else "cli-anything-" + slug
            return Service(service, "cli-hub/" + slug, "bin/" + entry,
                           CLI_REVISION, slug in NETWORK_CLI)
    raise Blocked("Unknown integration")

def exists(path: Path) -> bool:
    return os.path.lexists(path)

def owned_dir(path: Path, create: bool = False) -> Path:
    if not path.is_absolute() or path != Path(os.path.normpath(path)):
        raise Blocked("Invalid directory")
    if not exists(path) and create:
        path.mkdir(mode=0o700)
    st = path.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or path.resolve() != path:
        raise Blocked("Untrusted directory")
    return path

def safe_child(base: Path, relative: str, create: bool = False) -> Path:
    path = base
    for part in relative.split("/"):
        if part in ("", ".", ".."):
            raise Blocked("Invalid managed path")
        path = owned_dir(path / part, create)
    return path

def regular(path: Path, size: int = 4096) -> int:
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    try:
        st = os.fstat(fd)
        if (not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or
                st.st_nlink != 1 or st.st_size > size):
            raise Blocked("Invalid managed file")
        return fd
    except BaseException:
        os.close(fd)
        raise

def read_text(path: Path, size: int = 4096) -> str:
    with os.fdopen(regular(path, size), "r", encoding="utf-8") as stream:
        return stream.read(size + 1).strip()

def write_atomic(path: Path, content: bytes, mode: int = 0o600):
    if exists(path):
        os.close(regular(path, max(262144, len(content))))
    fd, temporary = tempfile.mkstemp(prefix=".isolator.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            os.fchmod(stream.fileno(), mode)
            stream.write(content)
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)

@contextlib.contextmanager
def file_lock(path: Path, exclusive: bool):
    fd = os.open(path, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW | os.O_CLOEXEC |
                 os.O_NONBLOCK, 0o600)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or st.st_nlink != 1:
            raise Blocked("Invalid integration lock")
        try:
            fcntl.flock(fd, (fcntl.LOCK_EX if exclusive else fcntl.LOCK_SH) | fcntl.LOCK_NB)
        except BlockingIOError:
            raise Blocked("Integration operation in progress; retry when finished") from None
        yield
    finally:
        os.close(fd)

def canonical_absolute(value: str) -> Path:
    if not value.startswith("/") or "\x00" in value or "\n" in value or "\r" in value:
        raise Blocked("Invalid absolute path")
    path = Path(value)
    if str(path) != value or ".." in path.parts or path.resolve(strict=True) != path:
        raise Blocked("Path must be canonical")
    return path

class Broker:
    def __init__(self, engine: str):
        if engine not in ENGINES or sys.platform != "linux" or os.getuid() == 0:
            raise Blocked("Unsupported engine/platform/owner")
        self.engine = engine
        self.home = canonical_absolute(os.environ["HOME"])
        owned_dir(self.home)
        self.base = safe_child(self.home, ".local/share/openedchat", True)
        self.state = safe_child(self.base, "integration-state/" + engine, True)
        self.lock_root = safe_child(self.base, "isolation-locks", True)
        self.data_root = safe_child(self.base, "isolation-data/" + engine, True)

    def validated_workspace_root(self, raw: str) -> Path:
        root = canonical_absolute(raw)
        owned_dir(root)
        # A custom root outside HOME can be valid, but never system directories,
        # hidden credential folders, or a parent of HOME/the managed runtime.
        protected = tuple(Path(p) for p in (*SYSTEM_DIRS,"/proc","/sys","/run","/dev","/etc","/root","/opt"))
        if (root == Path("/") or root == self.home or root in self.home.parents or
                any(part.startswith(".") for part in root.parts[1:]) or
                any(root == p or p in root.parents for p in protected)):
            raise Blocked("Invalid workspace root")
        return root

    def registration(self):
        try:
            return self.validated_workspace_root(read_text(self.state/"workspace-root"))
        except (Blocked,OSError):
            return None

    def install(self, workspace_root: str):
        # The mandatory manager is installed even if the existing engine uses
        # an unsupported custom workspace. Never break ordinary engine startup.
        try:
            workspace = str(self.validated_workspace_root(workspace_root))
        except (Blocked,OSError):
            workspace = "blocked"
        with file_lock(self.lock_root / "install.lock", True):
            data = Path(__file__).read_bytes()
            write_atomic(self.base / "integration-isolator.py", data, 0o700)
            write_atomic(self.state / "workspace-root", (str(workspace) + "\n").encode())
            # Retire only verified old disable markers for built-in references.
            # Unexpected files/locks are left untouched and no longer affect activation.
            for name in bundled_references(self.engine):
                spec = service_spec(name)
                try:
                    with self.state_lock(spec, True):
                        if self.is_marked(spec, False):
                            self.marker(spec, False).unlink()
                except (Blocked, OSError, UnicodeError):
                    pass
        print("OPENED_ISOLATOR_INSTALLED=1")

    def workspace(self, value: str | None) -> Path:
        root=self.registration()
        if root is None:
            raise Blocked("Invalid workspace registration")
        folder = canonical_absolute(value or str(Path.cwd()))
        owned_dir(folder)
        # Selected project is exactly a direct child, not the entire workspace.
        if folder.parent != root or folder.name.startswith("."):
            raise Blocked("Choose an exact project directory")
        return folder

    def marker(self, spec: Service, enabled: bool) -> Path:
        return self.state / (spec.id + (".enabled" if enabled else ".disabled"))

    def is_marked(self, spec: Service, enabled: bool) -> bool:
        path = self.marker(spec, enabled)
        if not exists(path):
            return False
        if read_text(path) != (ENABLED if enabled else DISABLED):
            raise Blocked("Invalid activation state")
        return True

    def enabled(self, spec: Service, parked: bool) -> bool:
        if spec.id in bundled_references(self.engine):
            return True
        off = self.is_marked(spec, False)
        on = self.is_marked(spec, True)
        return not off and (on or not parked)

    def root_for(self, spec: Service) -> Path:
        if not spec.relative_root:
            raise Blocked("Reference integration has no executable")
        return safe_child(self.base, spec.relative_root.format(engine=self.engine))

    def host_tool(self,*args):
        helper=self.base/"host-profile.py"
        result=subprocess.run(["/usr/bin/python3","-I",str(helper),*args], stdin=subprocess.DEVNULL,
                              capture_output=True,text=True,timeout=60)
        if result.returncode:
            raise Blocked(result.stderr.strip() or "Host profile unavailable; update the engine")
        return result.stdout.strip()

    def verify_telegram_binary(self,path: Path):
        expected=TELEGRAM_HASHES.get(self.host_tool("field","arch"))
        if expected is None:
            raise Blocked("Unsupported Telegram architecture")
        fd=regular(path,128*1024*1024)
        with os.fdopen(fd,"rb") as stream:
            st=os.fstat(stream.fileno())
            digest=hashlib.sha256()
            for block in iter(lambda:stream.read(1024*1024),b""):
                digest.update(block)
            if digest.hexdigest()!=expected or st.st_mode & 0o077 or not os.access(path,os.X_OK):
                raise Blocked("Telegram binary verification failed")

    def installed(self, spec: Service) -> tuple[Path | None, bool]:
        if spec.id in REFS:
            return None, False
        assert spec.relative_root and spec.entry
        try:
            root = self.root_for(spec)
        except FileNotFoundError:
            return None, False
        if spec.id=="telegram":
            if root.stat().st_mode & 0o077:
                raise Blocked("Telegram account directory must be private")
            binary=root/"tg"
            if not exists(binary):
                return None,False
            self.verify_telegram_binary(binary)
            return binary,False
        if spec.id == "graphify":
            link = root / "current"
            if not exists(link):
                return None, False
            if not link.is_symlink() or link.lstat().st_uid != os.getuid():
                raise Blocked("Invalid Graphify runtime")
            runtime = link.resolve(strict=True)
            if runtime.parent != root or not re.fullmatch(r"runtime\.[A-Za-z0-9]{8}", runtime.name):
                raise Blocked("Invalid Graphify runtime")
            owned_dir(runtime)
            os.close(regular(runtime / "pyvenv.cfg"))
        else:
            if not exists(root / ".opened-ready"):
                return None, False
            if read_text(root / ".opened-ready") != spec.proof:
                raise Blocked("Package requires verified setup")
        entry = root / spec.entry
        parent = entry.parent.resolve(strict=True)
        if not parent.is_relative_to(root):
            raise Blocked("Invalid launcher parent")
        owned_dir(parent)
        normal = parent / entry.name
        parked = parent / (entry.name + ".opened-disabled")
        present = [p for p in (normal, parked) if exists(p)]
        if not present:
            return None, False
        if len(present) != 1:
            raise Blocked("Conflicting launchers")
        launcher = present[0]
        target = launcher.resolve(strict=True)
        target_stat = target.stat()
        if (not target.is_relative_to(root) or not stat.S_ISREG(target_stat.st_mode) or
                not os.access(target, os.X_OK) or target_stat.st_uid != os.getuid() or
                target_stat.st_nlink != 1 or launcher.lstat().st_uid != os.getuid()):
            raise Blocked("Untrusted launcher")
        if spec.id in BROWSER_PACKAGES:
            name, version, endpoint = BROWSER_PACKAGES[spec.id]
            package = safe_child(root, "node_modules/" + name)
            try:
                metadata = json.loads(read_text(package / "package.json", 65536))
            except (ValueError, TypeError):
                raise Blocked("Malformed browser package metadata") from None
            entrypoint = metadata.get("bin",{}) if isinstance(metadata,dict) else None
            if (not isinstance(entrypoint,dict) or metadata.get("name") != name or
                    metadata.get("version") != version or
                    str(entrypoint.get(spec.id,"")).removeprefix("./") != endpoint or
                    target != package / endpoint):
                raise Blocked("Browser package verification failed")
        return launcher, launcher == parked

    def service_lock(self, spec: Service, exclusive: bool):
        return file_lock(self.lock_root / (spec.id + ".package.lock"), exclusive)

    def state_lock(self, spec: Service, exclusive: bool):
        return file_lock(self.lock_root / (self.engine + "." + spec.id + ".state.lock"), exclusive)

    def state_status(self, spec: Service, action: str):
        bundled = spec.id in bundled_references(self.engine)
        if bundled and action == "disable":
            raise Blocked("Bundled integration cannot be disabled")
        with self.service_lock(spec, False), self.state_lock(spec, action != "status"):
            launcher, parked = self.installed(spec)
            installed = launcher is not None or spec.id in REFS
            if not installed and action != "status":
                raise Blocked("Integration is not installed")
            if not bundled:
                self.is_marked(spec, False)
                self.is_marked(spec, True)
            if not exists(self.state/"workspace-root"):
                raise Blocked("Install the engine isolator first")
            state = isolation_status(spec)
            if spec.id not in REFS and spec.id!="telegram" and self.registration() is None:
                state="unavailable"
            if action == "enable" and state == "unavailable":
                raise Blocked("Required Linux isolation profile unavailable")
            if not bundled and action in ("enable", "disable"):
                # Keep all package files unchanged, including a legacy parked launcher.
                # A per-engine override enables that launcher only through this broker.
                enabled = action == "enable"
                write_atomic(self.marker(spec, enabled), ((ENABLED if enabled else DISABLED)+"\n").encode())
                opposite = self.marker(spec, not enabled)
                if self.is_marked(spec, not enabled):
                    opposite.unlink()
            enabled = self.enabled(spec, parked)
            print("OPENED_INTEGRATION_INSTALLED=" + ("1" if installed else "0"))
            if installed:
                print("OPENED_INTEGRATION_ENABLED=" + ("1" if enabled else "0"))
            print("OPENED_ISOLATION=" + state)

    def managed_node_roots(self):
        # Only dedicated app-managed runtime directories, not the engine's
        # home/config/credentials, are made readable inside the namespace.
        candidates = [self.home / ".opened-chat/node-v24.24.0"]
        candidates += sorted((self.home / ".opened-chat").glob("node-v24.24.0-recovery.*"))
        engine_folder = {"codex":"personal", "claude":"personal-claude",
                         "hermes":"personal-hermes", "ensemble":"personal-ensemble"}.get(self.engine)
        if engine_folder:
            candidates.append(self.home / ".opened-chat" / engine_folder / "runtime")
        result = []
        for root in candidates:
            if not exists(root):
                continue
            if "recovery." in root.name and not re.fullmatch(r"node-v24\.24\.0-recovery\.[A-Za-z0-9]{8}",root.name):
                continue
            try:
                owned_dir(root)
                target = root / "bin/node"
                if (target.resolve(strict=True) != target or target.stat().st_uid != os.getuid()
                        or not target.is_file() or not os.access(target, os.X_OK)):
                    continue
                result.append(root)
            except (OSError, Blocked):
                continue
        return result

    def credential_root(self, spec: Service) -> Path:
        if spec.id not in CLI_CREDENTIALS:
            raise Blocked("No managed API credential for this tool")
        if not exists(self.state/"workspace-root"):
            raise Blocked("Update the engine isolator first")
        path = self.home
        for name in (".opened-chat", "cli-credentials", self.engine, spec.id.split(":", 1)[1]):
            path = owned_dir(path / name, True)
            if name != ".opened-chat" and path.lstat().st_mode & 0o077:
                raise Blocked("Untrusted credential directory")
        return path

    @staticmethod
    def credential_value(data: bytes) -> bytes:
        if not 4 <= len(data) <= 4096 or not re.fullmatch(rb"[!-~]+", data):
            raise Blocked("Invalid API credential")
        return data

    @staticmethod
    def private_credential_read(path: Path) -> bytes:
        with os.fdopen(regular(path,4096),"rb") as stream:
            if os.fstat(stream.fileno()).st_mode & 0o077:
                raise Blocked("Untrusted credential file mode")
            return Broker.credential_value(stream.read(4097))

    def credential_data(self, spec: Service) -> bytes | None:
        if spec.id not in CLI_CREDENTIALS:
            return None
        target=self.credential_root(spec)/"key"
        return self.private_credential_read(target) if exists(target) else None

    def credential_command(self, spec: Service, action: str, staging: str | None):
        root=self.credential_root(spec)
        target=root/"key"
        with self.state_lock(spec,action!="credential-status"):
            if staging is not None:
                # Never interpret an arbitrary path (including a sibling engine).
                stage=Path(staging)
                if str(stage)!=staging or stage.parent!=root or not re.fullmatch(r"pending-[0-9a-f]{32}",stage.name):
                    raise Blocked("Invalid credential staging selection")
            # Sweep abandoned stages on the next credential operation, even
            # status after re-opening settings. Do not remove the selected stage
            # here: commit checks it separately and reports expiry.
            for item in root.iterdir():
                if (staging is not None and item==stage) or not re.fullmatch(r"pending-[0-9a-f]{32}",item.name):
                    continue
                try:
                    fd=regular(item,4096)
                    with os.fdopen(fd,"rb") as stream:
                        if time.time()-os.fstat(stream.fileno()).st_mtime>600:
                            item.unlink()
                except (OSError,Blocked):
                    pass
            if action=="credential-prepare":
                if sum(1 for p in root.iterdir() if p.name.startswith("pending-"))>=8:
                    raise Blocked("Too many incomplete credential requests")
                stage=root/("pending-"+secrets.token_hex(16))
                fd=os.open(stage,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
                os.close(fd)
                print("OPENED_CLI_CREDENTIAL_STAGING="+str(stage))
            elif action=="credential-commit":
                try:
                    if time.time()-stage.lstat().st_mtime>600:
                        raise Blocked("Credential request expired")
                    data=self.private_credential_read(stage)
                    write_atomic(target,data)
                finally:
                    # A validated stage is disposable even if invalid. Never follow links.
                    if exists(stage):
                        stage.unlink()
            elif action=="credential-save":
                # Owner-only paired gateway feeds a bounded stdin body; no key in argv.
                write_atomic(target,self.credential_value(sys.stdin.buffer.read(4097)))
            elif action=="credential-cancel":
                if exists(stage):
                    stage.unlink()
            elif action=="credential-delete":
                if exists(target):
                    os.close(regular(target,4096))
                    target.unlink()
            print("OPENED_CLI_CREDENTIAL_VARIABLE="+CLI_CREDENTIALS[spec.id])
            print("OPENED_CLI_CREDENTIAL_CONFIGURED="+("1" if self.credential_data(spec) is not None else "0"))

    def run(self, spec: Service, workspace: str | None, args: list[str]):
        with self.service_lock(spec, False), self.state_lock(spec, False):
            launcher, parked = self.installed(spec)
            if launcher is None:
                raise Blocked("Executable integration is not installed")
            if not self.enabled(spec, parked):
                raise Blocked("Integration disabled by owner")
            root = self.root_for(spec)
            data = safe_child(self.data_root, spec.id, True)
            if spec.id=="telegram":
                if not exists(self.state/"workspace-root"):
                    raise Blocked("Install the engine isolator first")
                # Agent invocations never accept alternate account/config or
                # owner login commands. Login is a separate owner-only admin path.
                if any(x in {"login","logout","init","config","auth","session","sessions"} or
                       re.match(r"^--?(?:config|account)(?:=|$)",x) or
                       re.match(r"^-[ac]",x) for x in args):
                    raise Blocked("Telegram account administration requires the owner workflow")
                project=self.workspace(workspace) if workspace is not None else None
                with file_lock(root/".login.lock",True):
                    masks=self.telegram_account_paths(root)
                    return self.execute(spec,[str(launcher),"--config",str(root/"gotd.cli.yaml"),
                                              "--account","default",*args],root,project,data,
                                        account_masks=masks)
            project = self.workspace(workspace)
            if spec.id in BROWSER_PROOFS:
                kind="playwright" if spec.id=="playwright-cli" else "chrome"
                selection=[]
                if exists(root/".opened-node-path"):
                    fd=regular(root/".opened-node-path",4096)
                    with os.fdopen(fd,"r") as stream:
                        selection=["--selected",stream.read().strip()]
                node,npm,npx=self.host_tool("node",kind,self.engine,*selection).splitlines()
                managed=self.managed_node_roots()
                return self.execute(spec,[node,str(launcher.resolve(strict=True)),*args],root,project,data,
                                    managed=managed,preferred_node=Path(node))
            if spec.id=="cli-hub:reverse-api-engineer":
                selection=[]
                if exists(root/".opened-node-path"):
                    fd=regular(root/".opened-node-path",4096)
                    with os.fdopen(fd,"r") as stream:
                        selection=["--selected",stream.read().strip()]
                try:
                    node,npm,npx=self.host_tool("node","reverse",self.engine,*selection).splitlines()
                    return self.execute(spec,[str(launcher),*args],root,project,data,preferred_node=Path(node))
                except Blocked:
                    if selection:
                        raise
                    # The Python CLI itself can be present without agent/browser mode.
                    # Do not expose unverified managed Node runtimes.
                    return self.execute(spec,[str(launcher),*args],root,project,data,managed=[])
            return self.execute(spec, [str(launcher), *args], root, project, data)

    def telegram_account_paths(self, root: Path):
        # Block simultaneous phone-login worker; hide old login attempt/installer
        # dirs and reject symlinks/hardlinks that could expose other host files.
        masks=[]
        for item in root.iterdir():
            if item.name.startswith((".login-",".install.")):
                owned_dir(item)
                masks.append(item)
                continue
            if item.name==".login.lock":
                os.close(regular(item))
                continue
            if item.is_dir():
                owned_dir(item)
                for folder,dirs,files in os.walk(item,followlinks=False):
                    for name in dirs:
                        owned_dir(Path(folder)/name)
                    for name in files:
                        os.close(regular(Path(folder)/name,2**63-1))
            else:
                os.close(regular(item,2**63-1))
        return masks

    def stage(self, spec: Service, path: str, argv: list[str]):
        if not argv:
            raise Blocked("Missing stage command")
        if not exists(self.state/"workspace-root"):
            raise Blocked("Install the engine isolator first")
        with self.service_lock(spec, True), self.state_lock(spec, False):
            root = self.root_for(spec)
            launcher, parked = self.installed(spec)
            if not self.enabled(spec,parked):
                raise Blocked("Enable integration before reinstalling")
            stage = canonical_absolute(path)
            owned_dir(stage)
            if spec.id=="telegram":
                if stage.parent!=root or not re.fullmatch(r"\.install\.[A-Za-z0-9]{6}",stage.name):
                    raise Blocked("Invalid Telegram install stage")
                self.host_tool("verify")
                self.verify_telegram_binary(stage/"tg")
                if argv[0]!=str(stage/"tg") or argv[1:]!=["--help"]:
                    raise Blocked("Unsupported Telegram stage command")
                return self.execute(spec,argv,stage,None,None,install=True)
            if spec.id == "graphify":
                if stage.parent != root or not re.fullmatch(r"runtime\.[A-Za-z0-9]{8}", stage.name):
                    raise Blocked("Invalid Graphify stage")
            elif spec.id in BROWSER_PROOFS:
                if stage.parent != root or not re.fullmatch(r"\.download\.[A-Za-z0-9]{8}", stage.name):
                    raise Blocked("Invalid browser stage")
            elif stage != root:
                raise Blocked("Invalid CLI stage")
            managed = self.managed_node_roots()
            allowed = {"python", "python3", "node", "npm", Path(spec.entry or "").name}
            name = Path(argv[0]).name
            if name not in allowed and not re.fullmatch(r"python3\.\d+", name):
                raise Blocked("Unsupported installation command")
            if os.path.isabs(argv[0]):
                # A stage-local venv may use a symlink to the distro Python.
                executable = Path(argv[0])
                if Path(os.path.normpath(executable)) != executable:
                    raise Blocked("Invalid installation command")
            else:
                if argv[0] != name:
                    raise Blocked("Invalid installation command")
                resolved = shutil.which(name, path=SYSTEM_PATH+":"+":".join(str(p/"bin") for p in managed))
                if not resolved:
                    raise Blocked("Installation tool unavailable")
                executable = Path(resolved)
            canonical = executable.resolve(strict=True)
            if not (canonical.is_relative_to(stage) or any(canonical.is_relative_to(Path(p)) for p in SYSTEM_DIRS)
                    or any(canonical.is_relative_to(p) for p in managed)):
                raise Blocked("Installation tool outside approved toolchain")
            if not canonical.is_file() or not os.access(canonical,os.X_OK):
                raise Blocked("Invalid installation executable")
            preferred_node=None
            if argv[1:4]==["-I","-m","venv"]:
                kind="graphify" if spec.id=="graphify" else "reverse" if spec.id=="cli-hub:reverse-api-engineer" else "cli-hub"
                if str(canonical)!=self.host_tool("python",kind,"--verify"):
                    raise Blocked("Use the verified distro Python runtime")
            if spec.id in BROWSER_PROOFS:
                kind="playwright" if spec.id=="playwright-cli" else "chrome"
                node,npm,npx=self.host_tool("node",kind,self.engine,"--verify","--selected",str(canonical)).splitlines()
                if len(argv)<2 or argv[1]!=npm:
                    raise Blocked("Use the verified Node/npm pair")
                preferred_node=Path(node)
            # Downloads are explicit network-shared, with no project or user state.
            return self.execute(spec, [str(executable), *argv[1:]], stage, None, None, install=True,
                                managed=managed,preferred_node=preferred_node)

    def execute(self, spec, argv, package, project, data, install=False, managed=None, account_masks=None, preferred_node=None):
        network = install or spec.network
        if not probe(network):
            raise Blocked("Required Linux isolation profile unavailable")
        cmd = sandbox_base(network)
        managed = self.managed_node_roots() if managed is None else managed
        for runtime in managed:
            cmd += ["--ro-bind", str(runtime), str(runtime)]
        if data:
            cmd += ["--bind", str(data), "/sandbox-home"]
        else:
            cmd += ["--tmpfs", "/sandbox-home"]
        cmd += ["--setenv","HOME","/sandbox-home","--setenv","USER","agent","--setenv","LOGNAME","agent","--setenv","XDG_CONFIG_HOME","/sandbox-home/.config",
                "--setenv","XDG_DATA_HOME","/sandbox-home/.local/share","--setenv","XDG_CACHE_HOME","/sandbox-home/.cache",
                "--setenv","PATH",":".join([*([str(preferred_node.parent)] if preferred_node else []), *(str(p/"bin") for p in managed),
                                            str(package/"bin"), SYSTEM_PATH]),
                "--setenv","PIP_CONFIG_FILE","/dev/null","--setenv","PYTHONNOUSERSITE","1",
                "--setenv","NPM_CONFIG_USERCONFIG","/etc/openedchat-npm-user.npmrc",
                "--setenv","NPM_CONFIG_GLOBALCONFIG","/etc/openedchat-npm-global.npmrc",
                "--setenv","GIT_CONFIG_NOSYSTEM","1","--setenv","GIT_CONFIG_GLOBAL","/dev/null"]
        account_runtime=account_masks is not None
        cmd += ["--bind" if install or account_runtime else "--ro-bind",str(package),str(package)]
        if account_runtime:
            cmd += ["--ro-bind",str(package/"tg"),str(package/"tg")]
            for mask in account_masks:
                cmd += ["--tmpfs",str(mask)]
            cmd += ["--ro-bind","/dev/null",str(package/".login.lock")]
        if project:
            cmd += ["--bind",str(project),str(project),"--chdir",str(package if account_runtime else project)]
        else:
            cmd += ["--chdir",str(package)]
        # Supply only a synthetic identity; never expose host /etc/passwd,
        # /etc/group or login secrets. bwrap copies each memfd into its private
        # /etc, and consumes the descriptor before executing the integration.
        uid,gid=os.getuid(),os.getgid()
        private_files=(
            ("--file","/etc/passwd",f"agent:x:{uid}:{gid}:Opened Chat:/sandbox-home:/bin/sh\n"),
            ("--file","/etc/group",f"agent:x:{gid}:\n"),
            ("--file","/etc/nsswitch.conf","passwd: files\ngroup: files\nhosts: files dns\n"),
            # npm 11 rejects using the same file for user and global settings.
            # Mount distinct broker-generated empty read-only files; neither
            # the host's npm credentials nor a writable shared mount is used.
            ("--ro-bind-data","/etc/openedchat-npm-user.npmrc",""),
            ("--ro-bind-data","/etc/openedchat-npm-global.npmrc",""),
        )
        fds=[]
        try:
            for action,destination,contents in private_files:
                fd=os.memfd_create("openedchat-private-file",os.MFD_CLOEXEC)
                fds.append(fd)
                os.write(fd,contents.encode("ascii"))
                os.lseek(fd,0,os.SEEK_SET)
                cmd += [action,str(fd),destination]
            key = None if install else self.credential_data(spec)
            if key is not None:
                fd=os.memfd_create("openedchat-credential-arguments",os.MFD_CLOEXEC)
                fds.append(fd)
                os.write(fd,b"--setenv\0"+CLI_CREDENTIALS[spec.id].encode("ascii")+b"\0"+key+b"\0")
                os.lseek(fd,0,os.SEEK_SET)
                cmd += ["--args",str(fd)]
            cmd += ["--",*argv]
            if key is None:
                result = subprocess.run(cmd, env={}, close_fds=True, pass_fds=tuple(fds))
                code=result.returncode
            else:
                # A CLI may print its configured credential in human-readable
                # diagnostics. Filter both streams at the broker before the agent
                # receives bytes. This is not a defense against malicious same-UID
                # software or intentional transformed/exfiltrated copies.
                with subprocess.Popen(cmd,env={},close_fds=True,pass_fds=tuple(fds),
                                      stdout=subprocess.PIPE,stderr=subprocess.STDOUT) as child:
                    pending=b""
                    while chunk:=child.stdout.read1(8192):
                        pending+=chunk
                        # Preserve a potential partial key crossing chunk boundaries.
                        while key in pending:
                            before,pending=pending.split(key,1)
                            sys.stdout.buffer.write(before+b"[REDACTED]")
                        safe=max(0,len(pending)-len(key)+1)
                        if safe:
                            sys.stdout.buffer.write(pending[:safe])
                            pending=pending[safe:]
                        sys.stdout.buffer.flush()
                    sys.stdout.buffer.write(pending)
                    sys.stdout.buffer.flush()
                    code=child.wait()
            return code if code >= 0 else 128-code
        finally:
            for fd in fds:
                os.close(fd)

def bubblewrap() -> str:
    # Do not resolve arbitrary PATH or accept a plugin-supplied bwrap.
    for candidate in ("/usr/bin/bwrap","/bin/bwrap","/usr/local/bin/bwrap"):
        try:
            st = os.stat(candidate)
            if (stat.S_ISREG(st.st_mode) and not st.st_mode & (stat.S_ISUID|stat.S_ISGID|0o022)
                    and not os.access(candidate, os.W_OK) and os.access(candidate,os.X_OK)):
                return candidate
        except OSError:
            pass
    # Optional rootless distribution package extracted by the verified engine
    # installer. Trust boundary = installer/owner; package SHA is independently
    # verified against signed APT metadata before extraction by that installer.
    try:
        home = canonical_absolute(os.environ["HOME"])
        base = safe_child(home, ".local/share/openedchat/isolation-runtime")
        candidate = safe_child(base,"usr/bin")/"bwrap"
        if candidate.resolve(strict=True) != candidate:
            raise Blocked("Invalid managed bubblewrap")
        digest = read_text(base/".opened-bwrap-sha256",128)
        if not re.fullmatch(r"[0-9a-f]{64}",digest):
            raise Blocked("Invalid managed bubblewrap checksum")
        fd = regular(candidate, 4194304)
        with os.fdopen(fd,"rb") as stream:
            st=os.fstat(stream.fileno())
            if (st.st_mode & (stat.S_ISUID|stat.S_ISGID|0o022) or not os.access(candidate,os.X_OK)
                    or hashlib.sha256(stream.read()).hexdigest()!=digest):
                raise Blocked("Invalid managed bubblewrap")
        return str(candidate)
    except (OSError, KeyError):
        pass
    raise Blocked("Install current non-setuid distro bubblewrap")

def sandbox_base(network: bool) -> list[str]:
    cmd = [bubblewrap(), "--unshare-user", "--disable-userns", "--unshare-pid", "--unshare-ipc",
           "--unshare-uts", "--die-with-parent", "--new-session", "--clearenv", "--cap-drop", "ALL",
           "--proc", "/proc", "--dev", "/dev", "--tmpfs", "/tmp", "--dir", "/run", "--dir", "/etc",
           "--setenv", "PATH", SYSTEM_PATH, "--setenv", "LANG", "C.UTF-8"]
    if not network:
        cmd += ["--unshare-net"]
    for directory in SYSTEM_DIRS:
        if os.path.isdir(directory):
            cmd += ["--ro-bind", directory, directory]
    # Never mount /etc wholesale: e.g. shadow, SSH, tokens, provider configs.
    files = ["/etc/ld.so.cache","/etc/localtime","/etc/ssl/certs",
             "/etc/pki/tls/certs","/etc/fonts"]
    if network:
        files += ["/etc/resolv.conf","/etc/hosts"]
    for path in files:
        if os.path.exists(path):
            cmd += ["--ro-bind",path,path]
    return cmd

def probe(network: bool) -> bool:
    try:
        command = sandbox_base(network) + ["--", "/usr/bin/true"]
        return subprocess.run(command, env={}, stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,
                              stderr=subprocess.DEVNULL,close_fds=True,timeout=8).returncode == 0
    except (OSError, subprocess.SubprocessError, Blocked):
        return False

def isolation_status(spec: Service) -> str:
    if spec.id in REFS:
        return "managed-reference"
    if not probe(spec.network):
        return "unavailable"
    return "network-shared" if spec.network else "ready"

def main(argv: list[str]) -> int:
    # Explicit grammar: separator required for subprocess argv, options cannot
    # change the fixed sandbox profile or name arbitrary mount targets.
    command, sep, child = argv, False, []
    if "--" in argv:
        boundary = argv.index("--")
        command, sep, child = argv[:boundary], True, argv[boundary+1:]
    parser = argparse.ArgumentParser(allow_abbrev=False)
    parser.add_argument("action", choices=("install","status","enable","disable","probe","run","stage","credential-status","credential-prepare","credential-commit","credential-cancel","credential-save","credential-delete"))
    parser.add_argument("engine", choices=sorted(ENGINES))
    parser.add_argument("service", nargs="?")
    parser.add_argument("--workspace-root")
    parser.add_argument("--workspace")
    parser.add_argument("--stage")
    parser.add_argument("--staging")
    p = parser.parse_args(command)
    if p.action == "install":
        if p.service or not p.workspace_root or p.workspace or p.stage or p.staging or sep:
            raise Blocked("Invalid install arguments")
        Broker(p.engine).install(p.workspace_root)
        return 0
    spec = service_spec(p.service or "")
    if spec.id == "egm-review" and p.engine != "ensemble":
        raise Blocked("Native EGM is managed separately for this engine")
    if p.workspace_root:
        raise Blocked("Unexpected workspace root")
    if p.action == "probe":
        if p.workspace or p.stage or p.staging or sep:
            raise Blocked("Invalid probe arguments")
        print("OPENED_ISOLATION=" + isolation_status(spec))
        return 0
    broker = Broker(p.engine)
    if p.action.startswith("credential-"):
        if p.workspace or p.stage or sep or bool(p.staging)!=(p.action in ("credential-commit","credential-cancel")):
            raise Blocked("Invalid credential arguments")
        broker.credential_command(spec,p.action,p.staging)
        return 0
    if p.staging:
        raise Blocked("Unexpected credential staging path")
    if p.action == "run":
        if p.stage or not sep:
            raise Blocked("Invalid run arguments")
        return broker.run(spec,p.workspace,child)
    if p.action == "stage":
        if p.workspace or not p.stage or not sep:
            raise Blocked("Invalid stage arguments")
        return broker.stage(spec,p.stage,child)
    if p.workspace or p.stage or p.staging or sep:
        raise Blocked("Invalid status arguments")
    broker.state_status(spec,p.action)
    return 0

if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except (Blocked, OSError, UnicodeError, KeyError) as e:
        print("Opened Chat isolator: " + (str(e) if isinstance(e,Blocked) else "Invalid managed runtime or state"),
              file=sys.stderr)
        sys.exit(1)
