import SwiftUI
import UIKit

struct VoiceView: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let sessionID: String
    var onClose: (() -> Void)?

    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @StateObject private var audio = VoiceAudioEngine()

    @State private var phase: VoicePhase = .preparing
    @State private var lastUserText = ""
    @State private var lastAgentText = ""
    @State private var autoLoop = true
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
                VoiceOrb(mode: orbMode, level: phase == .speaking ? audio.agentLevel : audio.userLevel)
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
            guard store.voiceProviderConfigured else { return }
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
                    .foregroundStyle(Color.primary.opacity(0.66))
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
                if !autoLoop {
                    vadTask?.cancel()
                } else if case .paused = phase {
                    startListening()
                }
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
                provider: store.voiceSpeechModelTitle,
                status: L10n.text(statusTitle),
                problem: statusDetail
            )
            // Preserve transcript and explicit export access without putting
            // transcript cards back into the central voice surface.
            if !lastUserText.isEmpty || !lastAgentText.isEmpty {
                Menu {
                    if !lastUserText.isEmpty {
                        Button { openTranscript(lastUserText, isUser: true) } label: { Label("Ваша речь", systemImage: "mic") }
                    }
                    if !lastAgentText.isEmpty {
                        Button { openTranscript(lastAgentText, isUser: false) } label: { Label("Ответ агента", systemImage: "bubble.left") }
                    }
                } label: {
                    Image(systemName: "text.bubble").font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
                }
                .accessibilityLabel(Text(verbatim: CatalogLanguage.text("История диалога", "Conversation history", "Історія розмови")))
            }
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

        Task { @MainActor in
            do {
                let url = try await ChatSpeechPlayer.shared.exportAudio(
                    text: trimmed,
                    store: store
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
        guard !prepared else { return }
        prepared = true
        phase = .preparing
        UIApplication.shared.isIdleTimerDisabled = true

        await startAfterSetup()
    }

    private func startAfterSetup() async {
        guard store.voiceProviderConfigured else {
            phase = .needsSetup
            return
        }

        phase = .preparing
        if store.speechProvider == .groq, store.groqKeyPresent {
            await store.refreshGroqModels()
            await ensureGroqModel()
        }

        await store.setVoiceMode(true, sessionID: sessionID)

        let granted = await audio.requestPermission()
        guard granted else {
            phase = .permissionDenied
            return
        }

        audio.configureSession()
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
        guard store.voiceProviderConfigured else {
            phase = .needsSetup
            return
        }

        vadTask?.cancel()
        hasSpeechInTurn = false
        audio.configureSession()

        do {
            try audio.startRecording()
        } catch {
            fail(error.localizedDescription)
            return
        }

        phase = .listening
        startVoiceDetection()
    }

    private func startVoiceDetection() {
        vadTask?.cancel()

        vadTask = Task { @MainActor in
            var speechFrames = 0
            var silenceFrames = 0
            var totalFrames = 0
            var noiseFloor: CGFloat = 0.06

            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 100_000_000)
                guard !Task.isCancelled else { break }
                guard case .listening = phase else { break }

                totalFrames += 1
                let level = audio.userLevel
                let threshold = max(0.16, noiseFloor + 0.09)

                if level > threshold {
                    speechFrames += 1
                    silenceFrames = 0
                    if speechFrames == 5 {
                        hasSpeechInTurn = true
                    }
                } else {
                    noiseFloor = noiseFloor * 0.92 + level * 0.08
                    if speechFrames >= 5 {
                        silenceFrames += 1
                    }
                }

                if speechFrames >= 5, silenceFrames >= 9 {
                    finishListening()
                    break
                }

                if totalFrames >= 350 {
                    if hasSpeechInTurn {
                        finishListening()
                    } else {
                        pauseListening()
                    }
                    break
                }
            }
        }
    }

    private func finishListening() {
        guard case .listening = phase else { return }

        if !hasSpeechInTurn {
            pauseListening()
            return
        }

        vadTask?.cancel()
        vadTask = nil
        AppHaptics.light()

        guard let url = audio.stopRecording() else {
            phase = .paused
            return
        }

        phase = .transcribing
        turnTask?.cancel()
        turnTask = Task { @MainActor in
            do {
                let text = try await store.voiceTranscribe(fileURL: url)
                try? FileManager.default.removeItem(at: url)

                guard !Task.isCancelled else { return }

                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    startListening()
                    return
                }

                lastUserText = trimmed
                await sendToAgent(trimmed)
            } catch {
                try? FileManager.default.removeItem(at: url)
                guard !Task.isCancelled else { return }
                fail(error.localizedDescription)
            }
        }
    }

    private func pauseListening() {
        guard case .listening = phase else { return }

        vadTask?.cancel()
        vadTask = nil
        hasSpeechInTurn = false
        _ = audio.stopRecording()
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

        let ticket = UUID()
        speechTicket = ticket
        phaseAfterSpeech = finishPhase
        let spoken = AgentActionMarker.speakRequests(in: rawText)
            .joined(separator: "\n\n")
        let source = spoken.isEmpty ? rawText : spoken
        let text = cleanForSpeech(source, fallback: fallback)
        guard !text.isEmpty else {
            finishSpeaking()
            return
        }

        phase = .speaking

        if let engine = speechEngine(for: text) {
            await speakChunks(speechChunks(text), index: 0, engine: engine, ticket: ticket)
            return
        }

        do {
            let data = try await audio.synthesizeSystemSpeech(text: text)
            guard !Task.isCancelled, speechTicket == ticket, phase == .speaking else { return }
            try audio.play(data: data) {
                guard speechTicket == ticket, phase == .speaking else { return }
                finishSpeaking()
            }
        } catch {
            guard !Task.isCancelled, speechTicket == ticket, phase == .speaking else { return }
            fail(error.localizedDescription)
        }
    }

    private enum SpeechEngine {
        case openAI
        case groq
        case speechmatics
        case deepgram
    }

    private func speechEngine(for text: String) -> SpeechEngine? {
        guard !text.isEmpty, store.voiceTTSEnabled else { return nil }
        if store.voiceTTSRequiresEnglish, containsCyrillic(text) {
            return nil
        }
        switch store.speechProvider {
        case .openAI: return .openAI
        case .groq: return .groq
        case .speechmatics: return .speechmatics
        case .deepgram: return .deepgram
        }
    }

    private func containsCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x0400...0x04FF).contains(scalar.value)
        }
    }

    private func speakChunks(_ chunks: [String], index: Int, engine: SpeechEngine, ticket: UUID) async {
        guard !didTeardown, !Task.isCancelled, speechTicket == ticket, phase == .speaking else { return }
        guard index < chunks.count else {
            finishSpeaking()
            return
        }

        prefetchChunk(index, chunks: chunks, engine: engine)
        prefetchChunk(index + 1, chunks: chunks, engine: engine)

        do {
            let data = try await speechPipeline.data(
                for: index,
                text: chunks[index],
                synthesize: { text in
                    try await self.synthesizeSpeech(text, engine: engine)
                }
            )
            guard !didTeardown, !Task.isCancelled, speechTicket == ticket, phase == .speaking else { return }

            prefetchChunk(index + 1, chunks: chunks, engine: engine)
            prefetchChunk(index + 2, chunks: chunks, engine: engine)

            try audio.play(data: data) {
                guard speechTicket == ticket, phase == .speaking else { return }
                playbackTask = Task { @MainActor in
                    await speakChunks(chunks, index: index + 1, engine: engine, ticket: ticket)
                }
            }
        } catch {
            guard !didTeardown, !Task.isCancelled, speechTicket == ticket, phase == .speaking else { return }
            speechPipeline.cancelAll()
            let remaining = chunks.dropFirst(index).joined(separator: " ")
            do {
                let data = try await audio.synthesizeSystemSpeech(text: remaining)
                guard !Task.isCancelled, speechTicket == ticket, phase == .speaking else { return }
                try audio.play(data: data) {
                    guard speechTicket == ticket, phase == .speaking else { return }
                    finishSpeaking()
                }
            } catch {
                guard !Task.isCancelled, speechTicket == ticket, phase == .speaking else { return }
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
        case .openAI: return try await store.voiceSpeech(text: text)
        case .groq:
            return try await store.groqSpeech(text: text)
        case .speechmatics:
            return try await store.speechmaticsSpeech(text: text)
        case .deepgram:
            return try await store.deepgramSpeech(text: text)
        }
    }

    private func finishSpeaking() {
        guard !didTeardown else { return }

        if let nextPhase = phaseAfterSpeech {
            phaseAfterSpeech = nil
            phase = nextPhase
            return
        }

        if autoLoop {
            phase = .preparing
            turnTask?.cancel()
            turnTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 420_000_000)
                guard !Task.isCancelled else { return }
                guard case .preparing = phase else { return }
                startListening()
            }
        } else {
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
        audio.stopAll()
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
        audio.stopPlayback()
        _ = audio.stopRecording()

        if wasThinking {
            Task { @MainActor in await store.interrupt(sessionID: sessionID) }
        }

        phase = .paused
    }

    private func fail(_ message: String) {
        audio.stopPlayback()
        _ = audio.stopRecording()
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
        audio.stopAll()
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

    private func speechChunks(_ text: String) -> [String] {
        var result: [String] = []
        var remaining = text

        while !remaining.isEmpty {
            if remaining.count <= 190 {
                let trimmed = remaining.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { result.append(trimmed) }
                break
            }

            let limit = remaining.index(remaining.startIndex, offsetBy: 190)
            let prefix = remaining[..<limit]
            let cut = prefix.lastIndex(where: { ".!?;:".contains($0) })
                ?? prefix.lastIndex(where: { $0 == " " })
                ?? limit
            let chunk = remaining[..<cut]
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty { result.append(chunk) }
            remaining = String(remaining[cut...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return result
    }

    private func cleanForSpeech(_ rawText: String, fallback: String? = nil) -> String {
        var text = rawText

        text = text.replacingOccurrences(
            of: "(?s)```.*?```",
            with: " Код в чате. ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "\\[\\[[^\\]]*\\]\\]",
            with: " ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "\\[([^\\]]+)\\]\\([^)]+\\)",
            with: "$1",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "https?://\\S+",
            with: " ссылка ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "(?m)^\\s{0,3}#{1,6}\\s*",
            with: "",
            options: .regularExpression
        )
        text = text.replacingOccurrences(of: "`", with: "")
        text = text.replacingOccurrences(of: "*", with: "")
        text = text.replacingOccurrences(of: "_", with: "")
        text = text.replacingOccurrences(of: ">", with: "")
        text = text.replacingOccurrences(
            of: "\\s+",
            with: " ",
            options: .regularExpression
        )
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        if text.isEmpty {
            text = fallback ?? "Готово. Подробности в чате."
        }

        if text.count > 6000 {
            let limit = text.index(text.startIndex, offsetBy: 6000)
            text = String(text[..<limit])
                .trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        }

        return text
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
                                    .foregroundStyle(.secondary)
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
                            .foregroundStyle(.secondary)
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
