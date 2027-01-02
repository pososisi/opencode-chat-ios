import Combine
import SwiftUI
import UniformTypeIdentifiers

enum EngineWakeStatus: Equatable {
    case idle, pinging, connecting, settingUpOmniRoute, loading, offline

    var title: String {
        switch self {
        case .idle: return ""
        case .pinging: return CatalogLanguage.text("Пингуем сервер…", "Pinging server…", "Пінгуємо сервер…")
        case .connecting: return CatalogLanguage.text("Подключаемся…", "Connecting…", "Підключаємося…")
        case .settingUpOmniRoute: return CatalogLanguage.text("Подключаем OmniRoute…", "Setting up OmniRoute…", "Підключаємо OmniRoute…")
        case .loading: return CatalogLanguage.text("Загружаем проекты…", "Loading projects…", "Завантажуємо проєкти…")
        case .offline: return CatalogLanguage.text("Оффлайн", "Offline", "Офлайн")
        }
    }
}

struct EngineMeasurement: Codable, Equatable {
    let quality: ConnectionQuality
    let latency: Int?
    var checkedAt = Date()
    var sampleID = UUID()
    var latencyHistory: [Int] = []
}

/// Keep heartbeat samples out of the navigation publisher. Only the live
/// connection indicators subscribe; native menus must not be rebuilt by pings.
@MainActor
final class EngineConnectionMeasurements: ObservableObject {
    @Published private(set) var values: [UUID: EngineMeasurement] = [:]

    func save(_ observation: EngineMeasurement, for id: UUID) {
        let previous = values[id]
        guard previous?.sampleID != observation.sampleID else { return }
        if observation.latency == nil, previous?.latency == nil, previous?.quality == observation.quality { return }
        var sample = observation
        sample.latencyHistory = ConnectionProbePolicy.appending(observation.latency, previous: previous?.latencyHistory ?? [])
        values[id] = sample
    }

    func remove(_ id: UUID) {
        guard values[id] != nil else { return }
        values.removeValue(forKey: id)
    }

    func removeAll() {
        guard !values.isEmpty else { return }
        values.removeAll()
    }
}

/// OpenCode transport can report connection changes from any request, without
/// invalidating every view which observes AppStore.
@MainActor
final class OpenCodeConnectionTelemetry: ObservableObject {
    @Published private(set) var sample = EngineMeasurement(quality: .unknown, latency: nil)

    func update(quality: ConnectionQuality, latency: Int?) {
        guard latency != nil || sample.quality != quality || sample.latency != nil else { return }
        sample = EngineMeasurement(quality: quality, latency: latency)
    }
}

@MainActor
final class EngineRegistry: ObservableObject {
    static let shared = EngineRegistry()

    @Published private(set) var entries = EngineProfileList()
    let connectionMeasurements = EngineConnectionMeasurements()
    var measurements: [UUID: EngineMeasurement] { connectionMeasurements.values }
    @Published private(set) var wakeStatus: EngineWakeStatus = .idle
    @Published var adding = false
    @Published private(set) var retryGeneration = UUID()
    func retryActive() { retryGeneration = UUID() }

    private let storageKey = "opened.engine.profiles.v1"
    private let backupKey = "opened.engine.profiles.backup.v1"

    var activeProfile: EngineProfile? { entries.activeProfile }

    private func secretKey(_ id: UUID) -> String { "opened.engine.credentials." + id.uuidString }
    func credentials(for id: UUID) -> EngineCredentials? {
        guard let data = KeychainStore.read(secretKey(id))?.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(EngineCredentials.self, from: data)
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(EngineProfileList.self, from: data) {
            entries = saved
            // Latency is a live observation, not durable connection state.
            UserDefaults.standard.removeObject(forKey: "opened.engine.measurements.v1")
            if !entries.profiles.isEmpty { persist() }
            return
        }
        if !hasKeychainBackup { migrateLegacy() }
    }

