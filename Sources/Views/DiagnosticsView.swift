import SwiftUI

struct DiagnosticsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let engine: DiagnosticsEngine
    var api: CodexGateway? = nil
    let profileID: UUID?
    @ObservedObject private var engines = EngineRegistry.shared
    @ObservedObject private var log = DiagnosticsStore.shared
    @State private var filter: UUID?
    @State private var confirmClear = false
    @State private var serverEntries: [DiagnosticsEntry] = []
    @State private var serverLoading = false
    @State private var serverLoaded = false
    @State private var serverFailed = false
    @State private var showServerEntries = false

    init(engine: DiagnosticsEngine, api: CodexGateway? = nil, profileID: UUID? = nil) {
        self.engine = engine
        self.api = api
        self.profileID = profileID
        _filter = State(initialValue: profileID)
    }

    private func t(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    private var localEntries: [DiagnosticsEntry] {
        log.entries.filter { filter == nil || $0.profileID == filter }
    }

    private var showServer: Bool {
        api != nil && (filter == nil || filter == profileID)
    }

    private var selectedProfile: EngineProfile? {
        engines.entries.profiles.first { $0.id == filter }
    }

    private var filterTitle: String {
        selectedProfile?.name ?? t("Все серверы", "All servers", "Усі сервери")
    }

    private func name(for entry: DiagnosticsEntry) -> String {
        if let id = entry.profileID, let profile = engines.entries.profiles.first(where: { $0.id == id }) {
            return profile.name
        }
        return entry.engine.title + " · " + (entry.profileID == nil
            ? t("без привязки", "unassigned", "без прив’язки")
            : t("удалённый сервер", "removed server", "видалений сервер"))
    }

    private func exportName(for entry: DiagnosticsEntry) -> String {
        if let id = entry.profileID, let index = engines.entries.profiles.firstIndex(where: { $0.id == id }) {
            // Profile display names are user-editable; don't export arbitrary strings or IDs.
            return entry.engine.title + " [profile " + String(index + 1) + "]"
        }
        return entry.engine.title + (entry.profileID == nil ? " [unassigned]" : " [removed]")
    }

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                Picker(t("Движок", "Engine", "Рушій"), selection: $filter) {
                    Text(verbatim: t("Все серверы", "All servers", "Усі сервери")).tag(nil as UUID?)
                    ForEach(engines.entries.profiles) { item in
                        Text(verbatim: item.name).tag(Optional(item.id))
                    }
                }
            } footer: {
                Text(verbatim: t("Только диагностика запросов. Адреса, ключи, тексты, пути и содержимое ошибок не записываются.", "Request diagnostics only. Addresses, keys, texts, paths and error contents are not logged.", "Лише діагностика запитів. Адреси, ключі, тексти, шляхи та вміст помилок не записуються."))
            }
            if showServer {
                serverSection
            } else if let selectedProfile, selectedProfile.id != profileID, !selectedProfile.kind.usesOpenCode {
                Section {
                    Text(verbatim: t("Серверные записи доступны после переключения на этот движок. Другие серверы не пробуждаются ради логов.",
                                     "Switch to this engine to read its server logs. Other servers are not awakened for logs.",
                                     "Перемкніться на цей рушій, щоб переглянути його серверні журнали. Інші сервери не пробуджуються через журнали."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                if localEntries.isEmpty {
                    Label(t("Пока нет записей", "No entries yet", "Поки немає записів"), systemImage: "text.page")
                        .foregroundStyle(.secondary)
                }
                ForEach(localEntries) { entry in
                    row(entry)
                }
            } header: {
                HStack {
                    Text(verbatim: t("На устройстве", "On device", "На пристрої"))
                    Spacer()
                    Text(verbatim: String(localEntries.count)).monospacedDigit()
                }
            } footer: {
                Text(verbatim: t("До 125 последних запросов на каждый сохранённый сервер. Старые записи без привязки видны в общем списке.", "Up to 125 recent requests per saved server. Older unassigned entries appear in the full list.", "До 125 останніх запитів для кожного збереженого сервера. Старі записи без прив’язки видно в загальному списку."))
            }
        }
        .integrationSurface()
        .navigationTitle(t("Логи", "Logs", "Журнали"))
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                ShareLink(item: exportText) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel(t("Поделиться логами", "Share logs", "Поділитися журналами"))
                .disabled(localEntries.isEmpty && (!showServer || serverEntries.isEmpty))
                Button(role: .destructive) { confirmClear = true } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel(t("Очистить логи на устройстве", "Clear device logs", "Очистити журнали на пристрої"))
                .disabled(localEntries.isEmpty)
            }
        }
        .alert(t("Очистить логи на устройстве?", "Clear device logs?", "Очистити журнали на пристрої?"), isPresented: $confirmClear) {
            Button(t("Очистить", "Clear", "Очистити"), role: .destructive) {
                if let filter { log.clearProfile(filter) }
                else { log.clear(nil) }
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: filterTitle)
        }
        .task { if showServer { await loadServer() } }
        .onChange(of: engines.entries.profiles) { profiles in
            if let filter, !profiles.contains(where: { $0.id == filter }) { self.filter = nil }
        }
        .onChange(of: filter) { _ in
            if showServer && !serverLoaded && !serverLoading {
                Task { await loadServer() }
            }
        }
    }

    private var serverSection: some View {
        Section {
            Button { Task { await loadServer() } } label: {
                HStack {
                    Label(engines.entries.profiles.first(where: { $0.id == profileID })?.name ?? engine.title, systemImage: "server.rack")
                    Spacer()
                    if serverLoading { ProgressView() }
                    else { Image(systemName: "arrow.clockwise") }
                }
            }.disabled(serverLoading)
            if serverFailed {
                Text(verbatim: t("Сервер не ответил или не поддерживает безопасные логи. Локальные записи доступны ниже.",
                                 "The server did not respond or does not support safe logs. Device entries remain available below.",
                                 "Сервер не відповів або не підтримує безпечні журнали. Локальні записи доступні нижче."))
                    .foregroundStyle(.secondary).font(.footnote)
            } else if serverLoaded && serverEntries.isEmpty {
                Text(verbatim: t("Пока нет серверных записей", "No server entries yet", "Поки немає серверних записів"))
                    .foregroundStyle(.secondary)
            }
            if !serverEntries.isEmpty {
                DisclosureGroup(isExpanded: $showServerEntries) {
                    ForEach(serverEntries) { entry in row(entry) }
                } label: {
                    Text(verbatim: t("Записи", "Entries", "Записи") + " · " + String(serverEntries.count))
                }
            }
        } header: {
            Text(verbatim: t("На сервере", "On server", "На сервері"))
        } footer: {
            Text(verbatim: t("Сводка запросов без содержимого системных логов. Очистка журнала устройства не удаляет записи с сервера.",
                             "Request summary without system log contents. Clearing device logs does not delete server entries.",
                             "Зведення запитів без умісту системних журналів. Очищення журналу пристрою не видаляє записи із сервера."))
        }
    }

    private func row(_ entry: DiagnosticsEntry) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: entry.outcome == .success ? "checkmark.circle.fill" : (entry.outcome == .cancelled ? "minus.circle" : "exclamationmark.circle.fill"))
                .foregroundStyle(entry.outcome == .failure ? AppTheme.danger : (entry.outcome == .success ? AppTheme.accent : Color.secondary))
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: entry.operation)
                    .font(.system(.subheadline, design: .monospaced).weight(.medium))
                    .foregroundStyle(AppTheme.primaryInk)
                Text(verbatim: name(for: entry) + " · " + entry.timestamp.formatted(date: .abbreviated, time: .standard))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(verbatim: entryDetail(entry))
                    .font(.caption.weight(.medium))
            }
            Spacer(minLength: 4)
            Text(verbatim: "\(entry.durationMs) ms")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func entryDetail(_ entry: DiagnosticsEntry) -> String {
        var values = [outcomeTitle(entry.outcome)]
        if let status = entry.httpStatus { values.append("HTTP " + String(status)) }
        if let state = entry.processState { values.append(state.rawValue) }
        if let code = entry.exitCode { values.append("exit " + String(code)) }
        return values.joined(separator: " · ")
    }

    private func outcomeTitle(_ outcome: DiagnosticsOutcome) -> String {
        switch outcome {
        case .success: return t("Успешно", "Success", "Успішно")
        case .failure: return t("Ошибка", "Failed", "Помилка")
        case .cancelled: return t("Отменено", "Cancelled", "Скасовано")
        }
    }

    private var exportText: String {
        var lines: [String] = []
        let iso = ISO8601DateFormatter()
        let append = { (entry: DiagnosticsEntry, source: String) in
            lines.append("\(iso.string(from: entry.timestamp)) \(source) \(exportName(for: entry)) \(entry.operation) \(entry.outcome.rawValue)\(entry.httpStatus.map { " HTTP \($0)" } ?? "")\(entry.processState.map { " process=\($0.rawValue)" } ?? "")\(entry.exitCode.map { " exit=\($0)" } ?? "") \(entry.durationMs)ms")
        }
        for entry in localEntries { append(entry, "device") }
        if showServer {
            for entry in serverEntries { append(entry, "server") }
        }
        return lines.joined(separator: "\n")
    }

    @MainActor private func loadServer() async {
        guard let api, !serverLoading else { return }
        serverLoading = true
        serverFailed = false
        defer { serverLoading = false; serverLoaded = true }
        do {
            let result = try await api.call("diagnostics/logs")
            guard let raw = result["entries"] as? [CodexJSON] else {
                serverFailed = true
                return
            }
            let plain = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            serverEntries = raw.prefix(250).compactMap { item in
                guard let dateText = item["timestamp"] as? String,
                      let date = fractional.date(from: dateText) ?? plain.date(from: dateText),
                      let rawEngine = item["engine"] as? String, rawEngine == engine.rawValue,
                      let operation = item["operation"] as? String,
                      let status = item["status"] as? Int,
                      let duration = item["durationMs"] as? Int else { return nil }
                return DiagnosticsEntry(timestamp: date, engine: engine,
                    operation: DiagnosticsOperation.gateway(operation),
                    outcome: (200..<300).contains(status) ? .success : .failure,
                    httpStatus: status, durationMs: duration, profileID: profileID)
            }.sorted { $0.timestamp > $1.timestamp }
        } catch {
            // No raw gateway error text: it may include private request contents.
            serverFailed = true
        }
    }
}
