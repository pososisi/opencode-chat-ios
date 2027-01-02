import SwiftUI
import AVKit
import ImageIO
import UIKit

/// A per-transfer writer keeps file creation, chunk decoding/writes and
/// preview decoding out of the main actor while preserving the exact limits.
private actor ProjectAttachmentFileWriter {
    let folder: URL
    let file: URL
    private var handle: FileHandle?
    private var created = false

    init(folder: URL, file: URL) {
        self.folder = folder
        self.file = file
    }

    func open() throws {
        try Task.checkCancellation()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700, .protectionKey: FileProtectionType.complete])
        created = true
        guard FileManager.default.createFile(atPath: file.path, contents: nil,
            attributes: [.posixPermissions: 0o600, .protectionKey: FileProtectionType.complete]) else {
            throw WorkspaceError.unavailable
        }
        handle = try FileHandle(forWritingTo: file)
    }

    func append(_ data: Data, count: Int) throws {
        try Task.checkCancellation()
        guard let handle, data.count == count else { throw WorkspaceError.unavailable }
        try handle.write(contentsOf: data)
    }

    func appendBase64(_ encoded: String, count: Int) throws {
        try Task.checkCancellation()
        guard encoded.utf8.count <= ((count + 2) / 3) * 4,
              let decoded = Data(base64Encoded: encoded) else { throw WorkspaceError.unavailable }
        try append(decoded, count: count)
    }

    func finish() throws -> Data {
        try Task.checkCancellation()
        guard let handle else { throw WorkspaceError.unavailable }
        try handle.synchronize()
        try handle.close()
        self.handle = nil
        let preview = try FileHandle(forReadingFrom: file)
        defer { try? preview.close() }
        return (try? preview.read(upToCount: 32)) ?? Data()
    }

    func thumbnail() -> UIImage? {
        guard !Task.isCancelled, let source = CGImageSourceCreateWithURL(file as CFURL,
            [kCGImageSourceShouldCache: false] as CFDictionary),
            let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1600,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary) else { return nil }
        return UIImage(cgImage: thumbnail)
    }

    func discard() {
        try? handle?.close()
        handle = nil
        if created { try? FileManager.default.removeItem(at: folder); created = false }
    }
}

/// Download is only initiated by the owner. A message marker is display-only.
struct ProjectAttachmentCard: View {
    let request: ProjectAttachmentRequest
    let directory: String
    let api: CodexGateway?
    let scope: String
    let isCurrent: () -> Bool
    @EnvironmentObject private var store: AppStore
    @State private var loading: Task<Void, Never>?
    @State private var attempt = UUID()
    @State private var localURL: URL?
    @State private var progress = 0.0
    @State private var error: String?
    @State private var player: AVPlayer?
    @State private var image: UIImage?
    @State private var playing = false

