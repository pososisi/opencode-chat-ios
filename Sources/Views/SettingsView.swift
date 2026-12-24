import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var mega = MegaCloudController()
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var engines = EngineRegistry.shared

    @State private var confirmDisconnect = false
    @State private var checkingConnection = false
    @State private var showMegaLogin = false
    @State private var confirmRestore = false
    @State private var cloudBusy = false
    @State private var cloudError: String?
    @State private var cloudStatus: String?

    var body: some View {
        NavigationStack {
            general.navigationTitle(Text("Настройки"))
        }
    }

    private var general: some View {
        List {
            Section {
                SettingsIdentityCard(name: engines.activeProfile?.name ?? "OpenCode", subtitle: store.connection?.baseURL ?? "Не подключено",
                                     symbol: "chevron.left.forwardslash.chevron.right")
                    .listRowBackground(AppTheme.cardBackground)
                    .listRowSeparatorTint(AppTheme.glassStroke)
                NavigationLink { serverSettings } label: {
                    SettingsConnectionStatus(name: engines.activeProfile?.name ?? "OpenCode", quality: store.connectionQuality, latency: store.latencyMilliseconds)
                }.listRowBackground(AppTheme.cardBackground)
            }
            Section { EngineConnectionRows() }
            Section("Основные") {
                NavigationLink { AccentColorView() } label: {
                    SettingsRow(title: "Внешний вид", subtitle: theme.preset.name, symbol: "paintpalette.fill")
                }
                LanguageSettingsRow()
            }.listRowBackground(AppTheme.cardBackground)
            Section("Рабочее пространство") {
                NavigationLink {
                    OpenCodeIntegrations()
                } label: {
                    SettingsRow(title: "Интеграции", subtitle: "Сборка приложений, GitHub и инструменты агента",
                                symbol: "square.grid.2x2")
                }
                NavigationLink {
                    memorySettings
                } label: {
                    SettingsRow(title: "Облачная память", subtitle: "Зашифрованные резервные копии", symbol: "icloud")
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
            await engines.refreshInactiveConnections()
        }
    }

    private func measureConnection() async {
        guard !checkingConnection, let profile = engines.activeProfile, profile.kind == .openCode else { return }
        checkingConnection = true
        defer { checkingConnection = false }
        let reachable = await store.wakeForUse()
        guard !Task.isCancelled, engines.activeProfile?.id == profile.id else { return }
        engines.measure(store.connectionQuality, latency: store.latencyMilliseconds, for: profile.id)
        engines.report(reachable ? .idle : .offline, for: profile.id)
    }

    private var memorySettings: some View {
        List { Section("MEGA") { megaSection } }
            .settingsSurface().navigationTitle(Text("Облачная память"))
            .alert("Загрузить память из MEGA?", isPresented: $confirmRestore) {
                Button("Импортировать чаты") { restore() }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Будут восстановлены чаты, настройки, привязки GitHub/Codemagic и токены. Уже существующие чаты с теми же ID будут пропущены.")
            }
            .sheet(isPresented: $showMegaLogin) { MegaLoginView(controller: mega) }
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

                SettingsConnectionStatus(
                    name: CatalogLanguage.text("Статус", "Status", "Статус"),
                    quality: store.connectionQuality, latency: store.latencyMilliseconds
                )
                Button(role: .destructive) {
                    confirmDisconnect = true
                } label: {
                    Label("Отключиться", systemImage: "xmark.circle")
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

    @ViewBuilder
    private var megaSection: some View {
        if let account = mega.account {
            LabeledContent("MEGA") {
                Text(account.email)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            if account.spaceTotal > 0 {
                LabeledContent("Хранилище") {
                    Text("\(formatBytes(account.spaceUsed)) из \(formatBytes(account.spaceTotal))")
                        .foregroundStyle(.secondary)
                }
            }

            Button {
                backup()
            } label: {
                Label("Сохранить всё в MEGA (зашифровано)", systemImage: "icloud.and.arrow.up")
            }
            .disabled(cloudBusy || store.isLoading)

            Button {
                confirmRestore = true
            } label: {
                Label("Загрузить память из MEGA", systemImage: "icloud.and.arrow.down")
            }
            .disabled(cloudBusy || store.isLoading)

            Button(role: .destructive) {
                Task { @MainActor in
                    await mega.logout()
                }
            } label: {
                Label("Отключить MEGA", systemImage: "person.crop.circle.badge.xmark")
            }
        } else {
            Button {
                showMegaLogin = true
            } label: {
                Label("Войти в MEGA", systemImage: "cloud")
            }

            Text("Вход по e-mail и паролю MEGA. В архив попадают все данные: чаты, настройки, привязки проектов, GitHub и Codemagic (включая токены), ссылки на сборки. Файлы шифруются AES-256-GCM ключом из пароля MEGA; в облаке не остаётся открытых токенов или текстов чатов. Если сменить пароль MEGA, старые копии этим паролем уже не расшифруются — сначала сохраните новую копию.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        if cloudBusy || mega.isBusy {
            HStack(spacing: 10) {
                ProgressView()
                Text(mega.statusText ?? cloudStatus ?? "Работаем с MEGA…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Button("Отменить") {
                    mega.cancel()
                    cloudStatus = nil
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
            }
        } else if let cloudStatus {
            Text(LocalizedStringKey(cloudStatus))
                .font(.footnote)
                .foregroundStyle(.secondary)
        }

        if let cloudError {
            Text(LocalizedStringKey(cloudError))
                .font(.footnote)
                .foregroundStyle(.red)
        }
    }

    private func backup() {
        guard !cloudBusy else { return }

        cloudBusy = true
        cloudError = nil
        cloudStatus = "Готовим архив: чаты, GitHub, Codemagic, настройки…"

        Task { @MainActor in
            do {
                let bundle = try await store.makeMemoryBackupBundle()
                cloudStatus = "Шифруем и загружаем в MEGA…"

                if await mega.upload(bundle) {
                    cloudStatus = mega.statusText ?? "Память сохранена в MEGA"
                } else {
                    cloudError = mega.errorMessage
                    mega.errorMessage = nil
                }
            } catch {
                cloudError = error.localizedDescription
            }

            cloudBusy = false
        }
    }

    private func restore() {
        guard !cloudBusy else { return }

        cloudBusy = true
        cloudError = nil
        cloudStatus = "Скачиваем архив из MEGA…"

        Task { @MainActor in
            do {
                guard let bundle = await mega.downloadBundle() else {
                    cloudError = mega.errorMessage ?? "Не удалось скачать резервную копию."
                    mega.errorMessage = nil
                    cloudBusy = false
                    return
                }

                cloudStatus = "Расшифровываем и импортируем чаты, GitHub и Codemagic…"
                let result = try await store.restoreMemory(bundle: bundle)
                cloudStatus = "Импортировано чатов: \(result.imported), пропущено: \(result.skipped), всего: \(result.total). Интеграции и настройки восстановлены."
            } catch {
                cloudError = error.localizedDescription
            }

            cloudBusy = false
        }
    }

    private func formatBytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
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

/// Compact, single-screen overview shared by all engines. The background is the
/// actual workspace backdrop, rather than a different theme for the About page.
private struct AboutOpenedChatView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    static var version: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        return "\(version) (\(build))"
    }

    private func t(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    private func accentGradient(_ opacity: Double) -> LinearGradient {
        LinearGradient(colors: [AppTheme.accentSecondary.opacity(opacity), AppTheme.accent.opacity(opacity)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    private var introduction: some View {
        VStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .fill(accentGradient(reduceTransparency ? 0.2 : 0.12))
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .strokeBorder(accentGradient(0.55), lineWidth: 1)
                Image(systemName: "terminal.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(AppTheme.actionGradient)
            }
            .frame(width: 82, height: 82)
            .shadow(color: reduceTransparency ? .clear : AppTheme.accent.opacity(0.26), radius: 18, y: 4)
            .accessibilityHidden(true)
            Text("Opened Chat")
                .font(.system(.largeTitle, design: .rounded).weight(.heavy))
                .foregroundStyle(AppTheme.primaryInk)
                .accessibilityAddTraits(.isHeader)
            Text(verbatim: t("Версия", "Version", "Версія") + " " + Self.version)
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            Text(verbatim: t("Открытый вайбкодинг на iPhone. Твои идеи, твой сервер, твои правила.",
                             "Open vibe coding on iPhone. Your ideas, your server, your rules.",
                             "Відкритий вайбкодинг на iPhone. Твої ідеї, твій сервер, твої правила."))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(AppTheme.accentBright)
                .padding(.top, 7)
                .fixedSize(horizontal: false, vertical: true)
        }.multilineTextAlignment(.center).frame(maxWidth: .infinity)
    }

    private func feature(_ title: String, _ description: String, symbol: String) -> some View {
        HStack(alignment: .top, spacing: 13) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(AppTheme.accentBright)
                .frame(width: 36, height: 36)
                .background(AppTheme.accent.opacity(0.13), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.headline.weight(.semibold)).foregroundStyle(AppTheme.accentBright)
                Text(verbatim: description).font(.subheadline).foregroundStyle(AppTheme.primaryInk.opacity(0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(AppTheme.cardBackground)
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(accentGradient(0.055))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(accentGradient(0.40), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
    }

    private var features: some View {
        VStack(spacing: 10) {
            feature(t("Четыре движка. Твой выбор.", "Four engines. Your choice.", "Чотири рушії. Твій вибір."),
                    t("OpenCode, Codex, Claude Code и Hermes Agent. Выбирай модели и продолжай диалог на своём сервере.",
                      "OpenCode, Codex, Claude Code and Hermes Agent. Choose models and continue the conversation on your server.",
                      "OpenCode, Codex, Claude Code та Hermes Agent. Обирай моделі й продовжуй діалог на своєму сервері."), symbol: "cpu")
            feature(t("От идеи до приложения", "From idea to app", "Від ідеї до застосунку"),
                    t("Файлы, проекты и терминал в Workspace. Сборки через GitHub, Codemagic и xtool.",
                      "Files, projects and terminal in Workspace. Build with GitHub, Codemagic and xtool.",
                      "Файли, проєкти й термінал у Workspace. Збірки через GitHub, Codemagic та xtool."), symbol: "hammer.fill")
            feature(t("Агент без границ", "More than a chat", "Агент без меж"),
                    t("MCP-инструменты, браузер, веб-поиск, голос и изображения. Подключай сервисы и подтверждай действия.",
                      "MCP tools, browser, web search, voice and images. Connect services and approve actions.",
                      "MCP-інструменти, браузер, вебпошук, голос і зображення. Підключай сервіси й підтверджуй дії."), symbol: "puzzlepiece.extension.fill")
        }
    }

    private var footer: some View {
        VStack(spacing: 5) {
            Link(destination: URL(string: "https://github.com/pososisi/opencode-chat-ios")!) {
                Label(t("Открытый проект на GitHub", "Open project on GitHub", "Відкритий проєкт на GitHub"), systemImage: "arrow.up.right.square")
                    .font(.footnote.weight(.semibold)).foregroundStyle(AppTheme.accentBright)
                    .frame(minHeight: 30)
            }
            Text(verbatim: t("Внешние сервисы и API могут оплачиваться отдельно.",
                             "External services and APIs may have separate costs.",
                             "Зовнішні сервіси й API можуть оплачуватися окремо."))
                .font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity)
    }

    var body: some View {
        let _ = paletteRevision
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 17) {
                    introduction
                    features
                    footer
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 19)
                .padding(.vertical, dynamicTypeSize.isAccessibilitySize ? 22 : 14)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height, alignment: .center)
            }
            .scrollIndicators(.hidden)
        }
        .background(AppBackdrop())
        .navigationTitle(t("О приложении", "About", "Про застосунок"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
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


// Same inline connection indicator on the front page in both modes.
struct SettingsConnectionStatus: View {
    @Environment(\.locale) private var locale
    let name: String
    let quality: ConnectionQuality
    let latency: Int?

    var body: some View {
        HStack(spacing: 12) {
            ConnectionPulse(quality: quality, latency: latency, compact: true)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: name).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk)
                Text(verbatim: L10n.text(quality.title, locale: locale) + (latency.map { " · " + L10n.format("%d мс", $0) } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }.frame(minHeight: 44).accessibilityElement(children: .combine)
    }
}
