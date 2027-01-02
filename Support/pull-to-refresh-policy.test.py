"""Keep read-only refresh gestures native, with explicit actions unchanged."""
from pathlib import Path
root = Path(__file__).resolve().parents[1] / 'Sources' / 'Views'
def src(name): return (root / f'{name}.swift').read_text()
paths = {
    'ProviderOAuthCatalogView': 'await load()', 'VoiceSettingsView': 'store.refreshElevenLabsVoices()',
    'AzureSpeechVoiceSettings': 'await operation?.value', 'ElevenLabsVoiceSettings': 'await operation?.value',
    'GroqSettingsView': 'await refresh()', 'ExaSettingsView': 'await refreshTools()',
    'CloudMemorySettings': 'await mega.refreshBackups()', 'DiagnosticsView': 'await loadServer()',
    'CodexLimits': 'api.loadLimits(force: true)', 'GitHubSettingsView': 'await github.refreshRepos()',
    'GitHubRepoView': 'await load()', 'ToolWorkflowPicker': 'await refresh()', 'PluginCatalogViews': 'await refresh(force: true)',
    'CLIHubSettings': 'await refreshInventory()', 'GraphifySettings': 'await check()',
    'ObsidianSettings': 'await check()', 'BrowserDevelopmentCLISettings': 'await check()',
    'TelegramAccountSettings': 'await run(install: false)', 'ContextModeSettings': 'await nativeActivation(nil)',
    'Context7Settings': 'await reload()', 'OpenUIReferenceSettings': 'await reload()',
    'ClaudeAccountLoginView': 'await actionTask?.value', 'EnsembleMemberConnectionView': 'await actionTask?.value',
    'ChatView': 'await store.loadMessages(sessionID: activeID)', 'CodexDesk': 'await reload(); poll = UUID()',
    'BuildCenter': 'pullRefreshRevision = UUID()', 'XtoolSettingsView': 'watch = UUID()',
    'CLICredentialsSection': 'pullRefreshRevision = UUID()', 'AgentSkillsSettings': 'await refresh()',
    'AgentMemoryCards': 'await reload(force: true)', 'WorkspaceFileEditor': 'await load()',
    'ServerWorkspaceUpgrade': 'dismiss(); onRetry()',
}
for name, call in paths.items():
    text = src(name)
    assert '.refreshable {' in text and call in text, name
# iOS 16.0 is still the application deployment target. The newer
# SwiftUI bounce API must be guarded; old transcripts use UIKit's actual
# scroll view while the native refresh action stays installed.
for name in ['ChatView', 'CodexDesk', 'ServerWorkspaceUpgrade']:
    text = src(name)
    assert '.openedAlwaysVerticalBounce()' in text and '.scrollBounceBehavior(' not in text, name
bounce = src('OpenedPullRefresh')
assert 'func openedAlwaysVerticalBounce()' in bounce
assert '#available(iOS 16.4, *)' in bounce and 'self.scrollBounceBehavior(.always, axes: .vertical)' in bounce
observer = src('ChatScrollObserver')
assert '#unavailable(iOS 16.4)' in observer and 'scrollView.alwaysBounceVertical = true' in observer
assert all('.scrollBounceBehavior(' not in f.read_text() for f in root.glob('*.swift') if f.name != 'OpenedPullRefresh.swift')
for name in ['ChatVoiceModelMenu', 'ModelPickerView', 'CodexModelsView', 'WorkspaceFileEditor']:
    text = src(name)
    assert '"voice.refresh.' not in text and '"model.refresh"' not in text and '"files.refresh"' not in text and '"native.review.refresh"' not in text, name
for name in ['BuildResultViews','ConfirmedIntegrationCard','XtoolChatCard','XtoolImportControl','CLICredentialsSection','ManagedIntegrationToggle']:
    assert '.onChange(of: pullRefreshRevision)' in src(name), name
for name in ['GraphifySettings','BrowserDevelopmentCLISettings','TelegramAccountSettings','CLIHubSettings','XtoolSettingsView','ChatView','CodexDesk','BuildCenter']:
    assert '.environment(\\.openedPullRefreshRevision,' in src(name), name
# Website reload, explicit package upgrade, YAML configuration import and provider credential request are not list refresh.
assert 'manual.reload()' in src('SteelBrowserCard')
assert 'confirmBrowserUpdate = true' in src('CodexIntegrations') and 'updateOpenCodeSteelTool()' in src('CodexIntegrations')
assert 'Обновить из codemagic.yaml' in src('CodemagicSheets')
assert 'load(authorized: true)' in src('ProviderModelSuggestions')
assert 'api.call("integration/execute"' in src('ConfirmedIntegrationCard') and 'await poll()' in src('ConfirmedIntegrationCard')
print(f'Pull-to-refresh: {len(paths)} source surfaces, child refresh propagation and retained explicit writes verified.')
