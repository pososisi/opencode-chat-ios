import Photos
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The fixed grid is available only with the user's PhotoKit authorization.
/// The system privacy picker remains an alternative without library access.
enum ComposerGalleryItem {
    case asset(PHAsset)
    case system(PhotosPickerItem)
}

@MainActor
final class ComposerGalleryLibrary: NSObject, ObservableObject, PHPhotoLibraryChangeObserver {
    @Published private(set) var authorization = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    @Published private(set) var assets: PHFetchResult<PHAsset>?
    private var observing = false
    private var active = false
    let thumbnails = ComposerThumbnailCache()
    private var images = true
    private var videos = true

    var canBrowse: Bool { authorization == .authorized || authorization == .limited }

    func start(images: Bool, videos: Bool) {
        active = true
        self.images = images
        self.videos = videos
        refresh()
    }

    func refresh() {
        guard active else { return }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        // A limited-library selection can change even when the permission
        // enum itself is unchanged (for example after Settings).
        thumbnails.removeAll()
        if authorization != status { authorization = status }
        guard canBrowse else { assets = nil; thumbnails.removeAll(); unobserve(); return }
        if !observing {
            PHPhotoLibrary.shared().register(self)
            observing = true
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        if images && videos {
            options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d", PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        } else {
            options.predicate = NSPredicate(format: "mediaType == %d", (images ? PHAssetMediaType.image : PHAssetMediaType.video).rawValue)
        }
        assets = PHAsset.fetchAssets(with: options)
    }

    func requestAccess() {
        guard authorization == .notDetermined else { return }
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func stop() {
        active = false
        thumbnails.removeAll()
        unobserve()
    }

    private func unobserve() {
        guard observing else { return }
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
        observing = false
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [weak self] in
            guard let self, self.observing, self.active else { return }
            // Unrelated PhotoKit changes should not rebuild an entire lazy
            // grid or cancel/enqueue its thumbnail work. Preserve the native
            // fetch result and replace it only for a relevant change.
            guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == self.authorization,
                  let assets = self.assets else { self.refresh(); return }
            if let changes = changeInstance.changeDetails(for: assets) {
                self.thumbnails.removeAll()
                self.assets = changes.fetchResultAfterChanges
            }
        }
    }
}

/// A complete, square three-column grid in both card detents. Only visible
/// thumbnails are requested, and full-resolution data is read after Add.
struct ComposerLibraryGrid: View {
    let assets: PHFetchResult<PHAsset>
    let selection: [PHAsset]
    let limit: Int
    let thumbnails: ComposerThumbnailCache
    let onToggle: (PHAsset) -> Void
    private let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 2), count: 3)

    var body: some View {
        // Selection order is fixed once for the grid update instead of
        // traversing the selected list once per visible cell.
        let orders = Dictionary(selection.enumerated().map { ($0.element.localIdentifier, $0.offset + 1) }, uniquingKeysWith: { min($0, $1) })
        if assets.count == 0 {
            Text(CatalogLanguage.text("Нет доступных медиа", "No available media", "Немає доступних медіа"))
                .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView(.vertical) {
                LazyVGrid(columns: columns, spacing: 2) {
                    ForEach(0..<assets.count, id: \.self) { index in
                        let asset = assets.object(at: index)
                        let order = orders[asset.localIdentifier]
                        Button { onToggle(asset) } label: {
                            ComposerLibraryThumbnail(asset: asset, order: order, thumbnails: thumbnails)
                                .id(ComposerThumbnailCache.key(for: asset))
                        }
                        .buttonStyle(.plain)
                        .disabled(order == nil && selection.count >= limit)
                        .accessibilityLabel(asset.mediaType == .video ? CatalogLanguage.text("Видео", "Video", "Відео") : CatalogLanguage.text("Фото", "Photo", "Фото"))
                        .accessibilityAddTraits(order == nil ? [] : .isSelected)
                    }
                }
                .padding(.horizontal, 2)
            }
            .scrollIndicators(.hidden)
        }
    }
}

/// Scoped to a visible picker, never persisted or shared across permissions.
final class ComposerThumbnailCache {
    private let cache = NSCache<NSString, UIImage>()
    private(set) var generation = UUID()
    init() {
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.countLimit = 80
    }
    static func key(for asset: PHAsset) -> String {
        asset.localIdentifier + "|" + String(asset.modificationDate?.timeIntervalSinceReferenceDate ?? 0)
    }
    func image(for key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func put(_ image: UIImage, for key: String, generation: UUID) {
        guard self.generation == generation else { return }
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 480 * 480 * 4
        cache.setObject(image, forKey: key as NSString, cost: cost)
    }
    func removeAll() { generation = UUID(); cache.removeAllObjects() }
}

private struct ComposerLibraryThumbnail: View {
    let asset: PHAsset
    let order: Int?
    let thumbnails: ComposerThumbnailCache
    @State private var image: UIImage?
    @State private var request: PHImageRequestID?
    @State private var generation = UUID()

