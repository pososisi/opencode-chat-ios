from pathlib import Path
r=Path(__file__).resolve().parents[1]
s=(r/'Sources/Views/ClaudeAccountLoginView.swift').read_text()
g=(r/'Sources/Network/CodexGateway.swift').read_text()
root=(r/'Sources/Views/RootView.swift').read_text();pick=(r/'Sources/Views/ServicePicker.swift').read_text();settings=(r/'Sources/Views/CodexTabs.swift').read_text();ensemble=(r/'Sources/Views/EnsembleMemberConnectionView.swift').read_text()
assert 'case standalone, ensemble' in s and '"ensemble/claude/" : "claude/auth/"' in s
assert 'originalScope == api.nativeAuthScope' in s and 'api.engineID == route.engine' in s
assert 'api.call(method, params, allowWakeRetry: false)' in s
assert 'url.host == "claude.ai"' in s and 'url.percentEncodedPath == "/oauth/authorize"' in s
assert 'url.port == nil, url.user == nil, url.password == nil, url.fragment == nil' in s
assert 'SecureField(t("Код подтверждения"' in s and 'let submitted = code; code = ""' in s
assert 'route.prefix + "loginStart", ["confirmed": true]' in s
assert 'route.prefix + "loginStatus", ["loginId": id]' in s
assert 'route.prefix + "loginSubmit", ["loginId": id, "code": submitted, "confirmed": true]' in s
assert 'route.prefix + "loginCancel", ["loginId": id, "confirmed": true]' in s
assert 'for _ in 0..<300' in s and '.task(id: pollKey)' in s
assert 'loginStart' not in s.split('.task(id: String(scenePhase == .active)',1)[1].split('private func startAction',1)[0]
assert 'UserDefaults' not in s and 'KeychainStore' not in s and 'ProviderKeyVault.save' not in s
assert 'api.removeClaudeAPIKey(refresh: false)' in s and '"ensemble/claude/apiRemove", ["confirmed": true]' in s
assert 'claude/auth/loginCapabilities' in g and g.index('call("claude/auth/loginCapabilities"') < g.index('guard status["loggedIn"]')
assert '!suppressClaudeKeyRestore, !claudeAccountLoginPresented' in g
assert 'preferClaudeAccount: Bool = false' in g and 'requireClaudeAccount: engine == "claude" && preferClaudeAccount' in g
assert 'preferClaudeAccount: destination == .claude && !useClaudeAPI' in pick
assert 'if requireClaudeAccount && actual == "claude" { return false }' in g
assert g.count('guard nativeAuthScope == receiptScope, !Task.isCancelled') >= 3
assert 'ProviderKeyVault.remove(scope: receiptProfile, id: "claude-api")' in g
assert 'if !receiptProfile.isEmpty || diagnosticsProfileID != nil' in g
assert 'claudeAccountLoginPresented' in root and 'ClaudeAccountLoginView(api: gateway, route: .standalone)' in root
assert 'ClaudeAccountLoginView(api: gateway, route: .standalone)' in pick and 'gateway.presentClaudeAccountLogin()' in pick
assert 'api.presentClaudeAccountLogin()' in settings
assert 'accountLogin: entry["accountLogin"] as? Bool == true' in ensemble and 'ClaudeAccountLoginView(api: api, route: .ensemble)' in ensemble
print('Claude native account login: explicit scoped browser flow for standalone/Ensemble, code not persisted, confirmed API removal, foreground status/cancel and startup entrypoints')
