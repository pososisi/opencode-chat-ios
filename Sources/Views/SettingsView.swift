import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @StateObject private var mega = MegaCloudController()
    @ObservedObject private var theme = ThemeStore.shared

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
                    accentPicker

                    HStack(spacing: 12) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(AppTheme.toggleOn.opacity(0.14))
                            Image(systemName: "switch.2")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(AppTheme.toggleOn)
                        }
                        .frame(width: 32, height: 32)

                        VStack(alignment: .leading, spacing: 2) {
                            Text("Зелёные переключатели")
                                .font(.body.weight(.medium))
                            Text("Модели, провайдеры и API включаются зелёными тумблерами")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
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

                Section("Облачная память") {
                    megaSection
                }

                Section("О приложении") {
                    HStack {
                        Text("Версия")
                        Spacer()
                        Text("0.5.0")
                            .foregroundStyle(.secondary)
                    }

                    Text("OpenCode Chat — мобильный клиент к вашему серверу OpenCode: проекты, чаты, модели, провайдеры и облачная память.")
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

    private var accentPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(AppTheme.accent.opacity(0.16))
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Акцентный цвет")
                        .font(.body.weight(.medium))
                    Text("Кнопки, иконки, пузыри сообщений и вкладки")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 12) {
                ForEach(ThemeStore.presets) { preset in
                    Button {
                        theme.select(preset.id)
                    } label: {
                        ZStack {
                            Circle()
                                .fill(
                                    LinearGradient(
                                        colors: [preset.bright, preset.base],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 34, height: 34)
                                .shadow(color: preset.base.opacity(0.35), radius: 4, y: 2)

                            if theme.accentID == preset.id {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .overlay(
                            Circle()
                                .strokeBorder(
                                    theme.accentID == preset.id ? Color.primary.opacity(0.35) : Color.clear,
                                    lineWidth: 2
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(preset.name)
                }

                Spacer()
            }
        }
        .padding(.vertical, 3)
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
