import Combine
import Foundation

/// Foreground Keychain sync and opt-in MEGA backup of the connected profile. It never
/// connects, pings or wakes an inactive engine, and never runs paid model calls.
@MainActor
final class AutomaticCloudBackup: ObservableObject {
    static let shared = AutomaticCloudBackup()
    private static let settingKey = "opened.cloud.autosave.enabled.v1"
    private static let receiptsKey = "opened.cloud.autosave.receipts.v1"

    enum Stage: String, Codable {
        case waiting, keychain, signingIn, saving, complete, needsLogin, failed, cancelled
        var title: String {
            switch self {
            case .waiting: return CatalogLanguage.text("Ждём завершения работы", "Waiting for active work", "Чекаємо завершення роботи")
            case .keychain: return CatalogLanguage.text("Сохраняем ключи…", "Saving credentials…", "Зберігаємо ключі…")
            case .signingIn: return CatalogLanguage.text("Подключаем MEGA…", "Connecting to MEGA…", "Підключаємо MEGA…")
            case .saving: return CatalogLanguage.text("Автосохранение в MEGA…", "Auto-saving to MEGA…", "Автозбереження в MEGA…")
            case .complete: return CatalogLanguage.text("Автосохранение завершено", "Auto-save complete", "Автозбереження завершено")
            case .needsLogin: return CatalogLanguage.text("Войдите в MEGA для автосохранения", "Sign in to MEGA to auto-save", "Увійдіть до MEGA для автозбереження")
            case .failed: return CatalogLanguage.text("Автосохранение не завершено", "Auto-save incomplete", "Автозбереження не завершено")
            case .cancelled: return CatalogLanguage.text("Автосохранение остановлено", "Auto-save stopped", "Автозбереження зупинено")
            }
        }
    }

    struct Receipt: Codable {
        var stage: Stage
        var keychainAt: Date? = nil
        var megaAt: Date? = nil
        var omitted: Int? = nil
        var keychainRestoreIncomplete: Bool? = nil
        var failedStage: Stage? = nil
    }

    @Published private(set) var enabled: Bool
    @Published private(set) var receipts: [UUID: Receipt] = [:]
    @Published private(set) var runningProfileID: UUID?
    @Published private(set) var progress = ""

    private struct Request {
        let profile: EngineProfile
        let store: AppStore
        let api: CodexGateway?
    }
    private var running: Task<Void, Never>?
    private var queued: Request?
    private var ownsMegaOperation = false
    private let mega = MegaCloudController.shared

    var isRunning: Bool { running != nil }

    private init() {
        enabled = UserDefaults.standard.bool(forKey: Self.settingKey)
        if let data = UserDefaults.standard.data(forKey: Self.receiptsKey),
           let previous = try? JSONDecoder().decode([UUID: Receipt].self, from: data) {
            // A process may have been killed during a backup. Never show a
            // stale progress state or treat an incomplete upload as success.
            receipts = previous.mapValues { receipt in
                var value = receipt
                if [.waiting, .keychain, .signingIn, .saving].contains(receipt.stage) { value.stage = .cancelled }
                return value
            }
        }
    }

    func setEnabled(_ value: Bool) {
        guard enabled != value else { return }
        enabled = value
        UserDefaults.standard.set(value, forKey: Self.settingKey)
        if !value && ownsMegaOperation { cancel() }
    }

    @discardableResult
    func schedule(profile: EngineProfile, store: AppStore, api: CodexGateway?) -> Bool {
        let request = Request(profile: profile, store: store, api: api)
        guard eligible(request) else { return false }
        if running != nil {
            guard runningProfileID != profile.id || running?.isCancelled == true else { return true }
            queued = request
            cancelCurrent()
            return true
        }
        start(request)
        return true
    }

    func disconnect(profileID: UUID) {
        if queued?.profile.id == profileID { queued = nil }
        if runningProfileID == profileID { cancelCurrent() }
    }

