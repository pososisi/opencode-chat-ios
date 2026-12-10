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
            List {
                Section("Оформление") {
                    NavigationLink {
                        AccentColorView()
                    } label: {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(
                                        LinearGradient(
                                            colors: [theme.accentBright, theme.accent],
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

                            Circle()
                                .fill(theme.accent)
                                .frame(width: 12, height: 12)
                                .shadow(color: theme.accent.opacity(0.35), radius: 3)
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

                Section("Интеграции") {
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
                                Text(codemagic.isConfigured ? codemagic.displayName : "Сборки из чата")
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
                        Text("0.7.0")
                            .foregroundStyle(.secondary)
                    }

                    Text("Opened chat — спокойный мобильный клиент к вашему серверу OpenCode: проекты, диалоги, модели, провайдеры и облачная память.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Настройки")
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
                Text("Чаты из архива будут добавлены в OpenCode. Уже существующие с теми же ID будут пропущены.")
            }
            .sheet(isPresented: $showMegaLogin) {
                MegaLoginView(controller: mega)
            }
        }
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
                Label("Сохранить память в MEGA", systemImage: "icloud.and.arrow.up")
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

            Text("Вход по e-mail и паролю MEGA. Архив чатов шифруется и хранится в вашем облаке.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        if cloudBusy || mega.isBusy {
            HStack(spacing: 10) {
                ProgressView()
                Text(cloudStatus ?? "Работаем с MEGA…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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
        cloudStatus = "Готовим архив чатов…"

        Task { @MainActor in
            do {
                let text = try await store.makeMemoryBackup()
                cloudStatus = "Загружаем в MEGA…"

                if await mega.upload(text) {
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
                guard let text = await mega.download() else {
                    cloudError = mega.errorMessage ?? "Не удалось скачать файл памяти."
                    mega.errorMessage = nil
                    cloudBusy = false
                    return
                }

                cloudStatus = "Импортируем чаты в OpenCode…"
                let result = try await store.restoreMemory(from: text)
                cloudStatus = "Импортировано: \(result.imported), пропущено: \(result.skipped), всего: \(result.total)"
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
