"""Validate source policy and dummy regex fixtures; real Swift test runs in CI."""
import pathlib, re, tempfile, os, subprocess
root = pathlib.Path(__file__).resolve().parents[1]
privacy = (root / "Sources/Cloud/CloudBackupPrivacy.swift").read_text()
backup = (root / "Sources/Cloud/PortableServerBackup.swift").read_text()
client = (root / "Sources/Network/OpenCodeClient.swift").read_text()
pattern = re.compile(re.search(r'private static let assignmentPattern = try! NSRegularExpression\(pattern:\s*#"(.*?)"#\)', privacy, re.S).group(1))
for assignment, value in [
    ("GROQ_API_KEY=unknown_fixture_value", "unknown_fixture_value"),
    ("export CRAZYROUTER_API_KEY=unknown_fixture_value", "unknown_fixture_value"),
    ("SECRET_ACCESS_KEY=\"fixture secret with spaces\"", "fixture secret with spaces"),
    ('{"TELEGRAM_BOT_TOKEN":"fixture-bot-value"}', "fixture-bot-value"),
    ("refresh_token: unquoted_fixture_key", "unquoted_fixture_key"),
    ("GROQ_API_KEY=${GROQ_API_KEY}", "${GROQ_API_KEY}"),
    ("GROQ_API_KEY=process.env.GROQ_API_KEY", "process.env.GROQ_API_KEY"),
]:
    match = pattern.search(assignment)
    assert match is not None and value in match.groups(), assignment
assert not pattern.search("token == other")
assert 'TelegramSessionAttachment.looksLikeSession(name: path, data: data)' in privacy
assert 'safeChunk(data, path: path)' in privacy
assert backup.count("CloudBackupPrivacy.safeChunk(window, path: path)") == 2
assert backup.index("CloudBackupPrivacy.safeChunk(window, path: path)") < backup.index("mega.uploadPart")
assert 'CloudBackupPrivacy.safeFile(data, path: path)' in backup
part = client.split("func backupFileInfo(", 1)[1].split("func restoreBackupStream(", 1)[0]
assert part.count("%z:%h") == 2 and "stat -c %h" in part and 'hasSuffix(":1")' in part
assert "catch PortableBackupExcludedFile.hardlink { omitted += 1; continue }" in backup
# Linux fixture: exact link-count test used by OpenCode backup rejects another
# name for the same inode and allows ordinary files.
with tempfile.TemporaryDirectory() as tmp:
    plain = pathlib.Path(tmp) / "plain"; plain.write_text("fixture")
    check = lambda p: subprocess.run(["bash", "-c", 'test "$(stat -c %h -- "$1")" = 1', "_", str(p)]).returncode
    assert check(plain) == 0
    alias = pathlib.Path(tmp) / "alias"; os.link(plain, alias)
    assert check(alias) != 0 and check(plain) != 0
print("Cloud backup policy: dummy assignments, archive checks, scan-before-upload, and hardlink fixture passed")
