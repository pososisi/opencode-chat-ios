from pathlib import Path
source=(Path(__file__).resolve().parents[1]/"Sources/Views/PluginCatalogViews.swift").read_text()
detail=source.split("private struct CodexPluginDetail: View {",1)[1].split("/// Exact read-only",1)[0]
assert "activationUnverified = false" in detail
assert "if activationUnverified {" in detail and "State not confirmed" in detail
assert "observedEnabled = nil" in detail
assert "activationConnectionReady" in detail and "EngineRegistry.shared.activeProfile?.id == profileID" in detail
assert "api.isNetworkActive" in detail and "api.ready" in detail
assert detail.count("allowWakeRetry: !activation")==2
assert detail.count("guard current() else { throw CancellationError() }")>=3
assert 'if !activation { complete = true }' in detail
assert 'actual == (actualAction == "enable")' in detail
assert 'invalidateActivation()' in detail.split('status = pluginStateText("timeout")',1)[1]
print("Native plugin toggle: unknown state fenced, verified readback, no wake retries, active profile scope")
