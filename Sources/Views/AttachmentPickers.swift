import AVFoundation
import CoreTransferable
import ImageIO
import Photos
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

/// Read only user-selected items, with the actual decoded image type rather
/// than guessing the extension from the provider's advertised representations.
enum ComposerMediaImporter {
    static func attachment(from item: ComposerGalleryItem) async throws -> PromptAttachment {
        switch item {
        case .asset(let asset): return try await ComposerLibraryResource.attachment(asset)
        case .system(let item): return try await attachment(from: item)
        }
    }

    static func attachment(from item: PhotosPickerItem) async throws -> PromptAttachment {
        if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
            guard let movie = try await item.loadTransferable(type: ComposerPickedMovie.self) else {
                throw AttachmentError(CatalogLanguage.text("Не удалось прочитать видео.", "Could not read video.", "Не вдалося прочитати відео."))
            }
            return PromptAttachment(name: movie.name, mimeType: movie.mimeType, data: movie.data)
        }
        guard let data = try await item.loadTransferable(type: Data.self) else {
            throw AttachmentError(CatalogLanguage.text("Не удалось прочитать фото.", "Could not read photo.", "Не вдалося прочитати фото."))
        }
        return try imageAttachment(data)
    }

    static func imageAttachment(_ data: Data, suggestedName: String? = nil) throws -> PromptAttachment {
        guard !data.isEmpty, data.count <= 20 * 1024 * 1024,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let identifier = CGImageSourceGetType(source),
              let type = UTType(identifier as String), type.conforms(to: .image),
              UIImage(data: data) != nil else {
            throw AttachmentError(CatalogLanguage.text("Не удалось прочитать фото до 20 МБ.", "Could not read a photo up to 20 MB.", "Не вдалося прочитати фото до 20 МБ."))
        }
        let raw = suggestedName ?? ""
        if !raw.isEmpty, TelegramSessionAttachment.sensitiveName(raw) { throw TelegramSessionWarning.sessionFile }
        let stem = (raw as NSString).deletingPathExtension
        let safeStem = !stem.isEmpty && stem.utf8.count < 200 && !stem.contains("/") && !stem.contains("\\") &&
            stem.unicodeScalars.allSatisfy({ !CharacterSet.controlCharacters.contains($0) })
            ? stem : "photo-" + String(UUID().uuidString.prefix(8))
        return PromptAttachment(name: safeStem + "." + (type.preferredFilenameExtension ?? "jpg"),
                                mimeType: type.preferredMIMEType ?? "application/octet-stream", data: data)
    }
}

/// A drop provider's security-scoped access must be initiated *inside* the
/// SwiftUI onDrop closure. Loading after an unstructured Task starts can lose
/// access, especially for Screenshot/Photos system payloads.
enum ComposerDropReader {
    static let types: [UTType] = [.image, .movie, .fileURL, .pdf, .plainText, .data]
    private static let sizeLimit = 20 * 1024 * 1024

    // Providers may complete concurrently. Keep a bounded batch with an
    // explicit lock instead of capturing mutable arrays in callback closures.
    private final class Batch: @unchecked Sendable {
        private let lock = NSLock()
        private var results: [Result<PromptAttachment, Error>?]
        private var remaining: Int
        private var finished = false
        init(count: Int, byteLimit: Int) {
            results = Array(repeating: nil, count: count)
            remaining = max(0, min(20 * 1024 * 1024, byteLimit))
        }
        func store(_ result: Result<PromptAttachment, Error>, at index: Int) {
            lock.lock(); defer { lock.unlock() }
            guard !finished else { return }
            if case .some = results[index] { return }
            if case .success(let file) = result {
                guard file.byteCount <= remaining else {
                    results[index] = .failure(AttachmentError("Лимит вложений 20 МБ.")); return
                }
                remaining -= file.byteCount
            }
            results[index] = result
        }
        func finish() -> [Result<PromptAttachment, Error>]? {
            lock.lock(); defer { lock.unlock() }
            guard !finished else { return nil }
            finished = true
            let values = results.map { $0 ?? .failure(AttachmentError("Не удалось прочитать вложение. Повторите перетаскивание.")) }
            results = []
            return values
        }
    }

