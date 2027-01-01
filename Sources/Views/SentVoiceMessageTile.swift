import AVFoundation
import SwiftUI

extension Notification.Name {
    static let openedVoicePlaybackStop = Notification.Name("openedchat.voice-note.playback.stop")
}

/// Playback of the actual recording bytes. Remote recordings are downloaded
/// only when the owner taps play, and never from an external URL.
@MainActor
struct SentVoiceMessageTile: View {
    let name: String
    let data: Data?
    private let loadData: (() async throws -> Data)?
    @Environment(\.scenePhase) private var scenePhase
    @State private var identity = UUID()
    @State private var player: AVAudioPlayer?
    @State private var playTask: Task<Void, Never>?
    @State private var timeTask: Task<Void, Never>?
    @State private var playing = false
    @State private var loading = false
    @State private var elapsed: TimeInterval = 0
    @State private var duration: TimeInterval = 0
    @State private var problem = false
    @State private var ownsAudioSession = false

    init(name: String, data: Data?, loadData: (() async throws -> Data)? = nil) {
        self.name = name
        self.data = data
        self.loadData = loadData
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 11) {
                Button {
                    if loading { stop() }
                    else if playing { pause() }
                    else { play() }
                } label: {
                    ZStack {
                        Circle().fill(AppTheme.actionGradient)
                        if loading { ProgressView().controlSize(.small).tint(.black) }
                        else {
                            Image(systemName: playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.black.opacity(0.8))
                        }
                    }.frame(width: 42, height: 42)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: loading
                    ? CatalogLanguage.text("Отменить загрузку", "Cancel download", "Скасувати завантаження")
                    : playing ? CatalogLanguage.text("Пауза", "Pause", "Пауза")
                    : CatalogLanguage.text("Воспроизвести голосовое сообщение", "Play voice message", "Відтворити голосове повідомлення")))
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Image(systemName: "waveform")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(AppTheme.accent)
                        Text(CatalogLanguage.text("Голосовое сообщение", "Voice message", "Голосове повідомлення"))
                            .font(.caption.weight(.semibold)).lineLimit(1)
                    }
                    ProgressView(value: duration > 0 ? min(1, elapsed / duration) : 0)
                        .tint(AppTheme.accent)
                    Text(verbatim: duration > 0 ? time(playing || elapsed > 0 ? elapsed : duration) : "–:––")
                        .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if problem {
                Text(CatalogLanguage.text("Не удалось воспроизвести", "Could not play", "Не вдалося відтворити"))
                    .font(.caption2).foregroundStyle(AppTheme.warning)
            }
        }
        .padding(10)
        .frame(width: 230)
        .background(GlassRoundedBackground(cornerRadius: 22))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("voice-note-" + name)
        .task {
            // Read only the local recording metadata when already available;
            // remote data stays lazy until an explicit play tap.
            if let data, duration == 0, !data.isEmpty, data.count <= 20 * 1024 * 1024,
               let local = try? AVAudioPlayer(data: data), local.duration.isFinite {
                duration = max(0, local.duration)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .openedVoicePlaybackStop)) { notification in
            if notification.object as? UUID != identity { stop() }
        }
        .onChange(of: scenePhase) { phase in if phase != .active { stop() } }
        .onDisappear { stop() }
    }

    private func time(_ value: TimeInterval) -> String {
        let seconds = max(0, Int(value.rounded(.down)))
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    private func play() {
        guard !loading, !playing, !VoiceMessageRecorder.microphoneInUse else { return }
        NotificationCenter.default.post(name: .openedVoicePlaybackStop, object: identity)
        loading = true
        problem = false
        playTask = Task { @MainActor in
            do {
                if player == nil {
                    let bytes: Data
                    if let data { bytes = data }
                    else if let loadData { bytes = try await loadData() }
                    else { throw VoiceAudioError.playbackFailed }
                    try Task.checkCancellation()
                    guard !bytes.isEmpty, bytes.count <= 20 * 1024 * 1024 else { throw VoiceAudioError.playbackFailed }
                    let decoded = try AVAudioPlayer(data: bytes)
                    guard decoded.duration.isFinite, decoded.duration > 0, decoded.prepareToPlay() else { throw VoiceAudioError.playbackFailed }
                    player = decoded
                    duration = decoded.duration
                }
                guard let player else { throw VoiceAudioError.playbackFailed }
                try Task.checkCancellation()
                guard !VoiceMessageRecorder.microphoneInUse else { throw VoiceAudioError.playbackFailed }
                let session = AVAudioSession.sharedInstance()
                try session.setCategory(.playback, mode: .default, options: [])
                try session.setActive(true)
                ownsAudioSession = true
                guard player.play() else { throw VoiceAudioError.playbackFailed }
                loading = false
                playing = true
                monitor()
            } catch {
                guard !Task.isCancelled else { return }
                loading = false
                playing = false
                problem = true
                player = nil
                releaseAudioSession()
            }
        }
    }

    private func monitor() {
        timeTask?.cancel()
        timeTask = Task { @MainActor in
            while !Task.isCancelled, let player {
                elapsed = player.currentTime
                if !player.isPlaying {
                    playing = false
                    elapsed = 0
                    player.currentTime = 0
                    releaseAudioSession()
                    break
                }
                do { try await Task.sleep(nanoseconds: 150_000_000) } catch { return }
            }
        }
    }

    private func pause() {
        timeTask?.cancel()
        player?.pause()
        elapsed = player?.currentTime ?? elapsed
        playing = false
        releaseAudioSession()
    }

    private func stop() {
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
