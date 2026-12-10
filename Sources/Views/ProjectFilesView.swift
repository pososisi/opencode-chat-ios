import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ProjectFilesView: View {
    let project: Project
    let onAskAgent: (PromptAttachment) -> Void

    @EnvironmentObject private var store: AppStore

    @State private var pathStack: [String] = []
    @State private var entries: [RemoteFileEntry] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var busyPath: String?
    @State private var sharePayload: SharePayload?

    private var currentPath: String {
        pathStack.last ?? ""
    }

    var body: some View {
        List {
            Section {
                breadcrumb
            }

            if isLoading && entries.isEmpty {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Читаем файлы проекта…")
                        .foregroundStyle(.secondary)
                }
            } else if let errorText {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Не удалось открыть папку", systemImage: "exclamationmark.triangle")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(AppTheme.warning)
                    Text(errorText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Повторить") {
                        Task { await load() }
                    }
                    .font(.caption.weight(.semibold))
                }
                .padding(.vertical, 4)
            } else if entries.isEmpty {
                Text("Папка пустая.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(entries) { entry in
                    if entry.isDirectory {
                        Button {
                            pathStack.append(entry.path.hasSuffix("/") ? entry.path : entry.path + "/")
                        } label: {
                            row(entry)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Menu {
                            Button {
                                askAgent(entry)
                            } label: {
                                Label("Спросить агента с этим файлом", systemImage: "bubble.left.and.bubble.right")
                            }
                            Button {
                                save(entry)
                            } label: {
                                Label("Сохранить файл", systemImage: "square.and.arrow.down")
                            }
                        } label: {
                            row(entry)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .refreshable {
            await load()
        }
        .task(id: currentPath) {
            await load()
        }
        .sheet(item: $sharePayload) { payload in
            ActivityView(items: [payload.url])
        }
    }

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            if !pathStack.isEmpty {
                Button {
                    if !pathStack.isEmpty {
                        pathStack.removeLast()
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(AppTheme.accent)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(AppTheme.accent.opacity(0.12)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Назад")
            }

            Image(systemName: "folder.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.accent)

            VStack(alignment: .leading, spacing: 1) {
                Text(currentPath.isEmpty ? project.displayName : folderTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(currentPath.isEmpty ? project.canonical : currentPath)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 6)

            if isLoading {
                ProgressView()
                    .controlSize(.mini)
            }
        }
    }

    private var folderTitle: String {
        let trimmed = currentPath.hasSuffix("/") ? String(currentPath.dropLast()) : currentPath
        return URL(fileURLWithPath: trimmed).lastPathComponent
    }

    private func row(_ entry: RemoteFileEntry) -> some View {
        HStack(spacing: 10) {
            Image(systemName: entry.isDirectory ? "folder.fill" : icon(for: entry))
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(entry.isDirectory ? AppTheme.accent : Color.secondary)
                .frame(width: 22)

            Text(entry.name)
                .font(entry.isDirectory ? Font.body : Font.system(.caption, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 6)

            if busyPath == entry.path {
                ProgressView()
                    .controlSize(.mini)
            } else if !entry.isDirectory {
                Image(systemName: "ellipsis.circle")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            } else {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .padding(.vertical, 2)
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            entries = try await store.listFiles(project: project, path: currentPath)
        } catch {
            entries = []
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    private func askAgent(_ entry: RemoteFileEntry) {
        busyPath = entry.path
        Task { @MainActor in
            defer { busyPath = nil }
            do {
                let data = try await store.readProjectFile(project: project, path: entry.path)
                guard data.count <= 20 * 1024 * 1024 else {
                    errorText = "Файл больше 20 МБ — его нельзя прикрепить к сообщению."
                    return
                }
                let type = UTType(filenameExtension: URL(fileURLWithPath: entry.path).pathExtension)
                onAskAgent(
                    PromptAttachment(
                        name: entry.name,
                        mimeType: type?.preferredMIMEType ?? "application/octet-stream",
                        data: data
                    )
                )
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func save(_ entry: RemoteFileEntry) {
        busyPath = entry.path
        Task { @MainActor in
            defer { busyPath = nil }
            do {
                let data = try await store.readProjectFile(project: project, path: entry.path)
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OpenedChatFiles", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let url = directory.appendingPathComponent(entry.name)
                try? FileManager.default.removeItem(at: url)
                try data.write(to: url, options: .atomic)
                sharePayload = SharePayload(url: url)
            } catch {
                errorText = error.localizedDescription
            }
        }
    }

    private func icon(for entry: RemoteFileEntry) -> String {
        let ext = URL(fileURLWithPath: entry.path).pathExtension.lowercased()
        switch ext {
        case "swift", "m", "mm", "h", "c", "cpp":
            return "swift"
        case "js", "ts", "tsx", "jsx":
            return "curlybraces"
        case "json", "yml", "yaml", "toml", "plist":
            return "gearshape"
        case "md", "txt", "log":
            return "doc.text"
        case "png", "jpg", "jpeg", "gif", "svg", "webp":
            return "photo"
        case "zip", "ipa", "gz", "tar":
            return "archivebox"
        default:
            return "doc"
        }
    }
}

private struct SharePayload: Identifiable {
    let id = UUID()
    let url: URL
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