    private var ext: String { (request.path as NSString).pathExtension.lowercased() }
    private var audio: Bool { ["wav", "mp3", "m4a", "aac", "flac", "aiff", "caf"].contains(ext) }
    private var video: Bool { ["mp4", "mov", "m4v"].contains(ext) }
    private var picture: Bool { ["jpg", "jpeg", "png", "gif", "heic", "webp"].contains(ext) }
    private var fileName: String { (request.path as NSString).lastPathComponent }

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IntegrationBrandBadge(name: ext.uppercased(), symbol: audio ? "waveform" : video ? "play.rectangle.fill" : picture ? "photo" : "doc.fill", size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: request.title).font(.headline).lineLimit(2)
                    Text(verbatim: fileName).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            if isCurrent(), let image {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if isCurrent(), video, let player {
                VideoPlayer(player: player).aspectRatio(16.0 / 9.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if isCurrent(), let localURL {
                HStack {
                    if audio && player != nil {
                        Button {
                            guard isCurrent() else { reset(); return }
                            if playing { player?.pause() } else {
                                if let player, player.currentItem?.duration.seconds.isFinite == true,
                                   player.currentTime().seconds >= (player.currentItem?.duration.seconds ?? 0) { player.seek(to: .zero) }
                                player?.play()
                            }
                            playing.toggle()
                        } label: {
                            Label(playing ? t("Пауза", "Pause", "Пауза") : t("Слушать", "Play", "Слухати"), systemImage: playing ? "pause.fill" : "play.fill")
                        }.buttonStyle(.plain)
                    }
                    ShareLink(item: localURL) {
                        Label(t("Поделиться", "Share", "Поділитися"), systemImage: "square.and.arrow.up")
                    }.buttonStyle(.plain)
                }.font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.accent)
            } else if loading != nil {
                ProgressView(value: progress)
                Button(t("Отмена", "Cancel", "Скасувати")) { reset() }
                    .font(.caption).foregroundStyle(AppTheme.accent)
            } else {
                Button(action: download) {
                    Label(t("Загрузить файл", "Download file", "Завантажити файл"), systemImage: "arrow.down.circle")
                        .font(.subheadline.weight(.semibold))
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
                    .disabled(!isCurrent() || !(api?.isNetworkActive ?? store.isNetworkActive))
                Text(t("Файл проекта · до 128 МБ", "Project file · up to 128 MB", "Файл проєкту · до 128 МБ"))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .chatIntegrationSurface()
        .onChange(of: scope) { _ in reset() }
        .onChange(of: request) { _ in reset() }
        .onChange(of: isCurrent()) { current in if !current { reset() } }
        .onDisappear { reset() }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { note in
            if let current = player?.currentItem, note.object as? AVPlayerItem === current { playing = false; player?.seek(to: .zero) }
        }
    }

    @MainActor private func reset() {
        attempt = UUID()
        loading?.cancel()
        loading = nil
        player?.pause()
        player = nil
        playing = false
        image = nil
        if let localURL { try? FileManager.default.removeItem(at: localURL.deletingLastPathComponent()) }
        localURL = nil
        progress = 0
        error = nil
    }

    @MainActor private func download() {
        guard loading == nil, localURL == nil, !directory.isEmpty, isCurrent() else { return }
        let auth = api?.nativeAuthScope ?? store.menuReceiptScope
        let profile = EngineRegistry.shared.activeProfile?.id
        guard !auth.isEmpty, profile != nil else { return }
        let ticket = UUID()
        attempt = ticket
        error = nil
        progress = 0
        func check() throws {
            try Task.checkCancellation()
            guard attempt == ticket, isCurrent(),
                  EngineRegistry.shared.activeProfile?.id == profile,
                  (api?.nativeAuthScope ?? store.menuReceiptScope) == auth,
                  (api?.isNetworkActive ?? store.isNetworkActive) else { throw CancellationError() }
        }
        loading = Task { @MainActor in
            var published = false
            var writer: ProjectAttachmentFileWriter?
            defer { if attempt == ticket { loading = nil } }
            do {
                try check()
                let info: PortableFileInfo
                if let api {
                    let response = try await api.call("workspace/attachmentInfo", ["project": directory, "path": request.path])
                    guard let size = response["size"] as? Int,
                          let version = response["version"] as? String else { throw WorkspaceError.unavailable }
                    info = .init(size: Int64(size), version: version, mode: 0o600)
                } else { info = try await store.projectAttachmentInfo(directory: directory, path: request.path) }
                try check()
                guard info.size >= 0, info.size <= ProjectAttachmentRequest.maximumBytes,
                      !info.version.isEmpty, info.version.utf8.count <= 256 else { throw WorkspaceError.unavailable }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opened-file-" + ticket.uuidString, isDirectory: true)
                let file = folder.appendingPathComponent(fileName)
                let worker = ProjectAttachmentFileWriter(folder: folder, file: file)
                writer = worker
                try await worker.open()
                var offset: Int64 = 0
                while offset < info.size {
                    try check()
                    let count = Int(min(Int64(ProjectAttachmentRequest.chunkSize), info.size - offset))
                    if let api {
                        let response = try await api.call("workspace/attachmentChunk", ["project": directory, "path": request.path, "version": info.version, "offset": Int(offset), "count": count])
                        guard response["offset"] as? Int == Int(offset) + count,
                              let base64 = response["dataBase64"] as? String else { throw WorkspaceError.unavailable }
                        try check()
                        try await worker.appendBase64(base64, count: count)
                    } else {
                        let data = try await store.projectAttachmentChunk(directory: directory, path: request.path, info: info, offset: offset, count: count)
                        try check()
                        try await worker.append(data, count: count)
                    }
                    try check()
                    offset += Int64(count)
                    progress = Double(offset) / Double(info.size)
                }
                let header = try await worker.finish()
                try check()
                // Only local media assets; forbid network-backed reference movies/playlists.
                let permitted = ProjectAttachmentRequest.permitsMediaPreview(extension: ext, header: header)
                if permitted, audio || video {
                    let asset = AVURLAsset(url: file, options: [AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)])
                    if (try? await asset.load(.isPlayable)) == true,
                       let tracks = try? await asset.loadTracks(withMediaType: audio ? .audio : .video), !tracks.isEmpty {
                        try check()
                        let ready = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                        ready.allowsExternalPlayback = false
                        player = ready
                    }
                } else if permitted, picture, info.size <= 20 * 1024 * 1024 {
                    let thumbnail = await worker.thumbnail()
                    try check()
                    image = thumbnail
                }
                try check()
                localURL = file
                published = true
            } catch is CancellationError {
            } catch {
                if attempt == ticket && isCurrent() {
                    self.error = t("Не удалось загрузить файл. Проверьте доступ и обновление сервера.", "Could not download the file. Check project access and server update.", "Не вдалося завантажити файл. Перевірте доступ та оновлення сервера.")
                }
            }
            if let writer, !published { await writer.discard() }
        }
    }
}
