"""Exercise the Swift CLI-Hub shell templates with a fake local Python installer.

No network, package manager, or real user installation is invoked.
"""
import pathlib, re, shlex, subprocess, tempfile, os

root = pathlib.Path(__file__).resolve().parents[1]
swift = (root / "Sources/Models/CLIHubCatalog.swift").read_text()
revision = re.search(r'static let revision = "([a-f0-9]{40})"', swift)[1]
rows = re.findall(r'CLIHubTool\(id: "([^"]+)"[^\n]+?executable: "([^"]+)", sourcePath: "([^"]*)"', swift)
assert len(rows) == 80 and len({x[0] for x in rows}) == len(rows)
assert all(re.fullmatch(r"[a-zA-Z0-9_-]+", x) for row in rows for x in row[:2])
installable = [(slug, exe, source) for slug, exe, source in rows if source or slug == "reverse-api-engineer"]
assert all(re.fullmatch(r"[A-Za-z0-9_-]+/agent-harness", source) for _, _, source in installable if source)
gateway = (root / "Gateway/agent-instructions.mjs").read_text()
import json
entries = json.loads(re.search(r'const cliHubTools = Object.freeze\((.+)\)\n', gateway)[1])
assert {slug: exe for slug, exe, _ in installable} == {key: value["entry"] for key, value in entries.items()}
inventory = re.search(r'static func inventory\(engine: String\) -> String \{[\s\S]*?return shell\("""\n([\s\S]*?)\n        """\)', swift)[1]
check = re.search(r'static func check\([\s\S]*?return shell\("""\n([\s\S]*?)\n        """\)', swift)[1]
plan = re.search(r'static func plan\([\s\S]*?return shell\("""\n([\s\S]*?)\n        """\)', swift)[1]
install = re.search(r'static func install\([\s\S]*?return shell\("""\n([\s\S]*?)\n        """\)', swift)[1]
prepare = re.search(r'let prepare = packages.isEmpty \? "" : """\n([\s\S]*?)\n        """', swift)[1]
slug, exe, source = next(row for row in installable if row[0] == "shotcut")
replacements = {
    r'\(quote(tool.canInstall ? "yes" : "no"))': 'yes',
    r'\(engine)': 'codex',
    r'\(quote("cli-hub:" + tool.id))': shlex.quote('cli-hub:'+slug),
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
def render(template, overrides=None):
    for token, value in {**replacements, **(overrides or {})}.items():
        template = template.replace(token, value)
    assert r'\(' not in template
    return template.replace(r'\\n', r'\n').replace('/usr/bin/python3','python3').replace('/usr/bin/apt-get','apt-get')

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
if [ "$1" = "-I" ]; then
  shift
  if [ "$1" = "-c" ]; then [ "${FIXTURE_OLD_PYTHON:-0}" != 1 ]; exit; fi
fi
if [ "$(basename -- "$1")" = host-profile.py ]; then
  shift
  case "$1" in
    verify) exit 0;;
    python) [ "${FIXTURE_OLD_PYTHON:-0}" != 1 ] || { echo "Python 3.11+ required" >&2; exit 1; }; command -v python3;;
    node) command -v node && command -v npm && command -v npx;;
    hint) echo "native dependencies";;
    field|verified-field) case "$2" in os) echo Linux;; arch) echo x86_64;; apt_supported) echo 1;; *) echo unknown;; esac;;
    *) exit 2;;
  esac
  exit
