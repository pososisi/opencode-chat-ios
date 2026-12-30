from pathlib import Path
r=Path(__file__).resolve().parents[1]
read=lambda path:(r/path).read_text()
e=read('Sources/Views/EnsembleMemberConnectionView.swift')
c=read('Sources/Views/ClaudeAccountLoginView.swift')
g=read('Sources/Network/CodexGateway.swift')
m=read('Sources/Views/CodexModelsView.swift')
steel=read('Sources/Views/SteelBrowserCard.swift')
manual=read('Sources/Views/SteelManualBrowser.swift')
assert 'else if current { startAction { try await cancelLogin(); if attempt == nil { dismiss() } } }' in e+c
assert 'else { abandonPrompt = true }' in e
assert 'else { showAbandonConfirmation = true }' in c
assert '@Published private(set) var isNetworkActive' in g
assert 'ensembleScope + "|" + String(scenePhase == .active) + "|" + String(api.isNetworkActive)' in m
# Ensemble's role tabs replace the team-list visibility screen. Selecting a
# valid ordered pair explicitly exposes that exact pair; never fall back to
# a hidden/other team or change the opposite role implicitly.
assert 'ensembleRoleCandidates.contains(where: { $0.id == team.id })' in m
assert 'if !api.visibleIDs.contains(team.id) { api.setModelVisible(team.id, true) }' in m
assert 'opposite == nil || $0.members[1 - ensembleRoleIndex] == opposite' in m
assert 'ensembleEngineCard(candidates)' in m and 'Выбрать движок' not in m
assert 'let matches = availableProviders.filter { query.matches([$0.id, $0.name, $0.baseURL]) }' in e
assert 'CatalogSearchRow(text: $search' in e and 'ForEach(matches)' in e
assert 'openCodeModelRows' not in e and 'ensemble/opencode/modelSelect' not in e
assert 'guard current, !busy, !providerSaved' in e and 'CustomKeySaveButton(enabled: providerCanSave, busy: busy)' in e
assert 'guard id == target.providerID' in e
assert '.task(id: String(scenePhase == .active) + "|" + String(api.isNetworkActive))' in e+c
assert 'manualChrome.disabled(controlBusy || manual.changingTab || manual.dialog != nil)' in steel
assert '!controlBusy, !manual.changingTab' in steel
assert '@Published private(set) var changingTab = false' in manual
assert 'guard !changingTab, !finishing' in manual and 'guard connected, !changingTab, !finishing' in manual
assert 'try checkAttachment()' in manual and 'generation == stamp, socket != nil, !finishing' in manual
assert 'if let dialogTask { await dialogTask.value }' in manual and 'dialogTask == nil' in manual
assert 'guard dialog != nil, connected, !finishing, dialogTask == nil' in manual
assert 'manual.dialog == nil else { return }' in steel
assert 'guard !changingTab, !finishing, dialog == nil' in manual
assert 'guard connected, !changingTab, !finishing, dialog == nil' in manual
print('Button action audit: offline exits, scoped refresh, model search, visibility and Steel handoff fences')
