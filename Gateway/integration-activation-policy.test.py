"""Client-side broker contract; actual namespace tests live in integration-isolator.test.py."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
read=lambda p:(root/p).read_text()
source=read("Sources/Models/ManagedIntegrationActivation.swift")
assert "integration-isolator.py" in source and "enabled.map" in source
assert "OPENED_INTEGRATION_INSTALLED" in source and "OPENED_ISOLATION" in source
assert "launcherScript" not in source and "referenceScript" not in source
for file,kind in [("GraphifySettings.swift",".graphify"),("BrowserDevelopmentCLISettings.swift",".browser(tool)"),("CLIHubSettings.swift",".cli(tool)")]:
    view=read("Sources/Views/"+file)
    assert "ManagedIntegrationToggle(activation: "+kind in view and view.index("IntegrationDetailHeader")<view.index("ManagedIntegrationToggle")
# Built-in reference catalog has no activation UI. Obsidian creation lives in chat, not settings.
assert 'ManagedIntegrationToggle' not in read("Sources/Views/AgentSkillsSettings.swift")
obsidian=read("Sources/Views/ObsidianSettings.swift")
assert 'ManagedIntegrationToggle' not in obsidian and 'Create project book' not in obsidian and '.refreshable { if connected && !busy { await check() } }' in obsidian
assert 'name == "xtool"' in source
assert 'api.egmNativeSupported && api.integrationIsolationSupported && canToggle' in read("Sources/Views/AgentSkillsSettings.swift")
server=read("Gateway/server.mjs")
assert "referenceIntegrationDisabled('egm-review'" not in server
view=read("Sources/Views/ManagedIntegrationToggle.swift")
assert "EngineRegistry.shared.activeProfile?.id == profileID" in view
assert "allowWakeRetry: false" in view and "actual.enabled == wanted" in view
xtool=read("Sources/App/OpenCodeXtool.swift")
assert r'integration-state/\(engine)/xtool.disabled' in xtool and 'echo @integrationDisabled; exit 4' in xtool
assert "referenceIntegrationDisabled('xtool',openedEngine)" in read("Gateway/server.mjs")
assert '.reference("xtool", engine: activationEngine)' in read("Sources/Views/XtoolSettingsView.swift")
print("Managed integration toggle, scoped broker and xtool gate verified")
