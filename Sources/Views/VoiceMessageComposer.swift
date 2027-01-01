import AVFoundation
import SwiftUI
import UIKit

/// Inline voice notes, shared by the OpenCode and managed-engine composers.
/// The mic is kept outside the normal/recording branch so replacing the text
/// field does not cancel an in-progress press gesture.
@MainActor
struct VoiceMessageComposer<NormalContent: View>: View {
    @ObservedObject private var recorder: VoiceMessageRecorder
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var store: AppStore
    @AppStorage(ClientVoiceProvider.storageKey) private var providerSelection = ClientVoiceProvider.tinyASR.rawValue

    private let microphoneVisible: Bool
    private let scopeID: String
    private let isCurrentScope: @MainActor () -> Bool
    private let onSendText: (String) -> Bool
    private let onSendAudio: (VoiceMessageDraft) -> Bool
    private let normalContent: () -> NormalContent

    @State private var draft: VoiceMessageDraft?
    @State private var localDraft: VoiceMessageDraft?
    @State private var refinedProvider: ClientVoiceProvider?
    @State private var refining = false
    @State private var refinementFailed = false
    @State private var sendAsText = false
    @State private var isBeginning = false
    @State private var isFinalizing = false
    @State private var locked = false
    @State private var cancelArmed = false
    @State private var dragOffset: CGSize = .zero
    @State private var press: MicPress?
    @State private var operationID = UUID()
    @State private var operation: Task<Void, Never>?
    @State private var player: AVAudioPlayer?
    @State private var playbackTask: Task<Void, Never>?
    @State private var playbackIdentity = UUID()
    @State private var isPlaying = false
    @State private var playbackTime: TimeInterval = 0
    @State private var playbackProblem: String?
    @State private var playbackSessionActive = false
    @State private var sendingDraft = false
    @GestureState private var fingerDown = false

    private struct MicPress {
        enum Action: Equatable { case begin, finish, send }
        let action: Action
        let started: Date
    }

    init(
        recorder: VoiceMessageRecorder,
        microphoneVisible: Bool,
        scopeID: String,
        isCurrentScope: @escaping @MainActor () -> Bool,
        onSendText: @escaping (String) -> Bool,
        onSendAudio: @escaping (VoiceMessageDraft) -> Bool,
        @ViewBuilder normalContent: @escaping () -> NormalContent
    ) {
        self.recorder = recorder
        self.microphoneVisible = microphoneVisible
        self.scopeID = scopeID
        self.isCurrentScope = isCurrentScope
        self.onSendText = onSendText
        self.onSendAudio = onSendAudio
        self.normalContent = normalContent
    }

    private var showingVoice: Bool {
        recorder.busy || isBeginning || isFinalizing || draft != nil
    }

    private var selectedProvider: ClientVoiceProvider {
        ClientVoiceProvider(rawValue: providerSelection) ?? .tinyASR
    }

