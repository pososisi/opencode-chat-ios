"""Check active-profile-only routing, offline safety, and compact backup UI.
No actual credentials or server access are needed for these source checks.
"""
import pathlib
root = pathlib.Path(__file__).resolve().parents[1]
recovery = (root / "Sources/Cloud/KeychainRecovery.swift").read_text()
gateway = (root / "Sources/Network/CodexGateway.swift").read_text()
keychain = (root / "Sources/Network/KeychainStore.swift").read_text()
cloud = (root / "Sources/Views/CloudMemorySettings.swift").read_text()
store = (root / "Sources/Stores/AppStore.swift").read_text()
auto = (root / "Sources/Cloud/AutomaticCloudBackup.swift").read_text()
workspace = (root / "Sources/Views/RootView.swift").read_text()
registry = (root / "Sources/Stores/EngineRegistry.swift").read_text()
connected = recovery.split("static func connected(", 1)[1].split("static func save(", 1)[0]
assert "registry.activeProfile?.id == profile.id" in connected
assert "registry.wakeStatus == .idle" in connected and "api.reachable" in connected
assert "store.didLoadInitialWorkspace" in connected and ".unknown, .offline" in connected
manual = recovery.split("static func save(", 1)[1].split("static func synchronize(", 1)[0]
assert manual.index("saveKeychainBackup()") < manual.index("connected(store:")
assert "return local" in manual
assert "wakeForUse" not in recovery and "CodexGateway(" not in recovery and "AppStore(" not in recovery
assert "profiles.enumerated()" not in recovery
assert "KeychainRecovery.synchronize(" in auto and auto.index("KeychainRecovery.synchronize(") < auto.index("guard enabled else")
assert "KeychainRecovery.connected(" in auto
schedule = workspace.split("private func scheduleBackupOnce()", 1)[1].split("private func connect()", 1)[0]
assert "autoBackup.enabled" not in schedule and "schedule(profile:" in schedule
assert 'allowWakeRetry: false' in recovery and 'guard allowWakeRetry, retryable.contains(method)' in gateway
assert 'opened.backup.integration.' in keychain and 'backupSlot(name, scope: scope)' in keychain
assert 'name.hasPrefix("opened.backup.integration.")' in keychain
assert 'SharedIntegrationCredentials.saveBackup' in recovery and "SharedIntegrationCredentials.key(name)" in recovery
assert "SharedIntegrationCredentials.isSyncSuppressed" in recovery and "integration/delete" in gateway
assert "ProviderKeyVault.records(scope: scope)" in recovery and "credentialScope ?? source.storageScope" in recovery
assert "integrationNodeAvailable()" in recovery and "installIntegrationNode(" not in recovery
assert 'guard let configured = (configuration[name] as? CodexJSON)?["configured"] as? Bool, !configured' in recovery
capture = store.split("func captureCurrentServerCredentials(", 1)[1].split("func makeMemoryBackupBundle(", 1)[0]
assert "configurationSnapshots()" in capture and "persistLocalAPIs(items)" in capture and "setLocalActiveAPI" not in capture
assert "KeychainRecovery.saveAll" in cloud and "KeychainRecovery.save(" in cloud
assert "Перенести ключи" not in cloud and cloud.count("embeddedInSection: true") == 2
assert "retryActive()" not in registry.split("func restoreKeychainBackup()", 1)[1].split("func add(", 1)[0]
print("Keychain: local backup for all profiles, only already-connected server synchronized, no forced wake, preserved disconnects, compact UI")
