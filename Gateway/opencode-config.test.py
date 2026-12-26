"""Test no-clobber configuration creation without an actual server or secrets."""
import pathlib, re, shlex, subprocess, tempfile, base64

root = pathlib.Path(__file__).resolve().parents[1]
source = (root / "Sources/Network/OpenCodeConfigSnapshot.swift").read_text()
template = re.search(r'return """\n([\s\S]*?)\n        """', source.split('static func createMissingCommand',1)[1])[1]
probe = re.search(r'return """\n([\s\S]*?)\n        """', source.split('static func existenceCommand',1)[1])[1]
reader = re.search(r'return """\n([\s\S]*?)\n        """', source.split('static func fallbackReadCommand',1)[1])[1]
with tempfile.TemporaryDirectory() as tmp:
    target = pathlib.Path(tmp) / ".config" / "opencode" / "opencode.json"
    def run_template(text):
        script = text.replace(r'\(quoted)', shlex.quote(str(target))).replace(r'\\n', r'\n')
        return subprocess.run(["sh","-c",script],capture_output=True,text=True)
    def run(): return run_template(template)
    assert run_template(probe).stdout.strip() == "OPENED_CONFIG_ABSENT"
    result = run()
    assert result.returncode == 0, result.stderr
    assert target.read_text() == "{}\n"
    assert target.stat().st_mode & 0o077 == 0
    target.write_text('{"providers":{"existing":{}}}')
    result = run()
    assert result.returncode != 0 and target.read_text() == '{"providers":{"existing":{}}}'
    assert run_template(probe).stdout.strip() == "OPENED_CONFIG_PRESENT"
    data = run_template(reader)
    assert data.returncode == 0 and base64.b64decode(data.stdout) == target.read_bytes()
    assert "providers" not in data.stdout
    target.write_bytes(b"x" * 1048577)
    assert run_template(reader).returncode != 0
    target.unlink()
    elsewhere = pathlib.Path(tmp) / "keep"
    elsewhere.write_text("untouched")
    target.symlink_to(elsewhere)
    result = run()
    assert result.returncode != 0 and elsewhere.read_text() == "untouched"
    assert run_template(probe).returncode != 0 and run_template(reader).returncode != 0
    target.unlink()
    assert run_template(probe).stdout.strip() == "OPENED_CONFIG_ABSENT"

client=(root/"Sources/Network/OpenCodeClient.swift").read_text()
store=(root/"Sources/Stores/AppStore.swift").read_text()
read=client.split("private func readConfigFile(path:",1)[1].split("func configurationSnapshot()",1)[0]
assert 'read(encoded, directory: "/")' in read
assert 'try await configExists(path: path)' in read and 'fallbackReadCommand(path: path)' in read
assert 'Data(base64Encoded: encodedText)' in read
assert 'throw GatewayError("Не удалось безопасно прочитать существующую конфигурацию' in read
set_ui=store.split("func setOpenCodeOpenUIEnabled",1)[1].split("private func writeAgentMemory",1)[0]
assert "for attempt in 0..<3" in set_ui and "catch OpenCodeError.conflict" in set_ui
assert set_ui.index("openCodeMemoryConfig()") < set_ui.index("writeAgentMemory(config")
print("OpenCode config: verified absence, scoped reads, bounded fallback, conflict retry, no-clobber and symlink refusal passed")
