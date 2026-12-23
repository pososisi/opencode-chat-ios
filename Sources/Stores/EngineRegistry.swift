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

struct EngineMeasurement: Codable, Equatable {
    let quality: ConnectionQuality
    let latency: Int?
    var checkedAt = Date()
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
    private let measurementKey = "opened.engine.measurements.v1"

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
            if let values = UserDefaults.standard.data(forKey: measurementKey),
               let decoded = try? JSONDecoder().decode([UUID: EngineMeasurement].self, from: values) {
                measurements = decoded.filter { id, _ in saved.profiles.contains { $0.id == id } }
            }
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
        persistMeasurements()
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
        saveMeasurement(quality, latency: latency, for: id)
    }

    private func persistMeasurements() {
        if let data = try? JSONEncoder().encode(measurements) {
            UserDefaults.standard.set(data, forKey: measurementKey)
        }
    }

    private func saveMeasurement(_ quality: ConnectionQuality, latency: Int?, for id: UUID) {
        if let previous = measurements[id], previous.quality == quality, previous.latency == latency,
           Date().timeIntervalSince(previous.checkedAt) < 1 { return }
        measurements[id] = EngineMeasurement(quality: quality, latency: latency)
        persistMeasurements()
    }

    func allowsAutomaticCheck(_ profile: EngineProfile) -> Bool {
        guard let saved = credentials(for: profile.id) else { return false }
        return EngineProbe.canCheckWithoutKnownProxy(saved, kind: profile.kind)
    }

    func checkOther(_ profile: EngineProfile, manual: Bool) async {
        guard entries.activeID != profile.id, let saved = credentials(for: profile.id),
              manual || allowsAutomaticCheck(profile), !Task.isCancelled else { return }
        do {
            let latency = try await EngineProbe.check(saved, kind: profile.kind, manual: manual)
            guard !Task.isCancelled, entries.activeID != profile.id, entries.profiles.contains(profile) else { return }
            let quality: ConnectionQuality = latency < 300 ? .excellent : latency < 700 ? .good : latency < 1400 ? .fair : .poor
            saveMeasurement(quality, latency: latency, for: profile.id)
        } catch EngineProbe.ProbeUnavailable.legacyGateway {
            return
        } catch {
            guard !Task.isCancelled, entries.activeID != profile.id, entries.profiles.contains(profile) else { return }
            let quality: ConnectionQuality
            if let error = error as? OpenCodeError, case .unauthorized = error { quality = .unknown }
            else { quality = .offline }
            saveMeasurement(quality, latency: nil, for: profile.id)
        }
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
                    Button { engines.retryActive() } label: { Image(systemName: "arrow.clockwise").font(.subheadline.weight(.semibold)) }
                        .buttonStyle(.plain).accessibilityLabel("Загрузить ещё раз")
                }
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .background(JuiceCardBackground(cornerRadius: 18))
        }
    }
}

struct EngineConnectionRows: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @ObservedObject private var engines = EngineRegistry.shared
    @Environment(\.scenePhase) private var phase
    @State private var removeProfile: EngineProfile?
    @State private var requestedCheck: EngineProfile?
    @State private var confirmCheck: EngineProfile?
    @State private var checkingIDs: Set<UUID> = []
    @Environment(\.locale) private var locale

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
          .task(id: phase) {
              guard phase == .active else { return }
              for profile in others where engines.allowsAutomaticCheck(profile) {
                  guard !Task.isCancelled else { return }
                  guard !checkingIDs.contains(profile.id) else { continue }
                  checkingIDs.insert(profile.id)
                  await engines.checkOther(profile, manual: false)
                  checkingIDs.remove(profile.id)
              }
          }

        .task(id: requestedCheck) {
            guard phase == .active, let profile = requestedCheck else { return }
            checkingIDs.insert(profile.id)
            await engines.checkOther(profile, manual: true)
            checkingIDs.remove(profile.id)
            if requestedCheck == profile { requestedCheck = nil }
        }
        .onChange(of: phase) { value in
            if value != .active { requestedCheck = nil }
        }
        .alert(CatalogLanguage.text("Удалить движок?", "Remove engine?", "Видалити рушій?"),
               isPresented: Binding(get: { removeProfile != nil }, set: { if !$0 { removeProfile = nil } }),
               presenting: removeProfile) { profile in
            Button("Удалить", role: .destructive) { engines.remove(profile.id); removeProfile = nil }
            Button("Отмена", role: .cancel) { removeProfile = nil }
        } message: { profile in
            Text(verbatim: profile.name + "\n" + CatalogLanguage.text("Будет удалено только подключение на этом iPhone.", "Only the connection on this iPhone will be removed.", "Буде видалено лише підключення на цьому iPhone."))
        }
        .alert(CatalogLanguage.text("Проверить сервер?", "Check server?", "Перевірити сервер?"),
               isPresented: Binding(get: { confirmCheck != nil }, set: { if !$0 { confirmCheck = nil } }),
               presenting: confirmCheck) { profile in
            Button("Проверить") { requestedCheck = profile }
            Button("Отмена", role: .cancel) {}
        } message: { _ in
            Text(verbatim: CatalogLanguage.text("Проверка может разбудить спящий сервер. Фоновый опрос не выполняется.", "Checking may wake a sleeping server. There is no background polling.", "Перевірка може розбудити сплячий сервер. Фонове опитування не виконується."))
        }

        ForEach(others) { profile in
            engineRow(profile)
                .listRowBackground(AppTheme.cardBackground)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) { removeProfile = profile } label: {
                        Label("Удалить", systemImage: "trash")
                    }
                }
        }
    }

    private func engineRow(_ profile: EngineProfile) -> some View {
        let measurement = engines.measurements[profile.id]
        let checking = checkingIDs.contains(profile.id)
        return HStack(spacing: 12) {
            Button {
                engines.select(profile.id)
            } label: {
                HStack(spacing: 12) {
                    ConnectionPulse(quality: measurement?.quality ?? .unknown, latency: measurement?.latency, compact: true)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: profile.name).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk).lineLimit(1)
                        Text(verbatim: subtitle(measurement: measurement, checking: checking))
                            .font(.caption).foregroundStyle(.secondary)
                        if let date = measurement?.checkedAt, !checking {
                            HStack(spacing: 4) {
                                Text(verbatim: CatalogLanguage.text("Проверено:", "Checked:", "Перевірено:"))
                                Text(date, style: .relative)
                            }
                            .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }.frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            Button {
                confirmCheck = profile
            } label: {
                if checking { ProgressView().controlSize(.small).frame(width: 28, height: 28) }
                else { Image(systemName: "arrow.clockwise").font(.subheadline.weight(.semibold))
                    .foregroundStyle(AppTheme.accent).frame(width: 28, height: 28) }
            }
            .buttonStyle(.borderless)
            .disabled(checking || requestedCheck != nil)
            .accessibilityLabel(Text(verbatim: CatalogLanguage.text("Проверить сервер", "Check server", "Перевірити сервер")))
        }
    }

    private func subtitle(measurement: EngineMeasurement?, checking: Bool) -> String {
        if checking { return EngineWakeStatus.pinging.title }
        guard let measurement else { return L10n.text(ConnectionQuality.unknown.title, locale: locale) }
        let result = measurement.quality == .offline ? EngineWakeStatus.offline.title : L10n.text(measurement.quality.title, locale: locale)
        return result + (measurement.latency.map { " · " + L10n.format("%d мс", $0) } ?? "")
    }
}
