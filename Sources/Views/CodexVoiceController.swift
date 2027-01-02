import SwiftUI
import UIKit

@MainActor
final class CodexVoiceController: ObservableObject {
    enum Phase: Equatable { case idle, preparing, recording, transcribing, waiting, speaking }
    @Published private(set) var phase: Phase = .idle
    @Published private(set) var autoLoop = true
    @Published private(set) var hasSpeech = false
    @Published private(set) var conversationActive = false
    @Published var problem: String?
    @Published private(set) var inputLevel: CGFloat = 0
    @Published private(set) var failedVoiceDraft: VoiceMessageDraft?
    let audio = VoiceAudioEngine()
    private let recorder = VoiceMessageRecorder()
    private let pipeline = SpeechChunkPipeline()
    private var work: Task<Void, Never>?
    private var vad: Task<Void, Never>?
    private var ticket = UUID()
    private weak var conversationStore: AppStore?
    private var submitConversation: ((String) -> Bool)?
    private var resumeAfterBackground = false
    private var idleTimerBeforeConversation: Bool?
    var recording: Bool { phase == .recording }
    var busy: Bool { phase != .idle }

    // Preserve tap-to-record dictation in the ordinary chat composer.
    func toggle(store: AppStore, onTranscript: @escaping (String) -> Void) {
        guard !conversationActive else { return }
        if recording { finishDictation(store: store, onTranscript: onTranscript); return }
        guard !busy else { return }
        problem = nil
        beginRecording(conversation: false)
    }

    func beginConversation(store: AppStore, submit: @escaping (String) -> Bool) {
        guard !conversationActive else { return }
        stop()
        conversationStore = store
        submitConversation = submit
        conversationActive = true
        idleTimerBeforeConversation = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        autoLoop = true
        problem = nil
        beginRecording(conversation: true)
    }

