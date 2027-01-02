import SwiftUI
import AVFoundation
import ImageIO
import UIKit

/// A native tool result is only materialized after the owner taps this card.
/// Embedded data is local; native links use only the authenticated result-origin RPC.
/// No arbitrary resource URI resolution. Project saving is separately owner-triggered.
struct NativePluginAttachmentCard: View {
    let attachment: NativePluginAttachment
    let scope: String
    let isCurrent: () -> Bool
    let api: CodexGateway?
    let projectDirectory: String?

    init(attachment: NativePluginAttachment, scope: String, isCurrent: @escaping () -> Bool, api: CodexGateway? = nil, projectDirectory: String? = nil) {
        self.attachment = attachment
        self.scope = scope
        self.isCurrent = isCurrent
        self.api = api
        self.projectDirectory = projectDirectory
    }

    @State private var loading: Task<Void, Never>?
    @State private var playbackMonitor: Task<Void, Never>?
    @State private var attempt = UUID()
    @State private var localURL: URL?
    @State private var player: AVAudioPlayer?
    @State private var image: UIImage?
    @State private var playing = false
    @State private var error = false
    @State private var resourceError = false
    @State private var saving: Task<Void, Never>?
    @State private var saveTicket = UUID()
    @State private var saveProgress: Double = 0
    @State private var savedPath: String?
    @State private var saveError = false

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IntegrationBrandBadge(name: attachment.fileExtension.uppercased(), symbol: attachment.isAudio ? "waveform" : attachment.isImage ? "photo" : "doc.fill", size: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(t("Файл плагина", "Plugin file", "Файл плагіна")).font(.headline)
                    Text(verbatim: attachment.fileName).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            if isCurrent(), let image {
                Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 280)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }
            if isCurrent(), let localURL {
                HStack {
                    if attachment.isAudio && player != nil {
                        Button {
                            guard isCurrent() else { reset(); return }
                            playbackMonitor?.cancel()
                            if playing { player?.pause(); playing = false }
                            else {
                                playing = player?.play() == true
                                if playing {
                                    playbackMonitor = Task { @MainActor in
                                        while !Task.isCancelled && isCurrent() && player?.isPlaying == true {
                                            try? await Task.sleep(for: .milliseconds(300))
                                        }
                                        if !Task.isCancelled {
                                            player?.pause()
                                            playing = false
                                        }
                                    }
                                }
                            }
                        } label: {
                            Label(playing ? t("Пауза", "Pause", "Пауза") : t("Слушать", "Play", "Слухати"), systemImage: playing ? "pause.fill" : "play.fill")
                        }.buttonStyle(.plain)
                    }
                    ShareLink(item: localURL) {
                        Label(t("Поделиться", "Share", "Поділитися"), systemImage: "square.and.arrow.up")
                    }.buttonStyle(.plain)
                }.font(.subheadline.weight(.semibold)).foregroundStyle(AppTheme.accent)
                if let savedPath {
                    Label(t("Сохранено в проект", "Saved to project", "Збережено в проєкт"), systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(AppTheme.accent)
                    Text(verbatim: savedPath).font(.caption2).foregroundStyle(.secondary)
                        .textSelection(.enabled)
                } else if saving != nil {
                    ProgressView(value: saveProgress)
                    Label(t("Сохранение в проект…", "Saving to project…", "Збереження в проєкт…"), systemImage: "folder")
                        .font(.caption).foregroundStyle(.secondary)
                    Button(t("Отмена", "Cancel", "Скасувати")) { saving?.cancel() }
                        .font(.caption).foregroundStyle(AppTheme.accent)
                } else if projectDirectory != nil, let api {
                    if api.supportsWorkspaceImport {
                        Button(action: saveToProject) {
                            Label(t("Сохранить в проект", "Save to project", "Зберегти в проєкт"), systemImage: "folder.badge.plus")
                                .font(.subheadline.weight(.semibold))
                        }.buttonStyle(.plain).foregroundStyle(AppTheme.accent)
                    } else {
                        Text(t("Обновите сервер для сохранения в проект.", "Update server to save to project.", "Оновіть сервер для збереження в проєкт."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if saveError {
                        Text(t("Сохранение не подтверждено. Проверьте файлы проекта.", "Save not confirmed. Check project files.", "Збереження не підтверджено. Перевірте файли проєкту."))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else if loading != nil {
                ProgressView()
                Button(t("Отмена", "Cancel", "Скасувати")) { reset() }
                    .font(.caption).foregroundStyle(AppTheme.accent)
            } else {
                Button(action: prepare) {
                    Label(t("Открыть файл", "Open file", "Відкрити файл"), systemImage: "doc.badge.arrow.up")
                        .font(.subheadline.weight(.semibold))
                }.buttonStyle(.plain).foregroundStyle(AppTheme.accent).disabled(!isCurrent())
            }
            if resourceError {
                Label(t("Плагин не предоставил файл. Возможно, требуется обновление сервера или повторный экспорт.", "Plugin file unavailable. A server update or new export may be required.", "Плагін не надав файл. Можливо, потрібне оновлення сервера або повторний експорт."), systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            } else if error {
                Label(t("Файл повреждён или формат не поддерживается.", "Invalid or unsupported file.", "Файл пошкоджений або формат не підтримується."), systemImage: "exclamationmark.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .chatIntegrationSurface()
        .onChange(of: scope) { _ in reset() }
        .onChange(of: projectDirectory) { _ in reset() }
        .onChange(of: attachment) { _ in reset() }
        .onChange(of: isCurrent()) { current in if !current { reset() } }
        .onDisappear { reset() }

    }

    @MainActor private func reset() {
        attempt = UUID()
        saveTicket = UUID()
        saving?.cancel()
        saving = nil
        savedPath = nil
        saveError = false
        saveProgress = 0
        loading?.cancel()
        loading = nil
        playbackMonitor?.cancel()
        playbackMonitor = nil
        player?.pause()
        player = nil
        playing = false
        image = nil
        if let localURL { try? FileManager.default.removeItem(at: localURL.deletingLastPathComponent()) }
        localURL = nil
        error = false
        resourceError = false
    }

    @MainActor private func saveToProject() {
        guard saving == nil, savedPath == nil, isCurrent(),
              let api, api.supportsWorkspaceImport, api.isNetworkActive,
              let file = localURL, let directory = projectDirectory,
              let path = attachment.projectSavePath(directory: directory) else { return }
        let expectedScope = api.nativeAuthScope
        let profile = EngineRegistry.shared.activeProfile?.id
        guard !expectedScope.isEmpty, profile != nil else { return }
        let ticket = UUID()
        saveTicket = ticket
        saveError = false
        saveProgress = 0
        let reader = WorkspaceImportReader(file)
        func validScope() -> Bool {
            saveTicket == ticket && isCurrent() && api.isNetworkActive &&
            api.nativeAuthScope == expectedScope && EngineRegistry.shared.activeProfile?.id == profile &&
            projectDirectory == directory && localURL == file
        }
        saving = Task { @MainActor in
            defer { if saveTicket == ticket { saving = nil } }
            do {
                let size = try await reader.prepare()
                try Task.checkCancellation()
                guard validScope(), size > 0, size <= Int64(NativePluginAttachment.maximumBytes) else { throw CancellationError() }
                try await api.importWorkspaceFile(path: path, fullAccess: false, expectedScope: expectedScope, reader: reader, size: size) { bytes in
                    if validScope() && !Task.isCancelled {
                        saveProgress = min(1, Double(bytes) / Double(size))
                    } else if saveTicket == ticket {
                        saving?.cancel()
                    }
                }
                await reader.close()
                guard validScope(), !Task.isCancelled else { return }
                savedPath = path
            } catch {
                await reader.close()
                if validScope() { saveError = true }
            }
        }
    }

    @MainActor private func prepare() {
        guard loading == nil, localURL == nil, isCurrent() else { return }
        error = false
        resourceError = false
        let ticket = UUID()
        attempt = ticket
        let payload = attachment
        let auth = api?.nativeAuthScope
        let profile = EngineRegistry.shared.activeProfile?.id
        func current() -> Bool {
            guard !Task.isCancelled, attempt == ticket, isCurrent() else { return false }
            guard payload.reference != nil else { return true }
            return api?.isNetworkActive == true && api?.nativeAuthScope == auth &&
                   EngineRegistry.shared.activeProfile?.id == profile && profile != nil && auth?.isEmpty == false
        }
        loading = Task { @MainActor in
            var temporary: URL?
            defer {
                if let temporary { try? FileManager.default.removeItem(at: temporary) }
                if attempt == ticket { loading = nil }
            }
            // Exact native result origin only; URI is never stored or passed by the client.
            let decoder: Task<Data?, Never>
            if let reference = payload.reference {
                guard let api, current() else { resourceError = true; return }
                do {
                    let result = try await api.call("integration/nativeAttachmentRead", [
                        "threadId": reference.threadID,
                        "turnId": reference.turnID,
                        "itemId": reference.itemID,
                        "contentIndex": reference.contentIndex
                    ], allowWakeRetry: false)
                    guard current() else { return }
                    guard let mime = result["mimeType"] as? String, let base64 = result["dataBase64"] as? String else {
                        resourceError = true; return
                    }
                    decoder = Task.detached(priority: .userInitiated) { payload.validatedNativeResponse(mime: mime, base64: base64) }
                } catch {
                    if current() { resourceError = true }
                    return
                }
            } else {
                decoder = Task.detached(priority: .userInitiated) { payload.validatedBytes() }
            }
            let data = await withTaskCancellationHandler(operation: { await decoder.value }, onCancel: { decoder.cancel() })
            guard current() else { return }
            guard let data else { error = true; return }
            do {
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("opened-native-" + ticket.uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700, .protectionKey: FileProtectionType.complete])
                temporary = folder
                let file = folder.appendingPathComponent(payload.fileName)
                guard FileManager.default.createFile(atPath: file.path, contents: data,
                    attributes: [.posixPermissions: 0o600, .protectionKey: FileProtectionType.complete]) else { error = true; return }
                guard current() else { return }
                if payload.isAudio { player = try? AVAudioPlayer(data: data) }
                if payload.isImage, let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                   let preview = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1000
                   ] as CFDictionary) { image = UIImage(cgImage: preview) }
                localURL = file
                temporary = nil
            } catch {
                if attempt == ticket && isCurrent() { self.error = true }
            }
        }
    }
}
