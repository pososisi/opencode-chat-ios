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
                    catch {
                        guard !Task.isCancelled, ticket == token else { return }
                        data = try await audio.synthesizeSystemSpeech(text: text)
                    }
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
        if voice.phase == .speaking { return "Агент говорит" }
        if waiting { return "Агент отвечает…" }
        switch voice.phase {
        case .idle: return "Готов слушать"
        case .preparing: return "Подготовка…"
        case .recording: return "Слушаю вас"
        case .transcribing: return "Распознаю речь…"
        case .speaking: return "Агент говорит"
        }
    }
    private var orbMode: VoiceOrbMode {
        if voice.phase == .speaking { return audio.isPlaying ? .speaking : .thinking }
        if waiting { return .thinking }
        if voice.problem != nil { return .attention }
        switch voice.phase {
        case .idle: return .idle
        case .preparing: return .connecting
        case .recording: return .listening
        case .transcribing: return .thinking
        case .speaking: return .speaking
        }
    }

    var body: some View {
        let _ = paletteRevision
        VStack(spacing: 0) {
            topBar
            VoiceSessionCaption(model: model, provider: provider, status: L10n.text(title), problem: voice.problem)
                .padding(.top, 14)
            VoiceOrb(mode: orbMode, level: voice.phase == .speaking ? audio.agentLevel : audio.userLevel)
            Button {
                AppHaptics.light()
                if voice.phase == .speaking { voice.stop() }
                else { record() }
            } label: {
                ZStack {
                    Circle()
                        .fill(AppTheme.actionGradient)
                        .frame(width: 68, height: 68)
                    if voice.phase == .speaking || voice.recording {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                    } else if waiting || voice.phase == .preparing || voice.phase == .transcribing {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(.white)
                    }
                }
            }
            .buttonStyle(.plain)
            .disabled(voice.phase != .speaking && (waiting || (voice.busy && !voice.recording)))
            .accessibilityLabel(Text(verbatim: L10n.text(voice.phase == .speaking ? "Остановить озвучивание" : voice.recording ? "Отправить запись" : "Начать запись")))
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
                .font(.headline.weight(.semibold))
                .foregroundStyle(AppTheme.primaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer()
            Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
        }
        .frame(height: 44)
    }

}