    private func migrateLegacy() {
        var previousActive: UUID?
        if let address = UserDefaults.standard.string(forKey: "opencode.server.url"),
           let password = KeychainStore.read("opencode.server.token"),
           let profile = try? add(kind: .openCode, name: "", credentials: .init(address: address, secret: password)) {
            previousActive = profile.id
        }
        for kind in EngineKind.allCases where !kind.usesOpenCode {
            guard let address = CodexGateway.savedLink(for: kind.rawValue) else { continue }
            if let profile = try? add(kind: kind, name: "", credentials: .init(address: address, secret: CodexGateway.savedToken(for: kind.rawValue))),
               previousActive == nil, CodexGateway.lastEngine == kind.rawValue { previousActive = profile.id }
        }
        if let previousActive { entries.activeID = previousActive }
        if let id = entries.activeID, let index = entries.profiles.firstIndex(where: { $0.id == id }) {
            entries.profiles[index].legacyStorage = true
        }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: storageKey)
            // On a clean install preserve an existing cloud snapshot until
            // the user restores it or explicitly creates a connection.
            if !entries.profiles.isEmpty {
                if let value = String(data: data, encoding: .utf8) { KeychainStore.save(value, for: backupKey) }
            }
        }
    }

    var hasKeychainBackup: Bool {
        guard let raw = KeychainStore.read(backupKey),
              let saved = try? JSONDecoder().decode(EngineProfileList.self, from: Data(raw.utf8)) else { return false }
        return !saved.profiles.isEmpty
    }

    func saveKeychainBackup() throws -> Int {
        let count = try KeychainStore.migratePortableItems()
        if !entries.profiles.isEmpty {
            let data = try JSONEncoder().encode(entries)
            guard let value = String(data: data, encoding: .utf8), KeychainStore.save(value, for: backupKey) else {
                throw GatewayError("Could not save engine profiles to Keychain.")
            }
        }
        return count
    }

    @discardableResult
    func restoreKeychainBackup() throws -> Int {
        guard let raw = KeychainStore.read(backupKey),
              let saved = try? JSONDecoder().decode(EngineProfileList.self, from: Data(raw.utf8)) else {
            throw GatewayError("No Keychain profile backup yet. Enable iCloud Passwords & Keychain and try again.")
        }
        var merged = entries
        for profile in saved.profiles where !merged.profiles.contains(where: { $0.id == profile.id }) {
            guard credentials(for: profile.id) != nil else { continue }
            merged.profiles.append(profile)
        }
        guard !merged.profiles.isEmpty else { throw GatewayError("Keychain credentials have not arrived yet.") }
        if merged.activeID == nil { merged.activeID = saved.activeID.flatMap { id in merged.profiles.contains { $0.id == id } ? id : nil } ?? merged.profiles.first?.id }
        let selectionChanged = entries.activeID != merged.activeID
        entries = merged
        if selectionChanged { resetNavigation() }
        persist()
        return merged.profiles.count
    }

    @discardableResult
    func add(kind: EngineKind, name: String, credentials: EngineCredentials) throws -> EngineProfile {
        let id = UUID()
        let encoded = try JSONEncoder().encode(credentials)
        guard let value = String(data: encoded, encoding: .utf8) else { throw GatewayError("Не удалось сохранить ключ на iPhone") }
        KeychainStore.save(value, for: secretKey(id))
        guard self.credentials(for: id) == credentials else { throw GatewayError("Не удалось сохранить ключ на iPhone") }
        let profile = entries.add(kind: kind, name: name, id: id)
        resetNavigation()
        persist()
        return profile
    }

    func restoreOpenCodeCredentials(_ credentials: EngineCredentials, storageScope: String) throws {
        guard let profile = activeProfile, profile.kind.usesOpenCode,
              profile.storageScope == storageScope else { throw CancellationError() }
        let encoded = try JSONEncoder().encode(credentials)
        guard let value = String(data: encoded, encoding: .utf8) else { throw GatewayError("Не удалось сохранить ключ на iPhone") }
        KeychainStore.save(value, for: secretKey(profile.id))
        guard self.credentials(for: profile.id) == credentials else { throw GatewayError("Не удалось сохранить ключ на iPhone") }
    }

    func select(_ id: UUID) {
        guard entries.activeID != id, entries.profiles.contains(where: { $0.id == id }) else { return }
        entries.activeID = id
        resetNavigation()
        persist()
    }

    func moveInactive(_ source: UUID, to target: UUID) {
        var updated = entries
        guard updated.moveInactive(source, to: target) else { return }
        entries = updated
        persist()
    }

    func rename(_ id: UUID, name: String) {
        var updated = entries
        guard updated.rename(id, name: name) else { return }
        entries = updated
        persist()
    }

    func remove(_ id: UUID) {
        XtoolImportCoordinator.shared.profileRemoved(id)
        let wasActive = entries.activeID == id
        entries.remove(id)
        KeychainStore.delete(secretKey(id))
        connectionMeasurements.remove(id)
        if wasActive { resetNavigation() }
        if entries.profiles.isEmpty { KeychainStore.delete(backupKey) }
        persist()
    }

    private func resetNavigation() {
        connectionMeasurements.removeAll()
        wakeStatus = .pinging
        LiveWork.clear(prefix: "opencode.")
        LiveWork.clear(prefix: "gateway.")
        AppRouter.shared.chatsPath = []
        AppRouter.shared.pendingChat = nil
        AppRouter.shared.selectedTab = 0
    }

    func report(_ status: EngineWakeStatus, for id: UUID) {
        guard entries.activeID == id else { return }
        if status == .pinging { connectionMeasurements.remove(id) }
        if status == .offline { saveMeasurement(.offline, latency: nil, for: id) }
        guard wakeStatus != status else { return }
        wakeStatus = status
    }

    func measure(_ quality: ConnectionQuality, latency: Int?, for id: UUID) {
        guard entries.activeID == id else { return }
        saveMeasurement(quality, latency: latency, for: id)
    }

    func measure(_ sample: EngineMeasurement, for id: UUID) {
        guard entries.activeID == id else { return }
        connectionMeasurements.save(sample, for: id)
    }

    func clearMeasurement(for id: UUID) {
        guard entries.activeID == id else { return }
        connectionMeasurements.remove(id)
    }

    private func saveMeasurement(_ quality: ConnectionQuality, latency: Int?, for id: UUID) {
        connectionMeasurements.save(EngineMeasurement(quality: quality, latency: latency), for: id)
    }

}