    func cancel() {
        queued = nil
        cancelCurrent()
    }

    private func cancelCurrent() {
        running?.cancel()
        // Never interrupt a manual MEGA operation.
        if ownsMegaOperation { mega.cancel() }
    }

    private func eligible(_ request: Request) -> Bool {
        KeychainRecovery.connected(store: request.store, api: request.api, profile: request.profile)
    }

    private func check(_ request: Request) throws {
        try Task.checkCancellation()
        guard eligible(request) else { throw CancellationError() }
    }

    private func update(_ id: UUID, _ stage: Stage, keychain: Date? = nil, megaDate: Date? = nil, omitted: Int? = nil,
                        keychainRestoreIncomplete: Bool? = nil) {
        var receipt = receipts[id] ?? Receipt(stage: stage)
        receipt.failedStage = stage == .failed ? receipt.stage : nil
        receipt.stage = stage
        if let keychain { receipt.keychainAt = keychain }
        if let megaDate { receipt.megaAt = megaDate }
        if let omitted { receipt.omitted = omitted }
        if let keychainRestoreIncomplete { receipt.keychainRestoreIncomplete = keychainRestoreIncomplete }
        receipts[id] = receipt
        if let data = try? JSONEncoder().encode(receipts) {
            UserDefaults.standard.set(data, forKey: Self.receiptsKey)
        }
        progress = stage.title
    }

    private func start(_ request: Request) {
        guard eligible(request), running == nil else { return }
        let id = request.profile.id
        runningProfileID = id
        update(id, .waiting)
        running = Task { @MainActor in
            defer {
                ownsMegaOperation = false
                running = nil
                runningProfileID = nil
                if let next = queued {
                    queued = nil
                    start(next)
                }
            }
            do {
                try await waitForIdle(request)
                update(id, .keychain)
                // Persist device-local Keychain entries even if an older
                // server cannot expose its configured server-side keys.
                _ = try EngineRegistry.shared.saveKeychainBackup()
                try check(request)
                let restored = try await KeychainRecovery.synchronize(store: request.store, api: request.api,
                    profile: request.profile, allowIncompleteRestore: true)
                try check(request)
                update(id, .keychain, keychain: Date(), keychainRestoreIncomplete: !restored)

                guard enabled else { update(id, .complete); return }
                try await waitForIdle(request)
                guard enabled else { update(id, .complete); return }
                ownsMegaOperation = true
                if mega.account == nil {
                    update(id, .signingIn)
                    guard await mega.ensureAutomaticSession() else {
                        try check(request)
                        update(id, .needsLogin)
                        return
                    }
                }
                try check(request)
                update(id, .saving)
                // A user may start chatting while a snapshot is assembled.
                // The backup implementation checks file versions and will not
                // publish an inconsistent snapshot.
                let bundle = try await PortableServerBackup.make(store: request.store, api: request.api,
                    profile: request.profile, mega: mega) { line in
                    guard !Task.isCancelled else { return }
                    self.progress = line
                }
                try check(request)
                guard await mega.upload(bundle) else {
                    try check(request)
                    throw GatewayError("MEGA auto-save incomplete")
                }
                try check(request)
                let info = try PortableServerBackup.info(bundle)
                update(id, .complete, megaDate: Date(), omitted: info.omitted)
            } catch {
                // Never persist raw server errors, which could include keys
                // or user data. The prior successful receipt remains intact.
                update(id, Task.isCancelled || !eligible(request) ? .cancelled : .failed)
            }
        }
    }

    private func waitForIdle(_ request: Request) async throws {
        while true {
            try check(request)
            let agentBusy = !request.store.busySessions.isEmpty || request.api?.busy == true ||
                LiveWork.hasActiveWork
            if !agentBusy && !mega.isBusy { return }
            update(request.profile.id, .waiting)
            try await Task.sleep(nanoseconds: 2_000_000_000)
        }
    }
}
