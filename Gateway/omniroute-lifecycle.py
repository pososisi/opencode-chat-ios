#!/usr/bin/env python3
"""Restart or stop the private OmniRoute instance previously provisioned by
Opened Chat FREE. No installation, password reset, provider calls or key output.
"""
import fcntl
import json
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import stat
import subprocess
import sys
import time

PORT = 20128
VERSION = "3.8.56"
UID = os.getuid()
ROOT = Path(os.environ["HOME"]).resolve() / ".opened-chat"
STATE = ROOT / "omniroute-data"
PREFIX = ROOT / "omniroute"
PROC = Path("/proc")


def private_dir(path):
    st = path.lstat()
    if not stat.S_ISDIR(st.st_mode) or st.st_uid != UID or st.st_mode & 0o077 or path.resolve() != path:
        raise RuntimeError("Unsafe OmniRoute directory")


def read_secret(name):
    path = STATE / name
    st = path.lstat()
    if not stat.S_ISREG(st.st_mode) or st.st_uid != UID or st.st_mode & 0o077 or st.st_size > 100:
        raise RuntimeError("Unsafe OmniRoute state")
    value = path.read_text().strip()
    if not re.fullmatch(r"[0-9a-f]{64}", value):
        raise RuntimeError("Invalid OmniRoute state")
    return value


def matching_pids(marker):
    expected = ("OPENED_OMNIROUTE_INSTANCE=" + marker).encode()
    for proc in PROC.iterdir():
        if not proc.name.isdecimal():
            continue
        try:
            if proc.stat().st_uid == UID and expected in (proc / "environ").read_bytes().split(b"\0"):
                yield int(proc.name)
        except (OSError, PermissionError):
            pass


def owns_listener(marker):
    suffix = ":%04X" % PORT
    with (PROC / "net/tcp").open() as source:
        rows = [line.split() for line in source.readlines()[1:]]
    rows = [row for row in rows if row[1].endswith(suffix) and row[3] == "0A"]
    if not rows or any(row[1] != "0100007F" + suffix for row in rows):
        return False
    sockets = {"socket:[" + row[9] + "]" for row in rows}
    for pid in matching_pids(marker):
        try:
            for fd in (PROC / str(pid) / "fd").iterdir():
                try:
                    sockets.discard(os.readlink(fd))
                except OSError:
                    pass
        except OSError:
            pass
    return not sockets


def port_open():
    try:
        with socket.create_connection(("127.0.0.1", PORT), timeout=0.4):
            return True
    except OSError:
        return False


def node_runtime():
    candidates = [shutil.which("node")]
    base = ROOT / "node-v24.24.0"
    candidates.append(base / "bin/node")
    candidates.extend(sorted(ROOT.glob("node-v24.24.0-recovery.*/bin/node")))
    for raw in candidates:
        if not raw:
            continue
        path = Path(raw)
        if not path.is_file() or not os.access(path, os.X_OK):
            continue
        if raw != candidates[0] and (path.is_symlink() or path.parent.is_symlink() or path.parent.parent.is_symlink()
                                     or path.stat().st_uid != UID):
            continue
        result = subprocess.run([str(path), "-e", 'const [a,b,c]=process.versions.node.split(".").map(Number);process.exit((a===22&&(b>22||(b===22&&c>=2)))||(a>=24&&a<27)?0:1)'],
                                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=8)
        if result.returncode == 0:
            return path.resolve()
    raise RuntimeError("Compatible Node.js not found. Connect OpenCode FREE to repair its runtime.")


