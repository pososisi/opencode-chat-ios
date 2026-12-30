"""Regression checks for cloud backup ownership and retry isolation."""
from pathlib import Path
import re
root = Path(__file__).resolve().parents[1]
read = lambda path: (root / path).read_text()
model = read("Sources/Models/EngineProfiles.swift")
kinds = re.search(r'case openCode, openCodeFree, codex, claude, hermes, ensemble', model).group().removeprefix("case ").split(", ")
assert len(kinds) == 6
view = read("Sources/Views/CloudMemorySettings.swift")
recovery = read("Sources/Cloud/KeychainRecovery.swift")
automatic = read("Sources/Cloud/AutomaticCloudBackup.swift")
portable = read("Sources/Cloud/PortableServerBackup.swift")
mega = read("Sources/Cloud/MegaCloudController.swift")
router = read("Sources/Views/RootView.swift")
# Group from persisted engine type; never infer from mutable profile name.
assert 'ForEach(EngineKind.allCases, id: \\.self)' in view
assert 'mega.backups.filter { $0.kind == kind }' in view
assert '$0.id == entry.profileID && $0.kind == entry.kind' in view
assert 'mega.hasLoadedBackupIndex, let profile = current' in view
assert '$0.profileID == profile.id && $0.kind == profile.kind' in view
assert 'if entry.kind == current?.kind' in view and 'restore(entry)' in view
assert 'info.kind == entry.kind, info.profileID == entry.profileID' in view
assert 'guard info.kind == profile.kind' in view
assert 'meta.kind == profile.kind' in portable
assert portable.count('KeychainRecovery.connected(store: store, api: api, profile: profile)') >= 3
identity = recovery.split('static func connected(', 1)[1].split('static func save(', 1)[0]
for guard in ['registry.activeProfile?.id == profile.id', 'registry.activeProfile?.kind == profile.kind',
              'store.diagnosticsProfileID == profile.id', 'api.diagnosticsProfileID == profile.id',
              'api.engineID == profile.kind.rawValue',
              'store.isOpenCodeFree == (profile.kind == .openCodeFree)']:
    assert guard in identity
assert 'PortableBackupInfo(kind: profile.kind, profileID: profile.id' in portable
assert 'kind: info.kind' in mega and 'profileID: info.profileID' in mega
assert 'var next = existing' in mega
assert 'guard allowIncompleteRestore, captured, !Task.isCancelled' in recovery
assert 'guard captured else { throw' in recovery
assert 'allowIncompleteRestore: Bool = false' in recovery
assert 'allowIncompleteRestore: true' in automatic
assert 'keychainRestoreIncomplete: !restored' in automatic
assert 'guard eligible(request) else { return false }' in automatic
assert 'backupScheduled = autoBackup.schedule(' in router
assert 'hasLoadedBackupIndex = true' in mega
assert 'email == account?.email' in mega
print("Backup ownership: six engine kinds, scoped routing, same-kind restore, retry and separate Keychain/MEGA results")