    // Request alternate representations inside the same drop grant and retain
    // exactly one successful attachment, even when multiple callbacks arrive.
    private final class ImageRace: @unchecked Sendable {
        private let lock = NSLock()
        private var pending: Int
        private var finished = false
        private let completion: (Result<PromptAttachment, Error>) -> Void
        init(count: Int, completion: @escaping (Result<PromptAttachment, Error>) -> Void) {
            pending = count; self.completion = completion
        }
        var canContinue: Bool { lock.lock(); defer { lock.unlock() }; return !finished }
        func receive(_ result: Result<PromptAttachment, Error>) {
            lock.lock()
            guard !finished else { lock.unlock(); return }
            pending -= 1
            let deliver: Bool
            if case .success = result { deliver = true } else { deliver = pending == 0 }
            if deliver { finished = true }
            lock.unlock()
            if deliver { completion(result) }
        }
    }

    @MainActor @discardableResult
    static func load(_ providers: [NSItemProvider], limit: Int, byteLimit: Int = 20 * 1024 * 1024,
                     completion: @escaping @MainActor ([Result<PromptAttachment, Error>], Int) -> Void) -> Bool {
        guard limit > 0, !providers.isEmpty else { return false }
        let selected = Array(providers.prefix(limit))
        let group = DispatchGroup()
        let batch = Batch(count: selected.count, byteLimit: byteLimit)
        let excess = providers.count - selected.count
        // Every load is started synchronously here, before onDrop returns.
        for (index, provider) in selected.enumerated() {
            group.enter()
            start(provider) { result in
                batch.store(result, at: index)
                group.leave()
            }
        }
        group.notify(queue: .main) {
            guard let values = batch.finish() else { return }
            Task { @MainActor in completion(values, excess) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) {
            guard let values = batch.finish() else { return }
            Task { @MainActor in completion(values, excess) }
        }
        return true
    }

    private static func document(from item: NSSecureCoding?) throws -> PromptAttachment {
        let url: URL?
        if let value = item as? URL { url = value }
        else if let data = item as? Data { url = URL(dataRepresentation: data, relativeTo: nil) }
        else { url = nil }
        guard let url, url.isFileURL else { throw AttachmentError("Выберите локальный файл.") }
        return try ComposerDocumentReader.readAttachment(at: url)
    }

    private static func start(_ provider: NSItemProvider, completion: @escaping (Result<PromptAttachment, Error>) -> Void) {
        let name = provider.suggestedName
        if let name, TelegramSessionAttachment.sensitiveName(name) {
            completion(.failure(TelegramSessionWarning.sessionFile)); return
        }
        let registered = provider.registeredTypeIdentifiers.compactMap { UTType($0) }
        let imageType = registered.first(where: { $0 == .png }) ?? registered.first(where: { $0 == .jpeg }) ??
            registered.first(where: { $0.conforms(to: .image) && $0 != .image })
        let movieType = registered.first(where: { $0.conforms(to: .movie) && $0 != .movie })
        if let type = movieType ?? (provider.hasItemConformingToTypeIdentifier(UTType.movie.identifier) ? .movie : nil) {
            provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, error in
                do {
                    if let error { throw error }
                    guard let url else { throw AttachmentError("Не удалось прочитать видео.") }
                    // NSItemProvider deletes this copy as soon as the callback returns.
                    let movie = try ComposerPickedMovie.readFile(url)
                    completion(.success(PromptAttachment(name: movie.name, mimeType: movie.mimeType, data: movie.data)))
                } catch { completion(.failure(error)) }
            }
            return
        }
        // A screenshot may advertise a PNG, a UIKit image and a temporary
        // file URL. Start the viable representations together; a failure in
        // one must not leave the screenshot unselected or import it twice.
        let rawImageType = imageType ?? (provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) ? .image : nil)
        let objectImage = provider.canLoadObject(ofClass: UIImage.self)
        if rawImageType != nil || objectImage {
            let fileImage = provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            let race = ImageRace(count: (rawImageType != nil ? 1 : 0) + (objectImage ? 1 : 0) + (fileImage ? 1 : 0), completion: completion)
            if let type = rawImageType {
                provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
                    guard race.canContinue else { return }
                    do {
                        if let error { throw error }
                        guard let data else { throw AttachmentError("Не удалось прочитать изображение.") }
                        race.receive(.success(try ComposerMediaImporter.imageAttachment(data, suggestedName: name)))
                    } catch { race.receive(.failure(error)) }
                }
            }
            if objectImage {
                provider.loadObject(ofClass: UIImage.self) { item, error in
                    guard race.canContinue else { return }
                    do {
                        if let error { throw error }
                        guard let image = item as? UIImage, let data = image.pngData() ?? image.jpegData(compressionQuality: 0.9) else {
                            throw AttachmentError("Не удалось прочитать скриншот.")
                        }
                        race.receive(.success(try ComposerMediaImporter.imageAttachment(data, suggestedName: name)))
                    } catch { race.receive(.failure(error)) }
                }
            }
            if fileImage {
                provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                    guard race.canContinue else { return }
                    do {
                        if let error { throw error }
                        let file = try document(from: item)
                        race.receive(.success(try ComposerMediaImporter.imageAttachment(file.data, suggestedName: name ?? file.name)))
                    } catch { race.receive(.failure(error)) }
                }
            }
            return
        }
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, error in
                do {
                    if let error { throw error }
                    let file = try document(from: item)
                    if let source = CGImageSourceCreateWithData(file.data as CFData, nil),
                       let identifier = CGImageSourceGetType(source),
                       let type = UTType(identifier as String), type.conforms(to: .image) {
                        completion(.success(try ComposerMediaImporter.imageAttachment(file.data, suggestedName: name ?? file.name)))
                    } else {
                        completion(.success(file))
                    }
                } catch { completion(.failure(error)) }
            }
            return
        }
        guard let type = registered.first(where: { $0.conforms(to: .pdf) || $0.conforms(to: .data) || $0.conforms(to: .plainText) }) else {
            completion(.failure(AttachmentError("Неподдерживаемый тип вложения."))); return
        }
        provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, error in
            do {
                if let error { throw error }
                guard let data, data.count <= sizeLimit else { throw AttachmentError("Файл больше 20 МБ.") }
                var filename = name ?? "attachment-" + String(UUID().uuidString.prefix(8))
                if filename.isEmpty || filename.contains("/") || filename.contains("\\") || filename.utf8.count > 200 ||
                    filename.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                    filename = "attachment-" + String(UUID().uuidString.prefix(8))
                }
                if (filename as NSString).pathExtension.isEmpty { filename += "." + (type.preferredFilenameExtension ?? "bin") }
                guard !TelegramSessionAttachment.looksLikeSession(name: filename, data: data) else { throw TelegramSessionWarning.sessionFile }
                completion(.success(PromptAttachment(name: filename, mimeType: type.preferredMIMEType ?? "application/octet-stream", data: data)))
            } catch { completion(.failure(error)) }
        }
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

