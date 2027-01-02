"""The same credential picker is used by every fixed-service integration.
Verify explicit local-only selection, connected/replacement availability,
and immediate per-profile capture. The Swift fixture tests actual selection
logic using an in-memory KeychainStore substitute.
"""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(path): return (root / path).read_text()
ui = read("Sources/Views/IntegrationCredentialControls.swift")
picker = ui.split("private struct IntegrationCredentialKeychainPicker:", 1)[1].split("struct IntegrationCredentialTextField:", 1)[0]
assert "if let keychainService" in ui
assert "revealed = false\n                    text = selection.key" in ui
assert "!saved" not in picker and "!connected" not in picker and "!isConnected" not in picker
assert "engines.entries.profiles.filter" in picker and "current.storageScope == profile.storageScope" in picker
assert "engines.activeProfile?.id == activeID" in picker
assert "SharedIntegrationCredentials.selectable(service, sourceScope: current.storageScope)" in picker
assert "choose(selection)" in picker
for forbidden in ("await ", "api.call", "store.", "UIPasteboard", "Text(selection.key", "Label(selection.key"):
    assert forbidden not in picker
for file, service in (("CodexIntegrations", "provider.id"), ("AgentIntegrationSettings", "name"),
                      ("AgentIntegrationSettings", '"openai"'), ("ExaSettingsView", '"exa"'),
                      ("CloudflareSettingsView", '"cloudflare"'), ("JuiceSettingsView", '"juice"')):
    source = read(f"Sources/Views/{file}.swift")
    assert "keychainService: " + service in source
    assert "SharedIntegrationCredentials.key(" not in source
    if file in ("CloudflareSettingsView", "AgentIntegrationSettings"):
        assert "?? \"\"" in source
keychain = read("Sources/Network/KeychainStore.swift")
select = keychain.split("static func selectable(",1)[1].split("private struct BackupEntry",1)[0]
assert "guard allowed.contains(name)" in select
assert "guard let item = backup(name, scope: sourceScope), !item.key.isEmpty else { return nil }" in select
assert "Selection(key: item.key, account: item.account)" in select
assert "ProviderKeyVault" not in select and "opened.agent.keys" not in select
assert "try saveBackup(key, name: name, scope: scope, account: account, updateSharedDefault: false)" in keychain
gateway = read("Sources/Network/CodexGateway.swift")
assert 'let integrationMutation = ["integration/save", "integration/delete"].contains(method)' in gateway
assert "try SharedIntegrationCredentials.saveConfirmed(key, name: name, scope: profileScope" in gateway
store = read("Sources/Stores/AppStore.swift")
for name in ('provider', '"openai"', '"exa"', '"cloudflare"', '"juice"'):
    assert f'name: {name}, scope: storageScope' in store
print("Cross-engine key selection: fixed same-service source only; available for replacement; explicit masked draft; no source-server request.")
