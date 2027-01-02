"""Guard the status-on-entry contract for settings and agent-opened CLI pages."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
view = (root / "Sources/Views/CLIHubSettings.swift").read_text()
probe = (root / "Sources/Models/CLIHubProbe.swift").read_text()
detail = view.split("private struct CLIHubDetail:", 1)[1]
assert '.task(id: scope + "|" + tool.id + "|" + String(connected))' in detail
assert "await resume()" in detail and "if jobID == nil && !Task.isCancelled { await check() }" in detail
assert "probe?.installed != true" not in detail
assert detail.count("probe?.state == .notInstalled") >= 2
assert "CLIHubProbe(output, expectsManagedStatus: tool.canInstall)" in detail
assert "ManagedIntegrationActivation.parse(output)" in probe
assert "EngineRegistry.shared.activeProfile?.id == profileID" in detail
assert "allowWakeRetry: !readOnly" in detail
assert "readOnly: true" in detail
assert "CLICredentialsSection(tool: tool, api: api)" in detail
print("CLIHub settings reopen contract, exact status gate and scoped no-wake check passed")
