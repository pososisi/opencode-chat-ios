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
                NavigationLink {
                    integrations.navigationTitle("Интеграции")
                } label: {
                    Label("Интеграции", systemImage: "square.grid.2x2")
                }
            }
            Section("Оформление") {
                NavigationLink {
                    AccentColorView()
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [theme.secondary, theme.accent],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            Image(systemName: "paintpalette.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Акцентный цвет")
                                .font(.body.weight(.medium))
                            Text(theme.preset.name)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        HStack(spacing: 3) {
                            Circle()
                                .fill(theme.accent)
                                .frame(width: 9, height: 9)
                            Circle()
                                .fill(theme.secondary)
                                .frame(width: 9, height: 9)
                        }
                        .shadow(color: theme.accent.opacity(0.30), radius: 3)
                    }
                }
            }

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
                    HStack(spacing: 12) {
                        ConnectionPulse(
                            quality: store.connectionQuality,
                            latency: store.latencyMilliseconds,
                            compact: true
                        )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(store.connectionQuality.title)
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text(connectionDetail)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Image(systemName: "hand.tap")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                Button(role: .destructive) {
                    confirmDisconnect = true
                } label: {
                    Label("Отключиться", systemImage: "xmark.circle")
                }
            }

            Section("Речь и голос") {
                NavigationLink {
                    VoiceSettingsView()
                } label: {
                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color(red: 0.95, green: 0.36, blue: 0.10),
                                            Color(red: 0.16, green: 0.52, blue: 0.86)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                            Image(systemName: "waveform")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                        .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Речь и голос")
                                .font(.body.weight(.medium))
                            Text(store.voiceSettingsSubtitle)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }

            Section("Облачная память") {
                megaSection
            }

            Section("О приложении") {
                HStack {
                    Text("Версия")
                    Spacer()
                    Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—")
                        .foregroundStyle(.secondary)
                }

                Text("Opened chat — спокойный мобильный клиент к вашему серверу OpenCode: проекты, диалоги, модели, провайдеры и облачная память.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppBackdrop())
        .confirmationDialog(
            "Отключиться от OpenCode?",
            isPresented: $confirmDisconnect,
            titleVisibility: .visible
        ) {
            Button("Отключиться", role: .destructive) {
                store.disconnect()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Ссылку можно будет ввести заново.")
        }
        .confirmationDialog(
            "Загрузить память из MEGA?",
            isPresented: $confirmRestore,
            titleVisibility: .visible
        ) {
            Button("Импортировать чаты") {
                restore()
            }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Будут восстановлены чаты, настройки, привязки GitHub/Codemagic и токены. Уже существующие чаты с теми же ID будут пропущены.")
        }
        .sheet(isPresented: $showMegaLogin) {
            MegaLoginView(controller: mega)
        }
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
            if !matches("Разработка GitHub git Сборки Codemagic CI xtool workflow actions IPA Поиск Exa веб Фото Cloudflare изображения Дизайн Juice tryjuice.ai") {
                Text("Ничего не найдено")
            }
            if matches("Сборки GitHub Actions workflow Codemagic CI xtool IPA") {
                Section("Сборка приложений") {
                    NavigationLink {
                        BuildCenter(host: .openCode)
                    } label: {
                        BuildSettingsLabel()
                    }
                }
            }
            if matches("Разработка GitHub git") {
                Section("Разработка") {
                    NavigationLink {
                        GitHubSettingsView()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color.primary.opacity(0.08))
                                Image(systemName: "chevron.left.forwardslash.chevron.right")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.primary)
                            }
                            .frame(width: 34, height: 34)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Connect GitHub")
                                    .font(.body.weight(.medium))
                                Text(github.isConnected ? (github.login ?? github.tokenLabel) : "Personal access token")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if matches("Сборки Codemagic CI") {
                Section("Сервисы сборки") {
                    NavigationLink {
                        CodemagicSettingsView()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(AppTheme.accent.opacity(0.14))
                                Image(systemName: "hammer.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(AppTheme.accent)
                            }
                            .frame(width: 34, height: 34)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Connect Codemagic")
                                    .font(.body.weight(.medium))
                                Text(codemagicSubtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }

                }
            }
            if matches("Поиск Exa веб") {
                Section("Поиск") {
                    NavigationLink {
                        ExaSettingsView()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(red: 0.16, green: 0.56, blue: 0.52).opacity(0.16))
                                Image(systemName: "globe.americas.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(Color(red: 0.16, green: 0.56, blue: 0.52))
                            }
                            .frame(width: 34, height: 34)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Веб-поиск Exa")
                                    .font(.body.weight(.medium))
                                Text(exaSubtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if matches("Фото Cloudflare изображения") {
                Section("Фото") {
                    NavigationLink {
                        CloudflareSettingsView()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                Color(red: 0.98, green: 0.64, blue: 0.12),
                                                Color(red: 0.92, green: 0.30, blue: 0.08)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                Image(systemName: "photo.stack.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .frame(width: 34, height: 34)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Изображения Cloudflare")
                                    .font(.body.weight(.medium))
                                Text(cloudflareSubtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if matches("Дизайн Juice tryjuice.ai") {
                Section("Дизайн") {
                    NavigationLink {
                        JuiceSettingsView()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [
                                                Color(red: 0.36, green: 0.30, blue: 0.92),
                                                Color(red: 0.86, green: 0.32, blue: 0.62)
                                            ],
                                            startPoint: .topLeading,
                                            endPoint: .bottomTrailing
                                        )
                                    )
                                Image(systemName: "paintpalette.fill")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            .frame(width: 34, height: 34)

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Дизайн tryjuice.ai")
                                    .font(.body.weight(.medium))
                                Text(juiceSubtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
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
