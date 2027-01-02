import SwiftUI
import AVFoundation

@MainActor
struct SupertonicVoiceSettings: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage(SupertonicVoiceClient.voiceStorageKey) private var voice = "F1"
    @AppStorage(SupertonicVoiceClient.speedStorageKey) private var speed = 1.05
    @State private var installed = SupertonicVoiceClient.isInstalled
    @State private var downloaded = SupertonicVoiceClient.downloadedBytes
    @State private var installing = false
    @State private var removing = false
    @State private var previewing = false
    @State private var confirmInstall = false
    @State private var confirmRemove = false
    @State private var problem: String?
    @State private var installTask: Task<Void, Never>?
    @State private var removeTask: Task<Void, Never>?
    @State private var previewTask: Task<Void, Never>?
    @State private var player: AVAudioPlayer?
    @State private var previewID = UUID()
    @State private var ownsAudioSession = false
    @State private var installID = UUID()

    private var busy: Bool { installing || removing || previewing }
    private var total: Int64 { SupertonicVoiceClient.totalBytes }
    private var selected: Bool { store.effectiveAgentVoiceProvider == .supertonic }
    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    var body: some View {
        List {
            Section {
                IntegrationDetailHeader(title: "Supertonic 3",
                    detail: t("Локальный нейросинтез речи на iPhone · 31 язык", "On-device neural TTS · 31 languages", "Локальний нейросинтез мовлення на iPhone · 31 мова"),
                    symbol: "speaker.wave.3.fill", metadata: .service("supertonic"),
                    status: installed
                        ? t("Модель скачана", "Model downloaded", "Модель завантажено")
                        : t("Модель не скачана", "Model not downloaded", "Модель не завантажено"))
            }
            Section {
                if installing {
                    ProgressView(value: Double(downloaded), total: Double(total))
                        .tint(AppTheme.accent)
                    Text(verbatim: ByteCountFormatter.string(fromByteCount: downloaded, countStyle: .file)
                        + " / " + ByteCountFormatter.string(fromByteCount: total, countStyle: .file))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button {
                        installTask?.cancel()
                    } label: {
                        Label(t("Отменить скачивание", "Cancel download", "Скасувати завантаження"), systemImage: "xmark.circle")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .nativeStretchActionButton()
                } else if !installed {
                    Button {
                        confirmInstall = true
                    } label: {
                        Label(t("Скачать модель", "Download model", "Завантажити модель"), systemImage: "arrow.down.circle")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .nativeStretchActionButton()
                    .tint(AppTheme.accent)
                    .disabled(busy || !SupertonicVoiceClient.supported)
                    if downloaded > 0 {
                        Text(verbatim: t("Сохранено ", "Retained ", "Збережено ")
                             + ByteCountFormatter.string(fromByteCount: downloaded, countStyle: .file))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let problem {
                    Text(verbatim: problem)
                        .font(.caption)
                        .foregroundStyle(AppTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text(verbatim: t("На устройстве", "On device", "На пристрої"))
            } footer: {
                Text(verbatim: t("Около 401 МБ. Скачивание только по вашей команде. Озвучивание без интернета и API-ключа; текст не отправляется в облако.",
                                 "About 401 MB. Downloads only when requested. Speech works offline with no API key; text never leaves your device.",
                                 "Близько 401 МБ. Завантаження лише за вашою командою. Озвучення без інтернету й API-ключа; текст не надсилається в хмару."))
            }
            if installed {
                Section {
                    persistentValuePicker(scope: "supertonic.voice", currentScope: { "supertonic.voice" },
                        title: t("Голос", "Voice", "Голос"), choices: SupertonicVoiceClient.voices.map { identifier in
                            (identifier, identifier + " · " + (identifier.hasPrefix("F")
                                ? t("Женский", "Female", "Жіночий") : t("Мужской", "Male", "Чоловічий")))
                        }, selection: $voice, enabled: !busy, validChoice: { _ in !busy })
                    VStack(alignment: .leading, spacing: 7) {
                        HStack {
                            Text(verbatim: t("Скорость речи", "Speech rate", "Швидкість мовлення"))
                            Spacer()
                            Text(verbatim: String(format: "%.2f×", speed)).monospacedDigit().foregroundStyle(.secondary)
                        }
                        Slider(value: $speed, in: 0.75...1.4, step: 0.05)
                            .tint(AppTheme.accent)
                            .disabled(busy)
                    }
                    Button {
                        if previewing { stopPreview() } else { startPreview() }
                    } label: {
                        Label(previewing ? t("Остановить", "Stop", "Зупинити")
                                        : t("Прослушать голос", "Preview voice", "Прослухати голос"),
                              systemImage: previewing ? "stop.fill" : "play.fill")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .nativeStretchActionButton()
                    .disabled(installing || removing)
                    Button {
                        store.selectAgentVoice(.supertonic)
                    } label: {
                        Label(t("Использовать для голосовых агента", "Use for agent voice messages", "Використовувати для голосових агента"),
                              systemImage: selected ? "checkmark.circle.fill" : "speaker.wave.2.fill")
                            .foregroundStyle(selected ? AppTheme.success : AppTheme.accent)
                    }
                    .disabled(busy || selected)
                } header: {
                    Text(verbatim: t("Голос агента", "Agent voice", "Голос агента"))
                } footer: {
                    Text(verbatim: t("Первое озвучивание загружает модель в память и может занять больше времени.",
                                     "First synthesis loads the model in memory and may take longer.",
                                     "Перше озвучення завантажує модель у пам’ять і може тривати довше."))
                }
            }
            if (installed || downloaded > 0) && !installing {
                Section {
                    Button(role: .destructive) {
                        confirmRemove = true
                    } label: {
                        Label(t("Удалить модель", "Remove model", "Видалити модель"), systemImage: "trash")
                    }
                    .disabled(busy)
                }
            }
            Section {
                Link("OpenRAIL-M", destination: SupertonicVoiceClient.licenseURL)
                Link("Supertonic 3", destination: URL(string: "https://huggingface.co/supertone-oss-archive/supertonic-3")!)
            } footer: {
                Text(verbatim: t("Условия использования модели: OpenRAIL-M. Установка не включает платные сервисы.",
                                 "Model terms: OpenRAIL-M. No paid services are activated.",
                                 "Умови використання моделі: OpenRAIL-M. Платні сервіси не активуються."))
            }
        }
        .integrationSurface()
        .navigationTitle("Supertonic 3")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refresh() }
        .onDisappear {
            installTask?.cancel()
            stopPreview()
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("openedchat.voice-note.playback.stop"))) { notification in
            if notification.object as? UUID != previewID { stopPreview() }
        }
        .alert(t("Скачать модель?", "Download the model?", "Завантажити модель?"), isPresented: $confirmInstall) {
            Button(t("Скачать", "Download", "Завантажити")) { startInstall() }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: t("Будет скачано около 401 МБ по HTTPS. Рекомендуется Wi-Fi. Модель распространяется по OpenRAIL-M.",
                             "About 401 MB will be downloaded over HTTPS. Wi-Fi recommended. Model is licensed under OpenRAIL-M.",
                             "Буде завантажено близько 401 МБ через HTTPS. Рекомендовано Wi-Fi. Модель поширюється за OpenRAIL-M."))
        }
        .alert(t("Удалить модель?", "Remove the model?", "Видалити модель?"), isPresented: $confirmRemove) {
            Button(t("Удалить", "Remove", "Видалити"), role: .destructive) { removeModel() }
            Button(t("Отмена", "Cancel", "Скасувати"), role: .cancel) {}
        } message: {
            Text(verbatim: t("Освободится место на iPhone. Для Supertonic потребуется повторное скачивание.",
                             "Free storage on the iPhone. Supertonic will need to be downloaded again.",
                             "Звільниться місце на iPhone. Supertonic треба буде завантажити знову."))
        }
    }

    private func refresh() {
        installed = SupertonicVoiceClient.isInstalled
        downloaded = SupertonicVoiceClient.downloadedBytes
        store.objectWillChange.send()
    }

    private func startInstall() {
        guard !busy else { return }
        installing = true
        problem = nil
        installID = UUID()
        let id = installID
        installTask = Task { @MainActor in
            do {
                try await SupertonicVoiceClient.install { bytes, _ in
                    Task { @MainActor in
                        guard installID == id, installing else { return }
                        downloaded = bytes
                    }
                }
            } catch is CancellationError {} catch {
                problem = error.localizedDescription
            }
            installing = false
            installTask = nil
            refresh()
        }
    }

    private func removeModel() {
        guard !busy else { return }
        removing = true
        problem = nil
        let previouslySelected = selected
        removeTask = Task { @MainActor in
            do {
                try await SupertonicVoiceClient.remove()
                if previouslySelected { store.selectAgentVoice(.system) }
            } catch { problem = error.localizedDescription }
            removing = false
            removeTask = nil
            refresh()
        }
    }

    private func startPreview() {
        guard !busy, installed, !VoiceMessageRecorder.microphoneInUse else { return }
        problem = nil
        previewing = true
        let id = UUID()
        previewID = id
        let text = t("Привет! Так звучит голос вашего агента. Всё происходит на вашем iPhone.",
                     "Hello! This is your agent's voice. Everything runs on your iPhone.",
                     "Привіт! Так звучить голос вашого агента. Усе працює на вашому iPhone.")
        previewTask = Task { @MainActor in
            do {
                let audio = try await SupertonicVoiceClient.synthesize(text: text, voice: SupertonicVoiceClient.selectedVoice)
                try Task.checkCancellation()
                guard previewID == id else { return }
                guard !VoiceMessageRecorder.microphoneInUse else { stopPreview(); return }
                // Stop other app audio previews before owning the audio session.
                NotificationCenter.default.post(name: Notification.Name("openedchat.voice-note.playback.stop"), object: id)
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default)
                try session.setActive(true)
                ownsAudioSession = true
                let player = try AVAudioPlayer(data: audio)
                self.player = player
                guard player.play() else { throw VoiceAudioError.playbackFailed }
                while player.isPlaying { try await Task.sleep(nanoseconds: 100_000_000) }
            } catch is CancellationError {} catch {
                if previewID == id { problem = error.localizedDescription }
            }
            if previewID == id { stopPreview() }
        }
    }

    private func stopPreview() {
        previewID = UUID()
        previewTask?.cancel()
        previewTask = nil
        player?.stop()
        player = nil
        if ownsAudioSession {
            if !VoiceMessageRecorder.microphoneInUse {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
            ownsAudioSession = false
        }
        previewing = false
    }
}
