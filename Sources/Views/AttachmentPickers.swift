import AVFoundation
import CoreTransferable
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct DocumentPicker: UIViewControllerRepresentable {
    var allowsMultipleSelection = true
    var contentTypes: [UTType] = [.item]
    var asCopy = true
    var onPick: ([URL]) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onPick: onPick)
    }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: contentTypes, asCopy: asCopy)
        controller.allowsMultipleSelection = allowsMultipleSelection
        controller.delegate = context.coordinator
        controller.shouldShowFileExtensions = true
        return controller
    }

    func updateUIViewController(_ uiViewController: UIDocumentPickerViewController, context: Context) {
        context.coordinator.onPick = onPick
    }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        var onPick: ([URL]) -> Void
        private var didDeliver = false

        init(onPick: @escaping ([URL]) -> Void) {
            self.onPick = onPick
        }

        private func deliver(_ urls: [URL]) {
            guard !didDeliver else { return }
            didDeliver = true
            onPick(urls)
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            deliver(urls)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            deliver([])
        }
    }
}

/// One document reader for all chat engines.
enum ComposerDocumentReader {
    static func readAttachment(at url: URL) throws -> PromptAttachment {
        if TelegramSessionAttachment.sensitiveName(url.lastPathComponent) { throw TelegramSessionWarning.sessionFile }
        let access = url.startAccessingSecurityScopedResource()
        defer {
            if access {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
        if values?.isDirectory == true {
            throw AttachmentError("Папки пока нельзя прикреплять.")
        }
        if let size = values?.fileSize, size > 20 * 1024 * 1024 {
            throw AttachmentError("Файл больше 20 МБ.")
        }

        let data = try readCoordinatedData(at: url)
        guard data.count <= 20 * 1024 * 1024 else {
            throw AttachmentError("Файл больше 20 МБ.")
        }

        guard !TelegramSessionAttachment.looksLikeSession(name: url.lastPathComponent, data: data) else { throw TelegramSessionWarning.sessionFile }
        let type = UTType(filenameExtension: url.pathExtension)
        let mime = type?.preferredMIMEType ?? "application/octet-stream"
        return PromptAttachment(name: url.lastPathComponent, mimeType: mime, data: data)
    }

    private static func readCoordinatedData(at url: URL) throws -> Data {
        var coordinatorError: NSError?
        var result: Result<Data, Error>?

        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { readURL in
            do {
                result = .success(try boundedData(at: readURL))
            } catch {
                result = .failure(error)
            }
        }

        if let coordinatorError {
            throw coordinatorError
        }
        guard let result else {
            throw AttachmentError("Не удалось прочитать файл. Попробуйте выбрать его из «На iPhone» или iCloud Drive.")
        }

        do {
            return try result.get()
        } catch {
            return try boundedData(at: url)
        }
    }

    private static func boundedData(at url: URL) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size <= 20 * 1024 * 1024 else {
            throw AttachmentError("Выберите обычный файл до 20 МБ.")
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        data.reserveCapacity(size)
        while data.count < size {
            guard let part = try handle.read(upToCount: min(256 * 1024, size - data.count)), !part.isEmpty else {
                throw AttachmentError("Не удалось полностью прочитать файл.")
            }
            data.append(part)
        }
        guard (try handle.read(upToCount: 1) ?? Data()).isEmpty else {
            throw AttachmentError("Файл изменился при чтении.")
        }
        return data
    }

}

struct CameraPicker: UIViewControllerRepresentable {
    var onCancel: (() -> Void)? = nil
    var onImage: (UIImage) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onImage: onImage, onCancel: onCancel)
    }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let controller = UIImagePickerController()
        controller.sourceType = .camera
        controller.delegate = context.coordinator
        controller.allowsEditing = false
        return controller
    }

    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        private let onImage: (UIImage) -> Void
        private let onCancel: (() -> Void)?

        init(onImage: @escaping (UIImage) -> Void, onCancel: (() -> Void)?) {
            self.onImage = onImage
            self.onCancel = onCancel
        }

        func imagePickerController(
            _ picker: UIImagePickerController,
            didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
        ) {
            if let image = info[.originalImage] as? UIImage {
                onImage(image)
            }
            picker.dismiss(animated: true)
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) {
            onCancel?()
            picker.dismiss(animated: true)
        }
    }
}

