import Foundation

@main struct ComposerMediaPolicyTest {
    static func main() {
        let textOnly = ComposerMediaPolicy(nativeImages: false, videoAttachments: true, fileAttachments: true)
        precondition(textOnly.allowsPhotos && textOnly.allowsVideos)
        precondition(textOnly.gallerySlots(remaining: 20, nativeSlotOccupied: false) == 20)
        precondition(textOnly.route(mime: "image/png", nativeSlotOccupied: false) == .projectFile)
        precondition(textOnly.route(mime: "video/mp4", nativeSlotOccupied: false) == .videoWithFrames)
        precondition(textOnly.route(mime: "video/mp4", nativeSlotOccupied: true) == .projectFile)

        let vision = ComposerMediaPolicy(nativeImages: true, videoAttachments: true, fileAttachments: true)
        precondition(vision.route(mime: "image/jpeg", nativeSlotOccupied: false) == .nativePhoto)
        precondition(vision.route(mime: "image/png", nativeSlotOccupied: true) == .projectFile)
        precondition(vision.gallerySlots(remaining: 1, nativeSlotOccupied: true) == 1)
        precondition(vision.gallerySlots(remaining: 0, nativeSlotOccupied: false) == 0)

        let files = ComposerMediaPolicy(nativeImages: false, videoAttachments: false, fileAttachments: true)
        precondition(files.allowsPhotos && files.allowsVideos)
        precondition(files.route(mime: "video/quicktime", nativeSlotOccupied: false) == .projectFile)

        let older = ComposerMediaPolicy(nativeImages: true, videoAttachments: false, fileAttachments: false)
        precondition(older.allowsPhotos && !older.allowsVideos)
        precondition(older.gallerySlots(remaining: 20, nativeSlotOccupied: false) == 1)
        precondition(older.gallerySlots(remaining: 20, nativeSlotOccupied: true) == 0)
        precondition(older.route(mime: "video/mp4", nativeSlotOccupied: false) == .unavailable)
        print("Composer media capability parity passed")
    }
}
