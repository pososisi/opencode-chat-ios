import Foundation

/// Transport capabilities and the gallery are different concepts: an engine
/// can receive a project file even when its run API only accepts text.
struct ComposerMediaPolicy {
    enum Route: Equatable { case nativePhoto, videoWithFrames, projectFile, unavailable }
    let nativeImages: Bool
    let videoAttachments: Bool
    let fileAttachments: Bool

    var allowsPhotos: Bool { nativeImages || fileAttachments }
    var allowsVideos: Bool { videoAttachments || fileAttachments }

    func gallerySlots(remaining: Int, nativeSlotOccupied: Bool) -> Int {
        guard allowsPhotos || allowsVideos else { return 0 }
        return fileAttachments ? max(0, remaining) : min(nativeSlotOccupied ? 0 : 1, max(0, remaining))
    }

    func route(mime: String, nativeSlotOccupied: Bool) -> Route {
        guard mime.hasPrefix("image/") || mime.hasPrefix("video/") else {
            return fileAttachments ? .projectFile : .unavailable
        }
        if !nativeSlotOccupied {
            if mime.hasPrefix("image/") && nativeImages { return .nativePhoto }
            if mime.hasPrefix("video/") && videoAttachments { return .videoWithFrames }
        }
        return fileAttachments ? .projectFile : .unavailable
    }
}
