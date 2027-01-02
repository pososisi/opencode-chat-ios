import AVFoundation
import SwiftUI

extension Notification.Name {
    static let openedVoicePlaybackStop = Notification.Name("openedchat.voice-note.playback.stop")
}

/// A recording is not a file caption: the message is the playable audio.
/// Remote and persisted bytes are loaded only on an explicit playback action.
@MainActor
struct SentVoiceMessageTile: View {
    let name: String
    let data: Data?
    private let loadData: (() async throws -> Data)?
    private let isCurrentScope: () -> Bool
    private let onValidated: (Data, TimeInterval) -> Void
    private let initialDuration: TimeInterval
    private let initialWaveform: [Float]
    let isUser: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var identity = UUID()
    @State private var generation = UUID()
    @State private var player: AVAudioPlayer?
    @State private var playTask: Task<Void, Never>?
    @State private var timeTask: Task<Void, Never>?
    @State private var waveformTask: Task<Void, Never>?
    @State private var playing = false
    @State private var loading = false
    @State private var elapsed: TimeInterval = 0
    @State private var duration: TimeInterval = 0
    @State private var waveform: [Float] = []
    @State private var problem = false
    @State private var ownsAudioSession = false

    init(name: String, data: Data?, duration: TimeInterval = 0, waveform: [Float] = [],
         isUser: Bool = true, isCurrentScope: @escaping () -> Bool = { true },
         onValidated: @escaping (Data, TimeInterval) -> Void = { _, _ in }, loadData: (() async throws -> Data)? = nil) {
        self.name = name
        self.data = data
        self.initialDuration = duration
        self.initialWaveform = waveform
        self.isUser = isUser
        self.isCurrentScope = isCurrentScope
        self.loadData = loadData
        self.onValidated = onValidated
    }

    private var progress: Double {
        duration > 0 ? min(1, max(0, elapsed / duration)) : 0
    }

