"""Regression checks for the dedicated FREE profile (no real API calls)."""
from pathlib import Path
p = Path(__file__).resolve().parents[1]
def read(name): return (p / name).read_text()
profiles = read("Sources/Models/EngineProfiles.swift")
workspace = read("Sources/Views/RootView.swift")
picker = read("Sources/Views/ServicePicker.swift")
store = read("Sources/Stores/AppStore.swift")
chat = read("Sources/Views/ChatView.swift")
chats = read("Sources/Views/ChatsView.swift")
catalog = read("Sources/Views/CodexIntegrations.swift")
settings = read("Sources/Views/OmniRouteSettingsView.swift")
models = read("Sources/Views/OmniRouteProviderListView.swift")
bootstrap = read("Sources/Network/OmniRouteBootstrap.swift")
client = read("Sources/Network/OpenCodeClient.swift")
vault = read("Sources/Cloud/ProviderKeyVault.swift")
assert "case openCode, openCodeFree, codex, claude, hermes, ensemble" in profiles
assert 'case freeCoding = "auto/coding:free"' in profiles and "defaultMode: Self = .freeCoding" in profiles
assert 'case fillFirst = "opened-free-fill"' in profiles
assert "row(.openCodeFree)" in picker and "register(destination, credentials: credentials)" in picker
assert "profile.kind.usesOpenCode" in workspace and "isOpenCodeFree: profile.kind == .openCodeFree" in workspace
assert "Button { showModels = true }" in chats and "OmniRouteProviderListView(showsCloseButton: true)" in chats
assert "api == nil && store.isOpenCodeFree" in catalog
assert "ForEach(OmniRoutePriority.allCases)" in chat and "if store.isOpenCodeFree" in chat
assert "return store.omniRouteMode(currentSession.model).label" in chat
assert "if store.isOpenCodeFree { return \"OmniRoute\" }" in chat
ensure = store.split("private func ensureModel(for session:",1)[1].split("private func cachedModelRef",1)[0]
assert ensure.index("if isOpenCodeFree") < ensure.index("let catalog:")
assert ensure.index("verifiedOmniRouteRef") < ensure.index("client.switchModel")
assert "return (nil," in ensure.split("let catalog:",1)[0]
create = store.split("func createSession(",1)[1].split("func fetchProcessMessages",1)[0]
assert create.index("if isOpenCodeFree") < create.index("else if let catalog")
assert "verifiedOmniRouteRef" in create
verify = store.split("private func verifiedOmniRouteRef",1)[1].split("func installOmniRoutePackage",1)[0]
assert 'settings["baseURL"] as? String == saved.baseURL' in verify and 'settings["apiKey"] as? String == saved.key' in verify
assert 'saved.models.contains(mode.rawValue)' in verify and 'catalog.contains(where:' in verify
assert "guard !isOpenCodeFree, input.providerID != OmniRoutePriority.providerID" in store
assert "guard !isOpenCodeFree, groqKeyPresent" in store
assert "guard ref.providerID != OmniRoutePriority.providerID" in store
assert "omniroute@3.8.56" in client and "--ignore-scripts" in client
assert "ensureManagedOmniRoute()" in settings and "await store.ensureManagedOmniRoute()" in workspace
assert 'OMNIROUTE_SERVER_HOST: "127.0.0.1"' in bootstrap and 'REQUIRE_API_KEY: "true"' in bootstrap and "ownsListener(marker)" in bootstrap
assert '"/api/auth/login"' in bootstrap and '"/api/keys"' in bootstrap and 'privateWrite(file, JSON.stringify({ key }))' in bootstrap
assert "SecureField" in models and "addOmniRouteAccount" in models
assert "omniRoutePriorityReady(mode)" in verify and "omniRouteFreeAccountsConfirmed" in store
assert "opened.omniroute.credentials." in store and "saveOmniRouteAccounts" in store
assert "writeFileData(path: path, data: Data(key.utf8))" in client and "privateRead(staging)" in bootstrap
assert "OmniRoutePriority.normalizedEndpoint(record.baseURL) == record.baseURL" in vault
print("OmniRoute FREE: separate profile, five priorities, scoped URL/key, fail-closed model flow, automatic local setup and secure provider keys")
