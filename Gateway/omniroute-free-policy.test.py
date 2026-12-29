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
assert "for priority in OmniRoutePriority.allCases" in chat and "if store.isOpenCodeFree" in chat
priority_menu = chat.split("for priority in OmniRoutePriority.allCases",1)[1].split("} else {",1)[0]
assert 'checked: store.omniRouteMode(currentSession.model) == priority' in priority_menu
assert 'enabled: store.omniRoutePriorityReady(priority)' in priority_menu
assert 'guard chatMenuScope == scope' in priority_menu
assert 'applyModelSelection(store.omniRouteRef(priority))' in priority_menu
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
# Startup uses the same single card and horizontal spinner for each ordered stage.
registry = read("Sources/Stores/EngineRegistry.swift")
startup = workspace.split("private var startup:", 1)[1].split("private func monitorConnection", 1)[0]
connect = workspace.split("private func connect() async", 1)[1].split("struct OpenCodeTabs", 1)[0]
banner = registry.split("struct EngineWakeBanner:", 1)[1].split("struct EngineConnectionRows:", 1)[0]
assert startup.count("EngineWakeBanner()") == 1 and "store.omniRouteSettingUp" not in startup
assert "case .settingUpOmniRoute:" in registry and "Подключаем OmniRoute…" in registry
assert connect.index("report(.settingUpOmniRoute") < connect.index("await store.ensureManagedOmniRoute()") < connect.index("report(.loading") < connect.index("await store.refreshAll()")
assert "HStack(spacing: 9)" in banner and banner.index("ProgressView()") < banner.index("Text(verbatim: status.title)")

assert 'OMNIROUTE_SERVER_HOST: "127.0.0.1"' in bootstrap and 'REQUIRE_API_KEY: "true"' in bootstrap and "ownsListener(marker)" in bootstrap
assert '"/api/auth/login"' in bootstrap and '"/api/keys"' in bootstrap and 'privateWrite(file, JSON.stringify({ key }))' in bootstrap
assert "SecureField" in models and "addOmniRouteAccount" in models
# Connected provider cards precede the rest without affecting search or route priority.
assert "let connectedIDs = Set(connections.map(\\.provider))" in models
assert "return matches.filter { connectedIDs.contains($0.id) }" in models
assert "+ matches.filter { !connectedIDs.contains($0.id) }" in models
assert "ForEach(filtered)" in models and "connections.removeAll { $0.id == account.id }" in models
assert 'if connected {' in models and 'Image(systemName: "checkmark.circle.fill")' in models
assert 'if !connected {' in models and 'Text(verbatim: connection.name)' not in models
assert '.swipeActions(edge: .trailing, allowsFullSwipe: false)' in models
assert 'Button { removing = provider }' in models and 'presenting: removing' in models
assert 'ForEach(accounts)' in models and 'await disconnect(account)' in models
assert '.swipeActions(edge: .leading, allowsFullSwipe: false)' in models


assert "omniRoutePriorityReady(mode)" in verify and "omniRouteFreeAccountsConfirmed" in store
assert "maximumOutputTokens = 4096" in profiles
assert 'limit["output"] = maximumOutputTokens' in profiles and "hasSafeOutputLimit(model)" in profiles
assert "OmniRoutePriority.cappedModel(model)" in verify and "writeProviderConfig(root" in verify
assert "let output = model.limit?.output" in verify
assert 'return (mode.rawValue, OmniRoutePriority.cappedModel(model))' in store
assert 'record.models.allSatisfy' in store and "OmniRoutePriority.hasSafeOutputLimit(model)" in store
assert '"opened-client-identity"' in store and "Telegram is an optional integration, not this conversation channel." in store
assert "opened.omniroute.credentials." in store and "saveOmniRouteAccounts" in store
assert "writeFileData(path: path, data: Data(key.utf8))" in client and "privateRead(staging)" in bootstrap
assert "OmniRoutePriority.normalizedEndpoint(record.baseURL) == record.baseURL" in vault
print("OmniRoute FREE: separate profile, five priorities, scoped URL/key, fail-closed model flow, automatic local setup and secure provider keys")