/// A bounded panel over the chat. Keep the mounted grid and hit shield in
/// place for the entire close animation; never change the grid's identity or
/// its columns when the card expands. The system picker is an explicit
/// alternative for users who prefer not to grant PhotoKit access.
struct ComposerPhotoPickerModifier: ViewModifier {
    @Binding var isPresented: Bool
    let maxSelectionCount: Int
    var allowsVideos = false
    var allowsImages = true
    var onPick: ([ComposerGalleryItem]) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var legacyItems: [PhotosPickerItem] = []
    @State private var nativePresented = false
    @State private var pendingItems: [ComposerGalleryItem] = []
    @State private var pendingSystem = false
    @State private var showingGallery = false
    @State private var panelVisible = false
    @State private var overlayEngaged = false

    func body(content: Content) -> some View {
        content
            .accessibilityHidden(overlayEngaged)
            .overlay {
                GeometryReader { geometry in
                    ZStack(alignment: .bottom) {
                        if overlayEngaged {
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
                                onSystem: { close([], system: true) },
                                onPick: { close($0.map(ComposerGalleryItem.asset)) }
                            )
                            .frame(maxWidth: min(560, max(1, geometry.size.width - 16)))
                            .padding(.bottom, 8)
                            .offset(y: panelVisible || reduceMotion ? 0 : geometry.size.height + 20)
                            .opacity(panelVisible ? 1 : 0)
                            .allowsHitTesting(panelVisible)
                            .accessibilityHidden(!panelVisible)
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
                    pendingItems = []; pendingSystem = false; overlayEngaged = true
                    // Wait until the native attachment menu and keyboard settle.
                    do { try await Task.sleep(nanoseconds: reduceMotion ? 0 : 180_000_000) }
                    catch { return }
                    guard isPresented, !Task.isCancelled else { return }
                    showingGallery = true
                    // Mount at the offscreen position before animating one
                    // stable panel; a removal transition can drop the picker.
                    do { try await Task.sleep(nanoseconds: reduceMotion ? 0 : 20_000_000) }
                    catch { return }
                    guard isPresented, !Task.isCancelled else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) { panelVisible = true }
                } else if overlayEngaged {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) { panelVisible = false }
                    do { try await Task.sleep(nanoseconds: reduceMotion ? 0 : 280_000_000) }
                    catch { return }
                    guard !isPresented, !Task.isCancelled else { return }
                    showingGallery = false
                    overlayEngaged = false
                    let confirmed = pendingItems
                    let system = pendingSystem
                    pendingItems = []; pendingSystem = false
                    if system { nativePresented = true }
                    else if !confirmed.isEmpty { onPick(confirmed) }
                }
            }
            .photosPicker(isPresented: $nativePresented, selection: $legacyItems,
                          maxSelectionCount: max(1, maxSelectionCount), selectionBehavior: .ordered,
                          matching: allowsVideos ? (allowsImages ? .any(of: [.images, .videos]) : .videos) : .images,
                          preferredItemEncoding: .automatic)
            .onChange(of: legacyItems) { items in
                guard !items.isEmpty else { return }
                legacyItems = []
                onPick(items.prefix(maxSelectionCount).map(ComposerGalleryItem.system))
            }
            .onDisappear {
                showingGallery = false; panelVisible = false; overlayEngaged = false
                pendingItems = []; pendingSystem = false; legacyItems = []
                isPresented = false; nativePresented = false
            }
    }

    private func close(_ items: [ComposerGalleryItem], system: Bool = false) {
        guard isPresented else { return }
        pendingItems = Array(items.prefix(maxSelectionCount))
        pendingSystem = system
        isPresented = false
    }
}