fi
if [ "$(basename -- "$1")" = integration-isolator.py ]; then
  shift
  if [ "$1" = status ]; then
    slug=${3#cli-hub:}; root="$HOME/.local/share/openedchat/cli-hub/$slug"
    if [ "$slug" = agent-skills ]; then echo OPENED_INTEGRATION_INSTALLED=1; echo OPENED_INTEGRATION_ENABLED=1; echo OPENED_ISOLATION=managed-reference; exit 0; fi
    if [ "$slug" = reverse-api-engineer ]; then entry=$slug; [ "$(cat "$root/bin/rae-version" 2>/dev/null || true)" = 0.20.0 ] || entry=invalid
    else entry=cli-anything-$slug; fi
    if [ -x "$root/bin/$entry" ] && [ "$(cat "$root/.opened-ready" 2>/dev/null || true)" = 34f519533bc175d2fe287ab8316b0dd99bb9cc43 ]; then echo OPENED_INTEGRATION_INSTALLED=1; if [ -f "$root/.disabled" ]; then echo OPENED_INTEGRATION_ENABLED=0; else echo OPENED_INTEGRATION_ENABLED=1; fi
    else echo OPENED_INTEGRATION_INSTALLED=0; fi
    echo OPENED_ISOLATION=ready; exit 0
  fi
  [ "$1" = stage ]; shift 6; exec "$@"
fi
[ "$1" = "-m" ] && [ "$2" = "venv" ]
shift 2
if [ "$1" = "--clear" ]; then shift; fi
mkdir -p "$1/bin"
cat > "$1/bin/python" <<'PYTHON'
#!/bin/sh
set -eu
bin="$(dirname "$0")"
if [ "$1" = "-I" ]; then
  shift
  if [ "$1" = "-c" ]; then [ "$(cat "$bin/rae-version" 2>/dev/null)" = "0.20.0" ]; exit; fi
fi
[ "$1" = "-m" ] && [ "$2" = "pip" ]
case "$*" in
 *'git+https://github.com/HKUDS/CLI-Anything.git@'*)
  printf '#!/bin/sh\\n[ "$1" = "--help" ]\\n' > "$bin/cli-anything-shotcut"; chmod +x "$bin/cli-anything-shotcut" ;;
 *'https://files.pythonhosted.org/'*'reverse_api_engineer-0.20.0-py3-none-any.whl#sha256=be3438ec3e0f8fe1f57ce4df9a1f3fc3e21da1a1b32761685f45a0ffbfdbd8bd'*)
  case "$*" in *'--only-binary=:all:'*) ;; *) exit 33;; esac
  printf '#!/bin/sh\\nexit 71\\n' > "$bin/reverse-api-engineer"; chmod +x "$bin/reverse-api-engineer"
  echo '0.20.0' > "$bin/rae-version" ;;
 *) exit 2 ;;
