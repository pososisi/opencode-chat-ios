"""Exercise the Swift Node installer with an isolated fake download/extraction.

No actual network access, user runtime, sudo, or system modification.
"""
import os, pathlib, re, subprocess, tempfile, json, shutil

root = pathlib.Path(__file__).resolve().parents[1]
source = (root / "Sources/Network/IntegrationNodeRuntime.swift").read_text()
probe_template = re.search(r'return """\n([\s\S]*?)\n        """', source)[1]
normal_expression="gateway"; context_expression="context"
def render_probe(expression):
    return probe_template.replace(r'\(kind)',expression).replace(r'\(CLIHubCatalog.quote(engine))',"opencode").replace(r'\\n',r'\n').replace('/usr/bin/python3','python3')
probe = render_probe(normal_expression)
real_node = shutil.which("node")
assert real_node
# The full trusted pair selection and native architecture checks are exercised
# by host-profile.test.py. Here emulate the helper transport only.
check_template = re.search(r'static func checkCommand[\s\S]*?probe\(contextMode: contextMode, engine: engine\) \+ #"""\n([\s\S]*?)\n        """#', source)[1]
# Select installer by function name, not the first raw string in the file.
installer = re.search(r'static func ensureScript[\s\S]*?probe\(contextMode: contextMode, engine: engine\) \+ #"""\n([\s\S]*?)\n        """#', source)[1]
check_script = probe + "\n" + check_template
def render_installer(force=False, allow=True):
    return installer.replace("/usr/bin/python3","python3").replace(r'\#(forceReinstall ? "true" : "false")', "true" if force else "false").replace(r'\#(allowInstall ? "true" : "false")', "true" if allow else "false")
script = probe + "\n" + render_installer()
subprocess.run(["bash", "-n", "-c", script], check=True)

