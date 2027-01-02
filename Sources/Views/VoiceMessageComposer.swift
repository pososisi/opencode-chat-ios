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
    @ScaledMetric(relativeTo: .body) private var transcriptFontSize: CGFloat = 16

    private let microphoneVisible: Bool
    private let scopeID: String
    private let isCurrentScope: @MainActor () -> Bool
    private let onSendText: (String) -> Bool
    private let onSendAudio: (VoiceMessageDraft) -> Bool
    private let normalContent: () -> NormalContent

    @State private var draft: VoiceMessageDraft?
    @State private var sendAsText = false
    @State private var isBeginning = false
    @State private var isFinalizing = false
    @State private var locked = false
    @State private var cancelArmed = false
    @State private var dragOffset: CGSize = .zero
    @State private var press: MicPress?
    @State private var ignoreMicUntilRelease = false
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

    private var heldRecording: Bool { showingVoice && !locked && draft == nil && !finalizing && press?.action == .begin }
    private var activeRecording: Bool { recorder.isRecording && !recorder.isPaused && !finalizing && draft == nil }
    private var finalizing: Bool { recorder.isFinishing || isFinalizing }
    private var preparing: Bool { recorder.isStarting || isBeginning }
    private var transcript: String {
        (draft?.transcript ?? recorder.transcript).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    private func canSendDraft(asText: Bool) -> Bool {
        guard isCurrentScope(), let draft, !sendingDraft, !draft.data.isEmpty else { return false }
        return !asText || !draft.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack(alignment: .bottomTrailing) {
                if showingVoice {
                    voiceContent
                } else {
                    normalContent()
                }

                if microphoneVisible || showingVoice {
                    microphone
                        .padding(.trailing, showingVoice ? 12 : 19)
                        .padding(.bottom, showingVoice ? 2 : 8)
                        .zIndex(2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if heldRecording {
                    lockGuide
                        .padding(.trailing, 22)
                        .padding(.bottom, 94)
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

        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showingVoice)
        .onChange(of: scopeID) { _ in reset() }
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
                if !fingerDown && ignoreMicUntilRelease {
                    ignoreMicUntilRelease = false
                    press = nil
                    return
                }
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
        VStack(alignment: .leading, spacing: 8) {
            // While the microphone is held, keep clear of the expanding blob.
            // Otherwise both send arrows share one column.
            transcriptCard
                .padding(.trailing, heldRecording ? VoiceComposerGeometry.heldInset : 0)
            transportCard
                .padding(.trailing, heldRecording ? VoiceComposerGeometry.heldInset : VoiceComposerGeometry.sendInset)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // Independent text field above audio controls. The recording is never
    // converted or sent just because the visible transcript changes.
    private var canSendText: Bool {
        guard isCurrentScope(), !finalizing, !preparing, !sendingDraft else { return false }
        if draft != nil { return canSendDraft(asText: true) }
        // A deliberate tap on the upper arrow is allowed during recording,
        // including a second-finger tap while the mic is held. The action
        // consumes the press before finalizing so releasing the mic cannot
        // send a second (audio) message.
        return recorder.isRecording && !cancelArmed &&
            !transcript.isEmpty
    }

    private var transcriptCard: some View {
        HStack(alignment: .top, spacing: 4) {
            TranscriptTailLayout {
                liveTranscript
            }
            .clipped()
            .mask {
                GeometryReader { geometry in
                    if geometry.size.height >= VoiceComposerGeometry.textMaximum {
                        LinearGradient(stops: [.init(color: .clear, location: 0),
                                               .init(color: .black, location: 0.16),
                                               .init(color: .black, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    } else { Rectangle().fill(.black) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 12)
            .padding(.trailing, 0)
            .padding(.vertical, 9)

            if showingVoice {
                Button {
                    guard canSendText else { return }
                    if draft != nil { sendDraft(asText: true) }
                    else {
                        // Claim the held recording before an explicit text send.
                        // The original mic gesture's subsequent release is a no-op.
                        ignoreMicUntilRelease = press != nil || fingerDown
                        press = nil
                        dragOffset = .zero
                        cancelArmed = false
                        locked = true
                        finish(sendImmediately: true, asText: true)
                    }
                } label: {
                    sendGlyph(diameter: 34)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canSendText)
                .opacity(canSendText ? 1 : 0.30)
                .accessibilityLabel(Text(verbatim: tr("Отправить текст", "Send text", "Надіслати текст")))
                .accessibilityHint(Text(verbatim: tr("Отправить только расшифровку, без голосового сообщения", "Send only the transcript, without the voice message", "Надіслати лише розшифровку, без голосового повідомлення")))
                .padding(.trailing, 1)
            }
        }
        .frame(minHeight: VoiceComposerGeometry.fieldMinimum)
        .background(VoiceTranscriptGlass(active: activeRecording, level: recorder.meter))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: transcript)
    }

    @ViewBuilder private var liveTranscript: some View {
        if activeRecording && !reduceMotion {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let cursorOn = Int(context.date.timeIntervalSinceReferenceDate * 2) % 2 == 0
                (transcriptText + Text(verbatim: "│").foregroundColor(AppTheme.accent.opacity(cursorOn ? 1 : 0)))
                    .font(.system(size: transcriptFontSize))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(Text(verbatim: transcript.isEmpty ? transcriptPlaceholder : transcript))
            }
        } else {
            transcriptText
                .font(.system(size: transcriptFontSize))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sendGlyph(diameter: CGFloat) -> some View {
        Image(systemName: "arrow.up")
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: diameter, height: diameter)
            .background(Circle().fill(AppTheme.actionGradient))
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

    @ViewBuilder private var transportCard: some View {
        if let draft {
            HStack(spacing: 7) {
                discardButton
                Button { togglePlayback(draft) } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: isPlaying ? tr("Пауза", "Pause", "Пауза") : tr("Прослушать", "Play recording", "Прослухати")))
                waveform(progress: draft.duration > 0 ? playbackTime / draft.duration : 0, seekDraft: draft)
                timeLabel(isPlaying || playbackTime > 0 ? playbackTime : draft.duration, detailed: false)
            }
            .padding(.horizontal, 7)
            .frame(height: VoiceComposerGeometry.transportHeight)
            .background(GlassPillBackground())
        } else if recorder.isPaused {
            HStack(spacing: 8) {
                discardButton
                Button {
                    guard press == nil else { return }
                    finish(previewPlayback: true)
                } label: {
                    Image(systemName: "play.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: tr("Прослушать запись", "Preview recording", "Прослухати запис")))
                waveform(progress: 1)
                timeLabel(recorder.elapsed, detailed: false)
                pauseControl
            }
            .padding(.horizontal, 7)
            .frame(height: VoiceComposerGeometry.transportHeight)
            .background(GlassPillBackground())
        } else {
            HStack(spacing: 8) {
                Circle()
                    .fill(recorder.isRecording ? Color.red : AppTheme.accent)
                    .frame(width: 7, height: 7)
                    .opacity(recorder.isRecording && !reduceMotion ? 0.5 + min(0.5, recorder.meter) : 1)
                    .accessibilityHidden(true)
                timeLabel(recorder.elapsed, detailed: true)
                Spacer(minLength: 2)
                Button { reset() } label: {
                    HStack(spacing: 4) {
                        if heldRecording {
                            Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        }
                        Text(verbatim: tr("Отмена", "Cancel", "Скасувати"))
                            .font(.system(size: 15))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(cancelArmed ? Color.red : .secondary)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: tr("Удалить запись", "Discard recording", "Видалити запис")))
                if locked && recorder.isRecording && !finalizing { pauseControl }
            }
            .padding(.horizontal, 12)
            .frame(height: VoiceComposerGeometry.transportHeight)
            .background(GlassPillBackground())
        }
    }

    private var discardButton: some View {
        Button { reset() } label: {
            Image(systemName: "trash")
                .font(.system(size: 16))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: tr("Удалить запись", "Discard recording", "Видалити запис")))
    }

    private func timeLabel(_ time: TimeInterval, detailed: Bool) -> some View {
        Text(verbatim: detailed ? formattedTime(time) : String(formattedTime(time).split(separator: ",").first ?? "0:00"))
            .font(.system(size: 13, weight: .regular, design: .monospaced))
            .monospacedDigit()
            .foregroundStyle(.primary)
            .fixedSize()
            .accessibilityLabel(Text(verbatim: tr("Длительность", "Duration", "Тривалість") + " " + formattedTime(time)))
    }

    private var lockGuide: some View {
        VStack(spacing: 7) {
            Image(systemName: "lock.fill").font(.system(size: 14, weight: .medium))
            Image(systemName: "chevron.up").font(.system(size: 10, weight: .semibold))
        }
        .foregroundStyle(.secondary)
        .frame(width: 36, height: 58)
        .background(GlassPillBackground())
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var pauseControl: some View {
        Button {
            guard press == nil else { return }
            locked = true
            cancelArmed = false
            dragOffset = .zero
            if recorder.isPaused { recorder.resume() } else { recorder.pause() }
            feedback()
        } label: {
            Image(systemName: recorder.isPaused ? "mic.fill" : "pause.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(recorder.isPaused && !recorder.canResume)
        .accessibilityLabel(Text(verbatim: recorder.isPaused
            ? tr("Продолжить запись", "Resume recording", "Продовжити запис")
            : tr("Приостановить запись", "Pause recording", "Призупинити запис")))
    }

    private func waveform(progress: Double, seekDraft: VoiceMessageDraft? = nil) -> some View {
        GeometryReader { geo in
            if let seekDraft {
                VoiceClipWaveform(samples: recorder.waveformSamples, progress: progress)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { value in seekPlayback(value.location.x, width: geo.size.width, draft: seekDraft) })
                    .accessibilityElement()
                    .accessibilityLabel(Text(verbatim: tr("Позиция воспроизведения", "Playback position", "Позиція відтворення")))
                    .accessibilityValue(Text(verbatim: formattedTime(playbackTime)))
                    .accessibilityAdjustableAction { direction in
                        let step: Double
                        switch direction {
                        case .increment: step = 5
                        case .decrement: step = -5
                        @unknown default: return
                        }
                        guard seekDraft.duration > 0 else { return }
                        let fraction = (playbackTime + step) / seekDraft.duration
                        seekPlayback(CGFloat(fraction) * geo.size.width, width: geo.size.width, draft: seekDraft)
                    }
            } else {
                VoiceClipWaveform(samples: recorder.waveformSamples, progress: progress)
                    .accessibilityHidden(true)
            }
        }
        .frame(height: 28)
    }

    private var microphone: some View {
        let diameter: CGFloat = heldRecording ? VoiceComposerGeometry.heldOrb : (showingVoice ? VoiceComposerGeometry.sendOrb : 40)
        return ZStack {
            if heldRecording && activeRecording && !reduceMotion {
                Circle()
                    .fill(AppTheme.accent.opacity(0.15))
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(1.2 + min(0.35, max(0, recorder.meter) * 0.35))
                    .animation(.linear(duration: 0.10), value: recorder.meter)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                Circle()
                    .fill(AppTheme.accentSecondary.opacity(0.14))
                    .frame(width: diameter + 8, height: diameter + 8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            if heldRecording {
                Circle()
                    .fill(AppTheme.actionGradient)
                    .opacity(0.55)
                    .frame(width: diameter, height: diameter)
                    .background(GlassPillBackground())
            } else {
                Circle()
                    .fill(AppTheme.actionGradient)
                    .frame(width: diameter, height: diameter)
                    .shadow(color: AppTheme.accent.opacity(0.36), radius: 7, x: 0, y: 2)
                    .opacity(draft != nil && !canSendDraft(asText: false) ? 0.45 : 1)
            }

            if finalizing || preparing {
                ProgressView().controlSize(.small).tint(.white)
            } else {
                Image(systemName: heldRecording ? "waveform" : microphoneSymbol)
                    .font(.system(size: heldRecording ? 25 : 17, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        // Stable 44pt layout and gesture anchor. Blob expands only in drawing,
        // not by forcing the whole composer to resize or displacing its mic.
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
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
        // The original idle chat voice shortcut used this waveform glyph.
        // The microphone still records with the existing hold/lock gestures.
        return "waveform"
    }

    private var microphoneLabel: String {
        if draft != nil || locked && recorder.isRecording {
            return tr("Отправить голосовое", "Send voice message", "Надіслати голосове")
        }
        return tr("Записать голосовое", "Record voice message", "Записати голосове")
    }

    private func handlePress(_ value: DragGesture.Value) {
        guard !ignoreMicUntilRelease else { return }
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
        if ignoreMicUntilRelease {
            ignoreMicUntilRelease = false
            press = nil
            dragOffset = .zero
            return
        }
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

    private func finish(sendImmediately: Bool = false, asText: Bool = false, previewPlayback: Bool = false) {
        // Beginning can finish synchronously just before a gesture release.
        // Require an active recording; the async permission path is never sent.
        guard isCurrentScope(), recorder.isRecording, !isFinalizing else { return }
        operation?.cancel()
        locked = false
        cancelArmed = false
        isBeginning = false
        isFinalizing = true
        // Finalization captures the local TinyASR recording and text mode.
        // No second recognizer or upload can be triggered by a stale preference.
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
            operation = nil
            isFinalizing = false

            if previewPlayback, let result { togglePlayback(result) }
            guard sendImmediately, let result else { return }
            // Preserve the recording if text mode has no transcript; never
            // silently turn an explicitly chosen text send into audio.
            guard sendAsText == releasedTextMode else { return }
            if releasedTextMode && result.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                playbackProblem = tr("TinyASR не распознал речь. Запись сохранена.", "TinyASR recognized no speech. Recording kept.", "TinyASR не розпізнав мовлення. Запис збережено.")
                return
            }
            sendDraft(asText: releasedTextMode)
        }
    }

    private func sendDraft(asText: Bool) {
        guard let note = draft, canSendDraft(asText: asText) else { return }
        sendAsText = asText
        dispatchDraft(note, asText: asText)
    }

    private func dispatchDraft(_ note: VoiceMessageDraft, asText: Bool) {
        // SwiftUI's onChange is useful cleanup, not a security boundary:
        // an old callback can run before the view reconciles a new host/chat.
        // Verify the captured scope synchronously immediately before delivery.
        guard isCurrentScope(), !sendingDraft else { return }
        let text = note.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !note.data.isEmpty else { return }
        // All model transports consume the transcript as ordinary user text.
        // A failed recognition must not submit raw audio to an unsupported
        // text model, or pretend that the note was sent.
        guard !text.isEmpty else {
            playbackProblem = tr("TinyASR не распознал речь. Запись сохранена, можно прослушать.",
                "TinyASR recognized no speech. Recording kept; you can play it.",
                "TinyASR не розпізнав мовлення. Запис збережено; можна прослухати.")
            return
        }
        // The engine can refuse a concurrent request or unavailable target.
        // Keep the preview until the normal composer accepts it.
        sendingDraft = true
        let accepted = asText ? onSendText(text) : onSendAudio(note)
        sendingDraft = false
        if accepted {
            draft = nil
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
        ignoreMicUntilRelease = fingerDown
        press = nil
        draft = nil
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
            playbackProblem = nil
            NotificationCenter.default.post(name: .openedVoicePlaybackStop, object: playbackIdentity)
            if player == nil {
                let decoded = try AVAudioPlayer(data: note.data)
                guard decoded.duration.isFinite, decoded.duration > 0, decoded.prepareToPlay() else {
                    throw VoiceAudioError.playbackFailed
                }
                player = decoded
                decoded.currentTime = min(decoded.duration, max(0, playbackTime))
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

    private func seekPlayback(_ x: CGFloat, width: CGFloat, draft: VoiceMessageDraft) {
        guard draft.duration > 0, let fraction = VoiceComposerGeometry.seekFraction(x: x, width: width) else { return }
        let target = draft.duration * fraction
        playbackTime = target
        if let player { player.currentTime = min(player.duration, target) }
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

/// Report the natural one-to-three-line field height, then align the whole
/// transcript to the bottom. The newest words remain visible even when the
/// first paragraphs exceed the field; no character-based truncation.
private struct TranscriptTailLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let proposed = proposal.width ?? 220
        let width = max(1, proposed.isFinite ? proposed : 220)
        let size = view.sizeThatFits(ProposedViewSize(width: width, height: nil))
        return CGSize(width: width, height: VoiceComposerGeometry.textHeight(size.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let view = subviews.first else { return }
        let measured = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
        view.place(at: CGPoint(x: bounds.minX, y: bounds.maxY - measured.height),
                   anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: measured.height))
    }
}

/// True recording levels from the local capture, aggregated into display-width
/// bins. No decorative/random waveform is substituted for the recording.
private struct VoiceClipWaveform: View {
    let samples: [CGFloat]
    let progress: Double

    var body: some View {
        Canvas { context, size in
            let count = max(1, min(56, Int(size.width / 3.5)))
            let safeProgress = progress.isFinite ? max(0, min(1, progress)) : 0
            let bins = VoiceComposerGeometry.waveformBins(samples, count: count)
            for (index, level) in bins.enumerated() {
                let height = max(2, 22 * level)
                let rect = CGRect(x: CGFloat(index) * size.width / CGFloat(count),
                                  y: (size.height - height) * 0.5, width: 2, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: 1),
                             with: .color(Double(index) / Double(count) < safeProgress
                                          ? AppTheme.accent : Color.secondary.opacity(0.52)))
            }
        }
    }
}

/// Native glass with independently moving, localized reflections. The highlights
/// are radial light sources (not a neon border or full-field gradient).
private struct VoiceTranscriptGlass: View {
    let active: Bool
    let level: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @ObservedObject private var theme = ThemeStore.shared

    private var animateGlow: Bool { active && !reduceMotion && !reduceTransparency }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        GlassRoundedBackground(cornerRadius: 20)
            .overlay {
                if animateGlow {
                    TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { context in
                        let seconds = context.date.timeIntervalSinceReferenceDate
                        glow(shape: shape, seconds: seconds)
                    }
                } else if active && !reduceTransparency {
                    glow(shape: shape, seconds: 0)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func glow(shape: RoundedRectangle, seconds: Double) -> some View {
        GeometryReader { geometry in
            let w = geometry.size.width
            let h = geometry.size.height
            let first = perimeterPoint(time: seconds / 7, width: w, height: h)
            let second = perimeterPoint(time: -seconds / 9 + 0.45, width: w, height: h)
            let power = 0.38 + 0.35 * Double(max(0, min(1, level)))
            ZStack {
                light(color: theme.accent, at: first, width: w, height: h, strength: power)
                light(color: theme.secondary, at: second, width: w, height: h, strength: power * 0.85)
            }
            .clipShape(shape)
        }
    }

    private func light(color: Color, at point: CGPoint, width: CGFloat, height: CGFloat, strength: Double) -> some View {
        let center = UnitPoint(x: point.x / max(1, width), y: point.y / max(1, height))
        return Rectangle().fill(RadialGradient(colors: [
            color.opacity(strength), color.opacity(strength * 0.32), .clear
        ], center: center, startRadius: 0, endRadius: 46))
    }

    // Independent rectangular perimeter coordinates; clipping by the native
    // round glass rounds off the reflections as they move past the corners.
    private func perimeterPoint(time: Double, width: CGFloat, height: CGFloat) -> CGPoint {
        let total = 2 * (width + height)
        let wrapped = time - floor(time)
        let distance = CGFloat(wrapped) * total
        if distance < width { return CGPoint(x: distance, y: 0) }
        if distance < width + height { return CGPoint(x: width, y: distance - width) }
        if distance < 2 * width + height { return CGPoint(x: 2 * width + height - distance, y: height) }
        return CGPoint(x: 0, y: total - distance)
    }
}
