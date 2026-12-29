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
row = registry.split("private struct EngineOrderRow:", 1)[1]
assert 'Image(systemName: "line.3.horizontal")' in row
assert "ConnectionPulse" not in row and "EngineWakeStatus.offline.title" not in row
assert "latency" not in row and "measurements[" not in row
assert "checkedAt" not in row and "checkingIDs" not in row
assert "engines.select(profile.id)" in row
assert ".onDrag" in row and ".onDrop(of: [Self.orderType]" in row
assert "visibility: .ownProcess" in row and "engines.moveInactive(source, to: target)" in row
reorder = registry.split("func moveInactive(",1)[1].split("func rename(",1)[0]
assert "persist()" in reorder and "resetNavigation()" not in reorder and "select(" not in reorder
models = (root / "Sources/Models/EngineProfiles.swift").read_text()
assert "source != activeID, target != activeID" in models
assert "positions = profiles.indices.filter" in models
assert 'com.openedchat.engine-order' in (root / 'project.yml').read_text()
assert "removeObject(forKey: \"opened.engine.measurements.v1\")" in registry
assert "connectionMeasurements.removeAll()" in registry.split("private func resetNavigation()", 1)[1]
assert "engines.clearMeasurement(for: profile.id)" in workspace
assert "profile.storageScope == store.storageScope, store.isNetworkActive" in settings
assert "selected.storageScope == api.profileScope, api.isNetworkActive" in codex
# The active workspace owns a single foreground-only heartbeat, independent
# of settings refreshes, and the network lease/generation guards stale replies.
assert '.task(id: canMonitorConnection)' in workspace
assert 'canConnect && !connecting && (profile.kind.usesOpenCode ? opened : gateway.ready)' in workspace
assert 'phase == .active && !engines.adding && engines.activeProfile?.id == profile.id' in workspace
monitor = workspace.split('private func monitorConnection()', 1)[1].split('private func scheduleBackupOnce()', 1)[0]
assert '5_000_000_000' in monitor and 'while canMonitorConnection, !Task.isCancelled' in monitor
assert 'await store.ping()' in monitor and 'gateway.probeLatency()' in monitor
assert 'refreshAll()' not in monitor and 'wakeServer()' not in monitor and 'engines.entries.profiles' not in monitor
store = (root / 'Sources/Stores/AppStore.swift').read_text()
ping = store.split('func ping() async', 1)[1].split('/// Publishes only real changes.', 1)[0]
assert 'fetchInfo(timeout: 6)' in ping and 'lease === currentLease' in ping and 'transport === expectedTransport' in ping
api = (root / 'Sources/Network/CodexGateway.swift').read_text()
probe = api.split('func probeLatency()', 1)[1].split('private(set) var email', 1)[0]
assert '["presence", "health"]' in probe and 'result["ok"] as? Bool == true' in probe
assert 'wakeGeneration == current' in probe and 'session === expectedSession' in probe and '!Task.isCancelled' in probe
assert 'warming == nil' in probe and 'wakeServer()' not in probe
# The periodic ping must not publish navigation/workspace changes; status
# rows subscribe to samples independently, including the active color/latency.
engine_registry = registry.split("final class EngineRegistry: ObservableObject", 1)[1].split("struct EngineWakeBanner", 1)[0]
assert "@Published private(set) var measurements" not in engine_registry
assert "let connectionMeasurements = EngineConnectionMeasurements()" in engine_registry
assert "previous.quality == quality, previous.latency == latency { return }" in registry
assert "@Published private(set) var latencyMilliseconds" not in store
assert "@Published private(set) var connectionQuality" not in store
assert "connectionTelemetry.update(quality: quality, latency: latency)" in store
assert ".onReceive(store.connectionTelemetry.$sample)" in workspace
assert "LiveSettingsConnectionStatus" in settings and "LiveSettingsConnectionStatus" in codex
assert "@ObservedObject private var measurements = EngineRegistry.shared.connectionMeasurements" in settings
menu = (root / "Sources/Views/BuildCenter.swift").read_text().split("final class ProjectIntegrationMenuState", 1)[1].split("struct ProjectIntegrationSheet", 1)[0]
assert "if next != self.snapshot { self.snapshot = next }" in menu
assert "codemagic.connections.mapValues" in menu and "github.repos.map" in menu
assert "runCache" not in menu and "buildInfos" not in menu
assert "let snapshot: ProjectIntegrationMenuState.Snapshot" in menu
assert "@ObservedObject private var menuState" not in menu
assert "func menuContent(for project: Project?)" in menu
chats = (root / "Sources/Views/ChatsView.swift").read_text()
assert "@ObservedObject private var integrationMenuState = ProjectIntegrationMenuState.shared" in chats
assert "@ObservedObject private var codemagic" not in chats and "@ObservedObject private var github" not in chats

print("Inactive engines: no background probes, no cached latency, persistent drag reorder, foreground-only live heartbeat")
