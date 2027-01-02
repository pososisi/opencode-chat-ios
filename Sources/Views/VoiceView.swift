import SwiftUI
import UIKit

struct VoiceView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let sessionID: String
    var onClose: (() -> Void)?

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @StateObject private var audio = VoiceAudioEngine()
    @StateObject private var recorder = VoiceMessageRecorder()
    @State private var captureTask: Task<Void, Never>?
    @State private var captureTicket = UUID()
    @State private var failedVoiceDraft: VoiceMessageDraft?

    @State private var phase: VoicePhase = .preparing
    @State private var lastUserText = ""
    @State private var lastAgentText = ""
    @State private var autoLoop = true
    @State private var resumeAfterBackground = false
    @State private var prepared = false
    @State private var didTeardown = false
    @State private var didSwitchModel = false
    @State private var previousModel: ModelRef?
    @State private var didRestoreModel = false
    @State private var showVoiceSettings = false
    @State private var turnTask: Task<Void, Never>?
    @State private var vadTask: Task<Void, Never>?
    @State private var phaseAfterSpeech: VoicePhase?
    @State private var hasSpeechInTurn = false
    @State private var expandedTranscript: ExpandedTranscript?
    @State private var speechPipeline = SpeechChunkPipeline()
    @State private var speechTicket = UUID()
    @State private var playbackTask: Task<Void, Never>?
    @State private var audioExport: VoiceShareFile?
    @State private var isExportingSpeech = false
    @State private var exportError: String?

    private var session: SessionInfo? {
        store.session(id: sessionID)
    }

    private var modelRef: ModelRef? {
        session?.model
    }

    private var modelName: String {
        guard let ref = modelRef else { return "Модель не выбрана" }
        if let match = store.models.first(where: {
            $0.providerID == ref.providerID && $0.id == ref.id
        }) {
            return match.name
        }
        if ref.providerID == "groq" {
            return store.groqModelName(for: ref.id)
        }
        return ref.id
    }

    private var providerName: String {
        guard let ref = modelRef else { return "Провайдер не выбран" }
        if let provider = store.providers.first(where: { $0.id == ref.providerID }) {
            return provider.name
        }
        return ref.providerID == "groq" ? "Groq" : ref.providerID
    }

    private var statusTitle: String {
        switch phase {
        case .preparing:
            return "Готовлю голосовой диалог…"
        case .listening:
            return "Слушаю вас"
        case .transcribing:
            return "Распознаю речь…"
        case .thinking:
            return "Агент отвечает…"
        case .speaking:
            return "Агент говорит"
        case .paused:
            return "Пауза"
        case .needsAttention:
            return "Нужен ответ в чате"
        case .permissionDenied:
            return "Нет доступа к микрофону"
        case .needsSetup:
            return "Речь не подключена"
        case .error:
            return "Не получилось"
        }
    }

    private var statusDetail: String? {
        if case .error(let message) = phase {
            return message
        }
        return nil
    }

    private var isSetupPhase: Bool {
        switch phase {
        case .needsSetup, .permissionDenied:
            return true
        default:
            return false
        }
    }

    var body: some View {
        let _ = paletteRevision
        ZStack {
            AppBackdrop()

            VStack(spacing: 0) {
                topBar
                answerBanner.padding(.top, 14)
                VoiceOrb(mode: orbMode, level: phase == .speaking ? audio.agentLevel : recorder.meter)
                if let failedVoiceDraft {
                    Button(CatalogLanguage.text("Прослушать запись", "Play recording", "Прослухати запис")) {
                        guard !VoiceMessageRecorder.microphoneInUse else { return }
                        do { audio.configureSession(); try audio.play(data: failedVoiceDraft.data) { } }
                        catch { fail(VoiceAudioError.playbackFailed.localizedDescription) }
                    }
                }
                controls
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 22)

            if let expanded = expandedTranscript {
                TranscriptOverlay(
                    text: expanded.text,
                    isUser: expanded.isUser,
                    isDownloading: isExportingSpeech,
                    onDownload: expanded.isUser ? nil : { downloadSpeech(expanded.text) },
                    onClose: closeTranscript
                )
                .transition(.opacity)
                .zIndex(20)
            }
        }
        .sheet(item: $audioExport) { item in
            ActivityView(items: [item.url])
        }
        .alert(
            "Не удалось скачать",
            isPresented: Binding(
                get: { exportError != nil },
                set: { if !$0 { exportError = nil } }
            )
        ) {
            Button("OK", role: .cancel) { exportError = nil }
        } message: {
            Text(verbatim: L10n.diagnostic(exportError ?? ""))
        }
        .sheet(isPresented: $showVoiceSettings, onDismiss: {
            Task { await startAfterSetup() }
        }) {
            NavigationStack {
                VoiceSettingsView()
                    .environmentObject(store)
            }
        }
        .task {
            await prepare()
        }
        .onChange(of: scenePhase) { next in
            if next == .background {
                let shouldResume = autoLoop && (phase == .listening || phase == .speaking || phase == .preparing)
                resumeAfterBackground = shouldResume
                stopTurn()
                audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)
            } else if next == .active, resumeAfterBackground {
                resumeAfterBackground = false
                if autoLoop, phase == .paused { startListening() }
            }
        }
        .onDisappear {
            teardown()
        }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button {
                close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .bold))
                    .accentActionForeground()
                    .frame(width: 44, height: 44)
                    .background(GlassPillBackground())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Закрыть голосовой диалог")

            Spacer()

            Text("Голосовой диалог")
                .font(.headline.weight(.semibold))
                .foregroundStyle(AppTheme.primaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.7)

            Spacer()

            Button {
                autoLoop.toggle()
                AppHaptics.light()
                // Metering stays active in manual mode. Only automatic
                // endpoint/renewal decisions change; toggling back works
                // even during an in-progress listening turn.
                if autoLoop, case .paused = phase { startListening() }
            } label: {
                Text(LocalizedStringKey(autoLoop ? "Авто" : "Вручную"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(autoLoop ? AppTheme.accent : Color.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        Capsule()
                            .fill(
                                autoLoop
                                    ? AppTheme.accent.opacity(0.14)
                                    : Color.primary.opacity(0.06)
                            )
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: L10n.text(autoLoop ? "Автоматический диалог включён" : "Автоматический диалог выключен")))
        }
        .frame(height: 44)
    }

    private var answerBanner: some View {
        VStack(spacing: 6) {
            VoiceSessionCaption(
                model: modelRef == nil ? L10n.text(modelName) : modelName,
                provider: store.voiceDialogueProviderTitle,
                speechModel: store.voiceDialogueSpeechModel,
                status: L10n.text(statusTitle),
                problem: statusDetail
            )
            // Preserve transcript and explicit export access without putting
            // transcript cards back into the central voice surface.
            if !lastUserText.isEmpty || !lastAgentText.isEmpty {
                transcriptMenu
            }
        }
    }

    private var transcriptMenu: some View {
        let profile = EngineRegistry.shared.activeProfile?.id
        let server = store.menuReceiptScope
        var tree = NativeMenuTree()
        if !lastUserText.isEmpty {
            tree.item("voice.user", L10n.text("Ваша речь"), symbol: "mic") {
                if !lastUserText.isEmpty { openTranscript(lastUserText, isUser: true) }
            }
        }
        if !lastAgentText.isEmpty {
            tree.item("voice.agent", L10n.text("Ответ агента"), symbol: "bubble.left") {
                if !lastAgentText.isEmpty { openTranscript(lastAgentText, isUser: false) }
            }
        }
        return PersistentNativeMenu(scope: server + "|voice|" + sessionID, tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && store.menuReceiptScope == server
        }, accessibilityTitle: CatalogLanguage.text("История диалога", "Conversation history", "Історія розмови")) {
            Image(systemName: "text.bubble").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
        }
    }

    private var orbMode: VoiceOrbMode {
        switch phase {
        case .preparing: return .connecting
        case .listening: return .listening
        case .transcribing, .thinking: return .thinking
        case .speaking: return audio.isPlaying ? .speaking : .thinking
        case .paused: return .idle
        case .error, .needsSetup, .permissionDenied, .needsAttention: return .attention
        }
    }

    private func downloadSpeech(_ text: String) {
        guard !isExportingSpeech else { return }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        isExportingSpeech = true
        exportError = nil
        let selectedProvider = store.speechProvider
        let voiceStudioSelection = store.voiceStudioSpeechSelection()

        Task { @MainActor in
            do {
                let url = try await ChatSpeechPlayer.shared.exportAudio(
                    text: trimmed,
                    store: store, selectedProvider: selectedProvider, voiceStudioSelection: voiceStudioSelection
                )
                isExportingSpeech = false
                audioExport = VoiceShareFile(url: url)
            } catch {
                isExportingSpeech = false
                exportError = error.localizedDescription
            }
        }
    }

    private func openTranscript(_ text: String, isUser: Bool) {
        AppHaptics.medium()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            expandedTranscript = ExpandedTranscript(text: text, isUser: isUser)
        }
    }

    private func closeTranscript() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
            expandedTranscript = nil
        }
    }

    private var controls: some View {
        VStack(spacing: 8) {
            Button {
                primaryAction()
            } label: {
                ZStack {
                    Circle()
                        .fill(primaryFill)
                        .frame(width: 68, height: 68)
                        .shadow(
                            color: primaryShadow,
                            radius: 10,
                            x: 0,
                            y: 5
                        )

                    switch phase {
                    case .preparing:
                        ProgressView()
                            .controlSize(.regular)
                            .tint(.white)
                    case .transcribing, .thinking, .speaking:
                        Image(systemName: "stop.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                    case .paused, .needsAttention, .error:
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                    case .needsSetup:
                        Image(systemName: "key.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                    case .permissionDenied:
                        Image(systemName: "mic.slash.fill")
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(.white)
                    case .listening:
                        Image(systemName: hasSpeechInTurn ? "mic.fill" : "pause.fill")
                            .font(.system(size: 23, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(phase == .preparing)
            .accessibilityLabel(Text(verbatim: L10n.text(primaryLabel)))
        }
    }

    private var primaryFill: Color {
        switch phase {
        case .listening:
            return AppTheme.accent
        case .speaking:
            return AppTheme.accent
        case .paused, .needsAttention, .error, .needsSetup, .permissionDenied:
            return AppTheme.working
        case .preparing, .transcribing, .thinking:
            return AppTheme.working.opacity(0.65)
        }
    }

    private var primaryShadow: Color {
        switch phase {
        case .listening:
            return AppTheme.accent.opacity(0.30)
        case .speaking:
            return AppTheme.accent.opacity(0.30)
        default:
            return AppTheme.working.opacity(0.22)
        }
    }

    private var primaryLabel: String {
        switch phase {
        case .preparing:
            return "Подготовка…"
        case .listening:
            return hasSpeechInTurn ? "Закончить и ответить" : "Пауза"
        case .transcribing, .thinking:
            return "Остановить"
        case .speaking:
            return "Остановить озвучивание"
        case .paused:
            return "Продолжить"
        case .needsAttention:
            return "Открыть чат"
        case .permissionDenied:
            return "Открыть настройки"
        case .needsSetup:
            return "Настроить речь"
        case .error:
            return "Повторить"
        }
    }

    private func primaryAction() {
        AppHaptics.light()

        switch phase {
        case .listening:
            if hasSpeechInTurn {
                finishListening()
            } else if !autoLoop {
                finishListening(allowUndetected: true)
            } else {
                pauseListening()
            }
        case .speaking:
            interruptSpeech()
        case .paused, .error:
            startListening()
        case .needsAttention:
            close()
        case .needsSetup:
            showVoiceSettings = true
        case .permissionDenied:
            Task { @MainActor in
                if await audio.requestPermission() {
                    audio.configureSession()
                    startListening()
                } else if let url = URL(string: UIApplication.openSettingsURLString) {
                    await UIApplication.shared.open(url)
                }
            }
        case .transcribing, .thinking:
            stopTurn()
        case .preparing:
            break
        }
    }

    private func prepare() async {
        guard !prepared, !didTeardown else { return }
        prepared = true
        phase = .preparing
        UIApplication.shared.isIdleTimerDisabled = true

        await startAfterSetup()
    }

    private func startAfterSetup() async {
        guard !didTeardown, !Task.isCancelled, scenePhase != .background else { return }

        phase = .preparing

        guard !didTeardown, !Task.isCancelled, scenePhase != .background else { return }
        await store.setVoiceMode(true, sessionID: sessionID)
        guard !didTeardown, !Task.isCancelled, scenePhase != .background else { return }

        let granted = await audio.requestPermission()
        guard !didTeardown, !Task.isCancelled, scenePhase != .background else { return }
        guard granted else {
            phase = .permissionDenied
            return
        }

        startListening()
    }

    private func ensureGroqModel() async {
        guard let ref = store.groqVoiceModelRef else { return }
        let current = store.session(id: sessionID)?.model
        if current?.id == ref.id, current?.providerID == ref.providerID {
            return
        }

        previousModel = current
        if await store.setSessionModel(sessionID: sessionID, ref: ref) {
            didSwitchModel = true
            previousModel = current
        } else {
            store.clearError()
        }
    }

    private func startListening() {
        guard !didTeardown, scenePhase != .background else { return }

        vadTask?.cancel()
        cancelCapture()
        hasSpeechInTurn = false
        failedVoiceDraft = nil
        phase = .preparing
        let ticket = captureTicket
        captureTask = Task { @MainActor in
            audio.stopPlayback()
            await recorder.begin()
            guard !didTeardown, !Task.isCancelled, captureTicket == ticket,
                  scenePhase != .background else { return }
            guard recorder.isRecording else {
                fail(recorder.problem ?? "Не удалось начать запись TinyASR.")
                return
            }
            phase = .listening
            captureTask = nil
            startVoiceDetection()
        }
    }

    private func cancelCapture() {
        captureTicket = UUID()
        captureTask?.cancel()
        captureTask = nil
        recorder.cancel()
    }

    private func startVoiceDetection() {
        vadTask?.cancel()
        vadTask = Task { @MainActor in
            var detector = VoiceTurnDetector()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: VoiceTurnDetector.intervalNanoseconds) }
                catch { break }
                guard !Task.isCancelled, !didTeardown, phase == .listening else { break }
                guard recorder.isRecording else {
                    fail("Запись прервана. Нажмите, чтобы продолжить.")
                    break
                }
                let action = detector.sample(level: Double(recorder.meter), automatic: autoLoop)
                if hasSpeechInTurn != detector.heardSpeech { hasSpeechInTurn = detector.heardSpeech }
                switch action {
                case .keepListening: continue
                case .finish:
                    finishListening()
                case .recycleSilence:
                    // Keep waiting without network calls or growing temp files.
                    recorder.cancel()
                    startListening()
                case .manualLimit:
                    fail("Достигнут лимит записи. Начните новый разговор.")
                }
                break
            }
        }
    }

    private func finishListening(allowUndetected: Bool = false) {
        guard case .listening = phase else { return }

        if !hasSpeechInTurn && !allowUndetected {
            pauseListening()
            return
        }

        vadTask?.cancel()
        vadTask = nil
        // Finalize the same TinyASR capture: no cloud/audio-upload path.
        phase = .transcribing
        turnTask?.cancel()
        let ticket = captureTicket
        turnTask = Task { @MainActor in
            let draft = await recorder.finish()
            guard !Task.isCancelled, !didTeardown, captureTicket == ticket else { return }
            guard let draft else {
                fail(recorder.problem ?? "Запись не сохранена.")
                return
            }
            let trimmed = draft.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                failedVoiceDraft = draft
                fail(recorder.problem ?? "TinyASR не распознал речь. Запись сохранена.")
                return
            }
            failedVoiceDraft = nil
            lastUserText = trimmed
            await sendToAgent(trimmed)
        }
    }

    private func pauseListening() {
        guard case .listening = phase else { return }

        vadTask?.cancel()
        vadTask = nil
        hasSpeechInTurn = false
        cancelCapture()
        audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)
        phase = .paused
    }

    private func sendToAgent(_ text: String) async {
        let baseline = Set((store.messagesBySession[sessionID] ?? []).map(\.id))
        let startedAt = Date()

        guard let session = store.session(id: sessionID) else {
            fail("Чат больше не существует.")
            return
        }

        phase = .thinking
        let outcome = await store.sendPrompt(text, in: session)

        guard !Task.isCancelled else { return }
        guard case .thinking = phase else { return }

        switch outcome {
        case .failed(let message):
            fail(message)
        case .sent:
            let pending = !(store.pendingPermissions[sessionID]?.isEmpty ?? true)
                || !(store.pendingQuestions[sessionID]?.isEmpty ?? true)
                || !(store.pendingForms[sessionID]?.isEmpty ?? true)

            let fresh = (store.messagesBySession[sessionID] ?? []).filter { message in
                !baseline.contains(message.id)
                    && message.isAssistant
                    && (message.createdAt ?? .distantPast) >= startedAt.addingTimeInterval(-3)
            }
            let reply = fresh.last {
                !$0.displayText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            let errorMessage = fresh.last?.errorText
                ?? store.progress(for: sessionID)?.errorText

            if pending {
                let pendingText = reply.map {
                    AgentActionMarker.stripping(from: ChatContextTitle.stripping(from: $0.displayText))
                } ?? ""
                lastAgentText = pendingText.isEmpty ? "Нужен ответ в чате." : pendingText
                await speak(
                    "Нужен ваш ответ в чате.",
                    fallback: "Нужен ваш ответ в чате.",
                    finishPhase: .needsAttention
                )
                return
            }

            if let errorMessage, !errorMessage.isEmpty {
                fail(errorMessage)
                return
            }

            let rawReply = ChatContextTitle.stripping(from: reply?.displayText ?? "")
            let spokenReply = AgentActionMarker.speakRequests(in: rawReply)
                .joined(separator: "\n\n")
            let displayReply = AgentActionMarker.stripping(from: rawReply)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !displayReply.isEmpty {
                lastAgentText = displayReply
            } else if !spokenReply.isEmpty {
                lastAgentText = spokenReply
            } else {
                lastAgentText = rawReply.isEmpty ? "Готово." : "Голосовое сообщение."
            }

            if rawReply.isEmpty {
                await speak("Готово. Подробности в чате.", fallback: "Готово. Подробности в чате.")
            } else {
                await speak(rawReply)
            }
        }
    }

    private func speak(
        _ rawText: String,
        fallback: String? = nil,
        finishPhase: VoicePhase? = nil
    ) async {
        guard !didTeardown, !Task.isCancelled else { return }

        speechPipeline.cancelAll()
        let ticket = UUID()
        speechTicket = ticket
        phaseAfterSpeech = finishPhase
        let spoken = AgentActionMarker.speakRequests(in: rawText)
            .joined(separator: "\n\n")
        let source = spoken.isEmpty ? rawText : spoken
        let text = VoiceSpeechText.clean(source, fallback: fallback ?? "Готово. Подробности в чате.")
        guard !text.isEmpty else {
            finishSpeaking()
            return
        }

        phase = .speaking
        audio.configureSession()

        let voiceStudioSelection = store.voiceStudioSpeechSelection()
        if store.speechProvider == .voiceStudio, voiceStudioSelection == nil {
            fail(CatalogLanguage.text("Настройте VoiceStudio.", "Configure VoiceStudio.", "Налаштуйте VoiceStudio."))
            return
        }
        let engine: SpeechEngine = store.speechProvider == .voiceStudio ? .voiceStudio : (speechEngine(for: text) ?? .system)
        await speakChunks(VoiceSpeechText.chunks(text), index: 0, engine: engine, ticket: ticket, voiceStudioSelection: voiceStudioSelection)
    }

    private enum SpeechEngine: Equatable {
        case system
        case openAI
        case groq
        case speechmatics
        case deepgram
        case elevenLabs
        case azureSpeech
        case supertonic
        case voiceStudio
    }

    private func speechEngine(for text: String) -> SpeechEngine? {
        guard !text.isEmpty, store.voiceTTSEnabled else { return nil }
        if store.voiceTTSRequiresEnglish, containsCyrillic(text) {
            return nil
        }
        switch store.speechProvider {
        case .system: return nil
        case .elevenLabs: return .elevenLabs
        case .azureSpeech: return store.voiceUsesProviderTTS(for: text) ? .azureSpeech : nil
        case .supertonic: return store.voiceUsesProviderTTS(for: text) ? .supertonic : nil
        case .openAI: return .openAI
        case .groq: return store.voiceUsesProviderTTS(for: text) ? .groq : nil
        case .speechmatics: return store.voiceUsesProviderTTS(for: text) ? .speechmatics : nil
        case .deepgram: return .deepgram
        case .voiceStudio: return .voiceStudio
        }
    }

    private func containsCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x0400...0x04FF).contains(scalar.value)
        }
    }

    private func speakChunks(_ chunks: [String], index: Int, engine: SpeechEngine, ticket: UUID, voiceStudioSelection: VoiceStudioSpeechSelection?) async {
        guard !didTeardown, !Task.isCancelled, speechTicket == ticket, phase == .speaking else { return }
        guard store.speechProvider != .voiceStudio || engine == .voiceStudio else {
            fail(CatalogLanguage.text("Настройки голоса изменились.", "Voice settings changed.", "Налаштування голосу змінилися."))
            return
        }
        guard index < chunks.count else {
            finishSpeaking()
            return
        }

        if engine != .system && engine != .voiceStudio {
            prefetchChunk(index, chunks: chunks, engine: engine)
            prefetchChunk(index + 1, chunks: chunks, engine: engine)
        }

        do {
            let data: Data
            if engine == .voiceStudio {
                guard let voiceStudioSelection else { throw VoiceAudioError.speechFailed }
                data = try await store.voiceStudioSpeech(text: chunks[index], selection: voiceStudioSelection)
            } else {
                data = try await speechPipeline.data(
                    for: index, text: chunks[index],
                    synthesize: { text in try await self.synthesizeSpeech(text, engine: engine) }
                )
            }
            guard !didTeardown, !Task.isCancelled, speechTicket == ticket, phase == .speaking else { return }

            if engine == .voiceStudio, voiceStudioSelection != store.voiceStudioSpeechSelection() { throw CancellationError() }
            if engine != .system && engine != .voiceStudio {
                prefetchChunk(index + 1, chunks: chunks, engine: engine)
            }

            try audio.play(data: data) {
                guard speechTicket == ticket, phase == .speaking else { return }
                playbackTask = Task { @MainActor in
                    await speakChunks(chunks, index: index + 1, engine: engine, ticket: ticket, voiceStudioSelection: voiceStudioSelection)
                }
            }
        } catch {
            guard !didTeardown, !Task.isCancelled, speechTicket == ticket, phase == .speaking else { return }
            speechPipeline.cancelAll()
            // Fall back only for the remaining chunks. System synthesis is
            // serialized, avoiding multiple AVSpeechSynthesizer writers.
            if engine != .system && engine != .voiceStudio {
                await speakChunks(chunks, index: index, engine: .system, ticket: ticket, voiceStudioSelection: nil)
            } else {
                fail(error.localizedDescription)
            }
        }
    }

    private func prefetchChunk(_ index: Int, chunks: [String], engine: SpeechEngine) {
        guard index < chunks.count else { return }
        let text = chunks[index]
        speechPipeline.schedule(index, text: text) { value in
            try await self.synthesizeSpeech(value, engine: engine)
        }
    }

    private func synthesizeSpeech(_ text: String, engine: SpeechEngine) async throws -> Data {
        switch engine {
        case .system: return try await audio.synthesizeSystemSpeech(text: text)
        case .openAI:
            guard store.speechProvider == .openAI else { throw CancellationError() }
            return try await OpenAIVoiceClient.speak(text: text, voice: store.openAIVoice)
        case .groq:
            return try await store.groqSpeech(text: text)
        case .speechmatics:
            return try await store.speechmaticsSpeech(text: text)
        case .deepgram:
            return try await store.deepgramSpeech(text: text)
        case .elevenLabs:
            return try await store.elevenLabsSpeech(text: text)
        case .azureSpeech:
            return try await store.azureSpeech(text: text)
        case .supertonic:
            return try await SupertonicVoiceClient.synthesize(text: text, language: AgentSynthesisLanguage.detect(text))
        case .voiceStudio:
            // Only the captured, non-prefetched VoiceStudio path may send.
            throw VoiceAudioError.speechFailed
        }
    }

    private func finishSpeaking() {
        guard !didTeardown else { return }
        speechPipeline.cancelAll()

        if let nextPhase = phaseAfterSpeech {
            phaseAfterSpeech = nil
            audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)
            phase = nextPhase
            return
        }

        if autoLoop, scenePhase != .background {
            phase = .preparing
            turnTask?.cancel()
            turnTask = Task { @MainActor in
                do { try await Task.sleep(nanoseconds: 180_000_000) } catch { return }
                guard !didTeardown, !Task.isCancelled, phase == .preparing else { return }
                if autoLoop { startListening() } else { audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse); phase = .paused }
            }
        } else {
            audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)
            phase = .paused
        }
    }

    private func interruptSpeech() {
        // Invalidate before stopping so a late synthesis or queued chunk can
        // never restart playback after the owner presses the square.
        speechTicket = UUID()
        turnTask?.cancel()
        turnTask = nil
        playbackTask?.cancel()
        playbackTask = nil
        speechPipeline.cancelAll()
        audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)
        if let next = phaseAfterSpeech {
            phaseAfterSpeech = nil
            phase = next
        } else if autoLoop {
            startListening()
        } else {
            phase = .paused
        }
    }

    private func stopTurn() {
        cancelCapture()
        let wasThinking = phase == .thinking
        vadTask?.cancel()
        vadTask = nil
        turnTask?.cancel()
        turnTask = nil
        hasSpeechInTurn = false
        speechTicket = UUID()
        playbackTask?.cancel()
        playbackTask = nil
        phaseAfterSpeech = nil
        speechPipeline.cancelAll()
        audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)

        if wasThinking {
            Task { @MainActor in await store.interrupt(sessionID: sessionID) }
        }

        phase = .paused
    }

    private func fail(_ message: String) {
        cancelCapture()
        vadTask?.cancel()
        vadTask = nil
        speechPipeline.cancelAll()
        audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)
        lastAgentText = ""
        phase = .error(message)
    }

    private func close() {
        teardown()
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func teardown() {
        guard !didTeardown else { return }
        didTeardown = true
        cancelCapture()
        resumeAfterBackground = false

        prepared = false
        vadTask?.cancel()
        vadTask = nil
        turnTask?.cancel()
        turnTask = nil
        hasSpeechInTurn = false
        speechTicket = UUID()
        playbackTask?.cancel()
        playbackTask = nil
        phaseAfterSpeech = nil
        speechPipeline.cancelAll()
        audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)
        UIApplication.shared.isIdleTimerDisabled = false

        let sessionID = self.sessionID
        Task { await store.setVoiceMode(false, sessionID: sessionID) }

        restorePreviousModel()
    }

    private func restorePreviousModel() {
        guard didSwitchModel, !didRestoreModel, let previous = previousModel else { return }
        didRestoreModel = true

        let sessionID = self.sessionID
        Task { @MainActor in
            var waited = 0
            while store.busySessions.contains(sessionID), waited < 30 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                waited += 1
            }
            _ = await store.setSessionModel(sessionID: sessionID, ref: previous)
        }
    }


}

