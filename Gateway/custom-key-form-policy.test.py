from pathlib import Path
r=Path(__file__).resolve().parents[1]
def view(n): return (r/'Sources/Views'/f'{n}.swift').read_text()
shared=view('CustomKeyForm')
oc=view('CustomProviderView')
codex=view('CodexModelsView')
ensemble=view('EnsembleMemberConnectionView')
tabs=view('CodexTabs')
slug=(r/'Sources/Models/CustomProviderIdentifier.swift').read_text()
network=(r/'Sources/Network/CodexGateway.swift').read_text()
store=(r/'Sources/Stores/AppStore.swift').read_text()

assert 'struct CustomKeyField<Content: View>' in shared
assert 'struct CustomKeyFormSection<Content: View>' in shared and 'WelcomeAction(title: busy' in shared
assert 'CustomKeySaveButton(enabled: canSave' in oc and 'CustomKeySaveButton(enabled: canSave' in codex
assert '.navigationTitle(Text(verbatim: "Custom Key"))' in oc and shared
assert 'keyOnly ? L10n.text("API-ключи") : "Custom Key"' in codex
assert 'return "Custom Key"' in ensemble
assert 'ID провайдера' not in oc and 'ID провайдера' not in ensemble
assert 'didEditProviderID' not in ensemble and 'didEditID' not in oc
assert 'existing?.providerID ?? CustomProviderIdentifier.unique' in oc
assert 'Set(store.providers.map(\\.id)).union([OmniRoutePriority.providerID])' in oc
assert 'if updatingOpenCode || providerPreset != nil { return providerID }' in ensemble
assert 'CustomProviderIdentifier.unique(name: providerName, occupied: knownProviderIDs)' in ensemble
assert 'knownProviderIDs = Set(rows.compactMap' in ensemble
assert 'guard id == target.providerID' in ensemble
for token in ('applyingTransform(.toLatin', '.diacriticInsensitive', 'joined(separator: "-")', 'prefix(80)', 'while unavailable.contains(candidate)', '"opened-omniroute"', '"openai"', '"chatgpt"'):
    assert token in slug, token
# Do not convert server-issued Codex/Hermes IDs to client slugs.
assert 'id: editingID' in codex and 'params["id"] = id ?? "new"' in network
assert '"id": id ?? "new"' in network
assert '(!editing && previous == nil && !self.providers.contains' in store
assert 'editing, settings["baseURL"] as? String != baseURL' in store
assert 'key.isEmpty { return sameProviderEndpoint(originalProviderURL' in ensemble
assert 'ProviderModelSuggestions(baseURL: baseURL' in oc and codex and ensemble
assert 'anthropic_messages" ? .anthropic : .openAI' in codex
# The stable native choice menu replaced the per-option labels.
assert 'options: existing?.runtime == .preserve ? [.preserve, .chatCompletions, .responses] : [.chatCompletions, .responses]' in oc
assert 'optionTitle: { (option: CustomProviderRuntime) in option.title }' in oc
assert 'isSelected: { runtime == $0 }, select: { runtime = $0 }' in oc
assert 'selectionLimit: 1, codexRules: true' in ensemble
assert 'selectionLimit: 32' in ensemble
assert 'ClaudeCustomKeyView(api: api)' in codex and tabs
assert 'try await api.loginClaudeAPIKey(secret)' in shared
assert 'key.hasPrefix("sk-ant-api")' in network
assert 'showClaudeAPIForm' in tabs
assert 'OmniRouteProviderListView(showsCloseButton: true)' in view('ChatsView')
assert 'guard !isOpenCodeFree, input.providerID != OmniRoutePriority.providerID' in store
print('Custom Key: shared compact form + bottom Save, all engine routes, fixed identity and collision-safe slug, protocol/discovery, official Anthropic key only')
