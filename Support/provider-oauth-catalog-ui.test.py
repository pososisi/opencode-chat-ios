from pathlib import Path
root = Path(__file__).resolve().parents[1]
def source(name):
    return (root / "Sources" / "Views" / name).read_text()

ordinary = source("ModelsView.swift")
assert ordinary.index('tree.item("provider.custom", "Custom Key"') < ordinary.index('tree.item("provider.oauth", "OAuth"')
assert 'if !store.isOpenCodeFree { tree.item("provider.oauth"' in ordinary
assert 'guard !store.isOpenCodeFree' in ordinary
assert 'ProviderOAuthCatalogView(scope: presentation.scope' in ordinary
free = source("OmniRouteProviderListView.swift")
assert "provider.oauthKeyHandoff && !useKey" in free
assert "store.addOmniRouteAccount(provider: provider.id, key: value, expectedScope: scope)" in free
assert "attempt.exchange(code: value, provider: provider)" in free
assert "createCustomProvider" not in free and "OpenRouterOAuthConnector" not in free
assert "ProviderOAuthCatalogView" not in free
managed = source("CodexModelsView.swift")
assert '["codex", "claude", "hermes"].contains(api.engineID)' in managed
assert managed.index('tree.item("provider.custom", "Custom Key"') < managed.index('tree.item("provider.oauth", "OAuth"')
assert 'tree.item("ensemble.oauth", "OAuth"' in managed
assert 'mode: .oauth)' in managed
assert 'ProviderOAuthCatalogView(api: api' in managed
assert 'api.presentClaudeAccountLogin()' in managed
member = source("EnsembleMemberConnectionView.swift")
assert 'ensembleTarget: target' in member
assert 'sameMemberScope ? target.id : ""' in member
assert 'onAccount: { if current { pageMode = .account } }' in member
settings = source("CodexTabs.swift")
assert settings.index('Text(verbatim: "Custom Key")') < settings.index('Text(verbatim: "OAuth")')
assert 'ProviderOAuthCatalogView(api: api' in settings
for host in (ordinary, managed, settings):
    assert '.sheet(item: $oauthPresentation' in host
    assert 'scope: presentation.scope' in host
    assert 'OAuthCatalogPresentation(scope:' in host
    assert 'showOAuthProvider' not in host and 'oauthPresentationScope' not in host
view = source("ProviderOAuthCatalogView.swift")
for path in ["ensemble/opencode/oauthCatalog", "ensemble/opencode/oauthStart", "ensemble/opencode/oauthStatus", "ensemble/opencode/oauthSubmit", "ensemble/opencode/oauthCancel", "oauth/providers", "oauth/start", "oauth/status", "oauth/complete", "oauth/cancel"]:
    assert path in view
assert 'allowWakeRetry: false' in view and 'sameScope' in view
assert 'private let expectedScope: String' in view and 'expectedScope = scope' in view
assert 'OAuthCatalogAccess.resolve' in view and 'scenePhase != .background' in view
assert 'UIApplication.shared.applicationState == .active' in view
assert '.onReceive(managedChanges)' in view and 'refreshManagedAvailability()' in view
assert 'while busy' in view and 'accessStatus' in view
assert '(!loaded || catalogIssue)' in view and '.onChange(of: managedCatalogCapabilities)' in view
assert 'guard current, selected == nil, !busy else { return }' in view
assert 'current && (ensembleDirectAvailable' in view
assert 'SecureField' in view and 'openURL(url)' in view
assert 'state.displayInstructions' in view
assert 'saveEnsembleOpenCode' in view and 'OpenRouterOAuthConnector.save' in view
# Direct login is actually presented in the shared catalog; the separate FREE
# sheet does not mutate custom providers. Both device and code handoffs expose
# cancellation, scope isolation and explicit model/key saving.
additional = source("AdditionalProviderOAuthLoginView.swift")
assert 'AdditionalProviderOAuthLoginView(provider: provider' in view
assert 'DirectOAuthCatalogPolicy.entries' in view and 'directAvailable' in view
assert 'canContinue: { directAvailable }' in view
for provider in ['NanoGPTOAuth.exchange', 'ThaiRouterOAuth.exchangeCredential', 'PollinationsOAuth.poll', 'AnyRouterOAuth.poll', 'BazaarLinkOAuth.exchange']:
    assert provider in additional
assert 'DirectOAuthSheetPolicy.accepts' in additional and 'DirectOAuthSheetPolicy.usableKey' in additional
assert 'work?.cancel()' in additional and 'generation = UUID()' in additional
assert 'ProviderModelSuggestions(baseURL: provider.baseURL, key: key' in additional
assert 'guard available, !busy, provider.validKey(key), let selected' in additional
assert 'onChange(of: currentScope())' in additional and 'onChange(of: current)' not in additional
assert 'let currentScope: () -> String' in additional and 'private var available: Bool { current && canContinue() }' in additional
assert 'Button { open(provider) }' in free and '@State private var useKey = false' in free
assert free.index('if provider.oauthKeyHandoff && !useKey') < free.index('Label("API key", systemImage: "key")')
assert 'onChange(of: sameScope)' in free and 'refreshAfterAdd(receipt, scope: scope)' in free
print("Provider OAuth UI: 6 engine entry policies verified (FREE scoped OpenRouter/BazaarLink handoff); scoped account/catalog routes")
