import Combine
import SwiftUI

enum EngineWakeStatus: Equatable {
    case idle, pinging, connecting, loading, offline

    var title: String {
        switch self {
        case .idle: return ""
        case .pinging: return CatalogLanguage.text("Пингуем сервер…", "Pinging server…", "Пінгуємо сервер…")
        case .connecting: return CatalogLanguage.text("Подключаемся…", "Connecting…", "Підключаємося…")
        case .loading: return CatalogLanguage.text("Загружаем проекты…", "Loading projects…", "Завантажуємо проєкти…")
        case .offline: return CatalogLanguage.text("Оффлайн", "Offline", "Офлайн")
        }
    }
}

struct EngineMeasurement: Equatable {
    let quality: ConnectionQuality
    let latency: Int?
}

@MainActor
final class EngineRegistry: ObservableObject {
    static let shared = EngineRegistry()

    @Published private(set) var entries = EngineProfileList()
    @Published private(set) var measurements: [UUID: EngineMeasurement] = [:]
    @Published private(set) var wakeStatus: EngineWakeStatus = .idle
    @Published var adding = false
    @Published private(set) var retryGeneration = UUID()
    func retryActive() { retryGeneration = UUID() }

    private let storageKey = "opened.engine.profiles.v1"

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
            return
        }
        migrateLegacy()
    }

    private func migrateLegacy() {
        var previousActive: UUID?
        if let address = UserDefaults.standard.string(forKey: "opencode.server.url"),
           let password = KeychainStore.read("opencode.server.token"),
           let profile = try? add(kind: .openCode, name: "", credentials: .init(address: address, secret: password)) {
            previousActive = profile.id
        }
        for kind in EngineKind.allCases where kind != .openCode {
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
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: storageKey) }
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
        guard let profile = activeProfile, profile.kind == .openCode,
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

    func remove(_ id: UUID) {
        let wasActive = entries.activeID == id
        entries.remove(id)
        KeychainStore.delete(secretKey(id))
        measurements.removeValue(forKey: id)
        if wasActive { resetNavigation() }
        persist()
    }

    private func resetNavigation() {
        wakeStatus = .pinging
        LiveWork.clear(prefix: "opencode.")
        LiveWork.clear(prefix: "gateway.")
        AppRouter.shared.chatsPath = []
        AppRouter.shared.pendingChat = nil
        AppRouter.shared.selectedTab = 0
    }

    func report(_ status: EngineWakeStatus, for id: UUID) {
        guard entries.activeID == id, wakeStatus != status else { return }
        wakeStatus = status
    }

    func measure(_ quality: ConnectionQuality, latency: Int?, for id: UUID) {
        guard entries.activeID == id else { return }
        let result = EngineMeasurement(quality: quality, latency: latency)
        if measurements[id] != result { measurements[id] = result }
    }
}

struct EngineWakeBanner: View {
    @ObservedObject private var engines = EngineRegistry.shared

    var body: some View {
        if engines.wakeStatus != .idle {
            HStack(spacing: 9) {
                if engines.wakeStatus == .offline {
                    Image(systemName: "wifi.slash")
                } else { ProgressView().controlSize(.small) }
                Text(verbatim: engines.wakeStatus.title)
                    .font(.subheadline.weight(.medium))
                Spacer(minLength: 0)
                if engines.wakeStatus == .offline {
                    Button { engines.retryActive() } label: { Image(systemName: "arrow.clockwise").font(.subheadline.weight(.semibold)) }
                        .buttonStyle(.plain).accessibilityLabel("Загрузить ещё раз")
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct EngineConnectionRows: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @ObservedObject private var engines = EngineRegistry.shared
    @State private var removeProfile: EngineProfile?
    @Environment(\.locale) private var locale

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

        ForEach(engines.entries.profiles) { profile in
            let active = engines.activeProfile?.id == profile.id
            let measurement = engines.measurements[profile.id]
            let quality = active ? measurement?.quality ?? .unknown : .unknown
            Button {
                engines.select(profile.id)
            } label: {
                HStack(spacing: 12) {
                    ConnectionPulse(quality: quality, latency: active ? measurement?.latency : nil, compact: true)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: profile.name).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk)
                        Text(verbatim: subtitle(active: active, measurement: measurement))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if active { Image(systemName: "checkmark.circle.fill").foregroundStyle(AppTheme.accent) }
                    else { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary) }
                }.frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .listRowBackground(AppTheme.cardBackground)
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button(role: .destructive) { removeProfile = profile } label: {
                    Label("Удалить", systemImage: "trash")
                }
            }
        }
        .alert(CatalogLanguage.text("Удалить движок?", "Remove engine?", "Видалити рушій?"),
               isPresented: Binding(get: { removeProfile != nil }, set: { if !$0 { removeProfile = nil } }),
               presenting: removeProfile) { profile in
            Button("Удалить", role: .destructive) { engines.remove(profile.id); removeProfile = nil }
            Button("Отмена", role: .cancel) { removeProfile = nil }
        } message: { profile in
            Text(verbatim: profile.name + "\n" + CatalogLanguage.text("Будет удалено только подключение на этом iPhone.", "Only the connection on this iPhone will be removed.", "Буде видалено лише підключення на цьому iPhone."))
        }
    }

    private func subtitle(active: Bool, measurement: EngineMeasurement?) -> String {
        if !active {
            if measurement?.quality == .offline { return EngineWakeStatus.offline.title }
            return CatalogLanguage.text("Неактивен", "Inactive", "Неактивний")
        }
        if engines.wakeStatus != .idle { return engines.wakeStatus.title }
        guard let measurement else { return L10n.text(ConnectionQuality.unknown.title, locale: locale) }
        if measurement.quality == .offline { return EngineWakeStatus.offline.title }
        return L10n.text(measurement.quality.title, locale: locale) + (measurement.latency.map { " · " + L10n.format("%d мс", $0) } ?? "")
    }
}