/// Apple's native inline photo picker, bounded to a bottom panel over the actual
/// chat destination. A system sheet can expand to full screen on iOS and obscure
/// the transcript; this panel deliberately never replaces the chat.
struct ComposerPhotoPickerModifier: ViewModifier {
    @Binding var isPresented: Bool
    let maxSelectionCount: Int
    var allowsVideos = false
    var allowsImages = true
    var onPick: ([PhotosPickerItem]) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var legacyItems: [PhotosPickerItem] = []
    @State private var pendingItems: [PhotosPickerItem] = []
    @State private var showingGallery = false
    @State private var overlayEngaged = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 17.0, *) {
            content
                .accessibilityHidden(overlayEngaged)
                .overlay {
                    GeometryReader { geometry in
                        ZStack(alignment: .bottom) {
                            if overlayEngaged {
                                // Hit shield only: absolutely transparent,
                                // no material, dimming or backdrop vignette.
                                Color.clear
                                    .contentShape(Rectangle())
                                    .onTapGesture { close([]) }
                                    .accessibilityHidden(true)
                            }
                            if showingGallery {
                                ComposerMiniGallery(
                                    maxSelectionCount: maxSelectionCount,
                                    allowsVideos: allowsVideos,
                                    allowsImages: allowsImages,
                                    availableHeight: max(1, geometry.size.height - 12),
                                    onCancel: { close([]) },
                                    onPick: { close($0) }
                                )
                                .frame(maxWidth: min(560, max(1, geometry.size.width - 16)))
                                .padding(.bottom, 8)
                                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                                .zIndex(1)
                            }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                    }
                    .allowsHitTesting(overlayEngaged)
                }
                .task(id: isPresented) {
                    if isPresented {
                        pendingItems = []
                        overlayEngaged = true
                        // Let the attachment menu's native dismissal and
                        // keyboard animation finish before the gallery rises.
                        do { try await Task.sleep(nanoseconds: reduceMotion ? 0 : 180_000_000) }
                        catch { return }
                        guard isPresented, !Task.isCancelled else { return }
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.27)) {
                            showingGallery = true
                        }
                    } else if overlayEngaged {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                            showingGallery = false
                        }
                        do { try await Task.sleep(nanoseconds: reduceMotion ? 0 : 230_000_000) }
                        catch { return }
                        guard !isPresented, !Task.isCancelled else { return }
                        overlayEngaged = false
                        let confirmed = pendingItems
                        pendingItems = []
                        if !confirmed.isEmpty { onPick(confirmed) }
                    }
                }
                .onDisappear {
                    showingGallery = false
                    overlayEngaged = false
                    pendingItems = []
                    isPresented = false
                }
        } else {
            // iOS 16 does not offer inline PhotosPicker.
            content
                .photosPicker(isPresented: $isPresented, selection: $legacyItems,
                              maxSelectionCount: maxSelectionCount, matching: allowsVideos ? (allowsImages ? .any(of: [.images, .videos]) : .videos) : .images)
                .onChange(of: legacyItems) { items in
                    guard !items.isEmpty else { return }
                    legacyItems = []
                    onPick(items)
                }
        }
    }

    private func close(_ items: [PhotosPickerItem]) {
        guard isPresented else { return }
        pendingItems = Array(items.prefix(maxSelectionCount))
        isPresented = false
    }
}