@MainActor
private struct ComposerMiniGallery: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    let maxSelectionCount: Int
    let allowsVideos: Bool
    let allowsImages: Bool
    let availableHeight: CGFloat
    let onCancel: () -> Void
    let onSystem: () -> Void
    let onPick: ([PHAsset]) -> Void
    @StateObject private var library = ComposerGalleryLibrary()
    @State private var items: [PHAsset] = []
    @State private var expanded = false
    @State private var delivered = false

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }
    private var maximumHeight: CGFloat { max(1, availableHeight) }
    private var compactHeight: CGFloat { min(maximumHeight, max(260, availableHeight * 0.55)) }
    private var height: CGFloat { expanded ? maximumHeight : compactHeight }

    private func setExpanded(_ value: Bool) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.26)) { expanded = value }
    }

    private func toggle(_ asset: PHAsset) {
        guard !delivered else { return }
        if let index = items.firstIndex(where: { $0.localIdentifier == asset.localIdentifier }) {
            items.remove(at: index)
        } else if items.count < maxSelectionCount {
            items.append(asset)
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
                // Gesture is on the handle ONLY, never on the scrolling grid.
                .gesture(DragGesture(minimumDistance: 8, coordinateSpace: .global)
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
                .accessibilityAction(named: Text(verbatim: t("Закрыть", "Close", "Закрити"))) { onCancel() }

            if let assets = library.assets, library.canBrowse {
                ComposerLibraryGrid(assets: assets, selection: items, limit: maxSelectionCount, thumbnails: library.thumbnails, onToggle: toggle)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "photo.on.rectangle").font(.title2).foregroundStyle(AppTheme.accent)
                    Text(verbatim: t("Для своей галереи нужен доступ к фото. Можно разрешить только выбранные фото и видео.", "The custom gallery needs Photos access. You can grant access to selected photos and videos only.", "Для власної галереї потрібен доступ до фото. Можна дозволити лише вибрані фото й відео."))
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if library.authorization == .notDetermined {
                        Button { library.requestAccess() } label: {
                            Text(verbatim: t("Разрешить доступ", "Allow access", "Дозволити доступ"))
                        }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(AppTheme.accent)
                    }
                    Button(action: onSystem) {
                        Text(verbatim: t("Выбрать без доступа к медиатеке", "Choose without library access", "Вибрати без доступу до медіатеки"))
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.plain).foregroundStyle(AppTheme.accent)
                }
                .padding(16).frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if library.canBrowse {
                HStack(spacing: 8) {
                    if library.authorization == .limited {
                        Button(action: onSystem) {
                            Image(systemName: "photo.stack").font(.title3)
                                .accentActionForeground()
                                .frame(width: 44, height: 44)
                                .background(GlassPillBackground())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text(verbatim: t("Системная галерея", "System photo picker", "Системна галерея")))
                    }
                    Group {
                        if items.isEmpty {
                            Text(verbatim: allowsVideos && !allowsImages
                                 ? t("Выберите видео", "Select a video", "Виберіть відео")
                                 : allowsVideos
                                 ? t("Выберите не более \(maxSelectionCount) фото или видео", "Select up to \(maxSelectionCount) photos or videos", "Виберіть не більше \(maxSelectionCount) фото або відео")
                                 : t("Выберите не более \(maxSelectionCount) фото", "Select up to \(maxSelectionCount) photos", "Виберіть не більше \(maxSelectionCount) фото"))
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 17).padding(.vertical, 13)
                                .background(GlassPillBackground())
                                .transition(.opacity)
                        } else {
                            HStack(spacing: 12) {
                                Text(verbatim: t("\(items.count) выбрано", "\(items.count) selected", "Вибрано: \(items.count)"))
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                                    .padding(.leading, 10)
                                Button {
                                    guard !delivered, !items.isEmpty else { return }
                                    delivered = true
                                    onPick(Array(items.prefix(maxSelectionCount)))
                                } label: {
                                    Text(verbatim: t("Добавить", "Add", "Додати"))
                                        .font(.subheadline.weight(.bold))
                                        .foregroundStyle(delivered ? Color.secondary : AppTheme.actionInk)
                                        .padding(.horizontal, 22).padding(.vertical, 12)
                                }
                                .buttonStyle(GalleryAddPillButtonStyle(delivered: delivered))
                                .disabled(delivered)
                            }
                            .padding(6)
                            .background(GlassPillBackground())
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        }
                    }
                    .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.85), value: items.count)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                .frame(minHeight: 54)
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
        }
        .padding(.top, 4)
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(AppTheme.chatBackground)
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(AppTheme.cardBackground))
        }
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(AppTheme.glassStroke, lineWidth: 1).allowsHitTesting(false))
        .contentShape(Rectangle())
        .accessibilityAction(.escape) { onCancel() }
        .onAppear { library.start(images: allowsImages, videos: allowsVideos) }
        .onDisappear { library.stop() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { library.refresh() }
        }
        .onChange(of: library.authorization) { _ in
            if !library.canBrowse { items = [] }
        }
    }
}

