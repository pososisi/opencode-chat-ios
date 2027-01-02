import AVFoundation
import CryptoKit
import Foundation
import SwiftUI

/// Local conversation modes and generated reply receipts. The gateway retains
/// the actual assistant text for model context; no extra user turn is sent.
@MainActor
final class AgentVoiceReplies: ObservableObject {
    static let shared = AgentVoiceReplies()
    @Published private(set) var revision = UUID()

    private struct Job {
        let ticket: UUID
        let scope: String
        let conversationID: String
        let messageID: String
    }
    private var modes: [String: AgentVoiceReplyMode] = [:]
    private var journalAvailable = true
    private var active: Job?
    private var task: Task<Void, Never>?
    private init() {
        do {
            let url = try journalURL()
            if FileManager.default.fileExists(atPath: url.path) {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true,
                      let size = values.fileSize, size <= 8 * 1024 * 1024 else {
                    throw VoiceAudioError.exportFailed
                }
                modes = try JSONDecoder().decode([String: AgentVoiceReplyMode].self, from: Data(contentsOf: url))
                // A process crash after a paid request reservation is ambiguous.
                // Recover as explicit retry, never automatic transmission.
                for key in Array(modes.keys) { modes[key]?.recoverInterruptedAttempts() }
            }
        } catch { journalAvailable = false }
    }

