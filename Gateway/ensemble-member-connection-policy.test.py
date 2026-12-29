from pathlib import Path
r=Path(__file__).resolve().parents[1]
s=(r/'Sources/Views/EnsembleMemberConnectionView.swift').read_text()
menu=(r/'Sources/Views/CodexModelsView.swift').read_text()
assert 'EnsembleMemberConnectionView(api: api, target: target' in menu
assert 'target.scope == api.profileScope + "|" + api.menuReceiptScope' in s and 'sameMemberScope && api.isNetworkActive && scenePhase == .active' in s
assert 'target.team == api.model' in s and '["main", "reviewer"].contains(target.role)' in s
assert 'members[target.role == "main" ? 0 : 1] == target.program' in s
assert 'team: api.model, role: ensembleRoleTab.rawValue' in menu
assert 'guard current, !Task.isCancelled else { throw CancellationError() }' in s
assert 'api.call(method, params, allowWakeRetry: false)' in s
assert 'ensemble/memberCapabilities' in s and 'result["managed"] as? Bool == true' in s
for feature in ['deviceAuth','apiKey','catalog','providerSave','modelSelect']:
    assert 'capability?.'+feature+' == true' in s
assert 'ensemble/codex/loginStart' not in s.split('.task(id: String(scenePhase == .active)',1)[1].split('private var codexContent:',1)[0]
assert '"ensemble/codex/loginStart", ["confirmed": true]' in s
assert '"ensemble/codex/loginStatus", ["loginId": id]' in s and '"ensemble/codex/loginCancel", ["loginId": id, "confirmed": true]' in s
assert 'https://auth.openai.com/codex/device' in s and 'verificationUrl' in s
assert 'attempt = LoginAttempt(id: id, code: code)' in s and 'case "authenticated":' in s
assert '.interactiveDismissDisabled(busy || attempt != nil)' in s and 'attempt = nil; claudeKey = ""; providerKey = ""' in s
assert '.onChange(of: sameMemberScope)' in s and '.onChange(of: current)' not in s
assert '.task(id: loginPollKey)' in s and 'if busy || !api.isNetworkActive { continue }' in s
assert 'ClaudeAPIKeyField(key: $claudeKey)' in s and 'SecureField(t("API-ключ"' in s
assert 'claudeKey = ""\n                startAction' in s and 'providerKey = ""\n        startAction' in s
assert 'ensemble/claude/apiSave' in s and 'ensemble/claude/apiRemove' in s and 'ensemble/claude/apiStatus' in s
assert 'result["configured"] as? Bool == true' in s and 'result["configured"] as? Bool == false' in s
assert 'ensemble/opencode/catalog' in s and 'ensemble/opencode/modelSelect' in s and 'ensemble/opencode/providerSave' in s
assert 'result["selectedModel"] as? String == model.id' in s and 'modelID.hasPrefix(id + "/")' in s
assert 'ProviderModelSuggestions(baseURL: baseURL' in s
assert 'UserDefaults' not in s and 'KeychainStore' not in s
assert 'ProviderKeyVault.save(scope: api.profileScope' in s and 'ProviderKeyVault.remove(scope: api.profileScope' in s
assert 'ensemble-codex-responses' in s and 'ensemble-claude-api' in s and 'ensemble-opencode-' in s
assert 'ensemble/codex/providerStatus' in s and 'ensemble/codex/providerSave' in s and 'ensemble/codex/providerUseChatGPT' in s
assert 'codexProviderMode == "chatgpt"' in s and 'codexCustomKey = ""' in s
assert 'for _ in 0..<300' in s and 'reportedSelection' in s
assert 'ProviderModelSuggestions(baseURL: codexCustomURL' in s and 'selectionLimit: 1, codexRules: true' in s
assert 'sameProviderEndpoint(exactURL, submitted: address)' in s
assert 'ProviderKeyVault' not in s.split('private func applyLoginResult',1)[1].split('private func cancelLogin',1)[0]
assert 'saveLocalKey' not in s.split('private var codexDeviceContent:',1)[1].split('private var claudeContent:',1)[0]
assert 'try await api.connect' not in s and 'api.check()' not in s
assert 'fallbackContent' in s
print('Ensemble native member setup: scoped RPCs, capability gating, transient OAuth code/secure input, explicit confirmation and local catalog')