struct EngineWakeBanner: View {
    @ObservedObject private var engines = EngineRegistry.shared
    var overrideStatus: EngineWakeStatus? = nil
    private var status: EngineWakeStatus { overrideStatus ?? engines.wakeStatus }

    var body: some View {
        if status != .idle {
            HStack(spacing: 9) {
                if status == .offline {
                    Image(systemName: "wifi.slash")
                } else { ProgressView().controlSize(.small) }
                Text(verbatim: status.title)
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                if status == .offline {
                    Button { engines.retryActive() } label: { Image(systemName: "arrow.clockwise").font(.subheadline.weight(.semibold)).accentActionForeground() }
                        .buttonStyle(.plain).accessibilityLabel("Загрузить ещё раз")
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .projectPickerCardSurface()
        }
    }
}

struct EngineConnectionRows: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @ObservedObject private var engines = EngineRegistry.shared
    @State private var removeProfile: EngineProfile?

    private var others: [EngineProfile] {
        engines.entries.profiles.filter { $0.id != engines.activeProfile?.id }
    }

    var body: some View {
        let _ = paletteRevision
        Button {
            engines.adding = true
        } label: {
            Label {
                Text(verbatim: CatalogLanguage.text("Добавить движок", "Add engine", "Додати рушій"))
            } icon: {
                Image(systemName: "plus.circle").foregroundStyle(AppTheme.accent)
            }
        }.listRowBackground(AppTheme.cardBackground)
        .alert(CatalogLanguage.text("Удалить движок?", "Remove engine?", "Видалити рушій?"),
               isPresented: Binding(get: { removeProfile != nil }, set: { if !$0 { removeProfile = nil } }),
               presenting: removeProfile) { profile in
            Button("Удалить", role: .destructive) { engines.remove(profile.id); removeProfile = nil }
            Button("Отмена", role: .cancel) { removeProfile = nil }
        } message: { profile in
            Text(verbatim: profile.name + "\n" + CatalogLanguage.text("Будет удалено только подключение на этом iPhone.", "Only the connection on this iPhone will be removed.", "Буде видалено лише підключення на цьому iPhone."))
        }
        ForEach(others) { profile in
            EngineOrderRow(profile: profile, siblings: others.map(\.id))
                .listRowBackground(AppTheme.cardBackground)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) { removeProfile = profile } label: {
                        Label("Удалить", systemImage: "trash")
                    }
                }
        }
    }
}