    private func journalURL() throws -> URL {
        var directory = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("OpenedAgentVoiceModes", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        let info = try directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true else { throw VoiceAudioError.exportFailed }
        var flags = URLResourceValues(); flags.isExcludedFromBackup = true
        try directory.setResourceValues(flags)
        return directory.appendingPathComponent("modes.json")
    }

    private func key(scope: String, conversationID: String) -> String? {
        guard !scope.isEmpty, !conversationID.isEmpty,
              scope.utf8.count <= 1024, conversationID.utf8.count <= 1024 else { return nil }
        let value = "\(scope.utf8.count):\(scope)\(conversationID.utf8.count):\(conversationID)"
        return SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private func commit(_ mode: AgentVoiceReplyMode, key: String, notify: Bool = true) -> Bool {
        guard journalAvailable else { return false }
        var next = modes
        next[key] = mode
        do {
            let data = try JSONEncoder().encode(next)
            guard data.count <= 8 * 1024 * 1024 else { return false }
            try data.write(to: journalURL(), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            modes = next
            if notify { revision = UUID() }
            return true
        } catch { return false }
    }

    /// Called once after the first actual recorded note is accepted in an
    /// authoritative empty conversation (never on an optimistic send).
    func activate(scope: String, conversationID: String, baselineAssistantIDs: Set<String>) {
        guard let key = key(scope: scope, conversationID: conversationID),
              modes[key] == nil, modes.count < 1024, baselineAssistantIDs.count < 8192 else { return }
        _ = commit(AgentVoiceReplyMode(baselineAssistantIDs: baselineAssistantIDs), key: key)
    }

    func enabled(scope: String, conversationID: String) -> Bool {
        guard let key = key(scope: scope, conversationID: conversationID) else { return false }
        return modes[key] != nil
    }

    var isBusy: Bool { active != nil }
    func isGenerating(scope: String, conversationID: String, messageID: String) -> Bool {
        active?.scope == scope && active?.conversationID == conversationID && active?.messageID == messageID
    }

    func record(scope: String, conversationID: String, messageID: String) -> VoiceNoteRecord? {
        guard let key = key(scope: scope, conversationID: conversationID), modes[key] != nil || !journalAvailable else { return nil }
        return VoiceNoteStore.record(scope: scope, conversationID: conversationID, messageID: "assistant:" + messageID)
    }

    func offer(scope: String, conversationID: String) -> AgentVoiceOffer? {
        guard let key = key(scope: scope, conversationID: conversationID) else { return nil }
        return modes[key]?.offer
    }

    func failed(scope: String, conversationID: String, messageID: String) -> Bool {
        guard let key = key(scope: scope, conversationID: conversationID),
              record(scope: scope, conversationID: conversationID, messageID: messageID) == nil else { return false }
        return modes[key]?.failedMessageIDs.contains(messageID) == true
    }

    func cancel(scope: String, conversationID: String) {
        guard active?.scope == scope, active?.conversationID == conversationID else { return }
        task?.cancel()
    }

    /// Called with the complete authoritative transcript, only while visible.
    /// Repeated polling/stream snapshots and saved voice notes are idempotent.
    func observe(scope: String, conversationID: String, candidates: [AgentVoiceReplyCandidate],
                 store: AppStore, isCurrent: @escaping @MainActor () -> Bool) {
        guard isCurrent(), !VoiceMessageRecorder.microphoneInUse, active == nil,
              let key = key(scope: scope, conversationID: conversationID), var mode = modes[key] else { return }
        for candidate in candidates {
            guard mode.reserve(candidate), let text = candidate.speechText else { continue }
            if record(scope: scope, conversationID: conversationID, messageID: candidate.messageID) != nil {
                mode.markSucceeded(candidate.messageID)
                guard commit(mode, key: key, notify: false) else { return }
                continue
            }
            guard let selection = AgentVoiceSelection.make(store: store, text: text) else {
                mode.markFailed(candidate.messageID)
                mode.proposeSetup(messageID: candidate.messageID, language: AgentSynthesisLanguage.detect(text))
                if !commit(mode, key: key) { return }
                continue
            }
            guard commit(mode, key: key, notify: false) else { return }
            start(scope: scope, conversationID: conversationID, key: key, candidate: candidate,
                  text: text, selection: selection, store: store, isCurrent: isCurrent)
            return
        }
    }

    /// A failed synthesis is only retried by explicit user action.
    func retry(scope: String, conversationID: String, candidate: AgentVoiceReplyCandidate,
               store: AppStore, isCurrent: @escaping @MainActor () -> Bool) {
        guard isCurrent(), !VoiceMessageRecorder.microphoneInUse, active == nil,
              let key = key(scope: scope, conversationID: conversationID), var mode = modes[key],
              record(scope: scope, conversationID: conversationID, messageID: candidate.messageID) == nil,
              mode.reserveExplicitRetry(candidate), let text = candidate.speechText else { return }
        guard let selection = AgentVoiceSelection.make(store: store, text: text) else {
            mode.markFailed(candidate.messageID)
            mode.proposeSetup(messageID: candidate.messageID, language: AgentSynthesisLanguage.detect(text))
            _ = commit(mode, key: key)
            return
        }
        guard commit(mode, key: key, notify: false) else { return }
        start(scope: scope, conversationID: conversationID, key: key, candidate: candidate,
              text: text, selection: selection, store: store, isCurrent: isCurrent)
    }

    private func start(scope: String, conversationID: String, key: String, candidate: AgentVoiceReplyCandidate,
                       text: String, selection: AgentVoiceSelection, store: AppStore,
                       isCurrent: @escaping @MainActor () -> Bool) {
        let job = Job(ticket: UUID(), scope: scope, conversationID: conversationID, messageID: candidate.messageID)
        active = job
        revision = UUID()
        task = Task { @MainActor in
            defer {
                if active?.ticket == job.ticket {
                    active = nil; task = nil; revision = UUID()
                }
            }
            do {
                let parts = try await selection.synthesize(text: text, store: store, valid: {
                    self.active?.ticket == job.ticket && isCurrent() && !VoiceMessageRecorder.microphoneInUse
                })
                try Task.checkCancellation()
                let conversion = Task.detached(priority: .utility) { try AgentVoiceReplyAudio.merge(parts) }
                let rendered = try await withTaskCancellationHandler(operation: { try await conversion.value }, onCancel: { conversion.cancel() })
                try Task.checkCancellation()
                guard active?.ticket == job.ticket, isCurrent(), !VoiceMessageRecorder.microphoneInUse,
                      selection == AgentVoiceSelection.make(store: store, text: text) else { throw CancellationError() }
                let playable = try AVAudioPlayer(data: rendered.data)
                guard playable.duration.isFinite, playable.duration > 0 else { throw VoiceAudioError.exportFailed }
                _ = try VoiceNoteStore.save(data: rendered.data, filename: "agent-voice.wav", duration: rendered.duration,
                    scope: scope, conversationID: conversationID, messageID: "assistant:" + candidate.messageID)
                if var mode = modes[key] { mode.markSucceeded(candidate.messageID); _ = commit(mode, key: key, notify: false) }
            } catch {
                // Even cancellation after a reservation is explicitly retryable,
                // but launching a new automatic paid request is forbidden.
                guard active?.ticket == job.ticket, var mode = modes[key] else { return }
                mode.markFailed(candidate.messageID)
                _ = commit(mode, key: key, notify: false)
            }
        }
    }
}

private struct AgentVoiceSelection: Equatable {
    let selected: SpeechProvider
    let provider: SpeechProvider
    let language: String
    let configuration: String
    let appleVoiceID: String?
    let appleRate: Float?
    let credentialFingerprint: String?
    var voiceStudioSelection: VoiceStudioSpeechSelection? = nil

    @MainActor static func make(store: AppStore, text: String, language explicitLanguage: String? = nil) -> AgentVoiceSelection? {
        let selected = store.speechProvider
        let local = selected == .system ||
            (selected == .groq && store.groqTTSMode == .system) ||
            (selected == .speechmatics && store.speechmaticsTTSMode == .system) ||
            (selected == .deepgram && store.deepgramTTSMode == .system)
        let language = explicitLanguage ?? AgentSynthesisLanguage.detect(text)
        if local {
            let desired: String
            switch language {
            case "ru": desired = "ru-RU"
            case "uk": desired = "uk-UA"
            case "en": desired = "en-US"
            default:
                guard let match = AVSpeechSynthesisVoice.speechVoices().first(where: {
                    $0.language.split(separator: "-").first.map(String.init) == language
                }) else { return nil }
                desired = match.language
            }
            guard let voice = SystemVoicePreferences.voice(language: desired),
                  voice.language.split(separator: "-").first.map(String.init) == language else { return nil }
            return AgentVoiceSelection(selected: selected, provider: .system, language: language,
                configuration: voice.identifier, appleVoiceID: voice.identifier, appleRate: SystemVoicePreferences.rate, credentialFingerprint: nil)
        }
        if selected == .voiceStudio {
            guard let voiceStudio = store.voiceStudioSpeechSelection() else { return nil }
            return AgentVoiceSelection(selected: selected, provider: selected, language: language,
                configuration: "", appleVoiceID: nil, appleRate: nil,
                credentialFingerprint: voiceStudio.snapshot.credentialFingerprint, voiceStudioSelection: voiceStudio)
        }
        // Only an explicitly selected and configured compatible provider can
        // receive this reply. No cloud or Apple fallback on selected failure.
        guard (!store.voiceTTSRequiresEnglish || language == "en"),
              (selected != .deepgram || ["ru", "en"].contains(language)),
              store.voiceUsesProviderTTS(for: text, language: language),
              let credentialFingerprint = store.agentVoiceCredentialFingerprint() else { return nil }
        let detail: String
        switch selected {
        case .system, .voiceStudio: return nil
        case .openAI: detail = store.openAIVoice
        case .groq: detail = store.groqTTSModel + "|" + store.groqTTSVoice
        case .speechmatics: detail = store.speechmaticsVoice.rawValue + "|" + store.speechmaticsRegion.rawValue
        case .deepgram: detail = (language == "ru" ? store.deepgramRussianVoice : store.deepgramEnglishVoice).rawValue
        case .elevenLabs: detail = store.elevenLabsVoiceID + "|" + String(store.elevenLabsSpeed)
        case .azureSpeech: detail = (store.azureSpeechVoiceIDs[language] ?? "") + "|" + String(store.azureSpeechSpeed)
        case .supertonic: detail = SupertonicVoiceClient.selectedVoice
        }
        return AgentVoiceSelection(selected: selected, provider: selected, language: language,
                                   configuration: detail, appleVoiceID: nil, appleRate: nil, credentialFingerprint: credentialFingerprint)
    }

    @MainActor func synthesize(text: String, store: AppStore, valid: @MainActor () -> Bool) async throws -> [Data] {
        let limit: Int
        switch provider {
        case .groq: limit = 190
        case .speechmatics: limit = 260
        case .system: limit = 1000
        default: limit = 800
        }
        let chunks = AgentVoiceReplyPolicy.chunks(text, limit: limit)
        var result: [Data] = []
        var byteCount = 0
        for chunk in chunks {
            try Task.checkCancellation()
            guard valid(), self == Self.make(store: store, text: text) else { throw CancellationError() }
            let data: Data
            if provider == .system {
                guard let appleVoiceID, let voice = AVSpeechSynthesisVoice(identifier: appleVoiceID),
                      let appleRate else { throw VoiceAudioError.speechFailed }
                data = try await VoiceAudioEngine().synthesizeSystemSpeech(text: chunk, voice: voice, rate: appleRate)
            } else if provider == .voiceStudio {
                guard let voiceStudioSelection else { throw VoiceAudioError.speechFailed }
                data = try await store.voiceStudioSpeech(text: chunk, selection: voiceStudioSelection)
            } else if provider == .deepgram {
                guard let voice = DeepgramVoice(rawValue: configuration) else { throw VoiceAudioError.speechFailed }
                data = try await store.deepgramSpeech(text: chunk, voice: voice)
            } else {
                data = try await store.voiceSpeech(text: chunk, language: language)
            }
            try Task.checkCancellation()
            guard valid(), self == Self.make(store: store, text: text) else { throw CancellationError() }
            guard !data.isEmpty else { throw VoiceAudioError.exportFailed }
            byteCount += data.count
            guard byteCount <= 32 * 1024 * 1024 else { throw VoiceAudioError.exportFailed }
            result.append(data)
        }
        guard !result.isEmpty else { throw VoiceAudioError.exportFailed }
        return result
    }
}

/// Convert retained provider WAV or native CAF chunks to one actual PCM WAV.
/// No re-synthesis is needed for playback.
private enum AgentVoiceReplyAudio {
    struct Rendered: Sendable { let data: Data; let duration: TimeInterval }
    static func merge(_ parts: [Data]) throws -> Rendered {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("agent-voice-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        defer { try? FileManager.default.removeItem(at: root) }
        let target = root.appendingPathComponent("reply.wav")
        let duration = try write(parts, root: root, target: target)
        try Task.checkCancellation()
        let size = try target.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 44, size <= 20 * 1024 * 1024, duration.isFinite, duration > 0 else { throw VoiceAudioError.exportFailed }
        return Rendered(data: try Data(contentsOf: target), duration: duration)
    }

    private static func write(_ parts: [Data], root: URL, target: URL) throws -> TimeInterval {
        var writer: AVAudioFile?
        var frames: Int64 = 0
        var rate: Double = 0
        var channels: AVAudioChannelCount = 0
        for (index, part) in parts.enumerated() {
            try Task.checkCancellation()
            let ext: String
            if part.starts(with: Data("RIFF".utf8)) && part.count >= 12 && part.dropFirst(8).prefix(4) == Data("WAVE".utf8) { ext = "wav" }
            else if part.starts(with: Data("caff".utf8)) { ext = "caf" }
            else { throw VoiceAudioError.exportFailed }
            let url = root.appendingPathComponent("part-\(index).\(ext)")
            try part.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            let reader = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
            let format = reader.processingFormat
            guard format.sampleRate.isFinite, (8_000...96_000).contains(format.sampleRate),
                  (1...2).contains(format.channelCount), reader.length > 0 else { throw VoiceAudioError.exportFailed }
            if writer == nil {
                rate = format.sampleRate; channels = format.channelCount
                let settings: [String: Any] = [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                    AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false]
                writer = try AVAudioFile(forWriting: target, settings: settings, commonFormat: .pcmFormatInt16, interleaved: true)
            }
            guard rate == format.sampleRate, channels == format.channelCount, let writer,
                  let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192) else { throw VoiceAudioError.exportFailed }
            while reader.framePosition < reader.length {
                try Task.checkCancellation()
                try reader.read(into: buffer, frameCount: buffer.frameCapacity)
                guard buffer.frameLength > 0 else { throw VoiceAudioError.exportFailed }
                frames += Int64(buffer.frameLength)
                guard frames <= Int64((20 * 1024 * 1024 - 4096) / (Int(channels) * 2)) else { throw VoiceAudioError.exportFailed }
                try writer.write(from: buffer)
            }
            try? FileManager.default.removeItem(at: url)
        }
        guard writer != nil, rate > 0 else { throw VoiceAudioError.exportFailed }
        writer = nil
        return Double(frames) / rate
    }
}

struct AgentVoiceSetupCard: View {
    let offer: AgentVoiceOffer
    @EnvironmentObject private var store: AppStore
    @State private var showingSettings = false
    private var currentVoiceAvailable: Bool {
        guard let language = offer.language else { return false }
        let sample = language == "ru" ? "Привет" : language == "uk" ? "Привіт" : "Hello"
        return AgentVoiceSelection.make(store: store, text: sample, language: language) != nil
    }
    var body: some View {
        Group {
            if !currentVoiceAvailable {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: CatalogLanguage.text("Подключите голос агента, чтобы получать ответы голосовыми.",
                        "Choose an agent voice to receive voice replies.", "Підключіть голос агента, щоб отримувати голосові відповіді."))
                        .font(.caption).foregroundStyle(.secondary)
                    Button { showingSettings = true } label: {
                        Label(CatalogLanguage.text("Речь и голос", "Speech & voice", "Мова і голос"), systemImage: "speaker.wave.2")
                            .frame(maxWidth: .infinity)
                    }.nativeStretchActionButton().tint(AppTheme.accent)
                }
                .padding(10).frame(maxWidth: 320, alignment: .leading)
                .background(GlassRoundedBackground(cornerRadius: 18))
            }
        }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                VoiceSettingsView(initialAgentCategory: true).environmentObject(store).toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(CatalogLanguage.text("Закрыть", "Close", "Закрити")) { showingSettings = false }
                    }
                }
            }
        }
    }
}

struct AgentVoiceRetryCard: View {
    let retry: () -> Void
    @ObservedObject private var replies = AgentVoiceReplies.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: CatalogLanguage.text("Голосовой ответ не удалось создать. Текст сохранён.",
                "Could not create the voice reply. The text is retained.", "Не вдалося створити голосову відповідь. Текст збережено."))
                .font(.caption2).foregroundStyle(.secondary)
            Button(action: retry) {
                Label(CatalogLanguage.text("Повторить озвучивание", "Retry voice reply", "Повторити озвучування"), systemImage: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }.buttonStyle(.plain).foregroundStyle(AppTheme.accent).disabled(replies.isBusy)
        }.frame(maxWidth: 320, alignment: .leading)
    }
}
