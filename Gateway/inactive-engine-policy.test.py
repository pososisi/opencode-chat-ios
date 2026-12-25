"""Regression checks: inactive server rows never probe or show stale latency."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
registry = (root / "Sources/Stores/EngineRegistry.swift").read_text()
workspace = (root / "Sources/Views/RootView.swift").read_text()
settings = (root / "Sources/Views/SettingsView.swift").read_text()
codex = (root / "Sources/Views/CodexTabs.swift").read_text()
for source in (registry, workspace, settings, codex):
    assert "refreshInactiveConnections" not in source
    assert "EngineProbe.check(" not in source
row = registry.split("private func engineRow(", 1)[1]
assert "EngineWakeStatus.offline.title" in row
assert "latency: nil" in row and "measurements[" not in row
assert "checkedAt" not in row and "checkingIDs" not in row
assert "engines.select(profile.id)" in row
assert "removeObject(forKey: \"opened.engine.measurements.v1\")" in registry
assert "measurements.removeAll()" in registry.split("private func resetNavigation()", 1)[1]
assert "engines.clearMeasurement(for: profile.id)" in workspace
assert "profile.storageScope == store.storageScope, store.isNetworkActive" in settings
assert "selected.storageScope == api.profileScope, api.isNetworkActive" in codex
print("Inactive engines: no background probes, no cached latency, selected-only refresh")