    func setAutomatic(_ enabled: Bool, canListen: Bool) {
        autoLoop = enabled
        if !enabled, phase == .idle {
            work?.cancel()
            work = nil
            audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)
        }
        if enabled, canListen, conversationActive, phase == .idle {
            problem = nil
            beginRecording(conversation: true)
        }
    }

    func primaryAction(canListen: Bool) {
        guard conversationActive else { return }
        switch phase {
        case .idle:
            if canListen { problem = nil; beginRecording(conversation: true) }
        case .recording:
            if hasSpeech || !autoLoop { finishConversation() }
            else { pauseTurn() }
        case .speaking:
            cancelAudio()
            if autoLoop && canListen { beginRecording(conversation: true) }
        case .transcribing:
            pauseTurn()
        case .preparing, .waiting:
            break
        }
    }

    func pauseTurn() {
        resumeAfterBackground = false
        cancelAudio()
    }

    func suspendConversation() {
        guard conversationActive else { stop(); return }
        resumeAfterBackground = autoLoop && phase != .idle
        cancelAudio()
    }

    func resumeConversationIfAppropriate(canListen: Bool) {
        guard resumeAfterBackground, conversationActive, autoLoop, canListen, phase == .idle else { return }
        resumeAfterBackground = false
        beginRecording(conversation: true)
    }

    private func beginRecording(conversation: Bool) {
        guard phase == .idle, !VoiceMessageRecorder.microphoneInUse else { return }
        problem = nil
        phase = .preparing
        failedVoiceDraft = nil
        let token = UUID()
        ticket = token
        work = Task {
            audio.stopPlayback()
            await recorder.begin()
            guard !Task.isCancelled, ticket == token else { return }
            guard !conversation || conversationActive else { recorder.cancel(); return }
            guard recorder.isRecording else {
                conversationFailed(recorder.problem ?? "Не удалось начать запись TinyASR.")
                return
            }
            hasSpeech = false
            inputLevel = 0
            phase = .recording
            if conversation { startDetector(token: token) }
        }
    }

    private func startDetector(token: UUID) {
        vad?.cancel()
        vad = Task { @MainActor in
            var detector = VoiceTurnDetector()
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: VoiceTurnDetector.intervalNanoseconds) }
                catch { break }
                guard !Task.isCancelled, phase == .recording, ticket == token, conversationActive else { break }
                guard recorder.isRecording else {
                    conversationFailed("Запись прервана. Нажмите, чтобы продолжить.")
                    break
                }
                inputLevel = recorder.meter
                let action = detector.sample(level: Double(recorder.meter), automatic: autoLoop)
                if hasSpeech != detector.heardSpeech { hasSpeech = detector.heardSpeech }
                switch action {
                case .keepListening: continue
                case .finish: finishConversation()
                case .recycleSilence:
                    recorder.cancel()
                    hasSpeech = false
                    phase = .idle
                    beginRecording(conversation: true)
                case .manualLimit: conversationFailed("Достигнут лимит записи. Начните новый разговор.")
                }
                break
            }
        }
    }

    private func finishDictation(store: AppStore, onTranscript: @escaping (String) -> Void) {
        transcribe { [weak self] text in
            self?.audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)
            self?.phase = .idle
            if !text.isEmpty { onTranscript(text) }
        }
    }

    private func finishConversation() {
        guard conversationActive, conversationStore != nil else { pauseTurn(); return }
        transcribe { [weak self] text in
            guard let self, self.conversationActive else { return }
            if text.isEmpty {
                self.phase = .idle
                if self.autoLoop { self.beginRecording(conversation: true) }
                else { self.audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse) }
                return
            }
            self.phase = .waiting
            // Latch waiting before submitting, so a brief idle gateway state
            // between the transcript and its turn cannot restart the mic.
            if self.submitConversation?(text) != true, self.conversationActive {
                self.conversationFailed("Не удалось отправить голосовое сообщение. Проверьте чат.")
            }
        }
    }

    private func transcribe(completion: @escaping (String) -> Void) {
        guard phase == .recording else { return }
        vad?.cancel()
        vad = nil
        phase = .transcribing
        let token = ticket
        work = Task {
            let draft = await recorder.finish()
            guard !Task.isCancelled, ticket == token else { return }
            guard let draft else {
                conversationFailed(recorder.problem ?? "Запись не сохранена.")
                return
            }
            let text = draft.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else {
                failedVoiceDraft = draft
                conversationFailed(recorder.problem ?? "TinyASR не распознал речь. Запись сохранена.")
                return
            }
            failedVoiceDraft = nil
            completion(text)
        }
    }

    func playFailedVoiceDraft() {
        guard let failedVoiceDraft, !VoiceMessageRecorder.microphoneInUse else { return }
        do {
            audio.configureSession()
            try audio.play(data: failedVoiceDraft.data) { }
        } catch { problem = VoiceAudioError.playbackFailed.localizedDescription }
    }

    /// Invoked only when the corresponding server turn is confirmed complete.
    func speak(_ text: String, store: AppStore) {
        guard conversationActive, phase == .waiting, !VoiceMessageRecorder.microphoneInUse else { return }
        cancelAudio()
        problem = nil
        phase = .speaking
        let token = ticket
        audio.configureSession()
        let spoken = AgentActionMarker.speakRequests(in: text).joined(separator: "\n\n")
        let clean = VoiceSpeechText.clean(spoken.isEmpty ? text : spoken)
        let chunks = VoiceSpeechText.chunks(clean)
        let provider = store.speechProvider
        let language = AgentSynthesisLanguage.detect(clean)
        let voiceStudioSelection = store.voiceStudioSpeechSelection()
        if provider == .voiceStudio, voiceStudioSelection == nil {
            conversationFailed(CatalogLanguage.text("Настройте VoiceStudio.", "Configure VoiceStudio.", "Налаштуйте VoiceStudio."))
            return
        }
        let providerTTS = store.voiceUsesProviderTTS(for: clean, language: language)
        work = Task { await playChunks(chunks, index: 0, providerTTS: providerTTS,
                                       provider: provider, language: language, store: store, token: token, voiceStudioSelection: voiceStudioSelection) }
    }

    private func playChunks(_ chunks: [String], index: Int, providerTTS: Bool, provider: SpeechProvider,
                            language: String, store: AppStore, token: UUID, voiceStudioSelection: VoiceStudioSpeechSelection?) async {
        guard !Task.isCancelled, ticket == token, phase == .speaking, conversationActive else { return }
        guard store.speechProvider == provider, !VoiceMessageRecorder.microphoneInUse,
              provider != .voiceStudio || voiceStudioSelection == store.voiceStudioSpeechSelection() else { cancelAudio(); return }
        guard index < chunks.count else {
            pipeline.cancelAll()
            phase = .idle
            if autoLoop {
                work = Task {
                    do { try await Task.sleep(nanoseconds: 180_000_000) } catch { return }
                    guard !Task.isCancelled, ticket == token, phase == .idle, conversationActive, autoLoop else { return }
                    beginRecording(conversation: true)
                }
            } else { audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse) }
            return
        }
        let prefetch = providerTTS && provider != .supertonic && provider != .azureSpeech && provider != .voiceStudio
        if prefetch {
            for next in index...min(chunks.count - 1, index + 1) {
                pipeline.schedule(next, text: chunks[next]) {
                    guard store.speechProvider == provider else { throw CancellationError() }
                    return try await store.voiceSpeech(text: $0, language: language)
                }
            }
        }
        do {
            let data: Data
            if provider == .voiceStudio {
                guard let voiceStudioSelection else { throw VoiceAudioError.speechFailed }
                data = try await store.voiceStudioSpeech(text: chunks[index], selection: voiceStudioSelection)
            } else if prefetch {
                data = try await pipeline.data(for: index, text: chunks[index]) {
                    guard store.speechProvider == provider else { throw CancellationError() }
                    return try await store.voiceSpeech(text: $0, language: language)
                }
            } else if providerTTS {
                data = try await store.voiceSpeech(text: chunks[index], language: language)
            } else { data = try await audio.synthesizeSystemSpeech(text: chunks[index]) }
            guard !Task.isCancelled, ticket == token, phase == .speaking else { return }
            guard store.speechProvider == provider, !VoiceMessageRecorder.microphoneInUse,
              provider != .voiceStudio || voiceStudioSelection == store.voiceStudioSpeechSelection() else { cancelAudio(); return }
            try audio.play(data: data) { [weak self] in
                Task { @MainActor in
                    guard let self, self.ticket == token, self.phase == .speaking else { return }
                    self.work = Task { await self.playChunks(chunks, index: index + 1, providerTTS: providerTTS,
                                                               provider: provider, language: language, store: store, token: token, voiceStudioSelection: voiceStudioSelection) }
                }
            }
        } catch {
            guard !Task.isCancelled, ticket == token, phase == .speaking else { return }
            pipeline.cancelAll()
            guard store.speechProvider == provider, !VoiceMessageRecorder.microphoneInUse,
              provider != .voiceStudio || voiceStudioSelection == store.voiceStudioSpeechSelection() else { cancelAudio(); return }
            if providerTTS && provider != .supertonic && provider != .voiceStudio {
                problem = CatalogLanguage.text("Выбранный голос недоступен. Используется Apple.",
                                               "Selected voice unavailable. Using Apple.", "Вибраний голос недоступний. Використовується Apple.")
                await playChunks(chunks, index: index, providerTTS: false, provider: provider,
                                 language: language, store: store, token: token, voiceStudioSelection: nil)
            } else { conversationFailed(error.localizedDescription) }
        }
    }

    func conversationFailed(_ message: String) {
        cancelAudio()
        resumeAfterBackground = false
        problem = message
    }

    private func cancelAudio() {
        ticket = UUID()
        work?.cancel(); work = nil
        vad?.cancel(); vad = nil
        pipeline.cancelAll()
        recorder.cancel()
        inputLevel = 0
        audio.stopAll(releaseAudioSession: !VoiceMessageRecorder.microphoneInUse)
        hasSpeech = false
        phase = .idle
    }

    func stop() {
        cancelAudio()
        conversationActive = false
        failedVoiceDraft = nil
        if let previous = idleTimerBeforeConversation {
            UIApplication.shared.isIdleTimerDisabled = previous
            idleTimerBeforeConversation = nil
        }
        resumeAfterBackground = false
        conversationStore = nil
        submitConversation = nil
    }
}