def run(failure="", existing="", context=False, force=False, allow=True):
    with tempfile.TemporaryDirectory() as tmp:
        tmp = pathlib.Path(tmp)
        home, binpath = tmp / "home", tmp / "bin"
        home.mkdir(); binpath.mkdir()
        current_probe = render_probe(context_expression if context else normal_expression)
        check_script = current_probe + "\n" + check_template
        script = current_probe + "\n" + render_installer(force, allow)
        stubs = {
            "python3": """#!/bin/bash
shift; shift
case "$1" in
 verify) exit 0;;
 gnu-node) echo x64; exit 0;;
 node)
   marker="$HOME/.opened-chat/node-v24.24.0-preferred"
   for node in "$HOME/.opened-chat/$(cat "$marker" 2>/dev/null || true)/bin/node" "$(command -v node)" "$HOME/.opened-chat/node-v24.24.0/bin/node"; do
     [ -x "$node" ] || continue
     v=$("$node" --version 2>/dev/null) || continue
     case "$2:$v" in gateway:v22*|gateway:v24*|context:v24.24*) printf '%s\\n%s/npm\\n%s/npx\\n' "$node" "$(dirname "$node")" "$(dirname "$node")"; exit 0;; esac
   done; exit 1;;
esac
exit 2
""",

            "uname": """#!/bin/sh
case "$1" in -s) echo Linux;; -m) echo x86_64;; *) exit 1;; esac
""",
            "id": "#!/bin/sh\necho 1000\n",
            "node": "#!/bin/sh\nexit 1\n",
            "curl": """#!/bin/sh
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-o" ]; then shift; touch "$1"; exit 0; fi
  shift
done
exit 1
""",
            "sha256sum": """#!/bin/sh
cat >/dev/null
if [ "$TEST_FAIL" = hash ]; then echo 'checksum failed' >&2; exit 1; fi
echo 'node-v24.24.0-linux-x64.tar.gz: OK'
""",
            "tar": """#!/bin/sh
if [ "$TEST_FAIL" = tar ]; then echo 'simulated extraction failure' >&2; exit 2; fi
while [ "$#" -gt 0 ]; do
  if [ "$1" = "-C" ]; then shift; dest="$1"; break; fi
  shift
done
mkdir -p "$dest/bin"
cat > "$dest/bin/node" <<'NODE'
#!/bin/sh
if [ "$TEST_FAIL" = loader ]; then echo 'simulated missing GLIBC' >&2; exit 127; fi
if [ "$1" = "--version" ]; then echo v24.24.0; exit 0; fi
if [ "$2" = "--version" ]; then echo 10.0.0; exit 0; fi
if [ "$1" = "-e" ]; then
  "$REAL_NODE" -e 'require("node:vm").runInNewContext(process.argv[1], {process:{versions:{node:"24.24.0"},exit:code=>process.exit(code)}})' "$2"
  exit $?
fi
exit 1
NODE
chmod +x "$dest/bin/node"
""",
        }
        for name, mock in stubs.items():
            path = binpath / name
            path.write_text(mock); path.chmod(0o755)
        env = dict(os.environ, HOME=str(home), PATH=str(binpath)+":/usr/bin:/bin", TEST_FAIL=failure, REAL_NODE=real_node)
        runtime = home / ".opened-chat/node-v24.24.0"
        if existing:
            (runtime / "bin").mkdir(parents=True)
            (runtime / "keep.txt").write_text("preserve existing files")
            old = runtime / "bin/node"
            if existing == "valid":
                old.write_text('#!/bin/sh\nif [ "$1" = "--version" ]; then echo v24.24.0; exit 0; fi\n"$REAL_NODE" -e \'require("node:vm").runInNewContext(process.argv[1], {process:{versions:{node:"24.24.0"},exit:code=>process.exit(code)}})\' "$2"\n')
            else:
                old.write_text("#!/bin/sh\nexit 127\n")
            old.chmod(0o755)
            old_bytes = old.read_bytes()
        missing = subprocess.run(["bash", "-c", check_script], env=env, capture_output=True, text=True)
        assert missing.returncode == 0, missing.stdout + missing.stderr
        if existing == "valid":
            assert missing.stdout.splitlines() == ["OPENED_NODE:" + str(runtime / "bin/node"), "OPENED_NODE_VERSION:v24.24.0"], missing.stdout + missing.stderr
        else:
            assert missing.stdout.strip() == "OPENED_NODE_MISSING", missing.stdout + missing.stderr
        # Reproduce ContextModeSettings' outer bash command quoting, not just
        # the version probe in isolation. The native plugin step is a stub.
        run_script = script + ('\nprintf "CONTEXT_PLUGIN_STEP:%s\\n" "$(command -v node)"' if context else "")
        quoted = "bash -c '" + run_script.replace("'", "'\\''") + "'"
        p = subprocess.run(["bash", "-c", quoted], env=env, capture_output=True, text=True)
        output = p.stdout + p.stderr
        recovered = list(runtime.parent.glob("node-v24.24.0-recovery.*"))
        if existing:
            assert old.read_bytes() == old_bytes and (runtime / "keep.txt").read_text() == "preserve existing files", output
        if (existing == "broken" or force) and not failure and allow:
            assert len(recovered) == 1, output
            if force: assert "Reinstalling a separate verified Node.js" in output, output
            else: assert "installing a verified separate copy" in output, output
            assert (runtime.parent / "node-v24.24.0-preferred").read_text().strip() == recovered[0].name
            runtime = recovered[0]
        else:
            assert not recovered, output
        if not allow and existing != "valid":
            assert p.returncode != 0 and "no longer compatible" in output and "Downloading" not in output, output
        elif not failure:
            assert p.returncode == 0, output
            assert "OPENED_NODE:" + str(runtime / "bin/node") in output and (runtime / "bin/node").exists(), output
            if context: assert "CONTEXT_PLUGIN_STEP:" + str(runtime / "bin/node") in output, output
            if existing == "valid" and not force: assert "Downloading" not in output, output
            installed = subprocess.run(["bash", "-c", check_script], env=env, capture_output=True, text=True)
            assert installed.returncode == 0 and installed.stdout.splitlines() == ["OPENED_NODE:" + str(runtime / "bin/node"), "OPENED_NODE_VERSION:v24.24.0"], installed.stdout + installed.stderr
            q = subprocess.run(["bash", "-c", current_probe + "\n" + render_installer()], env=env, capture_output=True, text=True)
            assert q.returncode == 0 and "Downloading" not in q.stdout and "OPENED_NODE:" in q.stdout, q.stdout + q.stderr
        else:
            assert p.returncode != 0 and runtime.exists() == bool(existing), output
            assert "OPENED_NODE:" not in output, output
            if failure == "hash": assert "checking SHA-256" in output and "Extracting" not in output, output
            if failure == "tar": assert "extracting runtime" in output and "simulated extraction failure" in output, output
            if failure == "loader": assert "Node.js cannot start" in output and "missing GLIBC" in output, output
        assert not list((home / ".opened-chat").glob("node-download.*")), output

for failure in ("", "hash", "tar", "loader"):
    run(failure)
    run(failure, existing="broken", context=True)
run(existing="valid", context=True)
run(existing="valid", context=True, force=True)
run(existing="valid", context=True, force=True, failure="hash")
run(existing="valid", context=True, allow=False)
run(existing="broken", context=True, allow=False)
run(context=True, allow=False)


client = (root / "Sources/Network/OpenCodeClient.swift").read_text()
workspace = client.split("private func workspaceShell(",1)[1].split("func readFileData(",1)[0]
assert workspace.index("status = try await shellStatus") < workspace.index("let page = try await shellOutput")
assert "status.finishedLabel" in workspace and "executionTimeoutMS: 900_000" in client
gate = (root / "Sources/Views/IntegrationDependencyCard.swift").read_text()
context = (root / "Sources/Views/ContextModeSettings.swift").read_text()
for view in (gate, context):
    assert "Оставить старый" in view and "Переустановить" in view
assert "gate.install(forceReinstall: true)" in gate
assert "if !installed.isManaged" in gate and "finish()" in gate
assert "systemNodeReady = true" in context and "keepExisting: systemNodeReady" in context
assert "allowInstall: !keepExisting" in context
print("Node runtime: host helper transport, keep/reinstall, preferred replacement, Context Mode nested quoting, recovery and failed downloads preserve old files; UI choices and output ordering passed")