    private var finalizing: Bool { recorder.isFinishing || isFinalizing || refining }
    private var preparing: Bool { recorder.isStarting || isBeginning }
    private var transcript: String {
        (draft?.transcript ?? recorder.transcript).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func canSendDraft(asText: Bool) -> Bool {
        guard isCurrentScope(), let draft, !sendingDraft, !refining, !draft.data.isEmpty else { return false }
        let provider = selectedProvider
        if asText {
            return !transcript.isEmpty || (provider != .tinyASR && refinedProvider != provider)
        }
        return true
    }

    private var canSendLocal: Bool {
        guard isCurrentScope(), let localDraft, !refining, !sendingDraft else { return false }
        return sendAsText
            ? !localDraft.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            : !localDraft.data.isEmpty
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                if showingVoice {
                    voiceContent
                } else {
                    normalContent()
                }

                if recorder.isRecording && draft == nil && !finalizing {
                    pauseControl
                        .padding(.trailing, 27)
                        .padding(.bottom, 78)
                        .zIndex(1)
                }
                if microphoneVisible || showingVoice {
                    microphone
                        // Match the existing inner composer padding (7/6)
                        // plus its outer horizontal/bottom padding (12/2).
                        .padding(.trailing, showingVoice ? 10 : 19)
                        .padding(.bottom, showingVoice ? 3 : 8)
                        .zIndex(2)
                }
            }
            if let problem = playbackProblem ?? recorder.problem, !problem.isEmpty {
                Text(verbatim: problem)
                    .font(.caption)
                    .foregroundStyle(AppTheme.warning)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .accessibilityLabel(Text(verbatim: problem))
            }
            if refinementFailed && draft != nil {
                Button {
                    guard canSendLocal, let localDraft else { return }
                    dispatchDraft(localDraft, asText: sendAsText)
                } label: {
                    Text(verbatim: tr("Отправить локально", "Send locally", "Надіслати локально"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(.horizontal, 24)
                }
                .buttonStyle(.plain)
                .disabled(!canSendLocal)
                .opacity(canSendLocal ? 1 : 0.45)
                .accessibilityHint(Text(verbatim: tr("Не передавать запись сервису распознавания", "Do not send the recording to a transcription service", "Не передавати запис сервісу розпізнавання")))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showingVoice)
        .onChange(of: scopeID) { _ in reset() }
        .onChange(of: providerSelection) { _ in
            // Do not deliver a result for a service no longer selected by the
            // owner, and restore the local draft before the next explicit send.
            guard draft != nil else { return }
            if refining {
                operationID = UUID()
                operation?.cancel()
                operation = nil
                refining = false
            }
            draft = localDraft ?? draft
            refinedProvider = nil
            refinementFailed = false
            playbackProblem = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: .openedVoicePlaybackStop)) { notification in
            if notification.object as? UUID != playbackIdentity { stopPlayback() }
        }
        .onChange(of: scenePhase) { phase in
            // Requesting microphone permission also makes the scene inactive.
            // Do not cancel that system prompt; really leaving the app cancels.
            if phase != .active { stopPlayback() }
            if phase == .background { reset() }
        }
        .onChange(of: fingerDown) { down in
            guard !down else { return }
            // A competing system gesture can cancel DragGesture without
            // calling onEnded. Never leave an unlocked mic recording silently.
            DispatchQueue.main.async {
                if !fingerDown && press != nil {
                    press = nil
                    cancelArmed = false
                    dragOffset = .zero
                    if preparing {
                        // A microphone permission sheet can interrupt the
                        // initial press before capture actually starts.
                        locked = true
                    } else if !locked && draft == nil { reset() }
                }
            }
        }
        .onDisappear { reset() }
    }

    private var voiceContent: some View {
        VStack(spacing: 5) {
            transcriptCard
            if let disclosure = refinementDisclosure {
                Label(disclosure, systemImage: selectedProvider.isRemote ? "cloud" : "waveform")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
            }
            transportCard
        }
        .padding(.trailing, 70)
        .padding(.horizontal, 12)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Independent text field above audio controls. The recording is never
    // converted or sent just because the visible transcript changes.
    private var canSendText: Bool {
        guard isCurrentScope(), !finalizing, !preparing, !sendingDraft else { return false }
        if draft != nil { return canSendDraft(asText: true) }
        // A separate tap must not race the still-held microphone gesture.
        return locked && recorder.isRecording && press == nil &&
            (!transcript.isEmpty || selectedProvider != .tinyASR)
    }

    private var transcriptCard: some View {
        HStack(alignment: .center, spacing: 8) {
            transcriptText
                .font(.subheadline)
                .lineLimit(4)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)

            Button {
                guard canSendText else { return }
                if draft != nil {
                    sendDraft(asText: true)
                } else {
                    finish(sendImmediately: true, asText: true)
                }
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.9))
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(AppTheme.actionGradient))
                    Text(verbatim: tr("Текст", "Text", "Текст"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .frame(minWidth: 44, minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canSendText)
            .opacity(canSendText ? 1 : 0.42)
            .accessibilityLabel(Text(verbatim: tr("Отправить текст", "Send text", "Надіслати текст")))
            .accessibilityHint(Text(verbatim: tr("Отправить только расшифровку, без голосового сообщения", "Send only the transcript, without the voice message", "Надіслати лише розшифровку, без голосового повідомлення")))
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 7)
        .background(VoiceTranscriptGlass(active: recorder.isRecording && !recorder.isPaused && !finalizing && draft == nil))
    }

    private var refinementDisclosure: String? {
        let provider = selectedProvider
        guard showingVoice, provider != .tinyASR, provider != refinedProvider else { return nil }
        if refining {
            return tr("Распознаём через ", "Transcribing with ", "Розпізнаємо через ") + provider.title
        }
        return provider.isRemote
            ? tr("При отправке аудио уйдёт в ", "Sending will share audio with ", "При надсиланні аудіо перейде до ") + provider.title
            : tr("Расшифровка при отправке: ", "Transcription on send: ", "Розпізнавання при надсиланні: ") + provider.title
    }

    private var transcriptText: Text {
        if transcript.isEmpty {
            return Text(verbatim: transcriptPlaceholder).foregroundColor(.secondary)
        }
        if draft == nil && !recorder.transcriptPartial.isEmpty {
            // The recognizer revises the provisional suffix as more speech
            // arrives. Never concatenate revisions onto prior partial text.
            return Text(verbatim: recorder.transcriptCommitted).foregroundColor(.primary)
                + Text(verbatim: recorder.transcriptPartial).foregroundColor(.secondary)
        }
        return Text(verbatim: transcript).foregroundColor(.primary)
    }

    private var transcriptPlaceholder: String {
        if finalizing { return tr("Распознаём…", "Transcribing…", "Розпізнаємо…") }
        if draft != nil { return tr("Текст не распознан", "No transcript", "Текст не розпізнано") }
        if recorder.problem != nil {
            return tr("Можно отправить голосовое", "You can still send audio", "Можна надіслати голосове")
        }
        if recorder.isPaused { return tr("Запись на паузе", "Recording paused", "Запис на паузі") }
        if preparing { return tr("Подготовка микрофона…", "Preparing microphone…", "Підготовка мікрофона…") }
        return tr("Говорите…", "Speak…", "Говоріть…")
    }

    private var transportCard: some View {
        HStack(spacing: 10) {
            if let draft {
                Button {
                    togglePlayback(draft)
                } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(width: 28, height: 44)
                }
                .buttonStyle(.plain)
                .disabled(refining)
                .accessibilityLabel(Text(verbatim: isPlaying ? tr("Пауза", "Pause", "Пауза") : tr("Прослушать", "Play recording", "Прослухати")))
            } else {
                Circle()
                    .fill(recorder.isRecording && !recorder.isPaused ? Color.red : AppTheme.accent)
                    .frame(width: 9, height: 9)
                    .scaleEffect(recorder.isRecording && !reduceMotion ? 1 + min(0.3, max(0, recorder.meter) * 0.3) : 1)
                    .accessibilityHidden(true)
            }

            Text(verbatim: formattedTime(isPlaying ? playbackTime : (draft?.duration ?? recorder.elapsed)))
                .font(.system(.footnote, design: .monospaced).weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .fixedSize()
                .accessibilityLabel(Text(verbatim: tr("Длительность", "Duration", "Тривалість") + " " + formattedTime(draft?.duration ?? recorder.elapsed)))

            if draft == nil && locked && recorder.isRecording && !finalizing {
                Button {
                    guard press == nil else { return }
                    finish()
                } label: {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: tr("Завершить и прослушать", "Stop and preview", "Завершити й прослухати")))
            }

            Spacer(minLength: 2)

            if draft == nil && !locked && !finalizing && !preparing {
                Image(systemName: "chevron.left")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }

            Button {
                reset()
            } label: {
                Text(verbatim: tr("Отмена", "Cancel", "Скасувати"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(cancelArmed ? Color.red : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: tr("Удалить запись", "Discard recording", "Видалити запис")))
        }
        .padding(.horizontal, 13)
        .frame(minHeight: 52)
        .background(GlassRoundedBackground(cornerRadius: 28))
    }

    private var pauseControl: some View {
        Button {
            locked = true
            cancelArmed = false
            dragOffset = .zero
            if recorder.isPaused { recorder.resume() } else { recorder.pause() }
            feedback()
        } label: {
            Image(systemName: recorder.isPaused ? "play.fill" : "pause.fill")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 40, height: 40)
                .background(ChromeCircleBackground(diameter: 40))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(recorder.isPaused && !recorder.canResume)
        .accessibilityLabel(Text(verbatim: recorder.isPaused
            ? tr("Продолжить запись", "Resume recording", "Продовжити запис")
            : tr("Приостановить запись", "Pause recording", "Призупинити запис")))
    }

    private var microphone: some View {
        let diameter: CGFloat = showingVoice ? 70 : 40
        return ZStack {
            if showingVoice && draft == nil && recorder.isRecording && !recorder.isPaused && !reduceMotion {
                Circle()
                    .fill(AppTheme.accent.opacity(0.18))
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(1.10 + min(0.4, max(0, recorder.meter) * 0.4))
                    .animation(.linear(duration: 0.1), value: recorder.meter)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            Circle()
                .fill(AppTheme.actionGradient)
                .frame(width: diameter, height: diameter)
                .shadow(color: AppTheme.accent.opacity(0.36), radius: 7, x: 0, y: 2)
                .opacity(draft != nil && !canSendDraft(asText: false) ? 0.45 : 1)

            if finalizing || preparing {
                ProgressView()
                    .controlSize(.small)
                    .tint(Color.black.opacity(0.75))
            } else {
                Image(systemName: microphoneSymbol)
                    .font(.system(size: showingVoice ? 21 : 17, weight: .bold))
                    .foregroundStyle(Color(red: 0.08, green: 0.04, blue: 0.01))
            }
        }
        .frame(width: diameter, height: diameter)
        .contentShape(Circle())
        .offset(dragOffset)
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .updating($fingerDown) { _, state, _ in state = true }
                .onChanged(handlePress)
                .onEnded(handleRelease)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: microphoneLabel))
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(Text(verbatim: draft == nil && !showingVoice
            ? tr("Удерживайте для записи и отпустите для отправки. Смахните влево для отмены или вверх для фиксации.", "Hold to record and release to send. Swipe left to cancel or up to lock.", "Утримуйте для запису й відпустіть для надсилання. Змахніть ліворуч для скасування або вгору для фіксації.")
            : ""))
        .accessibilityAction { activateWithAccessibility() }
    }

    private var microphoneSymbol: String {
        if draft != nil { return "arrow.up" }
        if locked && recorder.isRecording { return "arrow.up" }
        return "mic.fill"
    }

    private var microphoneLabel: String {
        if draft != nil || locked && recorder.isRecording {
            return tr("Отправить голосовое", "Send voice message", "Надіслати голосове")
        }
        return tr("Записать голосовое", "Record voice message", "Записати голосове")
    }

    private func handlePress(_ value: DragGesture.Value) {
        if press == nil {
            if draft != nil {
                press = MicPress(action: .send, started: value.time)
            } else if recorder.isRecording && locked {
                press = MicPress(action: .finish, started: value.time)
            } else if !showingVoice && microphoneVisible {
                press = MicPress(action: .begin, started: value.time)
                begin()
            }
        }

        guard press?.action == .begin, !locked else { return }
        if value.translation.height < -70 && abs(value.translation.height) > abs(value.translation.width) {
            locked = true
            cancelArmed = false
            dragOffset = .zero
            feedback()
        } else {
            // A small physical pull follows the finger; the stable global
            // gesture coordinates keep lock/cancel thresholds consistent.
            dragOffset = CGSize(width: max(-34, min(0, value.translation.width * 0.3)),
                                height: max(-24, min(0, value.translation.height * 0.3)))
            let shouldCancel = value.translation.width < -85
            if shouldCancel && !cancelArmed { feedback() }
            cancelArmed = shouldCancel
        }
    }

    private func handleRelease(_ value: DragGesture.Value) {
        guard let activePress = press else { return }
        press = nil
        dragOffset = .zero
        switch activePress.action {
        case .begin:
            // Recheck the release location itself: a fast final swipe may not
            // have produced one more onChanged callback before the finger lifts.
            let releaseLocks = value.translation.height < -70
                && abs(value.translation.height) > abs(value.translation.width)
            let releaseCancels = value.translation.width < -85 && !releaseLocks
            if releaseCancels && !locked {
                reset()
            } else if locked || releaseLocks {
                locked = true
                cancelArmed = false
            } else {
                let duration = value.time.timeIntervalSince(activePress.started)
                // Short taps and the first permission dialog use hands-free
                // mode. Only a genuine unlocked hold with captured audio
                // makes release an explicit send, just like Telegram.
                if duration < 0.25 || !recorder.isRecording || recorder.elapsed < 0.20 {
                    locked = true
                    cancelArmed = false
                } else {
                    finish(sendImmediately: true, asText: false)
                }
            }
        case .finish:
            if abs(value.translation.width) < 40 && abs(value.translation.height) < 40 { finish(sendImmediately: true, asText: false) }
        case .send:
            if abs(value.translation.width) < 40 && abs(value.translation.height) < 40 { sendDraft(asText: false) }
        }
    }

    private func activateWithAccessibility() {
        if draft != nil {
            sendDraft(asText: false)
        } else if recorder.isRecording && locked {
            finish(sendImmediately: true, asText: false)
        } else if !showingVoice && microphoneVisible {
            begin()
            locked = true
        }
    }

    private func begin() {
        guard isCurrentScope(), !showingVoice, microphoneVisible else { return }
        recorder.clearProblem()
        playbackProblem = nil
        localDraft = nil
        refinedProvider = nil
        refinementFailed = false
        cancelArmed = false
        locked = false
        isBeginning = true
        let id = UUID()
        operationID = id
        feedback()
        operation = Task { @MainActor in
            guard id == operationID, !Task.isCancelled, isCurrentScope() else { return }
            await recorder.begin()
            guard id == operationID, !Task.isCancelled else { return }
            guard isCurrentScope() else { reset(); return }
            operation = nil
            isBeginning = false
            if !recorder.isRecording {
                locked = false
                press = nil
            }
        }
    }

    private func finish(sendImmediately: Bool = false, asText: Bool = false) {
        // Beginning can finish synchronously just before a gesture release.
        // Require an active recording; the async permission path is never sent.
        guard isCurrentScope(), recorder.isRecording, !isFinalizing else { return }
        operation?.cancel()
        locked = false
        cancelArmed = false
        isBeginning = false
        isFinalizing = true
        // Bind release to the mode and service disclosed while recording.
        // A change during local finalization must not send to a new service.
        let releasedProvider = selectedProvider
        let releasedTextMode = asText
        sendAsText = asText
        let id = UUID()
        operationID = id
        operation = Task { @MainActor in
            guard id == operationID, !Task.isCancelled, isCurrentScope() else { return }
            let result = await recorder.finish()
            guard id == operationID, !Task.isCancelled else { return }
            guard isCurrentScope() else { reset(); return }
            draft = result
            localDraft = result
            refinedProvider = nil
            refinementFailed = false
            operation = nil
            isFinalizing = false

            guard sendImmediately, let result else { return }
            // Preserve the recording if text mode has no transcript; never
            // silently turn an explicitly chosen text send into audio.
            guard selectedProvider == releasedProvider,
                  ClientVoiceProvider.current == releasedProvider,
                  sendAsText == releasedTextMode else {
                playbackProblem = tr("Настройки изменились. Запись сохранена.", "Settings changed. Recording kept.", "Налаштування змінилися. Запис збережено.")
                return
            }
            if releasedTextMode && releasedProvider == .tinyASR
                && result.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                playbackProblem = tr("Текст не распознан. Запись сохранена, выберите ГС.", "No transcript. Recording kept; choose audio.", "Текст не розпізнано. Запис збережено, виберіть ГП.")
                return
            }
            // The same explicit send path handles a hold-release and a
            // locked preview's arrow, including cloud opt-in and failure.
            sendDraft(asText: releasedTextMode)
        }
    }