// The gallery's solid accent and disabled fill stay as the pill's underlay.
// Press feedback covers the full capsule without touching media gestures.
private struct GalleryAddPillButtonStyle: ButtonStyle {
    let delivered: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        let pressed = enabled && configuration.isPressed
        let label = configuration.label.contentShape(Capsule())
        let fill = delivered ? AppTheme.controlFill : AppTheme.accent
        if #available(iOS 26.0, *), enabled, !delivered, !reduceMotion, !reduceTransparency {
            label.glassEffect(.regular.interactive(), in: Capsule())
                .background(Capsule().fill(fill))
        } else {
            label.background(Capsule().fill(fill))
                .opacity(pressed ? 0.88 : 1)
                .scaleEffect(pressed && !reduceMotion ? 0.98 : 1)
                .animation(reduceMotion || !enabled ? nil : .spring(response: 0.24, dampingFraction: 0.82), value: configuration.isPressed)
        }
    }
}

struct AttachmentPickerModifier: ViewModifier {
    @Binding var showDocuments: Bool
    @Binding var showCamera: Bool
    @Binding var showPhotos: Bool
    var remainingMediaSlots: Int = 20

    var onPickURLs: ([URL]) -> Void
    var onCameraImage: (UIImage) -> Void
    var onPhotos: ([ComposerGalleryItem]) -> Void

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
        guard values.isRegularFile == true, let size = values.fileSize, size >= 16 else {
            throw AttachmentError(CatalogLanguage.text("Не удалось прочитать видео.", "Could not read video.", "Не вдалося прочитати відео."))
        }
        guard size <= limit else {
            throw AttachmentError(CatalogLanguage.text("Видео больше 20 МБ.", "Video exceeds 20 MB.", "Відео більше 20 МБ."))
        }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var bytes = Data()
        bytes.reserveCapacity(size)
        while bytes.count < size {
            guard let part = try handle.read(upToCount: min(256 * 1024, size - bytes.count)), !part.isEmpty else {
                throw AttachmentError(CatalogLanguage.text("Не удалось полностью прочитать видео.", "Could not read the complete video.", "Не вдалося повністю прочитати відео."))
            }
            bytes.append(part)
        }
        guard (try handle.read(upToCount: 1) ?? Data()).isEmpty else {
            throw AttachmentError(CatalogLanguage.text("Видео изменилось при чтении.", "Video changed while reading.", "Відео змінилося під час читання."))
        }
        return try fromData(bytes, fileExtension: url.pathExtension)
    }

    static func fromData(_ bytes: Data, fileExtension: String) throws -> Self {
        guard bytes.count >= 16, bytes.count <= 20 * 1024 * 1024 else {
            throw AttachmentError(CatalogLanguage.text("Видео недоступно или больше 20 МБ.", "Video unavailable or exceeds 20 MB.", "Відео недоступне або більше 20 МБ."))
        }
        // PhotosUI may provide a temporary file with no useful extension.
        // Accept only the same MP4/MOV atom family validated by the gateway.
        let atom = String(decoding: bytes[4..<8], as: UTF8.self)
        guard ["ftyp", "moov", "mdat", "wide", "free", "skip"].contains(atom) else {
            throw GatewayError(CatalogLanguage.text("Выберите видео MP4, MOV или M4V.", "Select an MP4, MOV or M4V video.", "Виберіть відео MP4, MOV або M4V."))
        }
        var ext = fileExtension.lowercased()
        if !["mp4", "mov", "m4v"].contains(ext) {
            let brand = String(decoding: bytes[8..<12], as: UTF8.self)
            ext = atom == "ftyp" && brand != "qt  " ? "mp4" : "mov"
        }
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
    @State private var thumbnailImage: UIImage?
    @State private var loadedIdentity: UUID?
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
                                Image(systemName: "play.fill").accentActionForeground(onDarkSurface: true)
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
                        InteractiveImagePreview(image: image, maxHeight: size, squareThumbnailSize: size, thumbnailImage: thumbnailImage)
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
            // Lazy grids can reappear during a scroll. Keep completed media
            // for this immutable attachment, instead of refetching/decoding.
            guard loadedIdentity != identity else { return }
            image = nil
            thumbnailImage = nil
            duration = nil
            if isVideo {
                await loadVideoThumbnail()
            } else if isImage, !Task.isCancelled {
                let images = await ComposerMediaRendition.worker.imagePair(data: data, maxPixels: 480)
                guard !Task.isCancelled else { return }
                image = images?.original
                thumbnailImage = images?.thumbnail
            }
            if !Task.isCancelled, image != nil { loadedIdentity = identity }
        }
        .sheet(item: $videoPreview, onDismiss: cleanupPreview) { payload in
            NativeWorkspacePreview(payload: payload)
        }
        .onDisappear { if videoPreview == nil { cleanupPreview() } }
    }

    private func loadVideoThumbnail() async {
        let temporary = await ComposerMediaRendition.worker.videoThumbnailFile(data: data, mimeType: mimeType)
        guard let temp = temporary else { return }
        defer { try? FileManager.default.removeItem(at: temp.directory) }
        guard !Task.isCancelled else { return }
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
        guard videoPreview == nil,
              let temp = try? ComposerMediaRendition.temporaryVideo(data: data, mimeType: mimeType) else { return }
        cleanupPreview()
        previewDirectory = temp.directory
        videoPreview = WorkspacePreviewPayload(url: temp.file, isVideo: true)
    }

    private func cleanupPreview() {
        if let previewDirectory { try? FileManager.default.removeItem(at: previewDirectory) }
        previewDirectory = nil
    }
}

