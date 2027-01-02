"""Verify the active server settings entrypoints render only actual RTT history."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
settings = (root / "Sources/Views/SettingsView.swift").read_text()
codex = (root / "Sources/Views/CodexTabs.swift").read_text()
components = (root / "Sources/Views/Components.swift").read_text().split("struct ConnectionPulse: View", 1)[1].split("struct ProcessPill:", 1)[0]
assert settings.count("LiveSettingsConnectionStatus(") >= 2
assert codex.count("LiveSettingsConnectionStatus(") >= 2
assert "@ObservedObject private var measurements = EngineRegistry.shared.connectionMeasurements" in settings
assert "history: sample?.latencyHistory ?? [], checkedAt: sample?.checkedAt" in settings
assert "ConnectionPulse(quality: quality, latency: latency, history: history, checkedAt: checkedAt, compact: true)" in settings
assert "ConnectionTrace.points(history: history, latest: latency" in components
assert "reachable: quality != .offline && quality != .unknown" in components
assert "if let last = trace.last" in components and "if trace.count > 1" in components
assert ".task(id: checkedAt)" in components and "guard !Task.isCancelled" in components
assert "!reduceMotion" in components and "abs(Date().timeIntervalSince(checkedAt)) < 1" in components
assert "TimelineView(" not in components and "sin(" not in components
assert "quality.title" in settings and "L10n.format(\"%d мс\", $0)" in settings
print("Active server cards: all engine entrypoints, leaf-only updates, actual trace and fresh-sample pulse.")
