import SwiftUI
import AVKit
import CryptoKit
import Foundation

/// The user must explicitly download a project video, then use native player controls.
struct ProjectVideoCard: View {
    let request: ProjectVideoRequest
    let directory: String
    let api: CodexGateway?
    @EnvironmentObject private var store: AppStore
    @State private var player: AVPlayer?
    @State private var localFolder: URL?
    @State private var loading: Task<Void, Never>?
    @State private var error: String?
    @State private var expanded = false

    private func t(_ ru: String, _ en: String, _ uk: String) -> String {
        CatalogLanguage.text(ru, en, uk)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IntegrationBrandBadge(name: "MP4", symbol: "play.rectangle.fill", size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: request.title).font(.headline).lineLimit(2)
                    Text(verbatim: request.reference == nil ? "MP4 · " + (request.path as NSString).lastPathComponent : "MP4 · Open UI / Grok")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }

            if let player {
                VideoPlayer(player: player)
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16.0 / 10.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Button {
                    player.pause()
                    expanded = true
                } label: {
                    Label(t("На весь экран", "Full screen", "На весь екран"), systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
            } else if loading != nil {
                HStack {
                    ProgressView()
                    Text(verbatim: t("Загрузка видео…", "Loading video…", "Завантаження відео…"))
                        .font(.caption)
                    Spacer()
                    Button(t("Отмена", "Cancel", "Скасувати")) { loading?.cancel() }
                        .font(.caption)
                }.frame(minHeight: 85)
            } else {
                Button(action: download) {
                    VStack(spacing: 9) {
                        Image(systemName: "play.circle").font(.system(size: 38, weight: .light))
                        Text(verbatim: t("Загрузить видео", "Load video", "Завантажити відео"))
                            .font(.subheadline.weight(.semibold))
                        Text(verbatim: request.reference == nil ? t("Файл проекта · до 16 МБ", "Project file · up to 16 MB", "Файл проєкту · до 16 МБ") : t("Проверенное видео без звука", "Verified silent reference", "Перевірене відео без звуку"))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 112)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.primary.opacity(0.045)))
                }
                .buttonStyle(.plain)
                .foregroundStyle(AppTheme.accent)
            }
            if let reference = request.silentReference {
                Link(destination: reference.source) {
                    Label(t("Оригинал · Open UI", "Source · Open UI", "Оригінал · Open UI"), systemImage: "arrow.up.right.square")
                        .font(.caption)
                }
                .foregroundStyle(AppTheme.accent)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .chatIntegrationSurface()
        .fullScreenCover(isPresented: $expanded, onDismiss: { player?.pause() }) {
            ZStack(alignment: .topTrailing) {
                Color.black.ignoresSafeArea()
                if let player { VideoPlayer(player: player).frame(maxWidth: .infinity, maxHeight: .infinity) }
                Button {
                    player?.pause()
                    expanded = false
                } label: {
                    Image(systemName: "xmark.circle.fill").font(.title).accentActionForeground(onDarkSurface: true).padding(16)
                }.accessibilityLabel(t("Закрыть", "Close", "Закрити"))
            }.onDisappear { player?.pause() }
        }
        .onDisappear {
            guard !expanded else { return }
            loading?.cancel()
            player?.pause()
            player = nil
            if let folder = localFolder { try? FileManager.default.removeItem(at: folder) }
            localFolder = nil
        }
    }

    private func downloadSilentReference(_ reference: ProjectVideoRequest.SilentReference) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var urlRequest = URLRequest(url: reference.download)
        urlRequest.timeoutInterval = 40
        urlRequest.setValue("video/mp4, application/octet-stream", forHTTPHeaderField: "Accept")
        let (bytes, response) = try await session.bytes(for: urlRequest, delegate: ProjectVideoNoRedirect())
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              response.url == reference.download,
              response.expectedContentLength == Int64(reference.size),
              ["video/mp4", "application/octet-stream"].contains(response.mimeType?.lowercased() ?? "") else {
            throw WorkspaceError.unavailable
        }
        var data = Data()
        data.reserveCapacity(reference.size)
        for try await byte in bytes {
            guard data.count < reference.size else { throw WorkspaceError.unavailable }
            data.append(byte)
        }
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard data.count == reference.size, digest == reference.sha256 else { throw WorkspaceError.unavailable }
        return data
    }

    @MainActor private func download() {
        guard loading == nil, player == nil else { return }
        error = nil
        loading = Task { @MainActor in
            defer { loading = nil }
            var temporaryFolder: URL?
            do {
                let data: Data
                if let reference = request.silentReference {
                    data = try await downloadSilentReference(reference)
                } else if let api {
                    let result = try await api.call("workspace/video", ["project": directory, "path": request.path])
                    guard let count = result["size"] as? Int, count > 0, count <= ProjectVideoRequest.maximumBytes,
                          result["mime"] as? String == "video/mp4",
                          let base64 = result["dataBase64"] as? String,
                          base64.utf8.count <= (ProjectVideoRequest.maximumBytes + 2) / 3 * 4,
                          let video = Data(base64Encoded: base64), video.count == count else {
                        throw WorkspaceError.unavailable
                    }
                    data = video
                } else {
                    data = try await store.readProjectVideo(directory: directory, path: request.path)
                }
                try Task.checkCancellation()
                guard ProjectVideoRequest.validMP4(data) else { throw WorkspaceError.unavailable }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opened-video-" + UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                temporaryFolder = folder
                let url = folder.appendingPathComponent("video.mp4")
                try data.write(to: url, options: .atomic)
                let asset = AVURLAsset(url: url, options: [AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)])
                guard try await asset.load(.isPlayable),
                      !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
                    throw WorkspaceError.unavailable
                }
                if request.reference != nil {
                    guard (try await asset.loadTracks(withMediaType: .audio)).isEmpty else { throw WorkspaceError.unavailable }
                }
                try Task.checkCancellation()
                let readyPlayer = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                readyPlayer.allowsExternalPlayback = false
                if request.reference != nil { readyPlayer.isMuted = true }
                // Never call play here. Native controls are the owner's action.
                localFolder = folder
                temporaryFolder = nil
                player = readyPlayer
            } catch is CancellationError {
            } catch {
                self.error = t("Не удалось открыть MP4. Проверьте файл, размер и доступ к проекту.",
                               "Could not open MP4. Check the file, size and project access.",
                               "Не вдалося відкрити MP4. Перевірте файл, розмір і доступ до проєкту.")
            }
            if let temporaryFolder { try? FileManager.default.removeItem(at: temporaryFolder) }
        }
    }
}
