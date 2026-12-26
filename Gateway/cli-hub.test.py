"""Exercise the Swift CLI-Hub shell templates with a fake local Python installer.

No network, package manager, or real user installation is invoked.
"""
import pathlib, re, shlex, subprocess, tempfile, os

root = pathlib.Path(__file__).resolve().parents[1]
swift = (root / "Sources/Models/CLIHubCatalog.swift").read_text()
revision = re.search(r'static let revision = "([a-f0-9]{40})"', swift)[1]
rows = re.findall(r'CLIHubTool\(id: "([^"]+)"[^\n]+?executable: "([^"]+)", sourcePath: "([^"]*)"', swift)
assert len(rows) == 79 and len({x[0] for x in rows}) == len(rows)
assert all(re.fullmatch(r"[a-zA-Z0-9_-]+", x) for row in rows for x in row[:2])
installable = [(slug, exe, source) for slug, exe, source in rows if source]
assert all(re.fullmatch(r"[A-Za-z0-9_-]+/agent-harness", source) for _, _, source in installable)
gateway = (root / "Gateway/agent-instructions.mjs").read_text()
import json
entries = json.loads(re.search(r'const cliHubTools = Object.freeze\((.+)\)\n', gateway)[1])
assert {slug: exe for slug, exe, _ in installable} == {key: value["entry"] for key, value in entries.items()}
inventory = re.search(r'static var inventory: String \{[\s\S]*?return shell\("""\n([\s\S]*?)\n        """\)', swift)[1]
check = re.search(r'static func check\([\s\S]*?return shell\("""\n([\s\S]*?)\n        """\)', swift)[1]
plan = re.search(r'static func plan\([\s\S]*?return shell\("""\n([\s\S]*?)\n        """\)', swift)[1]
install = re.search(r'static func install\([\s\S]*?return shell\("""\n([\s\S]*?)\n        """\)', swift)[1]
prepare = re.search(r'let prepare = packages.isEmpty \? "" : """\n([\s\S]*?)\n        """', swift)[1]
slug, exe, source = next(row for row in installable if row[0] == "shotcut")
replacements = {
    r'\(items)': ' '.join(shlex.quote(a + ':' + b) for a, b, _ in installable),
    r"""\(deps.isEmpty ? "''" : deps)""": "'melt' 'ffmpeg'",
    r'\(tool.relativeExecutable)': ".local/share/openedchat/cli-hub/" + slug + "/bin/" + exe,
    r'\(tool.id)': slug,
    r'\(quote(tool.id))': shlex.quote(slug),
    r'\(tool.executable)': exe,
    r'\(prepare)': "",
    r'\(args)': "ffmpeg",
    r'\(quote(revision))': shlex.quote(revision),
    r'\(quote(source))': shlex.quote("git+https://github.com/HKUDS/CLI-Anything.git@" + revision + "#subdirectory=" + source),
}
def render(template):
    for token, value in replacements.items():
        template = template.replace(token, value)
    assert r'\(' not in template
    return template.replace(r'\\n', r'\n')