def start(marker):
    if port_open():
        if not owns_listener(marker):
            raise RuntimeError("Port 20128 belongs to another service; no changes made")
        print("OmniRoute already running.")
        return
    private_dir(PREFIX)
    cli = PREFIX / "node_modules/.bin/omniroute"
    package = PREFIX / "node_modules/omniroute"
    if not cli.is_file() or os.path.commonpath([str(cli.resolve()), str(package.resolve())]) != str(package.resolve()) or json.loads((package / "package.json").read_text()).get("version") != VERSION:
        raise RuntimeError("OmniRoute needs repair in Opened Chat FREE.")
    node = node_runtime()
    env = {
        "HOME": str(ROOT.parent), "PATH": str(node.parent) + ":" + os.environ.get("PATH", ""),
        "LANG": os.environ.get("LANG", "C.UTF-8"), "NODE_ENV": "production", "DATA_DIR": str(STATE),
        "OMNIROUTE_SERVER_HOST": "127.0.0.1", "API_PORT": str(PORT), "DASHBOARD_PORT": str(PORT), "PORT": str(PORT),
        "REQUIRE_API_KEY": "true", "INITIAL_PASSWORD": read_secret("opened-admin"),
        "JWT_SECRET": read_secret("opened-jwt"), "API_KEY_SECRET": read_secret("opened-api-secret"),
        "OPENED_OMNIROUTE_INSTANCE": marker, "AUTH_COOKIE_SECURE": "false",
        "OMNIROUTE_AUTO_FREE_FALLBACK_TO_FULL_POOL": "false",
    }
    result = subprocess.run([str(cli), "serve", "--port", str(PORT), "--daemon", "--no-open", "--no-tray"],
                            cwd=STATE, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                            stderr=subprocess.DEVNULL, timeout=90)
    if result.returncode:
        raise RuntimeError("OmniRoute could not start")
    for _ in range(120):
        if port_open() and owns_listener(marker):
            print("OmniRoute running.")
            return
        time.sleep(0.5)
    raise RuntimeError("OmniRoute did not become ready")


def stop(marker):
    if not hasattr(os, "pidfd_open") or not hasattr(signal, "pidfd_send_signal"):
        raise RuntimeError("Safe process stop requires Linux pidfd support and Python 3.9+.")
    expected = ("OPENED_OMNIROUTE_INSTANCE=" + marker).encode()
    for _ in range(20):
        pids = list(matching_pids(marker))
        if not pids:
            print("Managed OmniRoute stopped.")
            return
        for pid in pids:
            try:
                fd = os.pidfd_open(pid)
            except ProcessLookupError:
                continue
            try:
                proc = PROC / str(pid)
                if proc.stat().st_uid == UID and expected in (proc / "environ").read_bytes().split(b"\0"):
                    signal.pidfd_send_signal(fd, signal.SIGTERM, None, 0)
            except (ProcessLookupError, FileNotFoundError):
                pass
            finally:
                os.close(fd)
        time.sleep(0.5)
    raise RuntimeError("Managed OmniRoute is still stopping; retry the stop command.")


def main():
    if UID == 0 or len(sys.argv) != 2 or sys.argv[1] not in {"start", "stop"}:
        raise RuntimeError("Use start or stop as the dedicated non-root server user")
    if not STATE.exists() and not STATE.is_symlink():
        print("OmniRoute is provisioned when OpenCode FREE first connects.")
        return
    private_dir(ROOT)
    private_dir(STATE)
    lock = ROOT / "omniroute-bootstrap.lock"
    fd = os.open(lock, os.O_RDWR | os.O_CREAT | os.O_NOFOLLOW, 0o600)
    try:
        st = os.fstat(fd)
        if not stat.S_ISREG(st.st_mode) or st.st_uid != UID or st.st_mode & 0o077:
            raise RuntimeError("Unsafe OmniRoute lock")
        for _ in range(40):
            try:
                fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError:
                time.sleep(0.5)
        else:
            raise RuntimeError("OmniRoute is busy. Retry the command.")
        markerfile = STATE / "opened-instance"
        if not markerfile.exists() and not markerfile.is_symlink():
            print("OmniRoute is provisioned when OpenCode FREE first connects.")
            return
        marker = read_secret("opened-instance")
        if sys.argv[1] == "start":
            if not (STATE / "opened-client.json").is_file():
                print("Connect OpenCode FREE to finish initial OmniRoute setup.")
                return
            start(marker)
        else:
            stop(marker)
    finally:
        os.close(fd)


if __name__ == "__main__":
    try:
        main()
    except RuntimeError as error:
        print(str(error), file=sys.stderr)
        sys.exit(1)
    except (OSError, ValueError, subprocess.SubprocessError):
        print("OmniRoute lifecycle failed; no credentials printed.", file=sys.stderr)
        sys.exit(1)
