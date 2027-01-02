#!/usr/bin/env python3
"""Owner-local Linux host identity and verified integration toolchain selection.

Engine setup explicitly refreshes the cached, owner-only profile. Normal UI
checks consume that profile (and check software availability independently);
only explicit installation checks the live identity again. Do not treat the
cache, PATH, shell environment, or OS-release shell code as download authority.
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import shlex
import stat
import subprocess
import sys
import tempfile

SCHEMA = 1
APT_RELEASES = {
    ("debian", "12"): "bookworm",
    ("debian", "13"): "trixie",
    ("ubuntu", "22.04"): "jammy",
    ("ubuntu", "24.04"): "noble",
    ("ubuntu", "26.04"): "resolute",
}
NATIVE_ARCH = {"x86_64": "amd64", "aarch64": "arm64"}
RPM_ARCH = {"x86_64": "x86_64", "aarch64": "aarch64"}
NODE_ARCH = {"x86_64": "x64", "aarch64": "arm64"}
NODE_ENGINE_DIR = {
    "codex": "personal", "claude": "personal-claude", "hermes": "personal-hermes", "ensemble": "personal-ensemble",
}
NODE_PROFILES = ("gateway", "context", "playwright", "chrome", "reverse", "omniroute", "any")
PYTHON_PROFILES = ("graphify", "cli-hub", "reverse")
FIELDS = ("schema", "os", "distro", "version", "codename", "arch", "package_manager", "package_arch", "cores",
          "libc", "libc_version", "apt_supported")
IDENTITY = ("os", "distro", "version", "codename", "arch", "package_manager", "package_arch", "libc", "libc_version")
PM_NAMES = {"apt", "dnf", "yum", "apk", "pacman", "zypper", "unknown"}
BASE_PATH = "/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
SYSTEM_PREFIXES = (Path("/usr"), Path("/bin"), Path("/sbin"), Path("/lib"), Path("/lib64"), Path("/lib32"))

class HostError(Exception):
    pass

def process_env(home: Path | None = None, npm_config_dir: Path | None = None) -> dict:
    # No executable PATH overrides, PYTHONPATH, NODE_OPTIONS, npm config/token,
    # LD_PRELOAD or agent/project environment in trusted toolchain probes.
    env = {"PATH": BASE_PATH, "LANG": "C", "LC_ALL": "C",
           "PYTHONNOUSERSITE": "1", "NPM_CONFIG_UPDATE_NOTIFIER": "false"}
    if home is not None:
        env["HOME"] = str(home)
    if npm_config_dir is not None:
        # npm 11 rejects loading the same path as both user and global
        # configuration, even if it is /dev/null. Use separate private,
        # empty config files; never inherit the account's npmrc or tokens.
        env["NPM_CONFIG_USERCONFIG"] = str(npm_config_dir / "user.npmrc")
        env["NPM_CONFIG_GLOBALCONFIG"] = str(npm_config_dir / "global.npmrc")
    return env

def check_parents(path: Path, owner: int, stop: Path | None = None) -> None:
    cursor = path.parent
    while stop is None or cursor != stop.parent:
        st = cursor.stat()
        if not stat.S_ISDIR(st.st_mode) or st.st_uid not in (0, owner) or st.st_mode & 0o022:
            raise HostError("Untrusted runtime directory")
        if cursor == cursor.parent:
            break
        cursor = cursor.parent

def trusted_file(path: Path, owner: int, executable: bool = False, within: Path | None = None) -> Path:
    resolved = path.resolve(strict=True)
    if within is not None and not resolved.is_relative_to(within):
        raise HostError("Runtime outside allowed directory")
    st = resolved.stat()
    if (not stat.S_ISREG(st.st_mode) or st.st_uid != owner or st.st_mode & (0o022 | stat.S_ISUID | stat.S_ISGID)
            or (executable and not os.access(resolved, os.X_OK))):
        raise HostError("Untrusted runtime file")
    if owner == 0:
        if not any(resolved.is_relative_to(p) for p in SYSTEM_PREFIXES) and resolved not in (Path("/etc/os-release"),):
            raise HostError("Non-system executable")
        check_parents(resolved, owner)
        check_parents(path, owner)
    else:
        # The dedicated user-controlled managed runtime may live under a
        # shared mount (/workspace, /tmp); trust only inside validated root.
        if within is None:
            raise HostError("Managed runtime root required")
        check_parents(resolved, owner, within)
        check_parents(path, owner, within)
    return resolved

def system_command(name: str, executable: bool = True) -> Path | None:
    for parent in ("/usr/bin", "/bin", "/usr/sbin", "/sbin", "/usr/local/bin"):
        path = Path(parent) / name
        try:
            return trusted_file(path, 0, executable)
        except (HostError, OSError):
            continue
    return None

def read_release(path: Path = Path("/etc/os-release")) -> dict:
    try:
        resolved = trusted_file(path, 0)
        if resolved not in (Path("/etc/os-release"), Path("/usr/lib/os-release"), Path("/usr/etc/os-release")):
            raise HostError("Untrusted OS release file")
        with resolved.open("rb") as source:
            raw = source.read(65537)
        if len(raw) > 65536:
            raise HostError("OS release too large")
        return parse_release(raw.decode("utf-8", "strict"))
    except FileNotFoundError:
        return {}

def parse_release(text: str) -> dict:
    # os-release is data, not a shell script; don't source or expand it.
    needed = {"ID", "ID_LIKE", "VERSION_ID", "VERSION_CODENAME", "UBUNTU_CODENAME"}
    result = {}
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        key, sep, raw = line.partition("=")
        if sep != "=" or key not in needed:
            continue
        if key in result:
            raise HostError("Duplicate OS release field")
        try:
            words = shlex.split(raw, comments=False, posix=True)
        except ValueError as exc:
            raise HostError("Invalid OS release field") from exc
        value = words[0] if len(words) == 1 else "" if not words else None
        if value is None or not re.fullmatch(r"[A-Za-z0-9 _.-]{0,128}", value):
            raise HostError("Invalid OS release field")
        result[key] = value
    return result

def normalized_arch(machine: str) -> str:
    value = {"amd64": "x86_64", "arm64": "aarch64"}.get(machine.lower(), machine.lower())
    return value if re.fullmatch(r"[a-z0-9_-]{1,40}", value) else "unknown"

def manager_names(distro: str, like: tuple[str, ...]) -> tuple[str, ...]:
    if distro in ("debian", "ubuntu") or any(x in like for x in ("debian", "ubuntu")):
        return ("apt",)
    if distro == "alpine":
        return ("apk",)
    if distro in ("arch", "manjaro") or "arch" in like:
        return ("pacman",)
    if distro.startswith(("opensuse", "suse", "sles")) or "suse" in like:
        return ("zypper",)
    if distro in ("fedora", "rhel", "centos", "rocky", "almalinux", "ol", "amzn") or any(x in like for x in ("fedora", "rhel", "centos")):
        return ("dnf", "yum")
    return ()

def manager_command(name: str) -> str:
    return {"apt": "apt-get", "dnf": "dnf", "yum": "yum", "apk": "apk", "pacman": "pacman", "zypper": "zypper"}[name]

def get_native_arch(manager: str, command, runner) -> str:
    if manager == "apt":
        program, args = "dpkg", ["--print-architecture"]
    elif manager in ("dnf", "yum", "zypper"):
        program, args = "rpm", ["--eval", "%{_arch}"]
    elif manager == "apk":
        program, args = "apk", ["--print-arch"]
    elif manager == "pacman":
        # pacman-conf reports the native configured package architecture.
        program, args = "pacman-conf", ["Architecture"]
    else:
        return "unknown"
    path = command(program)
    if path is None:
        return "unknown"
    try:
        value = runner(path, args).strip()
        if re.fullmatch(r"[A-Za-z0-9_-]{1,40}", value):
            return value.lower()
    except (OSError, subprocess.SubprocessError):
        pass
    return "unknown"

def run_probe(path: Path, args: list[str], home: Path | None = None) -> str:
    def run(env, cwd=None):
        return subprocess.run([str(path), *args], env=env, cwd=cwd,
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                              timeout=8, check=True, text=True)
    if home is None:
        result = run(process_env())
    else:
        # Node/npm/npx probes execute outside the project (no project .npmrc).
        # Give npm distinct config paths in a fresh private directory, with a
        # local package marker so npm cannot walk up to a parent project.
        with tempfile.TemporaryDirectory(prefix=".opened-node-probe.") as tmp:
            isolated = Path(tmp)
            for name in ("user.npmrc", "global.npmrc"):
                (isolated / name).touch(mode=0o600, exist_ok=False)
            with (isolated / "package.json").open("x") as package:
                package.write("{}\n")
            result = run(process_env(home, isolated), cwd=isolated)
    if len(result.stdout) > 4096:
        raise HostError("Unexpected toolchain probe output")
    return result.stdout.strip()

def live_libc(distro: str) -> tuple[str, str]:
    try:
        glibc = os.confstr("CS_GNU_LIBC_VERSION") or ""
    except (ValueError, OSError):
        glibc = ""
    match = re.fullmatch(r"glibc ([0-9]+\.[0-9]+(?:\.[0-9]+)?)", glibc)
    if match:
        return "glibc", match.group(1)
    if distro == "alpine" or any(Path("/lib").glob("ld-musl-*.so.1")):
        return "musl", "unknown"
    return "unknown", "unknown"

def make_profile(release: dict, system: str, machine: str, cores: int, libc: tuple[str, str],
                 command=system_command, runner=run_probe) -> dict:
    distro = release.get("ID", "unknown").lower() or "unknown"
    version = release.get("VERSION_ID", "unknown") or "unknown"
    codename = release.get("VERSION_CODENAME", release.get("UBUNTU_CODENAME", "unknown")).lower() or "unknown"
    like = tuple(release.get("ID_LIKE", "").lower().split())
    arch = normalized_arch(machine)
    manager = next((name for name in manager_names(distro, like) if command(manager_command(name)) is not None), "unknown")
    package_arch = get_native_arch(manager, command, runner)
    apt_supported = (system == "Linux" and manager == "apt" and APT_RELEASES.get((distro, version)) == codename
                     and NATIVE_ARCH.get(arch) == package_arch)
    return validate({"schema": SCHEMA, "os": system, "distro": distro, "version": version,
                     "codename": codename, "arch": arch, "package_manager": manager,
                     "package_arch": package_arch, "cores": min(max(1, int(cores)), 65536),
                     "libc": libc[0], "libc_version": libc[1], "apt_supported": bool(apt_supported)})

def detect() -> dict:
    release = read_release()
    machine = os.uname()
    try:
        cores = len(os.sched_getaffinity(0))
    except (AttributeError, OSError):
        cores = os.cpu_count() or 1
    return make_profile(release, machine.sysname, machine.machine, cores, live_libc(release.get("ID", "")))

def validate(data: dict) -> dict:
    if type(data) is not dict or set(data) != set(FIELDS) or type(data["schema"]) is not int or data["schema"] != SCHEMA:
        raise HostError("Unsupported host profile schema")
    for field in ("os", "distro", "version", "codename", "arch", "package_arch", "libc_version"):
        if not isinstance(data[field], str) or not re.fullmatch(r"[A-Za-z0-9_.-]{1,48}", data[field]):
            raise HostError("Invalid host profile field")
    if data["package_manager"] not in PM_NAMES or data["libc"] not in ("glibc", "musl", "unknown"):
        raise HostError("Invalid host runtime")
    if data["libc_version"] != "unknown" and not re.fullmatch(r"[0-9]+\.[0-9]+(?:\.[0-9]+)?", data["libc_version"]):
        raise HostError("Invalid libc version")
    if type(data["cores"]) is not int or not 1 <= data["cores"] <= 65536 or type(data["apt_supported"]) is not bool:
        raise HostError("Invalid hardware profile")
    expected_apt = (data["os"] == "Linux" and data["package_manager"] == "apt"
                    and APT_RELEASES.get((data["distro"], data["version"])) == data["codename"]
                    and NATIVE_ARCH.get(data["arch"]) == data["package_arch"])
    if data["apt_supported"] != expected_apt:
        raise HostError("Invalid native package architecture")
    return data

def home_dir() -> Path:
    path = Path(os.environ["HOME"])
    if not path.is_absolute() or path.resolve() != path:
        raise HostError("Untrusted home directory")
    st = path.stat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o022:
        raise HostError("Untrusted home directory")
    return path

def private_child(home: Path, names: tuple[str, ...], create=False, private_last=True) -> Path:
    path = home
    for index, name in enumerate(names):
        path = path / name
        if create:
            path.mkdir(mode=0o700, exist_ok=True)
        st = path.lstat()
        if (not stat.S_ISDIR(st.st_mode) or st.st_uid != os.getuid() or st.st_mode & 0o022
                or path.resolve() != path):
            raise HostError("Unsafe host profile path")
        if private_last and index + 1 == len(names) and st.st_mode & 0o077:
            if create:
                path.chmod(0o700)
            else:
                raise HostError("Host profile directory must be private")
    return path

def state_dir(create=False) -> Path:
    return private_child(home_dir(), (".local", "share", "openedchat"), create, private_last=True)

def read_owned_file(path: Path, maximum=65536) -> bytes:
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK | os.O_CLOEXEC)
    with os.fdopen(fd, "rb") as file:
        st = os.fstat(file.fileno())
        if (not stat.S_ISREG(st.st_mode) or st.st_uid != os.getuid() or st.st_nlink != 1
                or st.st_mode & 0o077 or st.st_size > maximum):
            raise HostError("Invalid private host profile file")
        result = file.read(maximum + 1)
        if len(result) > maximum:
            raise HostError("Oversized host profile")
        return result

def atomic_file(path: Path, content: bytes, mode=0o600) -> None:
    if os.path.lexists(path):
        read_owned_file(path, max(262144, len(content)))
    fd, temporary = tempfile.mkstemp(prefix=".opened-host.", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as file:
            os.fchmod(file.fileno(), mode)
            file.write(content)
            file.flush()
            os.fsync(file.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)

def refresh() -> dict:
    if os.getuid() == 0:
        raise HostError("Use the dedicated non-root Linux account")
    current = detect()
    if current["os"] != "Linux":
        raise HostError("Opened Chat requires Linux")
    base = state_dir(create=True)
    script = Path(__file__).resolve(strict=True)
    # The engine's wrapper verifies this source artifact hash before execution.
    if script != base / "host-profile.py":
        atomic_file(base / "host-profile.py", script.read_bytes(), 0o700)
    atomic_file(base / "host-profile.json", (json.dumps(current, sort_keys=True) + "\n").encode())
    return current

def cached() -> dict:
    try:
        data = json.loads(read_owned_file(state_dir() / "host-profile.json", 16384))
        return validate(data)
    except (OSError, ValueError, KeyError, TypeError) as exc:
        raise HostError("Host profile missing or invalid; install/update this engine with the current Opened Chat installer.") from exc

def verified() -> dict:
    saved = cached()
    current = detect()
    if any(saved[key] != current[key] for key in IDENTITY):
        raise HostError("Host OS/architecture changed; restart/update the engine to refresh the host profile before installing integrations.")
    if current["os"] != "Linux":
        raise HostError("Opened Chat requires Linux")
    return current

def compatible_gnu_node(profile: dict) -> str:
    # Official GNU/Linux Node archives require x86-64/ARM64 and glibc >=2.28.
    # Do not download GNU artifacts onto Alpine/musl or unidentified libc.
    version = profile["libc_version"]
    supported = (profile["os"] == "Linux" and profile["arch"] in NODE_ARCH and profile["libc"] == "glibc"
                 and version != "unknown" and tuple(map(int, version.split(".")[:2])) >= (2, 28))
    if not supported:
        raise HostError("Official GNU Node.js archive requires glibc 2.28+ on x86_64/aarch64. " + package_hint(profile, ["nodejs", "npm"]))
    return NODE_ARCH[profile["arch"]]

def package_hint(profile: dict, packages: list[str]) -> str:
    if not packages or any(not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9+_.-]{0,79}", p) for p in packages):
        raise HostError("Invalid dependency names")
    manager = profile["package_manager"]
    command = {"apt": "apt-get install", "dnf": "dnf install", "yum": "yum install",
               "apk": "apk add", "pacman": "pacman -S --needed", "zypper": "zypper install"}.get(manager)
    # Package names differ. Only translate known generic prerequisites; the
    # remaining names are requirements to resolve manually, not commands.
    common = {"git":"git", "tmux":"tmux", "bubblewrap":"bubblewrap", "ffmpeg":"ffmpeg", "npm":"npm",
              "curl":"curl", "openssl":"openssl", "nodejs":"nodejs", "python3":"python3"}
    if manager == "apt":
        known = {**common, "python3-venv":"python3-venv", "python3-pip":"python3-pip"}
    elif manager in ("dnf", "yum"):
        known = {**common, "python3-venv":"python3-pip", "python3-pip":"python3-pip"}
    elif manager == "apk":
        known = {**common, "python3-venv":"py3-virtualenv", "python3-pip":"py3-pip"}
    elif manager == "pacman":
        known = {**common, "python3":"python", "python3-venv":"python-virtualenv", "python3-pip":"python-pip"}
    elif manager == "zypper":
        known = {**common, "python3-venv":"python3-pip", "python3-pip":"python3-pip"}
    else:
        known = {}
    if command and all(p in known for p in packages):
        args = list(dict.fromkeys(known[p] for p in packages))
        return f"Install compatible dependencies using your distribution's signed repositories (administrator example: {command} {' '.join(args)}). Verify versions and retry."
    return f"Install compatible {' / '.join(packages)} using the native package manager for {profile['distro']} {profile['version']}; verify package names/versions manually."

def signed_apt_source(profile: dict) -> tuple[str, str, str, str, str]:
    if not profile["apt_supported"]:
        raise HostError("No reviewed signed APT bootstrap for this host.")
    suite, arch = profile["codename"], profile["package_arch"]
    if profile["distro"] == "debian":
        return arch, suite, "/usr/share/keyrings/debian-archive-keyring.gpg", "https://deb.debian.org/debian", "https://deb.debian.org/debian-security"
    keyring = "/usr/share/keyrings/ubuntu-archive-keyring.gpg"
    if arch == "amd64":
        return arch, suite, keyring, "https://archive.ubuntu.com/ubuntu", "https://security.ubuntu.com/ubuntu"
    return arch, suite, keyring, "https://ports.ubuntu.com/ubuntu-ports", "https://ports.ubuntu.com/ubuntu-ports"

def extract_deb(package: str, destination: str) -> None:
    if package not in ("bubblewrap", "tmux"):
        raise HostError("Unsupported distro bootstrap package")
    profile = verified()
    try:
        arch, suite, keyring, mirror, security = signed_apt_source(profile)
    except HostError as exc:
        raise HostError(f"{exc} {package_hint(profile, [package])}") from exc
    tools = {name: system_command(name) for name in ("apt-get", "dpkg-deb")}
    if not all(tools.values()) or not trusted_file(Path(keyring), 0).stat().st_size:
        raise HostError("Trusted native package tools/keyring unavailable")
    target = Path(destination)
    home = home_dir()
    if (not target.is_absolute() or target.resolve() != target or not target.is_relative_to(home)
            or not target.is_dir() or target.stat().st_uid != os.getuid() or target.stat().st_mode & 0o077
            or any(target.iterdir()) or any(x in str(target) for x in ('"', "\\", "\n", "\r"))):
        raise HostError("Expected empty private extraction directory under dedicated home")
    with tempfile.TemporaryDirectory(prefix=".opened-native-apt.", dir=target.parent) as path:
        apt = Path(path)
        for child in ("parts","sourceparts","lists/partial","cache/archives/partial","packages"):
            (apt/child).mkdir(parents=True)
        (apt/"status").touch()
        (apt/"extended_states").touch()
        (apt/"sources.list").write_text("\n".join((
            f"deb [arch={arch} signed-by={keyring}] {mirror} {suite} main",
            f"deb [arch={arch} signed-by={keyring}] {mirror} {suite}-updates main",
            f"deb [arch={arch} signed-by={keyring}] {security} {suite}-security main",
        ))+"\n")
        (apt/"config").write_text(f'''
Dir::Etc::Parts "{apt}/parts";
Dir::Etc::Main "/dev/null";
Dir::Etc::SourceList "{apt}/sources.list";
Dir::Etc::SourceParts "{apt}/sourceparts";
Dir::State::Lists "{apt}/lists";
Dir::State::status "{apt}/status";
Dir::State::extended_states "{apt}/extended_states";
Dir::Cache "{apt}/cache";
APT::Architecture "{arch}";
APT::Architectures {{ "{arch}"; }};
Acquire::AllowInsecureRepositories "false";
Acquire::AllowDowngradeToInsecureRepositories "false";
Acquire::Check-Valid-Until "true";
Acquire::https::Verify-Peer "true";
APT::Get::AllowUnauthenticated "false";
APT::Update::Error-Mode "any";
Acquire::https::Timeout "12";
Acquire::Retries "0";
''')
        env = process_env(home)
        env["APT_CONFIG"] = str(apt/"config")
        subprocess.run([str(tools["apt-get"]), "update"], env=env, check=True, timeout=120)
        subprocess.run([str(tools["apt-get"]), "download", f"{package}:{arch}"],
                       env=env, cwd=apt/"packages", check=True, timeout=90)
        archives = list((apt/"packages").glob("*.deb"))
        if len(archives) != 1 or archives[0].is_symlink():
            raise HostError("Unexpected native archive")
        deb = archives[0]
        for field, expected in (("Package", package), ("Architecture", arch)):
            if run_probe(tools["dpkg-deb"], ["-f", str(deb), field]) != expected:
                raise HostError("Native archive package identity mismatch")
        subprocess.run([str(tools["dpkg-deb"]), "-x", str(deb), str(target)],
                       env=env, check=True, timeout=60)

def python_runtime(kind: str) -> Path:
    minimum = {"graphify": (3,11,5), "reverse": (3,11,0), "cli-hub": (3,10,0)}[kind]
    for raw in (Path("/usr/bin/python3"), *(Path(f"/usr/bin/python3.{n}") for n in (14,13,12,11,10))):
        try:
            path = trusted_file(raw, 0, True)
            if not re.fullmatch(r"/usr/bin/python3(?:\.\d+)?", str(path)):
                continue
            value = run_probe(path, ["-I", "-c", "import sys,venv,ensurepip; print('.'.join(map(str,sys.version_info[:3])))"])
            if re.fullmatch(r"\d+\.\d+\.\d+", value) and minimum <= tuple(map(int,value.split("."))) < (3,15,0):
                return path
        except (OSError, HostError, subprocess.SubprocessError):
            continue
    raise HostError(f"Compatible distro Python {minimum[0]}.{minimum[1]}.{minimum[2]}+ with venv/ensurepip unavailable. " + package_hint(cached(), ["python3", "python3-venv"]))

def managed_node_roots(home: Path, engine: str) -> list[Path]:
    state = home/".opened-chat"
    roots = []
    preferred = state/"node-v24.24.0-preferred"
    try:
        value = read_owned_file(preferred,128).decode().strip()
        if re.fullmatch(r"node-v24\.24\.0-recovery\.[A-Za-z0-9]{8}", value):
            roots.append(state/value)
    except (HostError, OSError, ValueError):
        pass
    roots += [state/"node-v24.24.0"]
    roots += sorted(p for p in state.glob("node-v24.24.0-recovery.*")
                    if re.fullmatch(r"node-v24\.24\.0-recovery\.[A-Za-z0-9]{8}", p.name))
    if engine in NODE_ENGINE_DIR:
        roots.append(state/NODE_ENGINE_DIR[engine]/"runtime")
    result = []
    for root in dict.fromkeys(roots):
        try:
            if root.resolve(strict=True) != root or not root.is_dir():
                continue
            if root.stat().st_uid != os.getuid() or root.stat().st_mode & 0o022:
                continue
            if state.resolve(strict=True) != state or state.stat().st_uid != os.getuid() or state.stat().st_mode & 0o022:
                continue
            for parent in root.parents:
                if parent == home:
                    break
                if parent.stat().st_uid != os.getuid() or parent.stat().st_mode & 0o022:
                    raise HostError("Untrusted managed runtime directory")
            result.append(root)
        except (OSError, HostError):
            continue
    return result

def node_version_ok(kind: str, version: tuple[int,int,int]) -> bool:
    major, minor, patch = version
    if kind == "gateway": return major >= 22
    if kind == "context": return major > 24 or major == 24 and minor >= 15
    if kind == "playwright": return major >= 20
    if kind == "chrome": return (major == 20 and minor >= 19) or (major == 22 and minor >= 12) or major >= 23
    if kind == "reverse": return major > 20 or major == 20 and minor >= 19
    if kind == "omniroute": return (major == 22 and (minor > 22 or minor == 22 and patch >= 2)) or 24 <= major < 27
    return major >= 18

def node_runtime(kind: str, engine: str, profile: dict, selected: str | None = None) -> tuple[Path,Path,Path]:
    home = home_dir()
    # Fixed root-owned system pairs, then approved dedicated managed roots.
    # npm and npx are resolved under the SAME prefix and run with that node.
    pairs = [(Path("/usr/bin/node"), Path("/usr/bin/npm"), Path("/usr/bin/npx"), 0, Path("/usr")),
             (Path("/usr/local/bin/node"), Path("/usr/local/bin/npm"), Path("/usr/local/bin/npx"), 0, Path("/usr/local"))]
    roots = managed_node_roots(home, engine)
    try:
        preference = read_owned_file(home/".opened-chat/node-v24.24.0-preferred",128).decode().strip()
    except (HostError, OSError, ValueError):
        preference = ""
    for root in roots:
        pair = (root/"bin/node",root/"bin/npm",root/"bin/npx",os.getuid(),root)
        if root.name == preference and root.parent == home/".opened-chat":
            pairs.insert(0,pair)
        else:
            pairs.append(pair)
    for node,npm,npx,owner,prefix in pairs:
        try:
            p = trusted_file(node, owner, True, prefix)
            if selected is not None and str(p) != selected:
                continue
            n = trusted_file(npm, owner, False, prefix)
            x = trusted_file(npx, owner, False, prefix)
            if n.name != "npm-cli.js" or x.name != "npx-cli.js" or n.parent != x.parent:
                continue
            # Verify a known npm package root/path, not a similarly named
            # unrelated script. Native distro npm may use /usr/share/nodejs/npm.
            if n.parent.name != "bin" or n.parent.parent.name != "npm":
                continue
            data = run_probe(p, ["-e", "console.log(JSON.stringify([process.platform,process.arch,process.versions.node]))"], home)
            platform, arch, value = json.loads(data)
            if platform != "linux" or arch != NODE_ARCH.get(profile["arch"]) or not re.fullmatch(r"\d+\.\d+\.\d+", value):
                continue
            if not node_version_ok(kind,tuple(map(int,value.split(".")))):
                continue
            for tool in (n,x):
                if not re.fullmatch(r"\d+\.\d+\.\d+(?:[-+][A-Za-z0-9.-]+)?", run_probe(p,[str(tool),"--version"],home)):
                    raise HostError("Invalid npm/npx pair")
            return p,n,x
        except (ValueError, TypeError, OSError, HostError, subprocess.SubprocessError):
            continue
    raise HostError("Compatible trusted Node.js/npm/npx pair unavailable. " + package_hint(profile, ["nodejs", "npm"]))

def main(argv=None) -> int:
    parser = argparse.ArgumentParser(allow_abbrev=False)
    cmds = parser.add_subparsers(dest="action", required=True)
    for name in ("refresh", "show", "verify", "gnu-node", "apt"):
        cmds.add_parser(name, allow_abbrev=False)
    for name in ("field", "verified-field"):
        cmds.add_parser(name, allow_abbrev=False).add_argument("key", choices=FIELDS)
    hint = cmds.add_parser("hint", allow_abbrev=False)
    hint.add_argument("packages", nargs="+")
    extract = cmds.add_parser("extract-deb", allow_abbrev=False)
    extract.add_argument("package", choices=("bubblewrap", "tmux"))
    extract.add_argument("destination")
    py = cmds.add_parser("python", allow_abbrev=False)
    py.add_argument("kind", choices=PYTHON_PROFILES)
    py.add_argument("--verify", action="store_true")
    node = cmds.add_parser("node", allow_abbrev=False)
    node.add_argument("kind", choices=NODE_PROFILES)
    node.add_argument("engine", choices=("opencode", "opencode-free", *NODE_ENGINE_DIR))
    node.add_argument("--verify", action="store_true")
    node.add_argument("--selected")
    p = parser.parse_args(argv)
    if p.action == "refresh":
        print(json.dumps(refresh(), sort_keys=True))
    elif p.action in ("show", "verify"):
        print(json.dumps(cached() if p.action == "show" else verified(), sort_keys=True))
    elif p.action in ("field", "verified-field"):
        value = (cached() if p.action == "field" else verified())[p.key]
        print(int(value) if type(value) is bool else value)
    elif p.action == "hint":
        print(package_hint(cached(), p.packages))
    elif p.action == "gnu-node":
        print(compatible_gnu_node(verified()))
    elif p.action == "apt":
        print(" ".join(signed_apt_source(verified())))
    elif p.action == "extract-deb":
        extract_deb(p.package, p.destination)
    elif p.action == "python":
        verified() if p.verify else cached()
        print(python_runtime(p.kind))
    elif p.action == "node":
        profile = verified() if p.verify else cached()
        print("\n".join(str(path) for path in node_runtime(p.kind, p.engine, profile, p.selected)))
    return 0

if __name__ == "__main__":
    try:
        sys.exit(main())
    except (HostError, OSError, ValueError, TypeError, KeyError, subprocess.SubprocessError) as exc:
        print("Opened Chat host profile: " + str(exc), file=sys.stderr)
        sys.exit(1)
