import SwiftUI

struct DiagnosticsView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let engine: DiagnosticsEngine
    var api: CodexGateway? = nil
    @ObservedObject private var log = DiagnosticsStore.shared
    @State private var filter: DiagnosticsEngine?
    @State private var confirmClear = false
    @State private var serverEntries: [DiagnosticsEntry] = []
    @State private var serverLoading = false
    @State private var serverLoaded = false
    @State private var serverFailed = false
    @State private var showServerEntries = false

    init(engine: DiagnosticsEngine, api: CodexGateway? = nil) {
        self.engine = engine
        self.api = api
        _filter = State(initialValue: engine)
    }

    private func t(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    private var localEntries: [DiagnosticsEntry] {
        log.entries.filter { filter == nil || $0.engine == filter }
    }

    private var showServer: Bool {
        api != nil && (filter == nil || filter == engine)
    }

    var body: some View {
        let _ = paletteRevision
        List {
            Section {
                Picker(t("Движок", "Engine", "Рушій"), selection: $filter) {
                    Text(verbatim: t("Все движки", "All engines", "Усі рушії")).tag(nil as DiagnosticsEngine?)
                    ForEach(DiagnosticsEngine.allCases) { item in
                        Text(verbatim: item.title).tag(Optional(item))
                    }
                }
            } footer: {
                Text(verbatim: t("Только диагностика запросов. Адреса, ключи, тексты, пути и содержимое ошибок не записываются.", "Request diagnostics only. Addresses, keys, texts, paths and error contents are not logged.", "Лише діагностика запитів. Адреси, ключі, тексти, шляхи та вміст помилок не записуються."))
            }
            if showServer {
                serverSection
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
                Text(verbatim: t("До 125 последних запросов на каждый движок.", "Up to 125 recent requests per engine.", "До 125 останніх запитів для кожного рушія."))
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
                log.clear(filter)
            }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: filter?.title ?? t("Все движки", "All engines", "Усі рушії"))
        }
        .task { if showServer { await loadServer() } }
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
                    Label(engine.title, systemImage: "server.rack")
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
                Text(verbatim: entry.engine.title + " · " + entry.timestamp.formatted(date: .abbreviated, time: .standard))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(verbatim: outcomeTitle(entry.outcome) + (entry.httpStatus.map { " · HTTP \($0)" } ?? ""))
                    .font(.caption.weight(.medium))
            }
            Spacer(minLength: 4)
            Text(verbatim: "\(entry.durationMs) ms")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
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
            lines.append("\(iso.string(from: entry.timestamp)) \(source) \(entry.engine.title) \(entry.operation) \(entry.outcome.rawValue)\(entry.httpStatus.map { " HTTP \($0)" } ?? "") \(entry.durationMs)ms")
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
                    httpStatus: status, durationMs: duration)
            }.sorted { $0.timestamp > $1.timestamp }
        } catch {
            // No raw gateway error text: it may include private request contents.
            serverFailed = true
        }
    }
}