private struct ExpandedTranscript: Identifiable {
    let id = UUID()
    let text: String
    let isUser: Bool
}

private struct VoiceShareFile: Identifiable {
    let id = UUID()
    let url: URL
}

private struct TranscriptBubble: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let text: String
    let isUser: Bool
    let colorScheme: ColorScheme
    let onOpen: () -> Void

    @State private var pressed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = paletteRevision
        HStack {
            if isUser { Spacer(minLength: 26) }

            Text(text)
                .font(.footnote)
                .lineLimit(4)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(
                            isUser
                                ? AppTheme.accent.opacity(0.16)
                                : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05)
                        )
                )
                .foregroundStyle(.primary)
                .opacity(pressed ? 0.82 : 1)
                .scaleEffect(pressed && !reduceMotion ? 0.97 : 1)
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .onLongPressGesture(minimumDuration: 0.3) {
                    pressed = false
                    onOpen()
                } onPressingChanged: { pressing in
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                        pressed = pressing
                    }
                }

            if !isUser { Spacer(minLength: 26) }
        }
        .transition(.opacity)
    }
}

private struct TranscriptOverlay: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let text: String
    let isUser: Bool
    let isDownloading: Bool
    let onDownload: (() -> Void)?
    let onClose: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let _ = paletteRevision
        ZStack {
            Rectangle()
                .fill(reduceTransparency ? AnyShapeStyle(AppTheme.chatBackground.opacity(0.96)) : AnyShapeStyle(.ultraThinMaterial))
                .ignoresSafeArea()
                .onTapGesture(perform: onClose)

            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Image(systemName: isUser ? "mic.fill" : "sparkles")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(isUser ? AppTheme.accent : .secondary)

                    Text(LocalizedStringKey(isUser ? "Ваша речь" : "Ответ агента"))
                        .font(.headline)

                    Spacer()

                    if let onDownload {
                        Button(action: onDownload) {
                            if isDownloading {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Image(systemName: "square.and.arrow.down")
                                    .font(.title3)
                                    .accentActionForeground()
                                    .contentShape(Circle())
                            }
                        }
                        .buttonStyle(.plain)
                        .disabled(isDownloading)
                        .accessibilityLabel("Скачать голосовое сообщение")
                    }

                    Button(action: onClose) {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title3)
                            .accentActionForeground()
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Закрыть")
                }
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 12)

                Divider()
                    .opacity(0.3)
                    .padding(.horizontal, 20)

                ScrollView {
                    Text(text)
                        .font(.body)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 18)
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: 430)
            }
            .background(GlassRoundedBackground(cornerRadius: 26))
            .padding(.horizontal, 22)
        }
        .accessibilityElement(children: .contain)
    }
}
