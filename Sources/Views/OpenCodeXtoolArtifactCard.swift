import SwiftUI

struct OpenCodeXtoolArtifactCard: View {
    let directory: String
    let path: String
    @EnvironmentObject private var store: AppStore
    @State private var localURL: URL?
    @State private var error: String?
    @State private var downloading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                IntegrationBrandBadge(name: "xtool", symbol: "archivebox.fill", size: 38)
                Text("IPA · xtool").font(.headline)
                Spacer(minLength: 0)
            }
            Text((path as NSString).lastPathComponent).font(.subheadline)
            if let localURL {
                ShareLink(item: localURL) {
                    Label("Экспорт IPA · Feather", systemImage: "square.and.arrow.up")
                }
                Text("Выберите Feather в меню экспорта, если он доступен.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Button {
                    download()
                } label: {
                    if downloading { ProgressView() }
                    else { Label("Скачать IPA", systemImage: "arrow.down.circle") }
                }.disabled(downloading)
            }
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .padding(14)
        .chatIntegrationSurface()
    }

    private func download() {
        downloading = true
        error = nil
        Task { @MainActor in
            defer { downloading = false }
            do {
                let data = try await store.readServerFile(directory: directory, path: path)
                guard data.starts(with: [0x50, 0x4b, 0x03, 0x04]) else {
                    throw GatewayError("Файл не является архивом IPA")
                }
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let destination = folder.appendingPathComponent((path as NSString).lastPathComponent)
                try data.write(to: destination, options: .atomic)
                localURL = destination
            } catch { self.error = error.localizedDescription }
        }
    }
}
