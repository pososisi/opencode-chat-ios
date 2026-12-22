import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var mega = MegaCloudController()
    @ObservedObject private var theme = ThemeStore.shared
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var codemagic = CodemagicStore.shared

    @State private var confirmDisconnect = false
    @State private var showMegaLogin = false
    @State private var confirmRestore = false
    @State private var cloudBusy = false
    @State private var cloudError: String?
    @State private var cloudStatus: String?

    var body: some View {
        NavigationStack {
            general.navigationTitle("Настройки")
        }
    }

    private var general: some View {
        List {
            Section {
                SettingsIdentityCard(name: "OpenCode", subtitle: store.connection?.baseURL ?? "Не подключено",
                                     symbol: "chevron.left.forwardslash.chevron.right")
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                NavigationLink { serverSettings } label: {
                    SettingsConnectionStatus(quality: store.connectionQuality, latency: store.latencyMilliseconds)
                }.listRowBackground(AppTheme.cardBackground)
            }
            Section("Основные") {
                NavigationLink { AccentColorView() } label: {
                    SettingsRow(title: "Внешний вид", subtitle: theme.preset.name, symbol: "paintpalette.fill")
                }
                LanguageSettingsRow()
            }.listRowBackground(AppTheme.cardBackground)
            Section("Рабочее пространство") {
                NavigationLink {
                    integrations.navigationTitle("Интеграции")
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
                SettingsAbout()
            }
        }
        .settingsSurface()
    }

    private var memorySettings: some View {
        List { Section("MEGA") { megaSection } }
            .settingsSurface().navigationTitle("Облачная память")
            .confirmationDialog("Загрузить память из MEGA?", isPresented: $confirmRestore, titleVisibility: .visible) {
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

                Button {
                    Task { await store.ping() }
                } label: {
                    Label("Проверить подключение", systemImage: "waveform.path")
                }
                Button(role: .destructive) {
                    confirmDisconnect = true
                } label: {
                    Label("Отключиться", systemImage: "xmark.circle")
                }
            }.listRowBackground(AppTheme.cardBackground)

        }
        .settingsSurface()
        .navigationTitle("Подключение")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Отключиться от OpenCode?", isPresented: $confirmDisconnect, titleVisibility: .visible) {
            Button("Отключиться", role: .destructive) { store.disconnect() }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Ссылку можно будет ввести заново.") }
    }

    private var codemagicSubtitle: String {
        if codemagic.isConnected {
            return "Проектов: \(codemagic.connections.count)"
        }
        return "Сборки из чата"
    }

    private var exaSubtitle: String {
        let profiles = store.apiProfiles(for: "exa")
        if let active = profiles.first(where: \.isActive) ?? profiles.first {
            return "Подключено · \(active.displayLabel)"
        }
        return "Ключ API · веб-поиск для агента"
    }

    private var cloudflareSubtitle: String {
        if store.cloudflareConnected {
            return "Подключено · \(store.cloudflareModel.title)"
        }
        return "Токен и Account ID · картинки в чате"
    }

    private var juiceSubtitle: String {
        if store.juiceConnected {
            let name = store.juiceAccountName.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? "Подключено · Juice-1" : "Подключено · \(name)"
        }
        return "Ключ API · дизайн экранов для агента"
    }

    private var connectionDetail: String {
        if let latency = store.latencyMilliseconds, store.connectionQuality != .offline {
            return "\(latency) мс · обновляется автоматически"
        }
        if store.connectionQuality == .offline {
            return "Сервер не отвечает — нажмите для проверки"
        }
        return "Измеряем задержку…"
    }

    @State private var search = ""

    private func matches(_ text: String) -> Bool {
        search.isEmpty || text.localizedCaseInsensitiveContains(search)
    }

    private var integrations: some View {
        List {
            if !matches("Разработка GitHub git Сборки Codemagic CI xtool workflow actions IPA Поиск Exa веб Фото Cloudflare OpenAI изображения генерация картинок Дизайн Juice tryjuice.ai Речь голос микрофон диктовка") {
                Label("Ничего не найдено", systemImage: "magnifyingglass").foregroundStyle(.secondary)
            }
            if matches("Речь голос микрофон диктовка") {
                Section("Речь и голос") {
                NavigationLink { VoiceSettingsView() } label: {
                    SettingsRow(title: "Речь и голос", subtitle: store.voiceSettingsSubtitle, symbol: "waveform")
                }
                }.listRowBackground(AppTheme.cardBackground)
            }
            if matches("Сборки GitHub Actions workflow Codemagic CI xtool IPA") {
                Section("Сборка приложений") {
                    NavigationLink { BuildCenter(host: .openCode) } label: { BuildSettingsLabel() }
                }.listRowBackground(AppTheme.cardBackground)
            }
            if matches("Разработка GitHub git") {
                Section("Разработка") {
                    NavigationLink { GitHubSettingsView() } label: {
                        SettingsRow(title: "GitHub", subtitle: github.isConnected ? (github.login ?? github.tokenLabel) : "Подключить", symbol: "chevron.left.forwardslash.chevron.right")
                    }
                }.listRowBackground(AppTheme.cardBackground)
            }
            if matches("Сборки Codemagic CI") {
                Section("Сервисы сборки") {
                    NavigationLink { CodemagicSettingsView() } label: {
                        SettingsRow(title: "Codemagic", subtitle: codemagicSubtitle, symbol: "hammer.fill")
                    }
                }.listRowBackground(AppTheme.cardBackground)
            }
            if matches("Поиск Exa веб") {
                Section("Поиск") {
                    NavigationLink { ExaSettingsView() } label: {
                        SettingsRow(title: "Веб-поиск Exa", subtitle: exaSubtitle, symbol: "globe")
                    }
                }.listRowBackground(AppTheme.cardBackground)
            }
            if matches("Фото Cloudflare OpenAI изображения генерация картинок") {
                Section("Фото") {
                    NavigationLink { CloudflareSettingsView() } label: {
                        SettingsRow(title: "Изображения Cloudflare", subtitle: cloudflareSubtitle, symbol: "photo.stack")
                    }
                    NavigationLink { OpenCodeImageToolsView() } label: {
                        SettingsRow(title: "Изображения OpenAI", subtitle: "Генерация изображений", symbol: "photo.badge.plus")
                    }
                }.listRowBackground(AppTheme.cardBackground)
            }
            if matches("Дизайн Juice tryjuice.ai") {
                Section("Дизайн") {
                    NavigationLink { JuiceSettingsView() } label: {
                        SettingsRow(title: "Дизайн tryjuice.ai", subtitle: juiceSubtitle, symbol: "paintbrush")
                    }
                }.listRowBackground(AppTheme.cardBackground)
            }
        }
        .settingsSurface()
        .searchable(text: $search, prompt: "Название или категория")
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
            Text(cloudStatus)
                .font(.footnote)
                .foregroundStyle(.secondary)
        }

        if let cloudError {
            Text(cloudError)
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
    let title: String
    let subtitle: String
    let symbol: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 34, height: 34)
                .background(AppTheme.accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: L10n.text(title)).font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk)
                if !subtitle.isEmpty {
                    Text(verbatim: L10n.text(subtitle)).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct SettingsIdentityCard: View {
    let name: String
    let subtitle: String
    let symbol: String

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: symbol)
                .font(.title2.weight(.semibold))
                .foregroundStyle(AppTheme.actionInk)
                .frame(width: 56, height: 56)
                .background(AppTheme.actionGradient, in: RoundedRectangle(cornerRadius: 18))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(name).font(.title2.weight(.semibold)).foregroundStyle(AppTheme.primaryInk).accessibilityAddTraits(.isHeader)
                Text(verbatim: L10n.text(subtitle)).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(JuiceCardBackground(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}

struct SettingsAbout: View {
    var body: some View {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—"
        LabeledContent("Opened Chat", value: "\(version) (\(build))")
    }
}

extension View {
    func settingsSurface() -> some View {
        self.listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(AppBackdrop())
            .foregroundStyle(AppTheme.primaryInk)
    }
}


// Same inline connection indicator on the front page in both modes.
struct SettingsConnectionStatus: View {
    let quality: ConnectionQuality
    let latency: Int?

    var body: some View {
        HStack(spacing: 12) {
            ConnectionPulse(quality: quality, latency: latency, compact: true)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Подключение").font(.body.weight(.medium)).foregroundStyle(AppTheme.primaryInk)
                Text(verbatim: L10n.text(quality.title) + (latency.map { " · " + L10n.format("%d мс", $0) } ?? ""))
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
        }.frame(minHeight: 44).accessibilityElement(children: .combine)
    }
}
