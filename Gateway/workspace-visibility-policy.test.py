from pathlib import Path

r=Path(__file__).resolve().parents[1]
def read(name): return (r/'Sources/Views'/f'{name}.swift').read_text()
root=read('RootView')
gateway=read('CodexTabs')
settings=read('SettingsView')
visibility=read('WorkspaceVisibilitySettings')
workspace=read('WorkspaceSections')

# Reality: OpenCode/FREE use OpenCodeTabs; Codex/Hermes/Claude/Ensemble
# use the same gateway shell. Both route through the same preference.
assert 'profile.kind.usesOpenCode && opened' in root and 'OpenCodeTabs()' in root
assert '!profile.kind.usesOpenCode && gateway.ready' in root and 'CodexTabs {' in root
assert 'WorkspaceAwareTabView(selection: tabSelection)' in root
assert 'WorkspaceAwareTabView(selection: $selectedTab)' in gateway
assert 'router.selectedTab = newValue' in root
assert 'WorkspaceSections {' in root and 'WorkspaceSections {' in gateway
assert 'FilesTabView(embedsNavigation: false)' in root and 'TerminalTabView(embedsNavigation: false)' in root
assert 'CodexFiles(path:' in gateway and 'CodexConsole(directory:' in gateway
assert 'WorkspaceSettingsRow()' in settings and 'WorkspaceSettingsRow()' in gateway
assert 'NavigationLink {' in visibility and 'WorkspaceVisibilitySettings()' in visibility

# One global persistent storage key; default is false (Workspace visible).
assert 'static let disabledKey = "opened.workspace.disabled"' in visibility
assert visibility.count('@AppStorage(WorkspaceVisibilityPreference.disabledKey) private var workspaceDisabled = false') == 2
assert 'Toggle(isOn: $workspaceDisabled)' in visibility
assert '"Отключить Workspace", "Disable Workspace", "Вимкнути Workspace"' in visibility
assert 'SettingsRow(title: CatalogLanguage.text("Интерфейс", "Interface", "Інтерфейс")' in visibility
assert '.navigationTitle(Text(verbatim: CatalogLanguage.text("Интерфейс", "Interface", "Інтерфейс")))' in visibility
assert '.settingsSurface()' in visibility and '.tint(AppTheme.accent)' in visibility

# Modern API hides rather than destroys content; old iOS keeps native
# controls via conditional fallback. The two other route IDs stay stable.
modern, legacy = visibility.split('if #available(iOS 18.0, *) {',1)[1].split('} else {\n                TabView',1)
assert 'Tab(value: 0)' in modern and 'Tab(value: 2)' in modern and 'Tab(value: 4)' in modern
assert '.hidden(workspaceDisabled)' in modern and 'if !workspaceDisabled' not in modern
assert 'if !workspaceDisabled' in legacy and '.tag(0)' in legacy and '.tag(2)' in legacy and '.tag(4)' in legacy
assert 'disabled && selection == 2 ? 0 : selection' in visibility
assert 'Binding(get: { activeSelection }, set:' in visibility
assert 'selection = WorkspaceVisibilityPreference.visibleSelection($0, disabled: workspaceDisabled)' in visibility
assert '.onAppear { normalizeSelection() }' in visibility
assert '.onChange(of: workspaceDisabled) { _ in normalizeSelection() }' in visibility
assert '.onChange(of: selection) { _ in normalizeSelection() }' in visibility
assert 'if selection != activeSelection { selection = activeSelection }' in visibility
assert 'panel(files, for: .files)' in workspace and 'panel(terminal, for: .terminal)' in workspace

# Visibility is UI-only: no cancellation, file changes, network calls,
# profile mutation, manual tab-bar replacement or appearance override.
for token in ('FileManager', 'removeItem', 'cancel()', 'stop()', 'Task {', 'api.call(', 'setNetworkActive', 'UITabBarController', 'toolbar(.hidden'):
    assert token not in visibility, token
assert '.onChange(of: theme.revision)' in root and '.onChange(of: theme.revision)' in gateway
print('Workspace visibility: both engine shells, global persistent default-visible toggle, native iOS18 hidden state, legacy fallback, stable selection/route IDs, RU/UK/EN, no disk/process mutation')
