import Combine
import SwiftUI

/// Compatibility controller for older dictation views. It shares the exact
/// TinyASR microphone owner and capture path used by voice messages; there is
/// no Apple Speech or remote recognizer fallback.
@MainActor
final class CodexDictation: ObservableObject {
    @Published private(set) var recording = false
    @Published var problem: String?
    @Published private(set) var failedVoiceDraft: VoiceMessageDraft?
    private let recorder = VoiceMessageRecorder()
    private var work: Task<Void, Never>?
    private var observation: AnyCancellable?
    private var ticket = UUID()
    private var updateText: ((String) -> Void)?

    func start(_ update: @escaping (String) -> Void) {
        guard !recording, !VoiceMessageRecorder.microphoneInUse else { return }
        work?.cancel()
        recorder.cancel()
        observation?.cancel()
        problem = nil
        failedVoiceDraft = nil
        updateText = update
        ticket = UUID()
        let token = ticket
        recording = true
        observation = recorder.$transcript.sink { [weak self] text in
            // The recorder publishes on the main actor. Drop stale updates
            // after a stop/restart, even if the Combine sink was already queued.
            Task { @MainActor in
                guard let self, self.ticket == token, self.recording else { return }
                self.updateText?(text)
            }
        }
        work = Task { @MainActor in
            await recorder.begin()
            guard !Task.isCancelled, ticket == token else { return }
            guard recorder.isRecording else {
                problem = recorder.problem
                observation?.cancel()
                observation = nil
                recording = false
                updateText = nil
                return
            }
        }
    }

    func stop() {
        guard recording else { return }
        recording = false
        observation?.cancel()
        observation = nil
        ticket = UUID()
        let token = ticket
        work?.cancel()
        let update = updateText
        updateText = nil
        guard recorder.isRecording else {
            recorder.cancel()
            return
        }
        work = Task { @MainActor in
            let draft = await recorder.finish()
            guard !Task.isCancelled, ticket == token else { return }
            guard let draft else { problem = recorder.problem; return }
            let text = draft.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                failedVoiceDraft = draft
                problem = recorder.problem
                return
            }
            update?(text)
        }
    }
}