    private func sendDraft(asText: Bool) {
        guard let note = draft, canSendDraft(asText: asText) else { return }
        let provider = selectedProvider
        // The disclosure and the actual request must refer to the same service.
        // If defaults changed before this view re-rendered, require a new tap.
        guard ClientVoiceProvider.current == provider else { return }
        let textMode = asText
        sendAsText = asText
        if provider == .tinyASR {
            dispatchDraft(localDraft ?? note, asText: textMode)
        } else if refinedProvider == provider {
            // If the final pass succeeded but the chat rejected delivery,
            // retry the accepted result without paying for transcription twice.
            dispatchDraft(note, asText: textMode)
        } else {
            stopPlayback()
            playbackProblem = nil
            refinementFailed = false
            refining = true
            let id = UUID()
            operationID = id
            let source = localDraft ?? note
            operation = Task { @MainActor in
                do {
                    let refined = try await ClientVoiceTranscription.refine(source, provider: provider, store: store,
                        isCurrentScope: {
                            id == operationID && isCurrentScope() && ClientVoiceProvider.current == provider
                        })
                    guard id == operationID, !Task.isCancelled, ClientVoiceProvider.current == provider else { return }
                    guard isCurrentScope() else { reset(); return }
                    draft = refined
                    refinedProvider = provider
                    refining = false
                    operation = nil
                    if textMode && refined.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        playbackProblem = tr("Сервис не распознал текст. Отправьте голосовое.", "The service returned no transcript. Send the audio instead.", "Сервіс не розпізнав текст. Надішліть голосове.")
                        refinementFailed = true
                    } else {
                        dispatchDraft(refined, asText: textMode)
                    }
                } catch {
                    guard id == operationID, !Task.isCancelled, ClientVoiceProvider.current == provider else { return }
                    guard isCurrentScope() else { reset(); return }
                    // No silent switch of service and no second automatic
                    // request. The original audio and TinyASR text stay here.
                    draft = source
                    refinedProvider = nil
                    if let problem = error as? ClientVoiceTranscriptionError,
                       let description = problem.errorDescription {
                        playbackProblem = provider.title + ": " + description
                    } else {
                        // Do not display arbitrary provider response bodies or
                        // transport errors that could contain credentials.
                        playbackProblem = tr("Не удалось распознать через ", "Transcription failed with ", "Не вдалося розпізнати через ") + provider.title
                    }
                    refinementFailed = true
                    refining = false
                    operation = nil
                }
            }
        }
    }

    private func dispatchDraft(_ note: VoiceMessageDraft, asText: Bool) {
        // SwiftUI's onChange is useful cleanup, not a security boundary:
        // an old callback can run before the view reconciles a new host/chat.
        // Verify the captured scope synchronously immediately before delivery.
        guard isCurrentScope(), !sendingDraft, !refining else { return }
        let text = note.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard asText ? !text.isEmpty : !note.data.isEmpty else { return }
        // The engine can refuse a concurrent request or unavailable target.
        // Keep the preview until the normal composer accepts it.
        sendingDraft = true
        let accepted = asText ? onSendText(text) : onSendAudio(note)
        sendingDraft = false
        if accepted {
            draft = nil
            localDraft = nil
            refinedProvider = nil
            refinementFailed = false
            stopPlayback()
            recorder.clearProblem()
            playbackProblem = nil
        } else {
            playbackProblem = tr("Запись сохранена. Попробуйте отправить снова.", "Recording kept. Try sending again.", "Запис збережено. Спробуйте надіслати знову.")
        }
    }

    private func reset() {
        operationID = UUID()
        operation?.cancel()
        operation = nil
        recorder.cancel()
        recorder.clearProblem()
        press = nil
        draft = nil
        localDraft = nil
        refinedProvider = nil
        refinementFailed = false
        refining = false
        isBeginning = false
        isFinalizing = false
        locked = false
        cancelArmed = false
        dragOffset = .zero
        playbackProblem = nil
        sendingDraft = false
        sendAsText = false
        stopPlayback()
    }

    private func togglePlayback(_ note: VoiceMessageDraft) {
        if isPlaying {
            player?.pause()
            playbackTime = player?.currentTime ?? 0
            isPlaying = false
            playbackTask?.cancel()
            playbackTask = nil
            releasePlaybackSession()
            return
        }

        do {
            guard !VoiceMessageRecorder.microphoneInUse else { throw VoiceAudioError.playbackFailed }
            if !refinementFailed { playbackProblem = nil }
            NotificationCenter.default.post(name: .openedVoicePlaybackStop, object: playbackIdentity)
            if player == nil {
                let decoded = try AVAudioPlayer(data: note.data)
                guard decoded.duration.isFinite, decoded.duration > 0, decoded.prepareToPlay() else {
                    throw VoiceAudioError.playbackFailed
                }
                player = decoded
            }
            guard !VoiceMessageRecorder.microphoneInUse, let player else { throw VoiceAudioError.playbackFailed }
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default, options: .mixWithOthers)
            try session.setActive(true)
            playbackSessionActive = true
            guard player.play() else { throw VoiceAudioError.playbackFailed }
            isPlaying = true
            playbackTask?.cancel()
            playbackTask = Task { @MainActor in
                while !Task.isCancelled && player.isPlaying {
                    playbackTime = player.currentTime
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                guard !Task.isCancelled else { return }
                stopPlayback()
            }
        } catch {
            stopPlayback()
            playbackProblem = tr("Не удалось прослушать запись", "Couldn't play recording", "Не вдалося прослухати запис")
        }
    }

    private func stopPlayback() {
        playbackTask?.cancel()
        playbackTask = nil
        player?.stop()
        player = nil
        isPlaying = false
        playbackTime = 0
        releasePlaybackSession()
    }

    private func releasePlaybackSession() {
        guard playbackSessionActive else { return }
        playbackSessionActive = false
        if !VoiceMessageRecorder.microphoneInUse {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func feedback() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func formattedTime(_ duration: TimeInterval) -> String {
        let safe = duration.isFinite ? max(0, min(duration, 3600)) : 0
        let hundredths = Int(safe * 100)
        return String(format: "%d:%02d,%02d", hundredths / 6000, (hundredths / 100) % 60, hundredths % 100)
    }

    private func tr(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }
}

/// A glass surface with two theme-coloured breathing highlights. Keep the
/// animation in the decorative layer, separate from recognition/hit testing.
private struct VoiceTranscriptGlass: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject private var theme = ThemeStore.shared

    private var animateGlow: Bool { active && !reduceMotion && !reduceTransparency }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 25, style: .continuous)
        GlassRoundedBackground(cornerRadius: 25)
            .overlay {
                if animateGlow {
                    // Timeline is only present while capturing. No repeating
                    // animation/async timer survives pause or cancellation.
                    TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate
                        let breath = 0.5 + 0.5 * sin(phase * 2 * .pi / 2.8)
                        glow(shape: shape, breath: breath)
                    }
                } else if !reduceTransparency {
                    glow(shape: shape, breath: 0.5)
                } else {
                    shape.strokeBorder(theme.accent.opacity(0.35), lineWidth: 1)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func glow(shape: RoundedRectangle, breath: Double) -> some View {
        let intensity = active ? 1.0 : 0.40
        return ZStack {
            shape.fill(LinearGradient(
                colors: [
                    theme.accent.opacity((0.06 + 0.16 * breath) * intensity),
                    theme.secondary.opacity((0.06 + 0.16 * (1 - breath)) * intensity)
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ))
            shape.strokeBorder(LinearGradient(
                colors: [
                    theme.accent.opacity((0.28 + 0.45 * breath) * intensity),
                    theme.secondary.opacity((0.28 + 0.45 * (1 - breath)) * intensity)
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            ), lineWidth: 1.1)
        }
    }
}