    private var activeTint: Color { isUser ? .white : AppTheme.accent }
    private var quietTint: Color { isUser ? Color.white.opacity(0.38) : AppTheme.accent.opacity(0.34) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 10) {
                Button {
                    if loading { stop() }
                    else if playing { pause() }
                    else { play() }
                } label: {
                    ZStack {
                        Circle().fill(AppTheme.actionGradient)
                        if loading {
                            ProgressView().controlSize(.small).tint(.white)
                        } else {
                            Image(systemName: playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundStyle(.white)
                                .offset(x: playing ? 0 : 1)
                        }
                    }
                    .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: loading
                    ? CatalogLanguage.text("Отменить загрузку", "Cancel download", "Скасувати завантаження")
                    : playing ? CatalogLanguage.text("Пауза", "Pause", "Пауза")
                    : CatalogLanguage.text("Воспроизвести голосовое сообщение", "Play voice message", "Відтворити голосове повідомлення")))
                VStack(alignment: .leading, spacing: 2) {
                    waveformControl
                    HStack(spacing: 3) {
                        Text(verbatim: duration > 0 ? time(playing || elapsed > 0 ? elapsed : duration) : "–:––")
                        if (playing || elapsed > 0) && duration > 0 {
                            Text(verbatim: "/ " + time(duration))
                                .foregroundStyle(isUser ? Color.white.opacity(0.58) : Color.secondary.opacity(0.82))
                        }
                    }
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(isUser ? Color.white.opacity(0.8) : Color.secondary)
                    .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if problem {
                Text(CatalogLanguage.text("Не удалось воспроизвести", "Could not play", "Не вдалося відтворити"))
                    .font(.caption2)
                    .foregroundStyle(AppTheme.warning)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .frame(maxWidth: 266)
        .background {
            if isUser {
                JuiceBubbleShape(corner: 20, tail: 6)
                    .fill(.ultraThinMaterial)
                    .overlay(JuiceBubbleShape(corner: 20, tail: 6).fill(AppTheme.actionGradient).opacity(0.24))
                    .overlay(JuiceBubbleShape(corner: 20, tail: 6).stroke(AppTheme.accent.opacity(0.32), lineWidth: 0.8))
            } else {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(AppTheme.controlFill)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice-note-" + name)
        .task(id: name) {
            duration = Self.validDuration(initialDuration)
            waveform = Self.validWaveform(initialWaveform)
            // Existing local attachment bytes can yield metadata without loading
            // any external resource. Persisted/remote recordings stay lazy.
            if let data, !data.isEmpty, data.count <= Self.byteLimit {
                if duration == 0, let local = try? AVAudioPlayer(data: data) {
                    duration = Self.validDuration(local.duration)
                    if duration > 0 { onValidated(data, duration) }
                }
                if waveform.isEmpty { analyze(data) }
            }
        }
        .onChange(of: initialWaveform) { samples in
            let valid = Self.validWaveform(samples)
            if !valid.isEmpty { waveform = valid }
        }
        .onChange(of: initialDuration) { value in
            if player == nil, Self.validDuration(value) > 0 { duration = value }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openedVoicePlaybackStop)) { notification in
            if notification.object as? UUID != identity { stop() }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
            if notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue { pause() }
        }
        .onChange(of: scenePhase) { phase in if phase != .active { stop() } }
        .onDisappear { stop(); waveformTask?.cancel() }
    }

    private var waveformControl: some View {
        GeometryReader { geometry in
            Group {
                // Draw per-bin peaks from the actual recording. On a narrow
                // bubble aggregate bins, never invent random amplitudes.
                if waveform.isEmpty {
                    // Remote audio is still lazy-loaded. These neutral dots
                    // are a placeholder, not a fabricated recording waveform.
                    HStack(spacing: 4) {
                        ForEach(0..<12, id: \.self) { _ in
                            Circle().fill(quietTint).frame(width: 2.5, height: 2.5)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
                } else {
                    Canvas { context, size in
                        let count = VoiceWaveformPresentation.barCount(width: size.width, sampleCount: waveform.count)
                        let bins = VoiceComposerGeometry.waveformBins(waveform.map { CGFloat($0) }, count: count)
                        let spacing = size.width / CGFloat(max(1, count))
                        let barWidth = min(3, max(1.5, spacing * 0.57))
                        for (index, level) in bins.enumerated() {
                            let height = VoiceWaveformPresentation.barHeight(level: level, available: size.height)
                            let rect = CGRect(x: CGFloat(index) * spacing + (spacing - barWidth) * 0.5,
                                              y: (size.height - height) * 0.5,
                                              width: barWidth, height: height)
                            let played = VoiceWaveformPresentation.isPlayed(index: index, count: count, progress: progress)
                            context.fill(Path(roundedRect: rect, cornerRadius: barWidth * 0.5),
                                         with: .color(played ? activeTint : quietTint))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            // The waveform is the scrubber, not a separate linear slider.
            // Preserve the original lazy load: seek alone never fetches audio.
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { value in
                    guard abs(value.translation.width) >= abs(value.translation.height),
                          let fraction = VoiceComposerGeometry.seekFraction(x: value.location.x, width: geometry.size.width) else { return }
                    seek(to: fraction)
                })
        }
        .frame(height: 28)
        .accessibilityLabel(Text(verbatim: CatalogLanguage.text("Позиция воспроизведения", "Playback position", "Позиція відтворення")))
        .accessibilityValue(Text(verbatim: duration > 0 ? time(elapsed) + " / " + time(duration) : "–:––"))
        .accessibilityAdjustableAction { direction in
            guard duration > 0 else { return }
            switch direction {
            case .increment: seek(to: (elapsed + 5) / duration)
            case .decrement: seek(to: (elapsed - 5) / duration)
            @unknown default: break
            }
        }
    }

    private static let byteLimit = 20 * 1024 * 1024
    private static func validDuration(_ value: TimeInterval) -> TimeInterval {
        value.isFinite && (0...86_400).contains(value) ? value : 0
    }

    private static func validWaveform(_ samples: [Float]) -> [Float] {
        guard (8...64).contains(samples.count), samples.allSatisfy({ $0.isFinite && (0...1).contains($0) }) else { return [] }
        return samples
    }

    private func time(_ value: TimeInterval) -> String {
        let seconds = Int(Self.validDuration(value).rounded(.down))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func seek(to fraction: Double) {
        guard duration > 0, fraction.isFinite, !loading, isCurrentScope() else { return }
        // Seeking on a not-yet-loaded waveform moves the start position,
        // but never downloads or starts playback without an explicit play tap.
        elapsed = min(max(0, fraction), 0.999) * duration
        player?.currentTime = elapsed
    }

    private func play() {
        guard !loading, !playing, !VoiceMessageRecorder.microphoneInUse, isCurrentScope() else { return }
        NotificationCenter.default.post(name: .openedVoicePlaybackStop, object: identity)
        loading = true
        problem = false
        generation = UUID()
        let opening = generation
        playTask = Task { @MainActor in
            do {
                if player == nil {
                    let bytes: Data
                    if let data { bytes = data }
                    else if let loadData { bytes = try await loadData() }
                    else { throw VoiceAudioError.playbackFailed }
                    try Task.checkCancellation()
                    guard opening == generation, isCurrentScope(), !bytes.isEmpty, bytes.count <= Self.byteLimit else { throw CancellationError() }
                    let decoded = try AVAudioPlayer(data: bytes)
                    guard Self.validDuration(decoded.duration) > 0, decoded.prepareToPlay() else { throw VoiceAudioError.playbackFailed }
                    player = decoded
                    duration = decoded.duration
                    onValidated(bytes, duration)
                    decoded.currentTime = min(elapsed, max(0, duration - 0.005))
                    if waveform.isEmpty { analyze(bytes) }
                }
                guard let player else { throw VoiceAudioError.playbackFailed }
                try Task.checkCancellation()
                guard opening == generation, isCurrentScope(), !VoiceMessageRecorder.microphoneInUse else { throw CancellationError() }
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default, options: [])
                try session.setActive(true)
                ownsAudioSession = true
                guard player.play() else { throw VoiceAudioError.playbackFailed }
                loading = false
                playing = true
                monitor()
            } catch {
                guard !Task.isCancelled, opening == generation else { return }
                loading = false
                playing = false
                problem = isCurrentScope()
                player = nil
                releaseAudioSession()
            }
        }
    }

    private func analyze(_ bytes: Data) {
        waveformTask?.cancel()
        let filename = name
        waveformTask = Task { @MainActor in
            let decoded = await Task.detached(priority: .utility) {
                VoiceWaveform.samples(data: bytes, name: filename)
            }.value
            guard !Task.isCancelled, isCurrentScope(), waveform.isEmpty else { return }
            waveform = Self.validWaveform(decoded)
        }
    }

    private func monitor() {
        timeTask?.cancel()
        timeTask = Task { @MainActor in
            while !Task.isCancelled, let player {
                guard isCurrentScope(), !VoiceMessageRecorder.microphoneInUse else { stop(); return }
                elapsed = player.currentTime
                if !player.isPlaying {
                    playing = false
                    elapsed = 0
                    player.currentTime = 0
                    releaseAudioSession()
                    break
                }
                do { try await Task.sleep(nanoseconds: 75_000_000) } catch { return }
            }
        }
    }

    private func pause() {
        if loading { stop(); return }
        timeTask?.cancel()
        player?.pause()
        elapsed = player?.currentTime ?? elapsed
        playing = false
        releaseAudioSession()
    }

    private func stop() {
        generation = UUID()
        playTask?.cancel()
        timeTask?.cancel()
        player?.stop()
        player = nil
        playing = false
        loading = false
        elapsed = 0
        releaseAudioSession()
    }

    private func releaseAudioSession() {
        guard ownsAudioSession else { return }
        ownsAudioSession = false
        if !VoiceMessageRecorder.microphoneInUse {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }
}

/// Genuine per-bin sample peaks, not a decorative pseudo-waveform. A private
/// temporary file lets AVAudioFile decode compressed M4A/MP3, in small PCM blocks.
private enum VoiceWaveform {
    static func samples(data: Data, name: String) -> [Float] {
        let ext = URL(fileURLWithPath: name).pathExtension.lowercased()
        guard ["m4a", "mp3", "wav", "aac", "caf"].contains(ext), !data.isEmpty, data.count <= 20 * 1024 * 1024 else { return [] }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("opened-voice-waveform-" + UUID().uuidString + "." + ext)
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
            guard file.length > 0, file.processingFormat.sampleRate > 0,
                  Double(file.length) / file.processingFormat.sampleRate <= 3600,
                  let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4096) else { return [] }
            let count = 64
            var peaks = Array(repeating: Float(0), count: count)
            let framesPerBin = max(1, Double(file.length) / Double(count))
            // Use several bounded sample windows across each bin rather than
            // a single beginning-of-bin sample, which flattened quiet gaps
            // and missed many speech transients in long notes.
            for index in 0..<count {
                if Task.isCancelled { return [] }
                let start = AVAudioFramePosition(Double(index) * framesPerBin)
                let end = min(file.length, AVAudioFramePosition(Double(index + 1) * framesPerBin))
                guard start < end else { continue }
                let windowLength = min(4096, end - start)
                let last = end - windowLength
                let offsets = Set([start, start + (last - start) / 2, last]).sorted()
                for frame in offsets {
                    file.framePosition = frame
                    let length = AVAudioFrameCount(min(windowLength, file.length - frame))
                    guard length > 0 else { continue }
                    try file.read(into: buffer, frameCount: length)
                    guard let channels = buffer.floatChannelData else { return [] }
                    for channel in 0..<Int(buffer.format.channelCount) {
                        for sample in 0..<Int(buffer.frameLength) {
                            let amplitude = abs(channels[channel][sample])
                            if amplitude.isFinite { peaks[index] = max(peaks[index], amplitude) }
                        }
                    }
                }
            }
            let maximum = max(0.02, peaks.max() ?? 0)
            return peaks.map { min(1, sqrt(max(0, $0 / maximum))) }
        } catch {
            return []
        }
    }
}


@MainActor
struct ScopedVoiceNoteBubble: View {
    let record: VoiceNoteRecord
    let isUser: Bool
    let isCurrentScope: () -> Bool
    @State private var waveform: [Float] = []

    var body: some View {
        SentVoiceMessageTile(name: record.filename, data: nil, duration: record.duration,
                             waveform: waveform, isUser: isUser, isCurrentScope: isCurrentScope, loadData: {
            guard isCurrentScope(), !Task.isCancelled else { throw CancellationError() }
            let bytes = try await Task.detached(priority: .utility) { [record] in try VoiceNoteStore.audioData(for: record) }.value
            guard isCurrentScope(), !Task.isCancelled else { throw CancellationError() }
            return bytes
        })
        .id(record.id)
        .task(id: record.id) {
            guard isCurrentScope() else { return }
            let samples = await VoiceWaveformCache.shared.samples(for: record)
            guard !Task.isCancelled, isCurrentScope() else { return }
            waveform = samples
        }
    }
}

/// Cache only bounded waveform metadata, not private audio bytes. Visible local
/// notes can display real waves before tapping play; no server read is made.
actor VoiceWaveformCache {
    static let shared = VoiceWaveformCache()
    private var cache: [String: [Float]] = [:]
    private var order: [String] = []

    func samples(for record: VoiceNoteRecord) -> [Float] {
        let key = record.id.uuidString + ":" + record.sha256
        if let samples = cache[key] { return samples }
        guard !Task.isCancelled, let data = try? VoiceNoteStore.audioData(for: record) else { return [] }
        let samples = VoiceWaveform.samples(data: data, name: record.filename)
        guard !samples.isEmpty, !Task.isCancelled else { return [] }
        cache[key] = samples
        order.append(key)
        if order.count > 128 { cache.removeValue(forKey: order.removeFirst()) }
        return samples
    }
}

/// Old native OpenCode histories occasionally preserve an actual audio data
/// URI. Validate the real recording before interpreting the old caption.
@MainActor
struct LegacyInlineVoiceBubble: View {
    let file: MessageFile
    let caption: String
    let scope: String
    let conversationID: String
    let messageID: String
    let isCurrentScope: () -> Bool
    @State private var data: Data?

    var body: some View {
        Group {
            if let data {
                SentVoiceMessageTile(name: file.displayName, data: data, isCurrentScope: isCurrentScope)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                MessageBubble(isUser: true, files: [file.displayName], text: caption)
            }
        }
        .task(id: messageID + ":" + file.displayName) {
            guard isCurrentScope(), file.hasInlineMedia else { return }
            let decoded = await Task.detached(priority: .utility) { [file] () -> (Data, TimeInterval)? in
                guard let decoded = file.decodedInlineMedia(),
                      ["audio/mp4", "audio/x-m4a", "audio/m4a"].contains(decoded.mime),
                      let player = try? AVAudioPlayer(data: decoded.data),
                      player.duration.isFinite, player.duration > 0 else { return nil }
                return (decoded.data, player.duration)
            }.value
            guard !Task.isCancelled, isCurrentScope(), let decoded else { return }
            let filename = file.displayName
            // Exact authoritative native row + confirmed playable inline bytes.
            // Save locally so later server histories need not retain base64.
            let ownerScope = scope, ownerConversation = conversationID, ownerMessage = messageID
            _ = try? await Task.detached(priority: .utility) {
                try VoiceNoteStore.save(data: decoded.0, filename: filename, duration: decoded.1,
                                        scope: ownerScope, conversationID: ownerConversation, messageID: ownerMessage)
            }.value
            // Do not expose a tappable transient local player until the
            // persisted note has been published; replacing a playing legacy
            // row on save would interrupt first playback.
            guard !Task.isCancelled, isCurrentScope() else { return }
            data = decoded.0
        }
    }
}