@available(iOS 17.0, *)
private struct ComposerMiniGallery: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let maxSelectionCount: Int
    let allowsVideos: Bool
    let allowsImages: Bool
    let availableHeight: CGFloat
    let onCancel: () -> Void
    let onPick: ([PhotosPickerItem]) -> Void
    @State private var items: [PhotosPickerItem] = []
    @State private var expanded = false
    @State private var delivered = false
    @GestureState private var dragOffset: CGFloat = 0

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var maximumHeight: CGFloat { max(1, availableHeight) }
    private var compactHeight: CGFloat { min(maximumHeight, max(260, availableHeight * 0.55)) }
    private var height: CGFloat {
        min(maximumHeight, max(min(220, compactHeight), (expanded ? maximumHeight : compactHeight) - dragOffset))
    }

    private func setExpanded(_ value: Bool) {
        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.88)) {
            expanded = value
        }
    }

    var body: some View {
        VStack(spacing: 5) {
            Capsule()
                .fill(Color.secondary.opacity(0.45))
                .frame(width: 38, height: 4)
                .frame(maxWidth: .infinity)
                .frame(height: 24)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
                    .updating($dragOffset) { value, state, _ in state = value.translation.height }
                    .onEnded { value in
                        if value.predictedEndTranslation.height < -50 { setExpanded(true) }
                        else if value.predictedEndTranslation.height > 65 {
                            if expanded { setExpanded(false) }
                            else { onCancel() }
                        }
                    })
                .onTapGesture { setExpanded(!expanded) }
                .accessibilityLabel(Text(verbatim: t("Размер галереи", "Gallery size", "Розмір галереї")))
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(Text(verbatim: t("Потяните вверх для расширения, вниз для закрытия", "Drag up to expand, down to dismiss", "Потягніть вгору для розгортання, вниз для закриття")))
                .accessibilityAction(named: Text(verbatim: t("Закрыть", "Close", "Закрити"))) { onCancel() }

            PhotosPicker(selection: $items, maxSelectionCount: maxSelectionCount,
                         selectionBehavior: .continuous,
                         matching: allowsVideos ? (allowsImages ? .any(of: [.images, .videos]) : .videos) : .images,
                         preferredItemEncoding: .automatic) {
                Text(verbatim: t("Выбрать медиа", "Select media", "Вибрати медіа"))
            }
            .photosPickerStyle(.inline)
            .photosPickerDisabledCapabilities(.selectionActions)
            .photosPickerAccessoryVisibility(expanded ? .automatic : .hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()

            Group {
                if items.isEmpty {
                    Text(verbatim: allowsVideos && !allowsImages
                         ? t("Выберите видео", "Select a video", "Виберіть відео")
                         : allowsVideos
                         ? t("Выберите не более \(maxSelectionCount) фото или видео", "Select up to \(maxSelectionCount) photos or videos", "Виберіть не більше \(maxSelectionCount) фото або відео")
                         : t("Выберите не более \(maxSelectionCount) фото", "Select up to \(maxSelectionCount) photos", "Виберіть не більше \(maxSelectionCount) фото"))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 17).padding(.vertical, 13)
                        .background(GlassPillBackground())
                        .transition(.opacity)
                } else {
                    HStack(spacing: 12) {
                        Text(verbatim: t("\(items.count) выбрано", "\(items.count) selected", "\(items.count) вибрано"))
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .padding(.leading, 10)
                        Button {
                            guard !delivered else { return }
                            delivered = true
                            onPick(Array(items.prefix(maxSelectionCount)))
                        } label: {
                            Text(verbatim: t("Добавить", "Add", "Додати"))
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(Color(uiColor: .systemBackground))
                                .padding(.horizontal, 22).padding(.vertical, 12)
                                .background(Capsule().fill(Color.primary))
                        }
                        .buttonStyle(.plain)
                        .disabled(delivered)
                    }
                    .padding(6)
                    .background(GlassPillBackground())
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85), value: items.count)
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background {
            // Solid surface, no sampling of or blur across the chat.
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(AppTheme.chatBackground)
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(AppTheme.cardBackground))
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(AppTheme.glassStroke, lineWidth: 1))
        .contentShape(Rectangle())
        .accessibilityAction(.escape) { onCancel() }
    }
}

struct AttachmentPickerModifier: ViewModifier {
    @Binding var showDocuments: Bool
    @Binding var showCamera: Bool
    @Binding var showPhotos: Bool
    var remainingMediaSlots: Int = 20

    var onPickURLs: ([URL]) -> Void
    var onCameraImage: (UIImage) -> Void
    var onPhotos: ([PhotosPickerItem]) -> Void

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showDocuments) {
                DocumentPicker { urls in
                    showDocuments = false
                    onPickURLs(urls)
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $showCamera) {
                CameraPicker(onCancel: { showCamera = false }) { image in
                    showCamera = false
                    onCameraImage(image)
                }
                .ignoresSafeArea()
            }
            .modifier(ComposerPhotoPickerModifier(isPresented: $showPhotos,
                                                maxSelectionCount: max(1, remainingMediaSlots),
                                                allowsVideos: true,
                                                onPick: onPhotos))
    }
}

