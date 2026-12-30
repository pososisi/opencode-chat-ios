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
for feature in ['deviceAuth','apiKey','catalog','providerSave','providerEdit']:
    assert 'capability?.'+feature+' == true' in s
assert 'ensemble/codex/loginStart' not in s.split('.task(id: String(scenePhase == .active)',1)[1].split('private var codexContent:',1)[0]
assert '"ensemble/codex/loginStart", ["confirmed": true]' in s
assert '"ensemble/codex/loginStatus", ["loginId": id]' in s and '"ensemble/codex/loginCancel", ["loginId": id, "confirmed": true]' in s
assert 'https://auth.openai.com/codex/device' in s and 'verificationUrl' in s
assert 'attempt = LoginAttempt(id: id, code: code)' in s and 'case "authenticated":' in s
assert '.interactiveDismissDisabled(busy || attempt != nil)' in s and 'attempt = nil; claudeKey = ""; providerKey = ""' in s
assert '.onChange(of: sameMemberScope)' in s and '.onChange(of: current)' not in s
assert '.task(id: loginPollKey)' in s and 'if busy || !api.isNetworkActive { continue }' in s
assert 'SecureField("sk-ant-api…", text: $claudeKey)' in s and 'SecureField(t("API-ключ"' in s
assert 'claudeKey = ""\n                startAction' in s and 'providerKey = ""\n        if let preset = providerPreset, preset.native' in s
assert 'ensemble/claude/apiSave' in s and 'ensemble/claude/apiRemove' in s and 'ensemble/claude/apiStatus' in s
assert 'result["configured"] as? Bool == true' in s and 'result["configured"] as? Bool == false' in s
assert 'ensemble/opencode/catalog' in s and 'ensemble/opencode/providerSave' in s
assert 'ensemble/opencode/modelSelect' not in s
assert 'openCodeManagement' not in s and 'openCodeModelRows' not in s
assert 'ProviderModelSuggestions(baseURL: baseURL' in s
assert 'UserDefaults' not in s and 'KeychainStore' not in s
assert 'ProviderKeyVault.save(scope: api.profileScope' in s and 'ProviderKeyVault.remove(scope: api.profileScope' in s
assert 'ensemble-codex-responses' in s and 'ensemble-claude-api' in s and 'ensemble-opencode-' in s
assert 'ensemble/codex/providerStatus' in s and 'ensemble/codex/providerSave' in s and 'ensemble/codex/providerUseChatGPT' in s
assert 'codexProviderMode == "chatgpt"' in s and 'codexCustomKey = ""' in s
assert 'for _ in 0..<300' in s
assert 'ProviderModelSuggestions(baseURL: codexCustomURL' in s and 'selectionLimit: 1, codexRules: true' in s
assert 'sameProviderEndpoint(exactURL, submitted: address)' in s
assert 'ProviderKeyVault' not in s.split('private func applyLoginResult',1)[1].split('private func cancelLogin',1)[0]
assert 'saveLocalKey' not in s.split('private var codexDeviceContent:',1)[1].split('private var claudeContent:',1)[0]
assert 'try await api.connect' not in s and 'api.check()' not in s
assert 'fallbackContent' in s
# The "+" chooser opens separate screens rather than dumping an old list on
# top of an editor. The same direct form is used for a selected catalogue
# provider and the single existing provider selected by its ellipsis.
assert 'let mode: EnsembleMemberConnectionMode' in s and 'let providerID: String?' in s
assert 'mode.rawValue + "|" + (providerID ?? "")' in s
picker=s.split('private var providerPicker:',1)[1].split('private var canRetainProviderKey:',1)[0]
assert 'availableProviders.filter { query.matches([$0.id, $0.name, $0.baseURL]) }' in picker
assert 'CatalogSearchRow(text: $search' in picker
assert 'providerID = preset.id; providerName = preset.name' in picker
assert 'baseURL = preset.baseURL; providerModels = ""; providerKey = ""' in picker
assert 'showProviderEditor = true' in picker
form=s.split('private var openCodeEditor:',1)[1].split('private var fallbackContent:',1)[0]
assert 'CustomKeyFormSection' in form and 'CustomKeyField(' in form
assert 'ModelProviderEditorHeading' not in form and 'openCodeManagement' not in form
assert 'DisclosureGroup' not in form and 'ForEach(matchingProviders)' not in form
assert 'SecureField(canRetainProviderKey' in form
assert 'Text(verbatim: providerID)' not in form and 'ID провайдера' not in form and 'resolvedProviderID' in s
assert form.count('CustomKeySaveButton(enabled: providerCanSave, busy: busy)') == 1
assert 'ProviderModelSuggestions(baseURL: baseURL' in form and 'selectionLimit: 32' in form
codex_form=s.split('private var codexCustomContent:',1)[1].split('private var codexDeviceContent:',1)[0]
assert 'ModelProviderEditorHeading' not in codex_form and 'HTTPS · Responses API' in codex_form
assert codex_form.count('CustomKeySaveButton(enabled: codexCustomCanSave, busy: busy)') == 1
assert 'ToolbarItem(placement: .confirmationAction)' not in s
refresh=s.split('private func refresh() async throws',1)[1].split('private func refreshMemberState()',1)[0]
assert 'if updatingOpenCode {' in refresh and 'try await refreshOpenCodeProviderDetails()' in refresh
assert 'else if capability?.catalog == true' in refresh and 'if mode == .providers' in refresh
assert 'try await refreshOpenCodeCatalog()' in refresh
catalog=s.split('private func refreshOpenCodeCatalog()',1)[1].split('private func refreshOpenCodeProviderDetails()',1)[0]
assert 'availableProviders' in catalog and 'configuredIDs' in catalog
assert 'selectedModel' not in catalog and 'openCodeModelRows' not in catalog
details=s.split('private func refreshOpenCodeProviderDetails()',1)[1].split('private func submitProvider()',1)[0]
assert 'let id = target.providerID' in details
assert '"ensemble/opencode/providerDetails", ["providerID": id]' in details
assert 'result["providerID"] as? String == id' in details
assert 'providerKey = ""; originalProviderURL = address' in details
assert 'result["key"]' not in details
can_save=s.split('private var providerCanSave:',1)[1].split('private func startAction',1)[0]
assert 'id == target.providerID' in can_save
assert 'if key.isEmpty { return sameProviderEndpoint(originalProviderURL, submitted: address) }' in can_save
save=s.split('private func submitProvider()',1)[1].split('private func sameProviderEndpoint',1)[0]
assert 'target.providerID == id' in save and 'updating ? "ensemble/opencode/providerUpdate" : "ensemble/opencode/providerSave"' in save
assert '"key": key, "confirmed": true' in save
assert 'sameProviderEndpoint(exactURL, submitted: address)' in save and 'confirmedModels == models' in save
assert 'if !key.isEmpty' in save and 'ProviderKeyVault.records(scope: api.profileScope)' in save
assert 'saveLocalKey(id: vaultID' in save and 'if errorText == nil { dismiss() }' in save
assert 'providerSaved = true' in save and '!providerSaved' in can_save
gateway=(r/'Gateway/server.mjs').read_text()
diagnostics=(r/'Sources/Stores/DiagnosticsStore.swift').read_text()
owner_route=next(line for line in gateway.splitlines()
                 if "openedEngine==='ensemble' && loggedIn && ['ensemble/roleModels'" in line)
for method in ('ensemble/opencode/providerDetails','ensemble/opencode/providerUpdate'):
    assert method in owner_route and method in diagnostics
    assert method in gateway.split('function recordDiagnostic',1)[0]
assert 'nativeProviderSave' in s and 'preset.native' in s and '.disabled(!supported)' in picker
assert 'providerCatalogSource == "presets"' in picker and 'credentialMode' in s
assert '"native": true, "confirmed": true' in save and 'ensemble-opencode-native' in save
print('Ensemble native member setup: scoped routes, direct searchable presets, pure forms/single Save, exact safe edits, key redaction, explicit confirmation and automatic return')
