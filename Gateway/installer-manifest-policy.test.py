"""Offline regression: every integrity-checked installer matches its payloads."""
from pathlib import Path
import hashlib
import re

root = Path(__file__).resolve().parents[1]
def sha(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

for name in ("setup.sh", "opencode-setup.sh", "opencode-free-setup.sh"):
    script = (root / name).read_text()
    listed = re.search(r"^for file in (.+); do$", script, re.M)
    assert listed, f"{name}: download file list missing"
    downloads = listed.group(1).split()
    hashes = re.findall(r"^([0-9a-f]{64})\s+([A-Za-z0-9_.-]+)$", script, re.M)
    assert len(downloads) == len(set(downloads)), f"{name}: duplicate listed download"
    assert len(hashes) == len(downloads) and {f for h, f in hashes} == set(downloads), f"{name}: incomplete or duplicate hash manifest"
    for expected, filename in hashes:
        payload = root / "Gateway" / filename
        assert payload.is_file(), f"{name}: missing {filename}"
        actual = sha(payload)
        assert actual == expected, f"{name}: {filename} SHA256 mismatch, expected {expected}, actual {actual}"
    assert 'sha256sum -c' in script, f"{name}: no integrity check"

expected = sha(root / "setup.sh")
for name in ("codex-setup.sh", "claude-setup.sh", "hermes-setup.sh", "ensemble-setup.sh"):
    script = (root / name).read_text()
    match = re.search(r"^SETUP_SHA256=([0-9a-f]{64})$", script, re.M)
    assert match and match.group(1) == expected, f"{name}: setup.sh SHA256 mismatch, actual {expected}"
    assert 'sha256sum -c -' in script

print("All six engine front doors and shared installer payload hashes verified")