/// CPU and disk-only media work. The caller can run this on a utility worker
/// while keeping the full-resolution source available for an explicit preview.
actor ComposerMediaRendition {
    static let worker = ComposerMediaRendition()

    func imagePair(data: Data, maxPixels: Int) -> (original: UIImage, thumbnail: UIImage?)? {
        guard !Task.isCancelled, let original = UIImage(data: data) else { return nil }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary
        let source = CGImageSourceCreateWithData(data as CFData, sourceOptions)
        let thumbnail = source.flatMap { CGImageSourceCreateThumbnailAtIndex($0, 0, thumbnailOptions) }
        return (original, thumbnail.map { UIImage(cgImage: $0) })
    }

    func videoThumbnailFile(data: Data, mimeType: String) -> (directory: URL, file: URL)? {
        guard !Task.isCancelled else { return nil }
        return try? Self.temporaryVideo(data: data, mimeType: mimeType)
    }

    static func temporaryVideo(data: Data, mimeType: String) throws -> (directory: URL, file: URL) {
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

}


struct OpenCodeSentMediaTile: View {
    let file: MessageFile
    let isCurrentScope: () -> Bool
    @State private var media: PromptAttachment?

    var body: some View {
        Group {
            if let media {
                if media.mimeType.hasPrefix("audio/") {
                    SentVoiceMessageTile(name: media.name, data: media.data, isCurrentScope: isCurrentScope)
                } else {
                    ComposerMediaTile(data: media.data, identity: media.id, mimeType: media.mimeType,
                                      name: media.name, onRemove: {}, size: 112, showsRemove: false)
                }
            } else {
                Label(file.displayName, systemImage: file.mime?.hasPrefix("audio/") == true ? "waveform" :
                    file.mime?.hasPrefix("video/") == true ? "film" : "photo")
                    .font(.caption)
                    .lineLimit(1)
                    .frame(width: 112, height: 112)
                    .background(AppTheme.controlFill, in: RoundedRectangle(cornerRadius: 14))
            }
        }
        .task {
            guard isCurrentScope(), media == nil else { return }
            let decoded = await Task.detached(priority: .utility) { [file] in file.decodedInlineMedia() }.value
            guard let decoded, !Task.isCancelled, isCurrentScope() else { return }
            media = PromptAttachment(name: file.displayName, mimeType: decoded.mime, data: decoded.data)
        }
    }
}