esac
PYTHON
chmod +x "$1/bin/python"
""")
    fake.chmod(0o755)
    env = dict(os.environ, HOME=str(tmp), PATH=str(binpath) + ":/usr/bin:/bin")
    def run(template):
        command = render(template)
        subprocess.run(["sh", "-n", "-c", command], check=True, env=env)
        return subprocess.check_output(["sh", "-c", command], env=env, text=True)
    assert "OPENED_CLI_INSTALLED=1" not in run(check)
    assert "OPENED_CLI_FOUND=" not in run(inventory)
    assert "OPENED_CLI_STATE=shotcut=not-installed" in run(inventory)
    assert "OPENED_CLI_INSTALL_OK" in run(install)
    assert "OPENED_CLI_INSTALLED=1" in run(check)
    assert "OPENED_CLI_FOUND=shotcut" in run(inventory)
    assert "OPENED_CLI_STATE=shotcut=installed" in run(inventory)
    disabled = tmp / ".local/share/openedchat/cli-hub/shotcut/.disabled"
    disabled.touch()
    assert "OPENED_CLI_STATE=shotcut=disabled" in run(inventory)
    disabled.unlink()
    marker = tmp / ".local/share/openedchat/cli-hub/shotcut/.opened-ready"
    assert marker.read_text().strip() == revision
    # Separate RAE wheel installer; if the real entrypoint is launched the fake exits 71.
    rae_wheel = re.search(r'return "(https://files.pythonhosted.org/[^"\n]+reverse_api_engineer-0\.20\.0-py3-none-any\.whl#sha256=[a-f0-9]{64})"', swift)[1]
    rae_slug = "reverse-api-engineer"
    rae_args = {
        r'\(quote("cli-hub:" + tool.id))': shlex.quote("cli-hub:"+rae_slug),
        r'\(quote(source))': shlex.quote(rae_wheel),
        r'\(tool.id)': rae_slug,
        r'\(quote(tool.id))': shlex.quote(rae_slug),
        r'\(tool.executable)': rae_slug,
        r'\(tool.relativeExecutable)': ".local/share/openedchat/cli-hub/" + rae_slug + "/bin/" + rae_slug,
        r"""\(deps.isEmpty ? "''" : deps)""": "'npm' 'npx'",
    }
    rae_install = render(install, rae_args)
    rae_check = render(check, rae_args)
    subprocess.run(["sh", "-n", "-c", rae_install], check=True, env=env)
    old_python = subprocess.run(["sh", "-c", rae_install], env={**env,"FIXTURE_OLD_PYTHON":"1"}, text=True, capture_output=True)
    assert old_python.returncode != 0 and 'Python 3.11+' in old_python.stdout+old_python.stderr
    assert "OPENED_CLI_INSTALLED=1" not in subprocess.check_output(["sh","-c",rae_check], env=env, text=True)
    rae_target = tmp / ".local/share/openedchat/cli-hub/reverse-api-engineer"
    rae_target.mkdir()
    (rae_target / "user-file").write_text("preserve")
    unmanaged = subprocess.run(["sh", "-c", rae_install], env=env, text=True, capture_output=True)
    assert unmanaged.returncode != 0 and 'unmanaged CLI folder' in unmanaged.stdout
    assert (rae_target / "user-file").read_text() == "preserve"
    (rae_target / "user-file").unlink()
    rae_target.rmdir()
    result = subprocess.check_output(["sh", "-c", rae_install], env=env, text=True)
    assert "OPENED_CLI_INSTALL_OK" in result
    assert (rae_target / ".opened-managed").read_text().strip() == "reverse-api-engineer-0.20.0"
    assert "OPENED_CLI_INSTALL_OK" in subprocess.check_output(["sh", "-c", rae_install], env=env, text=True)
    assert "OPENED_CLI_INSTALLED=1" in subprocess.check_output(["sh","-c",rae_check], env=env, text=True)
    assert "OPENED_CLI_FOUND=reverse-api-engineer" in run(inventory)
    (tmp / ".local/share/openedchat/cli-hub/reverse-api-engineer/bin/rae-version").write_text("0.19.0")
    assert "OPENED_CLI_INSTALLED=1" not in subprocess.check_output(["sh","-c",rae_check], env=env, text=True)
    assert "OPENED_CLI_FOUND=reverse-api-engineer" not in run(inventory)
    marker.write_text("wrong revision")
    assert "OPENED_CLI_INSTALLED=1" not in run(check)
    assert "OPENED_CLI_FOUND=shotcut" not in run(inventory)
    assert "OPENED_CLI_STATE=shotcut=unverified" in run(inventory)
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
    protected = 'profile="$HOME/.local/share/openedchat/host-profile.py"\n'+prepare.replace(r'\(args)', 'ffmpeg').replace(r'\(quote(approvedPlanHash ?? ""))', shlex.quote(fingerprint)).replace(r'\\n', r'\n').replace('/usr/bin/python3','python3').replace('/usr/bin/apt-get','apt-get')
    (tmp / 'changed').touch()
    failure = subprocess.run(["sh","-c",protected], env=env, text=True, capture_output=True)
    assert failure.returncode != 0 and 'planned packages changed' in failure.stdout and 'UNEXPECTED INSTALL' not in failure.stdout
    (tmp / 'changed').unlink()
    (tmp / 'upgrade').touch()
    failure = subprocess.run(["sh","-c",render(plan)], env=env, text=True, capture_output=True)
    assert failure.returncode != 0 and 'upgrade or remove' in failure.stdout
print("CLI-Hub catalog parity, shell syntax and isolated install/verify smoke passed")
