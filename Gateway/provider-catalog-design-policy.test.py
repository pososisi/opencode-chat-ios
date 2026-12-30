#!/usr/bin/env python3
"""The ordinary OpenCode provider picker shares Ensemble's theme without changing connector semantics."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
picker = (root / 'Sources/Views/AddProviderView.swift').read_text()
search = (root / 'Sources/Views/CatalogSearch.swift').read_text()
ensemble = (root / 'Sources/Views/EnsembleMemberConnectionView.swift').read_text()
surface = (root / 'Sources/Views/IntegrationServiceRow.swift').read_text()
store = (root / 'Sources/Stores/AppStore.swift').read_text()

assert '.integrationSurface()' in picker and '.integrationSheetBackdrop()' in picker
assert '.toolbarBackground(.visible, for: .navigationBar)' in surface
assert '.safeAreaInset(edge: .top, spacing: 0)' in picker
assert 'CatalogSearchField(text: $search' in picker and 'CatalogSearchRow(text: $search' in ensemble
assert '.focused($focused)' in search and '.onSubmit { focused = false }' in search
assert 'CatalogLanguage.text("Провайдеры", "Providers", "Провайдери")' in picker
assert 'Найдено ' not in picker
assert 'Можно добавить несколько API к одному провайдеру' not in picker
assert '.frame(width: 42, height: 42)' in picker and '.frame(width: 42, height: 42)' in ensemble
assert 'Image(systemName: "server.rack")' in picker
assert '.listRowBackground(AppTheme.cardBackground)' in picker
assert 'ForEach(filteredIntegrations)' in picker
assert 'integration.name.localizedCaseInsensitiveContains(query)' in picker
assert 'integration.id.localizedCaseInsensitiveContains(query)' in picker
assert 'integration.keyLabel.localizedCaseInsensitiveContains(query)' in picker
assert 'Text("\\(integration.id) · \\(integration.keyLabel)")' in picker
assert 'store.loadIntegrations()' in picker and 'guard !hasLoaded else { return }' in picker
assert 'return integrations.filter { $0.supportsKey }' in store
assert 'SecureField(selected.keyLabel, text: $key)' in picker
assert 'store.addProvider(' in picker and 'integrationID: selected.id' in picker
print('Native provider picker: Ensemble surface, pinned shared search, complete server-provided catalog, existing credential handling')
