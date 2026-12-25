"""Test no-clobber configuration creation without an actual server or secrets."""
import pathlib, re, shlex, subprocess, tempfile

root = pathlib.Path(__file__).resolve().parents[1]
source = (root / "Sources/Network/OpenCodeConfigSnapshot.swift").read_text()
template = re.search(r'return """\n([\s\S]*?)\n        """', source)[1]
with tempfile.TemporaryDirectory() as tmp:
    target = pathlib.Path(tmp) / ".config" / "opencode" / "opencode.json"
    script = template.replace(r'\(quoted)', shlex.quote(str(target))).replace(r'\\n', r'\n')
    def run():
        return subprocess.run(["sh","-c",script],capture_output=True,text=True)
    result = run()
    assert result.returncode == 0, result.stderr
    assert target.read_text() == "{}\n"
    assert target.stat().st_mode & 0o077 == 0
    target.write_text('{"providers":{"existing":{}}}')
    result = run()
    assert result.returncode != 0 and target.read_text() == '{"providers":{"existing":{}}}'
    target.unlink()
    elsewhere = pathlib.Path(tmp) / "keep"
    elsewhere.write_text("untouched")
    target.symlink_to(elsewhere)
    result = run()
    assert result.returncode != 0 and elsewhere.read_text() == "untouched"

print("OpenCode config: missing creation, private permissions, existing config protection and symlink refusal passed")
