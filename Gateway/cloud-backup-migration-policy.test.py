"""Check one-click, same-engine migration and archive-scoped Keychain routing."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
read = lambda path: (root / path).read_text()
view = read("Sources/Views/CloudMemorySettings.swift")
picker = read("Sources/Views/ServicePicker.swift")
rec = read("Sources/Cloud/KeychainRecovery.swift")
backup = read("Sources/Cloud/PortableServerBackup.swift")
store = read("Sources/Stores/AppStore.swift")
vault = read("Sources/Network/KeychainStore.swift")
assert "restoreKeychainBackup()" not in picker
assert 'if entry.kind == current?.kind' in view and 'restore(entry)' in view
card = view.split('ForEach(entries)', 1)[1].split('if busy ||', 1)[0]
assert 'confirmRestore = true' not in card
restore = view.split('private func restore(_ entry:', 1)[1].split('private func run(', 1)[0]
assert 'entry?.kind == profile.kind' in restore and 'info.kind == profile.kind' in restore
assert 'info.kind == entry.kind, info.profileID == entry.profileID' in restore
assert restore.index('restoreArchiveCredentials') < restore.index('PortableServerBackup.restore(')
assert 'Ключи этой копии недоступны в Keychain' in restore
assert 'Не все ключи удалось восстановить' in restore
assert 'meta.kind == target.kind' in rec and 'marker.profileID == meta.profileID, marker.kind == meta.kind' in rec
assert 'sourceScope = original?.storageScope ?? meta.profileID.uuidString' in rec
assert 'credentialScope: sourceScope, archiveRestore: true' in rec
assert 'meta.keychainSnapshot == true' in rec
assert 'snapshot(backupID: backupID, profile: profile)' in backup and 'keychainSnapshot: true' in backup
assert 'updateSharedDefault: false' in rec and 'if updateSharedDefault, self.key(name) == nil' in vault
assert 'Set(ProviderKeyVault.records(scope: scope).map(\\.id)) == Set(marker.providers)' in rec
assert 'marker.integrations.allSatisfy' in rec and 'marker.hasAliases' in rec
assert 'opened.engine.credentials.' not in rec # never copy connection secrets or OAuth sessions
assert 'SharedIntegrationCredentials.savedServerKey(name, sourceScope: scope)' in rec
assert 'SharedIntegrationCredentials.savedServerAccount(name, sourceScope: scope)' in rec
assert 'ProviderKeyVault.remove(scope: source.storageScope' not in rec
for method in ['ensemble/codex/providerSave','ensemble/claude/apiSave','ensemble/opencode/providerSave','loginClaudeAPIKey','saveProvider','saveHermesProvider','restoreProviderKeys']:
    assert method in rec
assert 'try await client.createCredential(integrationID: item.integrationID' in store
assert 'activate: !live.contains' in store
assert 'scope == storageScope || URLComponents(string: saved.baseURL)?.scheme == "https"' in store
assert 'opened.backup.integration.' in vault
assert 'KeychainRecovery.snapshot' in backup
print("Migration: one-click, exact engine and source archive, separate Keychain snapshot, six engines, no connection token transfer")