with tempfile.TemporaryDirectory() as tmp:
    tmp = pathlib.Path(tmp)
    binpath = tmp / "bin"
    binpath.mkdir()
    for command, body in {
        "uname": '#!/bin/sh\ncase "$1" in -s) echo Linux;; -m) echo x86_64;; *) exit 1;; esac\n',
        "sudo": "#!/bin/sh\nexit 1\n",
        "apt-get": "#!/bin/sh\nexit 99\n",
    }.items():
        executable = binpath / command
        executable.write_text(body)
        executable.chmod(0o755)
    fake = binpath / "python3"
    fake.write_text("""#!/bin/sh
set -eu
if [ "$1" = "-c" ]; then exit 0; fi
[ "$1" = "-m" ] && [ "$2" = "venv" ]
mkdir -p "$3/bin"
cat > "$3/bin/python" <<'PYTHON'
#!/bin/sh
set -eu
[ "$1" = "-m" ] && [ "$2" = "pip" ]
case "$*" in *'git+https://github.com/HKUDS/CLI-Anything.git@'*) ;; *) exit 2 ;; esac
bin="$(dirname "$0")"
printf '#!/bin/sh\\n[ "$1" = "--help" ]\\n' > "$bin/cli-anything-shotcut"
chmod +x "$bin/cli-anything-shotcut"
PYTHON
chmod +x "$3/bin/python"
""")
    fake.chmod(0o755)
    env = dict(os.environ, HOME=str(tmp), PATH=str(binpath) + ":/usr/bin:/bin")
    def run(template):
        command = render(template)
        subprocess.run(["sh", "-n", "-c", command], check=True, env=env)
        return subprocess.check_output(["sh", "-c", command], env=env, text=True)
    assert "OPENED_CLI_INSTALLED=1" not in run(check)
    assert "OPENED_CLI_FOUND=" not in run(inventory)
    assert "OPENED_CLI_INSTALL_OK" in run(install)
    assert "OPENED_CLI_INSTALLED=1" in run(check)
    assert "OPENED_CLI_FOUND=shotcut" in run(inventory)
    marker = tmp / ".local/share/openedchat/cli-hub/shotcut/.opened-ready"
    assert marker.read_text().strip() == revision
    marker.write_text("wrong revision")
    assert "OPENED_CLI_INSTALLED=1" not in run(check)
    assert "OPENED_CLI_FOUND=shotcut" not in run(inventory)
    # Browser probe detects executable presence only, never starts Chrome or
    # reads the user's browser profile/extension credentials.
    browser_check = render(check).replace("if [ shotcut = browser ];", "if [ browser = browser ];")
    assert "OPENED_CLI_BROWSER=" in subprocess.check_output(["sh", "-c", browser_check], env=env, text=True)
    chrome = binpath / "google-chrome"
    chrome.write_text("#!/bin/sh\nexit 71\n")
    chrome.chmod(0o755)
    assert "OPENED_CLI_BROWSER=1" in subprocess.check_output(["sh", "-c", browser_check], env=env, text=True)
    # APT estimate fixture: preview must not perform any package installation.
    # A transitive package counts toward transfer size; changed/unsafe plans fail.
    apt = binpath / "apt-get"
    apt.write_text("""#!/bin/sh
case "$*" in
  *--print-uris*) printf "'https://example.test/a.deb' a.deb 1234 hash\\n'http://example.test/b.deb' b.deb 2000 hash\\n" ;;
  *-s*) if [ -f "$HOME/upgrade" ]; then echo 'Inst ffmpeg [old] (new Debian)'; elif [ -f "$HOME/changed" ]; then echo 'Inst different (2 Debian)'; else printf 'Inst ffmpeg (1 Debian)\\nInst libfixture (1 Debian)\\n'; fi ;;
  *) echo 'UNEXPECTED INSTALL'; exit 99 ;;
esac
""")
    apt.chmod(0o755)
    preview = run(plan)
    assert 'OPENED_CLI_PLAN_OK' in preview and 'OPENED_CLI_APT_COUNT=2' in preview
    assert 'OPENED_CLI_APT_PACKAGE=ffmpeg' in preview and 'OPENED_CLI_APT_PACKAGE=libfixture' in preview
    assert 'OPENED_CLI_APT_BYTES=3234' in preview, preview
    fingerprint = re.search(r'OPENED_CLI_APT_HASH=([a-f0-9]{64})', preview)[1]
    protected = prepare.replace(r'\(args)', 'ffmpeg').replace(r'\(quote(approvedPlanHash ?? ""))', shlex.quote(fingerprint)).replace(r'\\n', r'\n')
    (tmp / 'changed').touch()
    failure = subprocess.run(["sh","-c",protected], env=env, text=True, capture_output=True)
    assert failure.returncode != 0 and 'planned packages changed' in failure.stdout and 'UNEXPECTED INSTALL' not in failure.stdout
    (tmp / 'changed').unlink()
    (tmp / 'upgrade').touch()
    failure = subprocess.run(["sh","-c",render(plan)], env=env, text=True, capture_output=True)
    assert failure.returncode != 0 and 'upgrade or remove' in failure.stdout
print("CLI-Hub catalog parity, shell syntax and isolated install/verify smoke passed")