struct ComposerPickedMovie: Transferable {
    let data: Data
    let name: String
    let mimeType: String

    var fileExtension: String { URL(fileURLWithPath: name).pathExtension.lowercased() }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .movie) { received in
            try readFile(received.file)
        }
    }

    static func readFile(_ url: URL) throws -> Self {
        let limit = 20 * 1024 * 1024
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard values.isRegularFile == true, let size = values.fileSize,
              size > 0, size <= limit else { throw CocoaError(.fileReadTooLarge) }
        let ext = url.pathExtension.lowercased()
        guard ["mp4", "mov", "m4v"].contains(ext) else {
            throw GatewayError(CatalogLanguage.text("Выберите видео MP4, MOV или M4V.", "Select an MP4, MOV or M4V video.", "Виберіть відео MP4, MOV або M4V."))
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        guard let bytes = try handle.read(upToCount: limit + 1),
              bytes.count == size, bytes.count <= limit else { throw CocoaError(.fileReadTooLarge) }
        let mime = ext == "mov" ? "video/quicktime" : "video/mp4"
        return Self(data: bytes, name: "video-\(UUID().uuidString.prefix(8)).\(ext)", mimeType: mime)
    }

    func agentFrames() async throws -> [Data] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("video").appendingPathExtension(fileExtension)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
        ])
        let length = try await asset.load(.duration).seconds
        guard length.isFinite, length > 0, !(try await asset.loadTracks(withMediaType: .video)).isEmpty else {
            throw GatewayError(CatalogLanguage.text("Не удалось прочитать видеодорожку.", "Could not read the video track.", "Не вдалося прочитати відеодоріжку."))
        }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 720, height: 720)
        var frames: [Data] = []
        for fraction in [0.0, 0.30, 0.60, 0.85] {
            try Task.checkCancellation()
            let at = CMTime(seconds: length * fraction, preferredTimescale: 600)
            guard let result = try? await generator.image(at: at) else { continue }
            let image = UIImage(cgImage: result.image)
            for quality in [0.55, 0.35, 0.18, 0.08] {
                if let jpg = image.jpegData(compressionQuality: quality), jpg.count <= 40000 {
                    frames.append(jpg)
                    break
                }
            }
        }
        guard !frames.isEmpty else {
            throw GatewayError(CatalogLanguage.text("Не удалось создать кадры видео.", "Could not extract video frames.", "Не вдалося створити кадри відео."))
        }
        return frames
    }
}

struct ComposerMediaTile: View {
    let data: Data
    let identity: UUID
    let mimeType: String
    let name: String
    let onRemove: () -> Void
    var size: CGFloat = 88
    var showsRemove = true
    @State private var image: UIImage?
    @State private var duration: String?
    @State private var videoPreview: WorkspacePreviewPayload?
    @State private var previewDirectory: URL?
    private var isVideo: Bool { mimeType.hasPrefix("video/") }
    private var isImage: Bool { mimeType.hasPrefix("image/") }

    private var fileSymbol: String {
        if mimeType.hasPrefix("audio/") { return "waveform" }
        if mimeType.contains("pdf") { return "doc.richtext" }
        if mimeType.contains("zip") || mimeType.contains("archive") { return "doc.zipper" }
        if mimeType.contains("json") || mimeType.hasPrefix("text/") { return "doc.text" }
        return "doc.fill"
    }

