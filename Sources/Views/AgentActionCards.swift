import AVFoundation
import SwiftUI

private struct VoiceAudioFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct SpeakMessageCard: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let id: String
    let text: String

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var player = ChatSpeechPlayer.shared

    @State private var isExporting = false
    @State private var exportItem: VoiceAudioFile?
    @State private var exportError: String?

    private var isLoading: Bool { player.loadingID == id }
    private var isPlaying: Bool { player.activeID == id }

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                // This is a live synthesis action, not a persisted recording.
                // Keep the original streaming play/export actions; do not
                // draw pretend waveforms before any audio has been generated.
                Button {
                    AppHaptics.light()
                    player.toggle(id: id, text: text, store: store)
                } label: {
                    ZStack {
                        Circle().fill(AppTheme.actionGradient)
                        if isLoading {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                        }
                    }.frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isPlaying ? "Остановить озвучку" : "Озвучить")

                ChatWordText(text, field: "voice.message." + id)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    exportAudio()
                } label: {
                    ZStack {
                        Circle().fill(AppTheme.accent.opacity(0.14))
                        if isExporting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "square.and.arrow.down")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.accent)
                        }
                    }.frame(width: 34, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Скачать голосовое сообщение")
            }

            if let error = player.errorText, player.errorID == id {
                Text(error)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let exportError {
                Text(exportError)
                    .font(.caption2)
                    .foregroundStyle(AppTheme.danger)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .sheet(item: $exportItem) { item in
            ActivityView(items: [item.url])
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(AppTheme.accent.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(AppTheme.accent.opacity(0.16), lineWidth: 0.8)
        )
    }

    private func exportAudio() {
        guard !isExporting else { return }

        isExporting = true
        exportError = nil
        let text = text
        let selectedProvider = store.speechProvider
        let voiceStudioSelection = store.voiceStudioSpeechSelection()

        Task { @MainActor in
            do {
                let url = try await player.exportAudio(text: text, store: store, selectedProvider: selectedProvider, voiceStudioSelection: voiceStudioSelection)
                isExporting = false
                exportItem = VoiceAudioFile(url: url)
            } catch {
                isExporting = false
                exportError = error.localizedDescription
            }
        }
    }
}

@MainActor
final class ChatSpeechPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let shared = ChatSpeechPlayer()

    @Published private(set) var activeID: String?
    @Published private(set) var loadingID: String?
    @Published private(set) var errorID: String?
    @Published private(set) var errorText: String?

    private let systemVoice = VoiceAudioEngine()
    private let pipeline = SpeechChunkPipeline()
    private var player: AVAudioPlayer?
    private var task: Task<Void, Never>?
    private var chunks: [String] = []
    private var index = 0
    private var currentID: String?
    private var currentStore: AppStore?
    private var currentProvider: SpeechProvider?
    private var currentVoiceStudioSelection: VoiceStudioSpeechSelection?
    private var currentLanguage: String?
    private var playbackTicket = UUID()
    private let playbackIdentity = UUID()
    private var ownsAudioSession = false

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(playbackStopRequested(_:)),
            name: .openedVoicePlaybackStop, object: nil)
    }

    @objc private func playbackStopRequested(_ notification: Notification) {
        if notification.object as? UUID != playbackIdentity { stop() }
    }

    func toggle(id: String, text: String, store: AppStore) {
        if activeID == id || loadingID == id {
            stop()
            return
        }

        guard !VoiceMessageRecorder.microphoneInUse else {
            errorID = id
            errorText = CatalogLanguage.text("Сначала завершите запись.", "Finish recording first.", "Спочатку завершіть запис.")
            return
        }
        stop()
        NotificationCenter.default.post(name: .openedVoicePlaybackStop, object: playbackIdentity)
        errorID = nil
        errorText = nil
        loadingID = id
        currentID = id
        currentStore = store
        currentProvider = store.speechProvider
        currentVoiceStudioSelection = store.voiceStudioSpeechSelection()
        currentLanguage = AgentSynthesisLanguage.detect(text)
        chunks = Self.chunks(text)
        index = 0

        guard !chunks.isEmpty else {
            finish()
            return
        }

        let token = playbackTicket
        task = Task { @MainActor in
            await speakNextChunk(token: token)
        }
    }

    func stop() {
        playbackTicket = UUID()
        task?.cancel()
        task = nil
        pipeline.cancelAll()
        systemVoice.stopAll(releaseAudioSession: false)
        player?.delegate = nil
        player?.stop()
        player = nil
        activeID = nil
        loadingID = nil
        currentID = nil
        currentStore = nil
        currentProvider = nil
        currentVoiceStudioSelection = nil
        currentLanguage = nil
        chunks = []
        index = 0
        deactivateSession()
    }

    nonisolated func audioPlayerDidFinishPlaying(
        _ player: AVAudioPlayer,
        successfully flag: Bool
    ) {
        Task { @MainActor in
            self.handlePlaybackFinished(player)
        }
    }

    private func handlePlaybackFinished(_ completedPlayer: AVAudioPlayer) {
        guard player === completedPlayer else { return }
        self.player = nil
        index += 1
        if index < chunks.count {
            let token = playbackTicket
            task = Task { @MainActor in
                await speakNextChunk(token: token)
            }
        } else {
            finish(keepError: errorID != nil)
        }
    }

    private func speakNextChunk(token: UUID) async {
        guard !Task.isCancelled, playbackTicket == token else { return }
        guard let store = currentStore, let provider = currentProvider,
              store.speechProvider == provider, !VoiceMessageRecorder.microphoneInUse else {
            stop()
            return
        }
        guard index < chunks.count else {
            finish()
            return
        }

        let chunk = chunks[index]
        guard let id = currentID else {
            finish()
            return
        }

        // A local ONNX model is single-flight. Do not launch speculative
        // jobs while a previous Supertonic chunk is being synthesized.
        let prefetch = provider != .supertonic && provider != .azureSpeech && provider != .voiceStudio && store.voiceUsesProviderTTS(for: chunk, language: currentLanguage)
        if prefetch {
            prefetchChunk(index, store: store, provider: provider, token: token)
            prefetchChunk(index + 1, store: store, provider: provider, token: token)
        }

        do {
            let data: Data
            if prefetch {
                data = try await pipeline.data(
                    for: index, text: chunk,
                    synthesize: { [weak self] value in
                        guard let self else { throw VoiceAudioError.playbackFailed }
                        return try await self.voiceData(for: value, store: store, provider: provider, token: token)
                    }
                )
            } else {
                data = try await voiceData(for: chunk, store: store, provider: provider, token: token)
            }
            guard !Task.isCancelled, playbackTicket == token, currentID == id else { return }
            guard store.speechProvider == provider, !VoiceMessageRecorder.microphoneInUse,
                  provider != .voiceStudio || currentVoiceStudioSelection == store.voiceStudioSpeechSelection() else { stop(); return }

            if prefetch {
                prefetchChunk(index + 1, store: store, provider: provider, token: token)
                prefetchChunk(index + 2, store: store, provider: provider, token: token)
            }

            try activateSession()
            let player = try AVAudioPlayer(data: data)
            player.delegate = self
            player.prepareToPlay()
            guard player.play() else { throw VoiceAudioError.playbackFailed }
            self.player = player
            loadingID = nil
            activeID = id
        } catch {
            guard !Task.isCancelled, playbackTicket == token, currentID == id else { return }
            if error is CancellationError { stop(); return }
            errorID = id
            errorText = error.localizedDescription
            finish(keepError: true)
        }
    }

    private func prefetchChunk(_ chunkIndex: Int, store: AppStore, provider: SpeechProvider, token: UUID) {
        guard chunkIndex < chunks.count else { return }
        let text = chunks[chunkIndex]

        pipeline.schedule(chunkIndex, text: text) { [weak self] value in
            guard let self else { throw VoiceAudioError.playbackFailed }
            return try await self.voiceData(for: value, store: store, provider: provider, token: token)
        }
    }

    private var fallbackNotice: String {
        CatalogLanguage.text("Выбранный голос недоступен. Используется локальный Apple.", "Selected voice unavailable. Using the local Apple voice.", "Вибраний голос недоступний. Використовується локальний Apple.")
    }

    private func voiceData(for text: String, store: AppStore, provider: SpeechProvider, token: UUID) async throws -> Data {
        try Task.checkCancellation()
        guard playbackTicket == token, store.speechProvider == provider,
              !VoiceMessageRecorder.microphoneInUse else { throw CancellationError() }
        if provider == .voiceStudio {
            guard let selection = currentVoiceStudioSelection else { throw VoiceAudioError.speechFailed }
            let data = try await store.voiceStudioSpeech(text: text, selection: selection)
            try Task.checkCancellation()
            guard playbackTicket == token, !VoiceMessageRecorder.microphoneInUse,
                  selection == store.voiceStudioSpeechSelection() else { throw CancellationError() }
            return data
        }
        if store.voiceUsesProviderTTS(for: text, language: currentLanguage) {
            do {
                let data = try await store.voiceSpeech(text: text, language: currentLanguage)
                try Task.checkCancellation()
                guard playbackTicket == token, store.speechProvider == provider,
                      !VoiceMessageRecorder.microphoneInUse else { throw CancellationError() }
                return data
            } catch {
                // A failed local model never triggers a different cloud
                // provider, and a canceled request never starts Apple speech.
                try Task.checkCancellation()
                if error is CancellationError { throw error }
                guard playbackTicket == token, store.speechProvider == provider,
                      !VoiceMessageRecorder.microphoneInUse else { throw CancellationError() }
                // Do not silently mix local Supertonic with Apple on a busy
                // model, corrupt installation or other synthesis failure.
                if provider == .supertonic { throw error }
                errorID = currentID
                errorText = fallbackNotice
            }
        } else if provider == .supertonic || provider == .azureSpeech {
            errorID = currentID
            errorText = fallbackNotice
        }
        let data = try await systemVoice.synthesizeSystemSpeech(text: text)
        try Task.checkCancellation()
        return data
    }

    func exportAudio(text: String, store: AppStore, selectedProvider: SpeechProvider,
                     voiceStudioSelection: VoiceStudioSpeechSelection?) async throws -> URL {
        guard !VoiceMessageRecorder.microphoneInUse else { throw VoiceAudioError.exportFailed }
        let chunks = Self.chunks(text)
        guard !chunks.isEmpty else { throw VoiceAudioError.exportFailed }
        let provider = selectedProvider
        guard store.speechProvider == provider else { throw CancellationError() }
        let language = AgentSynthesisLanguage.detect(text)
        if provider == .voiceStudio {
            guard let selection = voiceStudioSelection else { throw VoiceAudioError.speechFailed }
            var parts: [Data] = []
            var byteCount = 0
            for chunk in chunks {
                try Task.checkCancellation()
                guard !VoiceMessageRecorder.microphoneInUse else { throw CancellationError() }
                let part = try await store.voiceStudioSpeech(text: chunk, selection: selection)
                byteCount += part.count
                guard byteCount <= 20 * 1024 * 1024 else { throw VoiceAudioError.exportFailed }
                parts.append(part)
            }
            try Task.checkCancellation()
            guard selection == store.voiceStudioSpeechSelection() else { throw CancellationError() }
            return try Self.writeAudio(Self.mergeWAV(parts), ext: "wav")
        }
        if store.voiceUsesProviderTTS(for: text, language: language) {
            // Sequential jobs keep Supertonic single-flight and respect
            // Azure F0 quotas. Preserve the selected provider throughout.
            var parts: [Data] = []
            for chunk in chunks {
                try Task.checkCancellation()
                guard store.speechProvider == provider, !VoiceMessageRecorder.microphoneInUse,
                      store.voiceUsesProviderTTS(for: chunk, language: language) else { throw VoiceAudioError.exportFailed }
                parts.append(try await store.voiceSpeech(text: chunk, language: language))
            }
            try Task.checkCancellation()
            guard store.speechProvider == provider else { throw CancellationError() }
            if let merged = try? Self.mergeWAV(parts) {
                return try Self.writeAudio(merged, ext: "wav")
            }
            // A remote provider can return a non-WAV format. Keep the
            // historical system fallback except for the WAV-based new ones.
            if provider == .supertonic || provider == .azureSpeech || provider == .elevenLabs {
                throw VoiceAudioError.exportFailed
            }
        } else if provider == .supertonic || provider == .azureSpeech {
            throw GatewayError(CatalogLanguage.text("Выбранный голос недоступен для скачивания. Выберите другой голос.",
                                                    "Selected voice unavailable for export. Choose another voice.",
                                                    "Вибраний голос недоступний для завантаження. Виберіть інший голос."))
        }
        try Task.checkCancellation()
        guard !VoiceMessageRecorder.microphoneInUse else { throw CancellationError() }
        let data = try await VoiceAudioEngine().synthesizeSystemSpeech(text: text)
        return try Self.writeAudio(data, ext: "caf")
    }

    private static func writeAudio(_ data: Data, ext: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("openedchat-voice-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let url = directory.appendingPathComponent("Голосовое сообщение.\(ext)")
        try data.write(to: url, options: .atomic)
        return url
    }

    private static func mergeWAV(_ parts: [Data]) throws -> Data {
        guard let first = wavPCM(parts[0]) else {
            throw VoiceAudioError.exportFailed
        }

        var format = first.format
        var samples = first.samples

        for part in parts.dropFirst() {
            guard let parsed = wavPCM(part), parsed.format == format else {
                throw VoiceAudioError.exportFailed
            }
            samples.append(contentsOf: parsed.samples)
        }

        guard samples.count < Int(UInt32.max) else {
            throw VoiceAudioError.exportFailed
        }

        var output = Data()
        output.append(contentsOf: Array("RIFF".utf8))
        output.append(contentsOf: littleEndian(UInt32(20 + format.count + samples.count)))
        output.append(contentsOf: Array("WAVE".utf8))
        output.append(contentsOf: Array("fmt ".utf8))
        output.append(contentsOf: littleEndian(UInt32(format.count)))
        output.append(contentsOf: format)
        if format.count % 2 == 1 {
            output.append(0)
        }
        output.append(contentsOf: Array("data".utf8))
        output.append(contentsOf: littleEndian(UInt32(samples.count)))
        output.append(contentsOf: samples)
        return output
    }

    private static func wavPCM(_ data: Data) -> (format: [UInt8], samples: [UInt8])? {
        let bytes = [UInt8](data)
        guard bytes.count >= 44,
              Array(bytes[0..<4]) == Array("RIFF".utf8),
              Array(bytes[8..<12]) == Array("WAVE".utf8) else {
            return nil
        }

        var offset = 12
        var format: [UInt8]?
        var samples: [UInt8] = []

        while offset + 8 <= bytes.count {
            let id = Array(bytes[offset..<(offset + 4)])
            let size = Int(readUInt32(bytes, at: offset + 4))
            let start = offset + 8
            guard size >= 0, start + size <= bytes.count else { break }

            let payload = Array(bytes[start..<(start + size)])
            if id == Array("fmt ".utf8) {
                format = payload
            } else if id == Array("data".utf8) {
                samples.append(contentsOf: payload)
            }

            offset = start + size + (size % 2)
        }

        guard let format, !samples.isEmpty else { return nil }
        return (format, samples)
    }

    private static func readUInt32(_ bytes: [UInt8], at offset: Int) -> UInt32 {
        guard offset + 4 <= bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func littleEndian(_ value: UInt32) -> [UInt8] {
        [
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF)
        ]
    }

    private func finish(keepError: Bool = false) {
        playbackTicket = UUID()
        task = nil
        pipeline.cancelAll()
        player?.delegate = nil
        player = nil
        activeID = nil
        loadingID = nil
        currentID = nil
        currentStore = nil
        currentProvider = nil
        currentVoiceStudioSelection = nil
        currentLanguage = nil
        chunks = []
        index = 0
        if !keepError {
            errorID = nil
            errorText = nil
        }
        deactivateSession()
    }

    private func activateSession() throws {
        guard !VoiceMessageRecorder.microphoneInUse else { throw VoiceAudioError.playbackFailed }
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
        try session.setActive(true)
        ownsAudioSession = true
    }

    private func deactivateSession() {
        guard ownsAudioSession else { return }
        ownsAudioSession = false
        guard !VoiceMessageRecorder.microphoneInUse else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private static func chunks(_ text: String, limit: Int = 190) -> [String] {
        var result: [String] = []
        var remaining = text.trimmingCharacters(in: .whitespacesAndNewlines)

        while !remaining.isEmpty {
            if remaining.count <= limit {
                result.append(remaining)
                break
            }

            let boundary = remaining.index(remaining.startIndex, offsetBy: limit)
            let prefix = remaining[..<boundary]
            var cut = boundary

            if let punctuation = prefix.lastIndex(where: { ".!?…".contains($0) }) {
                cut = prefix.index(after: punctuation)
            } else if let space = prefix.lastIndex(of: " ") {
                cut = prefix.index(after: space)
            }

            let chunk = String(remaining[..<cut])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty {
                result.append(chunk)
            }
            remaining = String(remaining[cut...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return result
    }
}

struct CodemagicStartBuildCard: View {
    let project: Project?
    let sessionID: String
    let messageID: String
    let isConnected: Bool
    let onConnect: () -> Void

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var codemagic = CodemagicStore.shared
    @ObservedObject private var theme = ThemeStore.shared

    @State private var isStarting = false
    @State private var errorText: String?

    private var connection: CodemagicProjectConnection? {
        codemagic.connection(for: project)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            IntegrationBrandBadge(name: "Codemagic", symbol: "hammer.fill", size: 42)

            VStack(alignment: .leading, spacing: 6) {
                Text("Codemagic CI")
                    .font(.subheadline.weight(.semibold))

                ChatWordText(L10n.text(isConnected
                     ? "Агент просит запустить сборку в Codemagic."
                     : "Агент просит собрать приложение, но Codemagic ещё не подключён к проекту."), field: "codemagic.description")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let errorText {
                    Text(errorText)
                        .font(.caption2)
                        .foregroundStyle(AppTheme.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if isConnected, let connection {
                    if connection.workflows.isEmpty {
                        Text("В codemagic.yaml нет секции workflows.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    } else if connection.workflows.count == 1 {
                        startButton(connection.workflows[0])
                    } else {
                        workflowsMenu(connection)
                    }
                } else {
                    Button("Подключить Codemagic", action: onConnect)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accent)
                        .controlSize(.small)
                }
            }

            Spacer(minLength: 0)
        }
        .padding(14)
        .chatIntegrationSurface()
    }

    private func workflowsMenu(_ configured: CodemagicProjectConnection) -> some View {
        let server = store.menuReceiptScope
        let profile = EngineRegistry.shared.activeProfile?.id
        var tree = NativeMenuTree()
        // CI may refresh during an open menu; reselect by stable workflow id
        // from the same app/repository rather than an old list offset.
        for workflow in configured.workflows {
            tree.item("workflow." + workflow.id, workflow.displayName) {
                guard let current = connection, current.appID == configured.appID,
                      current.repo == configured.repo, current.branch == configured.branch,
                      let fresh = current.workflows.first(where: { $0.id == workflow.id }) else { return }
                start(fresh)
            }
        }
        return PersistentNativeMenu(scope: server + "|" + sessionID + "|" + messageID + "|" + configured.appID, tree: tree.guarding {
            EngineRegistry.shared.activeProfile?.id == profile && store.menuReceiptScope == server && !isStarting && isConnected
        }, accessibilityTitle: L10n.text("Start build"), enabled: !isStarting) { startLabel }
    }

    private var startLabel: some View {
        HStack(spacing: 6) {
            if isStarting {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: "play.fill")
            }
            Text(LocalizedStringKey(isStarting ? "Запускаем…" : "Start build"))
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func startButton(_ workflow: CodemagicWorkflow) -> some View {
        Button {
            start(workflow)
        } label: {
            startLabel
        }
        .buttonStyle(.borderedProminent)
        .tint(AppTheme.accent)
        .controlSize(.small)
        .disabled(isStarting)
    }

    private func start(_ workflow: CodemagicWorkflow) {
        guard let project, !isStarting else { return }
        isStarting = true
        errorText = nil

        Task { @MainActor in
            do {
                let build = try await codemagic.startBuild(
                    project: project,
                    sessionID: sessionID,
                    messageID: messageID,
                    workflowID: workflow.id
                )
                isStarting = false
                AppHaptics.medium()
                guard let connection = codemagic.connection(for: project) else { return }
                let signal = AgentSignals.codemagicBuildStarted(
                    connection: connection,
                    build: build,
                    projectPath: project.canonical
                )
                Task { await store.notifyAgent(signal, sessionID: sessionID) }
            } catch {
                isStarting = false
                errorText = error.localizedDescription
            }
        }
    }
}

struct GitHubWorkflowActionCard: View {
    let project: Project?
    let sessionID: String
    let messageID: String
    let repo: String?
    let requestedFile: String?

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @ObservedObject private var theme = ThemeStore.shared

    @State private var workflows: [GitHubWorkflow] = []
    @State private var isLoading = true
    @State private var isStarting = false
    @State private var errorText: String?
    @State private var branch = ""

    private var activeWorkflows: [GitHubWorkflow] {
        let active = workflows.filter { ($0.state ?? "active") == "active" }
        return active.isEmpty ? workflows : active
    }

    private var target: GitHubWorkflow? {
        guard let requestedFile, !requestedFile.isEmpty else { return nil }
        return activeWorkflows.first {
            $0.fileName == requestedFile
                || $0.path == requestedFile
                || $0.name == requestedFile
                || $0.fileName == URL(fileURLWithPath: requestedFile).lastPathComponent
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            icon
            VStack(alignment: .leading, spacing: 6) {
                Text("GitHub Actions")
                    .font(.subheadline.weight(.semibold))

                ChatWordText(descriptionText, field: "github.description")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                requestedLabel
                errorLabel
                actions
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .chatIntegrationSurface()
        .task(id: repo ?? "") {
            await load()
        }
    }

    private var icon: some View {
        IntegrationBrandBadge(name: "GitHub", symbol: "play.circle.fill", size: 42)
    }

    private var descriptionText: String {
        if let repo, !repo.isEmpty {
            return "Агент просит запустить workflow в \(repo)."
        }
        return "Сначала выберите репозиторий GitHub в меню «…»."
    }

    @ViewBuilder
    private var requestedLabel: some View {
        if let requestedFile, !requestedFile.isEmpty {
            Text(requestedFile)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var errorLabel: some View {
        if let errorText {
            Text(errorText)
                .font(.caption2)
                .foregroundStyle(AppTheme.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var actions: some View {
        if repo != nil {
            if isLoading {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                    Text("Читаем workflows…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else if activeWorkflows.isEmpty {
                Text("В репозитории нет доступных workflows в .github/workflows.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else if let target {
                runButton(target, title: "Run workflow")
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(0..<activeWorkflows.count, id: \.self) { index in
                        Button {
                            run(activeWorkflows[index].fileName)
                        } label: {
                            Text(activeWorkflows[index].name)
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isStarting)
                    }
                }
            }
        }
    }

    private func runLabel(title: String) -> some View {
        HStack(spacing: 6) {
            if isStarting {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: "play.fill")
            }
            Text(isStarting ? "Запускаем…" : title)
        }
        .font(.caption.weight(.semibold))
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
    }

    private func runButton(_ workflow: GitHubWorkflow, title: String) -> some View {
        Button {
            run(workflow.fileName)
        } label: {
            runLabel(title: title)
        }
        .buttonStyle(.borderedProminent)
        .tint(AppTheme.accent)
        .controlSize(.small)
        .disabled(isStarting)
    }

    private func load() async {
        guard let repo, !repo.isEmpty else {
            isLoading = false
            return
        }
        isLoading = true
        errorText = nil
        branch = await github.defaultBranch(for: repo)
        do {
            workflows = try await github.workflows(repo: repo)
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    private func run(_ file: String) {
        guard let project, let repo, !isStarting else { return }
        isStarting = true
        errorText = nil

        Task { @MainActor in
            do {
                let record = try await github.runWorkflow(
                    project: project,
                    sessionID: sessionID,
                    messageID: messageID,
                    requestedFile: file
                )
                isStarting = false
                AppHaptics.medium()
                let signal = AgentSignals.githubWorkflowStarted(
                    repo: repo,
                    workflowFile: record.workflowFile,
                    branch: record.branch,
                    runURL: record.url,
                    projectPath: project.canonical
                )
                Task { await store.notifyAgent(signal, sessionID: sessionID) }
            } catch {
                isStarting = false
                errorText = error.localizedDescription
            }
        }
    }
}

struct GitHubWorkflowSheet: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let project: Project
    let sessionID: String

    @EnvironmentObject private var store: AppStore
    @ObservedObject private var github = GitHubStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var workflows: [GitHubWorkflow] = []
    @State private var selectedFile = ""
    @State private var branch = ""
    @State private var isLoading = true
    @State private var isStarting = false
    @State private var errorText: String?

    private var repo: String? {
        github.repo(for: project)
    }

    private var activeWorkflows: [GitHubWorkflow] {
        let active = workflows.filter { ($0.state ?? "active") == "active" }
        return active.isEmpty ? workflows : active
    }

    var body: some View {
        let _ = paletteRevision
        NavigationStack {
            List {
                if let repo {
                    Section("Репозиторий") {
                        LabeledContent("GitHub") {
                            Text(repo)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        LabeledContent("Ветка") {
                            Text(branch.isEmpty ? "по умолчанию" : branch)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Section {
                        if isLoading {
                            HStack(spacing: 8) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("Читаем workflows…")
                                    .foregroundStyle(.secondary)
                            }
                        } else if activeWorkflows.isEmpty {
                            Text("В репозитории нет доступных workflows в .github/workflows.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(0..<activeWorkflows.count, id: \.self) { index in
                                Button {
                                    selectedFile = activeWorkflows[index].fileName
                                } label: {
                                    HStack(spacing: 10) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(activeWorkflows[index].name)
                                                .font(.body)
                                                .foregroundStyle(.primary)
                                            Text(activeWorkflows[index].path)
                                                .font(.system(.caption2, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 6)
                                        if activeWorkflows[index].fileName == selectedFile {
                                            Image(systemName: "checkmark.circle.fill")
                                                .foregroundStyle(AppTheme.accent)
                                        }
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    } header: {
                        Text("Workflow")
                    } footer: {
                        Text("Запуск выполняется на GitHub Actions с токеном, который хранится на устройстве. Агент получает только имя workflow и ссылку на запуск.")
                    }

                    if let errorText {
                        Section {
                            Text(errorText)
                                .font(.caption)
                                .foregroundStyle(AppTheme.danger)
                        }
                    }

                    Section {
                        Button {
                            start()
                        } label: {
                            HStack {
                                if isStarting {
                                    ProgressView()
                                        .controlSize(.small)
                                }
                                Text(LocalizedStringKey(isStarting ? "Запускаем…" : "Run workflow"))
                                    .font(.body.weight(.semibold))
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .nativeStretchActionButton()
                        .tint(AppTheme.accent)
                        .disabled(selectedFile.isEmpty || isStarting)
                    }
                } else {
                    Section {
                        Text("Сначала выберите репозиторий GitHub в меню «…».")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("GitHub Actions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        dismiss()
                    } label: { Text("Закрыть").accentActionForeground(minimumContrast: 4.5) }
                }
            }
            .task {
                await load()
            }
        }
    }

    private func load() async {
        guard let repo else {
            isLoading = false
            return
        }
        isLoading = true
        errorText = nil
        branch = await github.defaultBranch(for: repo)
        do {
            workflows = try await github.workflows(repo: repo)
            if selectedFile.isEmpty {
                selectedFile = activeWorkflows.first?.fileName ?? ""
            }
        } catch {
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    private func start() {
        guard !selectedFile.isEmpty, !isStarting else { return }
        isStarting = true
        errorText = nil

        Task { @MainActor in
            do {
                let record = try await github.runWorkflow(
                    project: project,
                    sessionID: sessionID,
                    requestedFile: selectedFile
                )
                isStarting = false
                AppHaptics.medium()
                dismiss()
                let signal = AgentSignals.githubWorkflowStarted(
                    repo: record.repo,
                    workflowFile: record.workflowFile,
                    branch: record.branch,
                    runURL: record.url,
                    projectPath: project.canonical
                )
                Task { await store.notifyAgent(signal, sessionID: sessionID) }
            } catch {
                isStarting = false
                errorText = error.localizedDescription
            }
        }
    }
}
