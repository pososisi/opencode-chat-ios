import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var engines = EngineRegistry.shared

    @State private var confirmDisconnect = false
    @State private var checkingConnection = false

    var body: some View {
        NavigationStack {
            general.navigationTitle(Text("Настройки"))
        }
    }

    private var general: some View {
        List {
            Section {
                SettingsIdentityCard(name: engines.activeProfile?.name ?? "OpenCode", subtitle: store.connection?.baseURL ?? "Не подключено",
                                     symbol: engines.activeProfile?.kind.symbol ?? "chevron.left.forwardslash.chevron.right")
                    .listRowBackground(AppTheme.cardBackground)
                    .listRowSeparatorTint(AppTheme.glassStroke)
                NavigationLink { serverSettings } label: {
                    LiveSettingsConnectionStatus(name: engines.activeProfile?.name ?? "OpenCode", profileID: engines.activeProfile?.id)
                }.listRowBackground(AppTheme.cardBackground)
            }
            Section { EngineConnectionRows() }
            Section("Основные") {
                NavigationLink { AccentColorView() } label: {
                    SettingsRow(title: "Внешний вид", subtitle: theme.preset.name, symbol: "paintpalette.fill")
                }
                LanguageSettingsRow()
                WorkspaceSettingsRow()
            }.listRowBackground(AppTheme.cardBackground)
            Section("Рабочее пространство") {
                NavigationLink {
                    OpenCodeIntegrations()
                } label: {
                    SettingsRow(title: "Интеграции", subtitle: "Сборка приложений, GitHub и инструменты агента",
                                symbol: "square.grid.2x2")
                }
                NavigationLink {
                    CloudMemorySettings(api: nil)
                } label: {
                    SettingsRow(title: "Облачная память", subtitle: CatalogLanguage.text("Keychain, проекты и чаты", "Keychain, projects and chats", "Keychain, проєкти й чати"), symbol: "icloud")
                }
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                NavigationLink { DiagnosticsView(engine: .opencode, profileID: store.diagnosticsProfileID) } label: {
                    SettingsRow(title: CatalogLanguage.text("Логи", "Logs", "Журнали"),
                                subtitle: CatalogLanguage.text("Диагностика запросов", "Request diagnostics", "Діагностика запитів"),
                                symbol: "doc.text.magnifyingglass")
                }
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                SettingsAbout()
            }
        }
        .settingsSurface()
        .refreshable {
            await measureConnection()
        }
    }

    private func measureConnection() async {
        guard !checkingConnection, let profile = engines.activeProfile, profile.kind.usesOpenCode,
              profile.storageScope == store.storageScope, store.isNetworkActive else { return }
        checkingConnection = true
        defer { checkingConnection = false }
        guard let reachable = await store.ping(), !Task.isCancelled, store.isNetworkActive,
              engines.activeProfile?.id == profile.id else { return }
        engines.measure(store.connectionTelemetry.sample, for: profile.id)
        engines.report(reachable ? .idle : .offline, for: profile.id)
    }

    private var serverSettings: some View {
        List {
            Section("Сервер OpenCode") {
                if let profile = engines.activeProfile {
                    EngineRenameRow(profileID: profile.id)
                }
                if let connection = store.connection {
                    LabeledContent("Адрес") {
                        Text(connection.baseURL)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    LabeledContent("Версия") {
                        Text(store.serverInfo?.version ?? "—")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Не подключено")
                        .foregroundStyle(.secondary)
                }

                LiveSettingsConnectionStatus(
                    name: CatalogLanguage.text("Статус", "Status", "Статус"),
                    profileID: engines.activeProfile?.id
                )
                Button(role: .destructive) {
                    confirmDisconnect = true
                } label: {
                    Label("Отключиться", systemImage: "xmark.circle")
                }
            }.listRowBackground(AppTheme.cardBackground)
            Section {
                DisclosureGroup(CatalogLanguage.text("Команды сервера", "Server commands", "Команди сервера")) {
                    ServerLifecycleCommands(kind: engines.activeProfile?.kind ?? .openCode)
                }
            }.listRowBackground(AppTheme.cardBackground)

        }
        .settingsSurface()
        .navigationTitle(Text("Подключение"))
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await measureConnection() }
        .alert("Отключиться от OpenCode?", isPresented: $confirmDisconnect) {
            Button("Отключиться", role: .destructive) { if let id = engines.activeProfile?.id { engines.remove(id) } }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Ссылку можно будет ввести заново.") }
    }


}


// Shared presentation for the OpenCode and Codex settings hierarchy.
struct SettingsRow: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.locale) private var locale
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        let _ = paletteRevision
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 34, height: 34)
                .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: L10n.text(title, locale: locale)).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk)
                if !subtitle.isEmpty {
                    Text(verbatim: L10n.text(subtitle, locale: locale)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct SettingsIdentityCard: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.locale) private var locale
    let name: String
    let subtitle: String
    let symbol: String

    var body: some View {
        let _ = paletteRevision
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(AppTheme.actionInk)
                .frame(width: 56, height: 56)
                .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 18))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.title2.weight(.semibold)).foregroundStyle(AppTheme.primaryInk).accessibilityAddTraits(.isHeader)
                Text(verbatim: L10n.text(subtitle, locale: locale)).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct SettingsAbout: View {
    var body: some View {
        NavigationLink { AboutOpenedChatView() } label: {
            SettingsRow(title: CatalogLanguage.text("О приложении", "About", "Про застосунок"),
                        subtitle: "Opened Chat · " + AboutOpenedChatView.version, symbol: "info.circle.fill")
        }
        .listRowBackground(AppTheme.cardBackground)
    }
}

extension View {
    func settingsSurface() -> some View {
        self.listStyle(.insetGrouped)
            .scrollIndicators(.hidden)
            .scrollContentBackground(.hidden)
            .background(AppBackdrop())
            .foregroundStyle(AppTheme.primaryInk)
    }
}


// Subscribe at the leaf so changing latency cannot invalidate the settings
// navigation stack or any presented native menus.
struct LiveSettingsConnectionStatus: View {
    @ObservedObject private var measurements = EngineRegistry.shared.connectionMeasurements
    let name: String
    let profileID: UUID?

    var body: some View {
        let sample = profileID.flatMap { measurements.values[$0] }
        SettingsConnectionStatus(name: name, quality: sample?.quality ?? .unknown, latency: sample?.latency,
                                 history: sample?.latencyHistory ?? [], checkedAt: sample?.checkedAt)
    }
}

// Same inline connection indicator on the front page in both modes.
struct SettingsConnectionStatus: View {
    @Environment(\.locale) private var locale
    let name: String
    let quality: ConnectionQuality
    let latency: Int?
    var history: [Int] = []
    var checkedAt: Date?

    var body: some View {
        HStack(spacing: 12) {
            ConnectionPulse(quality: quality, latency: latency, history: history, checkedAt: checkedAt, compact: true)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk)
                Text(verbatim: L10n.text(quality.title, locale: locale) + (latency.map { " · " + L10n.format("%d мс", $0) } ?? ""))
                    .font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }.frame(minHeight: 44).accessibilityElement(children: .combine)
    }
}