    private var documentTile: some View {
        VStack(spacing: 4) {
            Image(systemName: fileSymbol)
                .font(.system(size: 25, weight: .semibold))
                .foregroundStyle(AppTheme.accent)
                .accessibilityHidden(true)
            Text(verbatim: name)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(AppTheme.primaryInk)
                .lineLimit(2)
                .truncationMode(.middle)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
            if !data.isEmpty {
                Text(verbatim: AppFormat.bytes(data.count))
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 5)
        .padding(.top, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.controlFill)
        .accessibilityElement(children: .combine)
    }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if isVideo {
                    Button { openVideo() } label: {
                        ZStack(alignment: .bottomLeading) {
                            if let image {
                                Image(uiImage: image).resizable().scaledToFill()
                                    .frame(width: size, height: size).clipped()
                            } else {
                                Rectangle().fill(AppTheme.controlFill)
                                Image(systemName: "film").frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                            HStack(spacing: 4) {
                                Image(systemName: "play.fill")
                                if let duration { Text(verbatim: duration).monospacedDigit() }
                            }
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(.black.opacity(0.65), in: Capsule())
                            .padding(5)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(verbatim: name))
                } else if isImage {
                    if let image {
                        InteractiveImagePreview(image: image, maxHeight: size, squareThumbnailSize: size)
                    } else {
                        ZStack {
                            Rectangle().fill(AppTheme.controlFill)
                            Image(systemName: "photo").foregroundStyle(AppTheme.accent)
                        }
                    }
                } else {
                    documentTile
                }
            }
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(AppTheme.glassStroke, lineWidth: 1))

            if showsRemove {
                Button(action: onRemove) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 25, height: 25)
                        .background(.black.opacity(0.72), in: Circle())
                        .frame(width: 44, height: 44, alignment: .topTrailing)
                        .contentShape(Rectangle())
                }
                .padding(4)
                .buttonStyle(.plain)
                .accessibilityLabel(Text(verbatim: CatalogLanguage.text("Удалить вложение", "Remove attachment", "Видалити вкладення")))
            }
        }
        .frame(width: size, height: size)
        .task(id: identity) {
            image = nil
            duration = nil
            if isVideo {
                await loadVideoThumbnail()
            } else if isImage, !Task.isCancelled {
                image = UIImage(data: data)
            }
        }
        .sheet(item: $videoPreview, onDismiss: cleanupPreview) { payload in
            NativeWorkspacePreview(payload: payload)
        }
        .onDisappear { if videoPreview == nil { cleanupPreview() } }
    }

    private func temporaryVideo() throws -> (directory: URL, file: URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        let ext = UTType(mimeType: mimeType)?.preferredFilenameExtension ?? "mov"
        let url = dir.appendingPathComponent("Video").appendingPathExtension(ext)
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            return (dir, url)
        } catch {
            try? FileManager.default.removeItem(at: dir)
            throw error
        }
    }

    private func loadVideoThumbnail() async {
        guard let temp = try? temporaryVideo() else { return }
        defer { try? FileManager.default.removeItem(at: temp.directory) }
        let asset = AVURLAsset(url: temp.file, options: [
            AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)
        ])
        do {
            let length = try await asset.load(.duration).seconds
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 300, height: 300)
            let frame = try await generator.image(at: .zero).image
            try Task.checkCancellation()
            image = UIImage(cgImage: frame)
            if length.isFinite, length >= 0, length < 86400 {
                let seconds = Int(length.rounded())
                duration = String(format: "%d:%02d", seconds / 60, seconds % 60)
            }
        } catch { }
    }

    private func openVideo() {
        guard videoPreview == nil, let temp = try? temporaryVideo() else { return }
        cleanupPreview()
        previewDirectory = temp.directory
        videoPreview = WorkspacePreviewPayload(url: temp.file, isVideo: true)
    }

    private func cleanupPreview() {
        if let previewDirectory { try? FileManager.default.removeItem(at: previewDirectory) }
        previewDirectory = nil
    }
}


struct OpenCodeSentMediaTile: View {
    let file: MessageFile
    @State private var media: PromptAttachment?

    var body: some View {
        Group {
            if let media {
                ComposerMediaTile(data: media.data, identity: media.id, mimeType: media.mimeType,
                                  name: media.name, onRemove: {}, size: 112, showsRemove: false)
            } else {
                Label(file.displayName, systemImage: file.mime?.hasPrefix("video/") == true ? "film" : "photo")
                    .font(.caption)
                    .lineLimit(1)
                    .frame(width: 112, height: 112)
                    .background(AppTheme.controlFill, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .task {
            guard media == nil, let uri = file.inlineMediaURI,
                  let comma = uri.firstIndex(of: ","), let semi = uri.firstIndex(of: ";"), semi < comma else { return }
            let mime = String(uri[uri.index(uri.startIndex, offsetBy: 5)..<semi])
            let encoded = String(uri[uri.index(after: comma)...])
            guard let data = Data(base64Encoded: encoded), !data.isEmpty, data.count <= 20 * 1024 * 1024,
                  !Task.isCancelled else { return }
            media = PromptAttachment(name: file.displayName, mimeType: mime, data: data)
        }
    }
}
