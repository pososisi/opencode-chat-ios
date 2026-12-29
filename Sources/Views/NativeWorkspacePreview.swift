import SwiftUI
import QuickLook
import AVKit

/// Preview existing local bytes only. Documents use the system Quick Look;
/// MP4 uses a paused native player so merely opening it never plays audio.
struct WorkspacePreviewPayload: Identifiable {
    let id = UUID()
    let url: URL
    let isVideo: Bool
}

struct NativeWorkspacePreview: View {
    let payload: WorkspacePreviewPayload
    @Environment(\.dismiss) private var dismiss
    @State private var player: AVPlayer?
    @State private var error: String?

    static func supportedName(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return ["pdf", "doc", "docx", "ppt", "pptx", "xls", "xlsx", "pages", "numbers",
                "key", "rtf", "rtfd", "mp4"].contains(ext)
    }

    var body: some View {
        NavigationStack {
            Group {
                if payload.isVideo {
                    ZStack {
                        Color.black.ignoresSafeArea()
                        if let player {
                            VideoPlayer(player: player)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        } else if let error {
                            Text(verbatim: error).foregroundStyle(.white).padding()
                        } else { ProgressView().tint(.white) }
                    }
                } else {
                    LocalQuickLook(url: payload.url)
                }
            }
            .navigationTitle(payload.url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { dismiss() } label: { Text(CatalogLanguage.text("Закрыть", "Close", "Закрити")).accentActionForeground(minimumContrast: 4.5) }
                }
            }
        }
        .task {
            if payload.isVideo && player == nil {
                do {
                    let asset = AVURLAsset(url: payload.url, options: [AVURLAssetReferenceRestrictionsKey: NSNumber(value: AVAssetReferenceRestrictions.forbidAll.rawValue)])
                    guard try await asset.load(.isPlayable),
                          !(try await asset.loadTracks(withMediaType: .video)).isEmpty else { throw WorkspaceError.unavailable }
                    try Task.checkCancellation()
                    let next = AVPlayer(playerItem: AVPlayerItem(asset: asset))
                    next.allowsExternalPlayback = false
                    player = next
                } catch is CancellationError {
                } catch {
                    self.error = CatalogLanguage.text("Не удалось открыть видео.", "Could not open video.", "Не вдалося відкрити відео.")
                }
            }
        }
        .onDisappear { player?.pause() }
    }
}

private struct LocalQuickLook: UIViewControllerRepresentable {
    let url: URL

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL
        init(url: URL) { self.url = url }
        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }
        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem { url as NSURL }
    }

    func makeCoordinator() -> Coordinator { Coordinator(url: url) }
    func makeUIViewController(context: Context) -> QLPreviewController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        return preview
    }
    func updateUIViewController(_ uiViewController: QLPreviewController, context: Context) {}
}
