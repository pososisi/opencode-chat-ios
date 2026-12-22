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
        VStack(spacing: 22) {
            HStack {
                Spacer()
                Button(action: close) { Image(systemName: "xmark").frame(width: 44, height: 44).background(GlassPillBackground()) }
                    .accessibilityLabel("Закрыть")
            }
            Spacer()
            ZStack {
                Circle().fill(AppTheme.accent.opacity(0.10)).frame(width: 220, height: 220)
                Circle().fill(AppTheme.accentSecondary.opacity(0.22)).frame(width: 164, height: 164)
                    .scaleEffect(reduceMotion ? 1 : 1 + max(audio.userLevel, audio.agentLevel) * 0.20)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: max(audio.userLevel, audio.agentLevel))
                Circle().fill(AppTheme.actionGradient).frame(width: 110, height: 110)
                    .overlay(Image(systemName: "waveform").font(.system(size: 42, weight: .medium)).foregroundStyle(.white))
            }.accessibilityHidden(true)
            Text(verbatim: L10n.text(title)).font(.title2.weight(.semibold))
            Text(model + " · " + provider).font(.footnote).foregroundStyle(.secondary)
            if let problem = voice.problem { Text(problem).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center) }
            Text("Синтезированный голос · по очереди").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(action: record) {
                Label(voice.recording ? "Отправить запись" : "Начать запись", systemImage: voice.recording ? "stop.fill" : "mic.fill")
                    .frame(maxWidth: .infinity, minHeight: 52).background(GlassRoundedBackground(cornerRadius: 27))
            }.disabled(waiting || (voice.busy && !voice.recording))
            if voice.phase == .speaking { Button("Остановить озвучивание") { voice.stop() } }
        }.padding(24).background(AppBackdrop())
    }
}
