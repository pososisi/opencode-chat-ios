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
                persistentValuePicker(scope: "diagnostics.engine", currentScope: { "diagnostics.engine" },
                    title: t("Движок", "Engine", "Рушій"),
                    choices: [(nil as UUID?, t("Все серверы", "All servers", "Усі сервери"))] + engines.entries.profiles.map { (Optional($0.id), $0.name) },
                    selection: $filter, validChoice: { id in id == nil || engines.entries.profiles.contains(where: { $0.id == id }) })
            } footer: {
                Text(verbatim: t("Транспорт HTTP и результат запуска модели показаны отдельно. Адреса, ключи, тексты и пути не записываются.", "HTTP transport and model run outcomes are separate. Addresses, keys, texts and paths are not logged.", "Транспорт HTTP і результат запуску моделі показані окремо. Адреси, ключі, тексти та шляхи не записуються."))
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
            Text(verbatim: t("Запросы HTTP и результаты запусков Hermes, без исходных системных логов. Очистка журнала устройства не удаляет записи с сервера.",
                             "HTTP requests and Hermes run outcomes without raw system logs. Clearing device logs does not delete server entries.",
                             "Запити HTTP і результати запусків Hermes, без вихідних системних журналів. Очищення журналу пристрою не видаляє записи із сервера."))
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
        if let run = entry.run {
            var values = ["run=" + run.state.rawValue, t("Этап", "Stage", "Етап") + ": " + run.stage.rawValue]
            if let provider = run.selectedProvider { values.append(t("Провайдер", "Provider", "Провайдер") + ": " + provider) }
            if let model = run.selectedModel { values.append(t("Модель", "Model", "Модель") + ": " + model) }
            if let provider = run.runtimeProvider, provider != run.selectedProvider { values.append(t("Фактический провайдер", "Actual provider", "Фактичний провайдер") + ": " + provider) }
            if let model = run.runtimeModel, model != run.selectedModel { values.append(t("Фактическая модель", "Actual model", "Фактична модель") + ": " + model) }
            if let status = run.providerStatus { values.append("Provider HTTP " + String(status)) }
            if let status = run.hermesStatus { values.append("Hermes API HTTP " + String(status)) }
            if let reason = run.reason {
                values.append(reason == "no_details" ? t("Причина не передана Hermes", "No details returned by Hermes", "Причину не передано Hermes") : reason)
            }
            if let limit = run.tokenLimit { values.append("token limit " + String(limit)) }
            if let requested = run.requestedTokens { values.append("requested " + String(requested)) }
            if let source = run.source { values.append(source.rawValue) }
            return values.joined(separator: " · ")
        }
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
        case .unknown: return t("Неизвестно", "Unknown", "Невідомо")
        }
    }

    private var exportText: String {
        var lines: [String] = []
        let iso = ISO8601DateFormatter()
        let append = { (entry: DiagnosticsEntry, source: String) in
            if let run = entry.run {
                var fields = ["run=" + run.state.rawValue, "stage=" + run.stage.rawValue]
                if let provider = run.selectedProvider { fields.append("provider=" + provider) }
                if let model = run.selectedModel { fields.append("model=" + model) }
                if let provider = run.runtimeProvider { fields.append("actualProvider=" + provider) }
                if let model = run.runtimeModel { fields.append("actualModel=" + model) }
                if let status = run.providerStatus { fields.append("providerHTTP=" + String(status)) }
                if let status = run.hermesStatus { fields.append("hermesHTTP=" + String(status)) }
                if let reason = run.reason { fields.append("reason=" + reason) }
                if let source = run.source { fields.append("evidence=" + source.rawValue) }
                if let limit = run.tokenLimit { fields.append("tokenLimit=" + String(limit)) }
                if let requested = run.requestedTokens { fields.append("requestedTokens=" + String(requested)) }
                lines.append(iso.string(from: entry.timestamp) + " " + source + " " + exportName(for: entry) + " " + entry.operation + " " + fields.joined(separator: " ") + " " + String(entry.durationMs) + "ms")
                return
            }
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
                      let duration = item["durationMs"] as? Int else { return nil }
                if engine == .hermes && operation == "turn/result" {
                    guard let rawState = item["runState"] as? String, let state = DiagnosticsRunState(rawValue: rawState),
                          let rawStage = item["stage"] as? String, let stage = DiagnosticsRunStage(rawValue: rawStage) else { return nil }
                    let evidence = item["evidence"] as? CodexJSON ?? [:]
                    let run = DiagnosticsRunDetail(state: state, stage: stage,
                        selectedModel: item["selectedModel"] as? String, selectedProvider: item["selectedProvider"] as? String,
                        runtimeModel: item["runtimeModel"] as? String, runtimeProvider: item["runtimeProvider"] as? String,
                        reason: evidence["reason"] as? String, source: (evidence["source"] as? String).flatMap(DiagnosticsFailureSource.init(rawValue:)),
                        providerStatus: evidence["providerStatus"] as? Int, hermesStatus: evidence["hermesStatus"] as? Int,
                        tokenLimit: evidence["tokenLimit"] as? Int, requestedTokens: evidence["requestedTokens"] as? Int)
                    return DiagnosticsEntry(timestamp: date, engine: engine, operation: operation, outcome: state.outcome,
                                            httpStatus: nil, durationMs: duration, profileID: profileID, run: run)
                }
                guard let status = item["status"] as? Int else { return nil }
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