    var body: some View {
        Color.secondary.opacity(0.10)
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    if let image {
                        Image(uiImage: image).resizable().scaledToFill()
                            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    } else {
                        Image(systemName: asset.mediaType == .video ? "film" : "photo")
                            .foregroundStyle(.secondary)
                            .frame(width: geometry.size.width, height: geometry.size.height)
                    }
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if asset.mediaType == .video {
                    let duration = max(0, Int(asset.duration.isFinite ? asset.duration : 0))
                    Text(String(format: "%d:%02d", duration / 60, duration % 60))
                        .font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(.white)
                        .padding(4).background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 5))
                        .padding(4)
                }
            }
            .overlay(alignment: .topTrailing) {
                if let order {
                    Text(String(order))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.black)
                        .frame(width: 22, height: 22)
                        .background(Color.white.opacity(0.94), in: Circle())
                        .overlay(Circle().strokeBorder(Color.black.opacity(0.15), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                        .padding(6)
                }
            }
            .contentShape(Rectangle())
            .onAppear { load() }
            .onDisappear {
                generation = UUID()
                if let request { PHImageManager.default().cancelImageRequest(request) }
                request = nil
            }
    }

    private func load() {
        if let request { PHImageManager.default().cancelImageRequest(request) }
        request = nil
        let current = UUID()
        generation = current
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { image = nil; return }
        let key = ComposerThumbnailCache.key(for: asset)
        let cacheGeneration = thumbnails.generation
        // Limited access can revoke a single asset without changing the
        // authorization enum. Let PhotoKit validate those reads every time;
        // the reusable thumbnail cache is full-library-access only.
        if status == .authorized, let cached = thumbnails.image(for: key) {
            image = cached
            return
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        // Do not fetch original assets or initiate iCloud downloads just to browse.
        options.isNetworkAccessAllowed = false
        request = PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: 480, height: 480),
                                                         contentMode: .aspectFill, options: options) { value, info in
            guard (info?[PHImageCancelledKey] as? Bool) != true, let value else { return }
            let final = (info?[PHImageResultIsDegradedKey] as? Bool) != true
            DispatchQueue.main.async {
                guard generation == current else { return }
                let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
                guard status == .authorized || status == .limited else { image = nil; return }
                if final && status == .authorized {
                    thumbnails.put(value, for: key, generation: cacheGeneration)
                }
                image = value
            }
        }
    }
}

/// PhotoKit streams only the explicitly selected resource. The shared cap is
/// enforced while reading, not after an arbitrarily large original downloads.
enum ComposerLibraryResource {
    private static let limit = 20 * 1024 * 1024

    private final class Read: @unchecked Sendable {
        private let lock = NSLock()
        private var bytes = Data()
        private var request: PHAssetResourceDataRequestID?
        private var continuation: CheckedContinuation<Data, Error>?
        private var done = false
        private var shouldCancel = false
        init(_ continuation: CheckedContinuation<Data, Error>) { self.continuation = continuation }

        func attach(_ id: PHAssetResourceDataRequestID) {
            lock.lock()
            if done {
                let cancel = shouldCancel; lock.unlock()
                if cancel { PHAssetResourceManager.default().cancelDataRequest(id) }
            }
            else { request = id; lock.unlock() }
        }

        func receive(_ data: Data) {
            lock.lock()
            guard !done else { lock.unlock(); return }
            if data.count <= ComposerLibraryResource.limit - bytes.count {
                bytes.append(data); lock.unlock(); return
            }
            let c = continuation, id = request
            done = true; shouldCancel = true; continuation = nil; bytes = Data()
            lock.unlock()
            if let id { PHAssetResourceManager.default().cancelDataRequest(id) }
            c?.resume(throwing: AttachmentError(CatalogLanguage.text("Медиа больше 20 МБ.", "Media exceeds 20 MB.", "Медіа більше 20 МБ.")))
        }

        func finish(_ error: Error?, cancel: Bool = false) {
            lock.lock()
            guard !done else { lock.unlock(); return }
            let c = continuation, value = bytes, id = request
            done = true; shouldCancel = cancel; continuation = nil; bytes = Data()
            lock.unlock()
            if cancel, let id { PHAssetResourceManager.default().cancelDataRequest(id) }
            if let error { c?.resume(throwing: error) }
            else { c?.resume(returning: value) }
        }
    }

    static func attachment(_ asset: PHAsset) async throws -> PromptAttachment {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited,
              PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier], options: nil).count == 1 else {
            throw AttachmentError(CatalogLanguage.text("Нет доступа к выбранному медиа.", "Selected media is no longer accessible.", "Немає доступу до вибраного медіа."))
        }
        let resources = PHAssetResource.assetResources(for: asset)
        let video = asset.mediaType == .video
        let resource = video
            ? resources.first(where: { $0.type == .fullSizeVideo }) ?? resources.first(where: { $0.type == .video })
            : resources.first(where: { $0.type == .fullSizePhoto }) ?? resources.first(where: { $0.type == .photo })
        guard let resource else { throw AttachmentError("Media resource unavailable") }
        let options = PHAssetResourceRequestOptions()
        // A selected cloud asset may explicitly be downloaded for attachment.
        options.isNetworkAccessAllowed = true
        let data = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data, Error>) in
            let read = Read(continuation)
            let id = PHAssetResourceManager.default().requestData(for: resource, options: options,
                                                                  dataReceivedHandler: { read.receive($0) },
                                                                  completionHandler: { read.finish($0) })
            read.attach(id)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 120) {
                read.finish(AttachmentError(CatalogLanguage.text("Не удалось загрузить медиа. Повторите попытку.", "Media download timed out. Try again.", "Не вдалося завантажити медіа. Повторіть спробу.")), cancel: true)
            }
        }
        try Task.checkCancellation()
        if video {
            let movie = try ComposerPickedMovie.fromData(data, fileExtension: URL(fileURLWithPath: resource.originalFilename).pathExtension)
            return PromptAttachment(name: movie.name, mimeType: movie.mimeType, data: movie.data)
        }
        return try ComposerMediaImporter.imageAttachment(data)
    }
}
