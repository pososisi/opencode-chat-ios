"""Exercise the actual installer shell, including npm's non-executable entrypoint."""
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile

source = (Path(__file__).resolve().parents[1] / "Sources/Network/OpenCodeClient.swift").read_text()
script = source.split("func installOmniRoutePackage()", 1)[1].split('let script = """', 1)[1].split('"""', 1)[0]
node = shutil.which("node")
assert node
script = script.replace(r"\(workspaceQuote(node.path))", shlex.quote(node))
assert "repair_cli()" in script

with tempfile.TemporaryDirectory() as tmp:
    home = Path(tmp)
    root = home / ".opened-chat"
    prefix = root / "omniroute"
    pkg = prefix / "node_modules/omniroute"
    target = pkg / "bin/omniroute.mjs"
    cli = prefix / "node_modules/.bin/omniroute"
    fakebin = home / "fakebin"
    fakebin.mkdir()
    # Using an existing healthy package must not reinstall npm dependencies.
    # Node's directory may have npm, so use a dedicated copy/symlink location.
    (fakebin / "node").symlink_to(node)
    script = script.replace(shlex.quote(node), shlex.quote(str(fakebin / "node")), 1)
    log = home / "npm-calls"
    npm = fakebin / "npm"
    npm.write_text('#!/bin/sh\necho install >> "$HOME/npm-calls"\nexit 88\n')
    npm.chmod(0o700)
    pkg.mkdir(parents=True)
    target.parent.mkdir()
    cli.parent.mkdir()
    (pkg / "package.json").write_text(json.dumps({"version": "3.8.56", "bin": {"omniroute": "bin/omniroute.mjs"}}))
    target.write_text('#!/usr/bin/env node\nconsole.log("3.8.56")\n')
    target.chmod(0o600)
    cli.symlink_to(target)
    dist = pkg / "dist"
    dist.mkdir()
    (dist / "server.js").write_text("// fixture")
    for name in ("sonic-boom", "pino"):
        dep = prefix / "node_modules" / name
        dep.mkdir()
        (dep / "package.json").write_text(json.dumps({"name": name, "main": "index.js"}))
        (dep / "index.js").write_text("module.exports = {};")
    swc = prefix / "node_modules/@swc/helpers"
    (swc / "_").mkdir(parents=True)
    (swc / "_/_interop_require_default.js").write_text("module.exports = {};")
    (swc / "package.json").write_text(json.dumps({"name": "@swc/helpers", "version": "0.5.24"}))
    env = {**os.environ, "HOME": str(home)}
    def run():
        return subprocess.run(["bash", "-c", script], env=env, text=True, capture_output=True, timeout=15)
    result = run()
    assert result.returncode == 0 and result.stdout == "OPENED_OMNIROUTE_READY", (result.stdout, result.stderr)
    assert target.stat().st_mode & 0o777 == 0o700
    assert not log.exists()
    assert (dist / "node_modules/@swc/helpers/_/_interop_require_default.js").is_file()
    assert run().returncode == 0 and not log.exists()
    # Missing transitive files must trigger a clean replacement attempt,
    # rather than report healthy just because --version works.
    broken = prefix / "node_modules/sonic-boom/index.js"
    broken.unlink()
    result = run()
    assert result.returncode != 0 and log.exists()
    assert prefix.is_dir() and not broken.exists()  # failed stage leaves existing files intact
    broken.write_text("module.exports = {};")
    foreign = home / "foreign"
    foreign.write_text("#!/usr/bin/env node\nconsole.log('3.8.56')\n")
    foreign.chmod(0o600)
    cli.unlink()
    cli.symlink_to(foreign)
    result = run()
    assert result.returncode != 0
    assert foreign.stat().st_mode & 0o777 == 0o600
print("OmniRoute installer: repaired CLI and SWC, detected partial dependency, idempotent retry, foreign symlink unchanged")