/// Drag only the leading grip. Tapping the name still selects the engine;
/// reordering never checks a server, changes selection or starts a connection.
@MainActor
private struct EngineOrderRow: View {
    @ObservedObject private var engines = EngineRegistry.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dropTargeted = false
    let profile: EngineProfile
    let siblings: [UUID]
    private static let orderType = UTType(exportedAs: "com.openedchat.engine-order", conformingTo: .data)

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "line.3.horizontal")
                .font(.title3.weight(.semibold)).foregroundStyle(.secondary)
                .frame(width: 36, height: 44)
                .contentShape(Rectangle())
                .onDrag { dragProvider() } preview: {
                    HStack(spacing: 10) {
                        Image(systemName: "line.3.horizontal")
                        Text(verbatim: profile.name).lineLimit(1)
                    }.padding(14).background(AppTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16))
                }
                .accessibilityLabel(Text(verbatim: CatalogLanguage.text("Изменить порядок", "Reorder", "Змінити порядок") + ": " + profile.name))
                .accessibilityAction(named: Text(verbatim: CatalogLanguage.text("Выше", "Move up", "Вище"))) { moveBy(-1) }
                .accessibilityAction(named: Text(verbatim: CatalogLanguage.text("Ниже", "Move down", "Нижче"))) { moveBy(1) }
            Button {
                engines.select(profile.id)
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: profile.name).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .background {
            if dropTargeted { RoundedRectangle(cornerRadius: 12).fill(AppTheme.accent.opacity(0.12)) }
        }
        .onDrop(of: [Self.orderType], isTargeted: $dropTargeted) { providers in
            acceptDrop(providers)
        }
    }

    private func dragProvider() -> NSItemProvider {
        let provider = NSItemProvider()
        let data = Data(profile.id.uuidString.utf8)
        provider.registerDataRepresentation(forTypeIdentifier: Self.orderType.identifier, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    private func acceptDrop(_ providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(Self.orderType.identifier) }) else { return false }
        let target = profile.id
        let expectedActive = engines.entries.activeID
        provider.loadDataRepresentation(forTypeIdentifier: Self.orderType.identifier) { data, _ in
            guard let data, data.count == 36, let string = String(data: data, encoding: .utf8), let source = UUID(uuidString: string) else { return }
            Task { @MainActor in
                guard engines.entries.activeID == expectedActive else { return }
                move(source, target: target)
            }
        }
        return true
    }

    private func moveBy(_ offset: Int) {
        guard let index = siblings.firstIndex(of: profile.id), siblings.indices.contains(index + offset) else { return }
        move(profile.id, target: siblings[index + offset])
    }

    private func move(_ source: UUID, target: UUID) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
            engines.moveInactive(source, to: target)
        }
    }
}