struct CodexVoicePanel: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var store: AppStore
    @ObservedObject var voice: CodexVoiceController
    @ObservedObject var audio: VoiceAudioEngine
    let waiting: Bool
    let canInterrupt: Bool
    let model: String
    let provider: String
    let speechModel: String
    let submit: (String) -> Bool
    @Binding var nativeConfirmation: Bool
    let nativeConfirmationMessage: String
    let approveNative: () -> Void
    let cancelNative: () -> Void
    let interrupt: () -> Void
    let close: () -> Void

    private var title: String {
        if voice.phase == .speaking { return "Агент говорит" }
        if waiting || voice.phase == .waiting { return "Агент отвечает…" }
        switch voice.phase {
        case .idle: return "Готов слушать"
        case .preparing: return "Подготовка…"
        case .recording: return "Слушаю вас"
        case .transcribing: return "Распознаю речь…"
        case .waiting: return "Агент отвечает…"
        case .speaking: return "Агент говорит"
        }
    }
    private var orbMode: VoiceOrbMode {
        if voice.phase == .speaking { return audio.isPlaying ? .speaking : .thinking }
        if waiting || voice.phase == .waiting { return .thinking }
        if voice.problem != nil { return .attention }
        switch voice.phase {
        case .idle: return .idle
        case .preparing: return .connecting
        case .recording: return .listening
        case .transcribing, .waiting: return .thinking
        case .speaking: return .speaking
        }
    }

    var body: some View {
        let _ = paletteRevision
        VStack(spacing: 0) {
            topBar
            VoiceSessionCaption(model: model, provider: provider, speechModel: speechModel, status: L10n.text(title), problem: voice.problem)
                .padding(.top, 14)
            VoiceOrb(mode: orbMode, level: voice.phase == .speaking ? audio.agentLevel : voice.inputLevel)
            if voice.failedVoiceDraft != nil {
                Button(CatalogLanguage.text("Прослушать запись", "Play recording", "Прослухати запис")) { voice.playFailedVoiceDraft() }
            }
            Button {
                AppHaptics.light()
                if voice.phase == .waiting || waiting && voice.phase != .speaking {
                    if canInterrupt { voice.pauseTurn(); interrupt() }
                } else { voice.primaryAction(canListen: !waiting) }
            } label: {
                ZStack {
                    Circle()
                        .fill(AppTheme.actionGradient)
                        .frame(width: 68, height: 68)
                    if voice.phase == .speaking || voice.phase == .transcribing || waiting || voice.phase == .waiting {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                    } else if voice.phase == .preparing {
                        ProgressView().tint(.white)
                    } else if voice.recording {
                        Image(systemName: voice.hasSpeech || !voice.autoLoop ? "mic.fill" : "pause.fill")
                            .font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                    } else {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 22, weight: .bold)).foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(voice.phase == .preparing || ((waiting || voice.phase == .waiting) && voice.phase != .speaking && !canInterrupt))
            .accessibilityLabel(Text(verbatim: L10n.text(voice.phase == .speaking ? "Остановить озвучивание" : voice.recording ? "Отправить запись" : "Начать запись")))
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppBackdrop())
        .alert(CatalogLanguage.text("Подтвердить запуск", "Confirm launch", "Підтвердити запуск"), isPresented: $nativeConfirmation) {
            Button(CatalogLanguage.text("Разрешить один запуск", "Allow one launch", "Дозволити один запуск"), action: approveNative)
            Button(CatalogLanguage.text("Отмена", "Cancel", "Скасувати"), role: .cancel, action: cancelNative)
        } message: {
            Text(verbatim: nativeConfirmationMessage)
        }
        .task {
            guard !waiting else { return }
            voice.beginConversation(store: store, submit: submit)
        }
        .onChange(of: waiting) { busy in
            if !busy && scenePhase == .active {
                if !voice.conversationActive { voice.beginConversation(store: store, submit: submit) }
                else { voice.resumeConversationIfAppropriate(canListen: true) }
            }
        }
        .onChange(of: scenePhase) { next in
            if next == .background { voice.suspendConversation() }
            if next == .active { voice.resumeConversationIfAppropriate(canListen: !waiting) }
        }
        .onDisappear { voice.stop() }
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: close) {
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
                voice.setAutomatic(!voice.autoLoop, canListen: !waiting)
                AppHaptics.light()
            } label: {
                Text(LocalizedStringKey(voice.autoLoop ? "Авто" : "Вручную"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(voice.autoLoop ? AppTheme.accent : Color.secondary)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Capsule().fill(voice.autoLoop ? AppTheme.accent.opacity(0.14) : Color.primary.opacity(0.06)))
            }
            .buttonStyle(.plain)
        }
        .frame(height: 44)
    }
}
