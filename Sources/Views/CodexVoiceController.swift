import SwiftUI

@MainActor
final class CodexVoiceController: ObservableObject {
    enum Phase: Equatable { case idle, preparing, recording, transcribing, speaking }
    @Published private(set) var phase: Phase = .idle
    @Published var problem: String?
    let audio = VoiceAudioEngine()
    private var work: Task<Void, Never>?
    private var ticket = UUID()
    var recording: Bool { phase == .recording }
    var busy: Bool { phase != .idle }

    func toggle(store: AppStore, onTranscript: @escaping (String) -> Void) {
        if recording { finish(store: store, onTranscript: onTranscript); return }
        guard !busy else { return }
        problem = nil
        phase = .preparing
        let token = UUID()
        ticket = token
        work = Task {
            guard await audio.requestPermission(), !Task.isCancelled, ticket == token else {
                if ticket == token { problem = "Разрешите доступ к микрофону"; phase = .idle }
                return
            }
            do {
                audio.configureSession()
                try audio.startRecording()
                phase = .recording
            } catch { problem = error.localizedDescription; phase = .idle; audio.stopAll() }
        }
    }

    private func finish(store: AppStore, onTranscript: @escaping (String) -> Void) {
        guard let url = audio.stopRecording() else { phase = .idle; return }
        phase = .transcribing
        let token = ticket
        work = Task {
            defer { try? FileManager.default.removeItem(at: url) }
            do {
                let text: String
                if store.voiceProviderConfigured {
                    text = try await store.voiceTranscribe(fileURL: url)
                } else {
                    text = try await LocalFileSpeech.recognize(url)
                }
                guard !Task.isCancelled, ticket == token else { return }
                audio.stopAll()
                phase = .idle
                if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { onTranscript(text) }
            } catch {
                guard !Task.isCancelled, ticket == token else { return }
                audio.stopAll()
                phase = .idle
                problem = error.localizedDescription
            }
        }
    }

    func speak(_ text: String, store: AppStore) {
        guard !text.isEmpty else { return }
        stop()
        problem = nil
        phase = .speaking
        let token = ticket
        work = Task {
            do {
                audio.configureSession()
                let data: Data
                if store.voiceUsesRemoteTTS(for: text) {
                    do { data = try await store.voiceSpeech(text: text) }
                    catch { data = try await audio.synthesizeSystemSpeech(text: text) }
                } else { data = try await audio.synthesizeSystemSpeech(text: text) }
                guard !Task.isCancelled, ticket == token else { return }
                try audio.play(data: data) { [weak self] in
                    Task { @MainActor in
                        guard let self, self.ticket == token else { return }
                        self.phase = .idle
                        self.audio.stopAll()
                    }
                }
            } catch {
                guard !Task.isCancelled, ticket == token else { return }
                audio.stopAll()
                phase = .idle
                problem = error.localizedDescription
            }
        }
    }

    func stop() {
        ticket = UUID()
        work?.cancel()
        work = nil
        if let url = audio.stopRecording() { try? FileManager.default.removeItem(at: url) }
        audio.stopAll()
        phase = .idle
    }
}

struct CodexVoicePanel: View {
    @Environment(\.paletteRevision) private var paletteRevision
    @ObservedObject var voice: CodexVoiceController
    @ObservedObject var audio: VoiceAudioEngine
    let waiting: Bool
    let model: String
    let provider: String
    let record: () -> Void
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var title: String {
        if waiting { return "Агент отвечает…" }
        switch voice.phase {
        case .idle: return "Готов слушать"
        case .preparing: return "Подготовка…"
        case .recording: return "Слушаю вас"
        case .transcribing: return "Распознаю речь…"
        case .speaking: return "Агент говорит"
        }
    }
    var body: some View {
        let _ = paletteRevision
        VStack(spacing: 0) {
            topBar
            Spacer(minLength: 18)

            VStack(spacing: 4) {
                Text("ВАМ ОТВЕЧАЕТ")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(.tertiary)
                Text(model + " · " + provider)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                Text("Синтезированный голос · по очереди")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)

            Spacer(minLength: 18)

            VoiceWavePanel(
                agentLevel: audio.agentLevel,
                userLevel: audio.userLevel,
                isAnimated: waiting || voice.busy
            )

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    phaseIndicator
                    Text(verbatim: L10n.text(title))
                        .font(.footnote.weight(.medium))
                    Spacer(minLength: 0)
                }
                if let problem = voice.problem {
                    Text(verbatim: L10n.diagnostic(problem))
                        .font(.caption2)
                        .foregroundStyle(AppTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .background(JuiceCardBackground(cornerRadius: 16))
            .padding(.top, 14)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: voice.phase)

            Spacer(minLength: 18)

            Button {
                AppHaptics.light()
                record()
            } label: {
                ZStack {
                    Circle()
                        .fill(AppTheme.actionGradient)
                        .frame(width: 68, height: 68)
                    if waiting || voice.phase == .preparing || voice.phase == .transcribing {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: voice.recording ? "stop.fill" : "mic.fill")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(waiting || (voice.busy && !voice.recording))
            .opacity(voice.phase == .speaking ? 0.45 : 1)
            .accessibilityLabel(Text(verbatim: L10n.text(voice.recording ? "Отправить запись" : "Начать запись")))

            if voice.phase == .speaking {
                Button("Остановить озвучивание") { voice.stop() }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppBackdrop())
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Button(action: close) {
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
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
        }
        .frame(height: 44)
    }

    @ViewBuilder
    private var phaseIndicator: some View {
        if waiting || voice.phase == .preparing || voice.phase == .transcribing {
            ProgressView().controlSize(.mini)
        } else {
            Image(systemName: voice.phase == .speaking ? "speaker.wave.2.fill"
                  : (voice.recording ? "mic.fill" : "pause.circle.fill"))
                .font(.caption2)
                .foregroundStyle(voice.phase == .speaking ? AppTheme.accent
                    : (voice.recording ? AppTheme.working : .secondary))
        }
    }
}
