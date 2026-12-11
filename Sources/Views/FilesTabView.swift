import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct FilesTabView: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var router = AppRouter.shared

    @State private var history: [String] = [""]
    @State private var entries: [RemoteFileEntry] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var busyPath: String?
    @State private var sharePayload: FileSharePayload?
    @State private var askChoices: RemoteFileEntry?

    private var current: String {
        history.last ?? ""
    }

    private var absolutePath: String {
        current.isEmpty ? "/" : "/" + current
    }

    private var projectAtCurrent: Project? {
        project(for: absolutePath)
    }

    var body: some View {
        NavigationStack {
            List {
                if current.isEmpty {
                    projectsSection
                }

                Section {
                    breadcrumb
                }

                contentSection
            }
            .listStyle(.insetGrouped)
            .navigationTitle("Файлы")
            .refreshable {
                await load()
            }
            .task(id: current) {
                await load()
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Menu {
                        Button {
                            history = [""]
                        } label: {
                            Label("Корень сервера", systemImage: "externaldrive")
                        }

                        Divider()

                        ForEach(store.projects) { project in
                            Button {
                                history = [relativePath(for: project.canonical)]
                            } label: {
                                Label(project.displayName, systemImage: "square.stack.3d.up")
                            }
                        }

                        Divider()

                        Button {
                            Task { await load() }
                        } label: {
                            Label("Обновить", systemImage: "arrow.clockwise")
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("Ещё")
                }
            }
            .sheet(item: $sharePayload) { payload in
                ActivityView(items: [payload.url])
            }
            .confirmationDialog(
                "В каком проекте спросить агента?",
                isPresented: askDialogBinding,
                titleVisibility: .visible
            ) {
                ForEach(store.projects) { project in
                    Button(project.displayName) {
                        if let file = askChoices {
                            askAgent(file, in: project)
                        }
                        askChoices = nil
                    }
                }
                Button("Отмена", role: .cancel) {
                    askChoices = nil
                }
            } message: {
                Text("Файл будет прикреплён к новому чату выбранного проекта.")
            }
        }
    }

    private var projectsSection: some View {
        Section {
            if store.projects.isEmpty {
                Text("Проекты OpenCode ещё не загружены.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(store.projects) { project in
                    Button {
                        history = [relativePath(for: project.canonical)]
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "folder.fill")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AppTheme.accent)
                                .frame(width: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(project.displayName)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Text(project.canonical)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            Spacer(minLength: 6)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        } header: {
            Text("Проекты")
        }
    }

    private var breadcrumb: some View {
        HStack(spacing: 8) {
            if history.count > 1 {
                Button {
                    if history.count > 1 {
                        history.removeLast()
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

            Image(systemName: current.isEmpty ? "externaldrive.fill" : "folder.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(AppTheme.accent)

            VStack(alignment: .leading, spacing: 1) {
                Text(current.isEmpty ? "Весь сервер" : folderTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(absolutePath)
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

    @ViewBuilder
    private var contentSection: some View {
        if isLoading && entries.isEmpty {
            Section {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Читаем файлы…")
                        .foregroundStyle(.secondary)
                }
            }
        } else if let errorText {
            Section {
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
            }
        } else if entries.isEmpty {
            Section {
                Text("Папка пустая.")
                    .foregroundStyle(.secondary)
            }
        } else {
            Section {
                ForEach(entries) { entry in
                    row(entry)
                }
            } header: {
                if !current.isEmpty {
                    Text(folderTitle)
                }
            }
        }
    }

    @ViewBuilder
    private func row(_ entry: RemoteFileEntry) -> some View {
        if entry.isDirectory {
            Button {
                history.append(entry.path)
            } label: {
                rowContent(entry)
            }
            .buttonStyle(.plain)
        } else {
            Menu {
                Button {
                    ask(file: entry)
                } label: {
                    Label("Спросить агента с этим файлом", systemImage: "bubble.left.and.bubble.right")
                }
                Button {
                    save(entry)
                } label: {
                    Label("Сохранить файл", systemImage: "square.and.arrow.down")
                }
            } label: {
                rowContent(entry)
            }
            .buttonStyle(.plain)
        }
    }

    private func rowContent(_ entry: RemoteFileEntry) -> some View {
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

    private var folderTitle: String {
        let trimmed = current.hasSuffix("/") ? String(current.dropLast()) : current
        return URL(fileURLWithPath: trimmed).lastPathComponent
    }

    private var askDialogBinding: Binding<Bool> {
        Binding(
            get: { askChoices != nil },
            set: { value in
                if !value {
                    askChoices = nil
                }
            }
        )
    }

    private func load() async {
        isLoading = true
        errorText = nil
        do {
            entries = try await store.listServerFiles(directory: "/", path: current)
        } catch {
            entries = []
            errorText = error.localizedDescription
        }
        isLoading = false
    }

    private func relativePath(for canonical: String) -> String {
        canonical.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private func project(for path: String) -> Project? {
        let clean = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        return store.projects
            .filter { project in
                clean == project.canonical || clean.hasPrefix(project.canonical + "/")
            }
            .max { $0.canonical.count < $1.canonical.count }
    }

    private func ask(file entry: RemoteFileEntry) {
        if let project = projectAtCurrent ?? project(for: "/" + entry.path) {
            askAgent(entry, in: project)
        } else {
            askChoices = entry
        }
    }

    private func askAgent(_ entry: RemoteFileEntry, in project: Project) {
        busyPath = entry.path
        Task { @MainActor in
            defer { busyPath = nil }
            do {
                let data = try await store.readServerFile(directory: "/", path: entry.path)
                guard data.count <= 20 * 1024 * 1024 else {
                    errorText = "Файл больше 20 МБ — его нельзя прикрепить к сообщению."
                    return
                }
                let type = UTType(filenameExtension: URL(fileURLWithPath: entry.path).pathExtension)
                router.openChat(
                    project: project,
                    attachment: PromptAttachment(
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
                let data = try await store.readServerFile(directory: "/", path: entry.path)
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("OpenedChatFiles", isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let url = directory.appendingPathComponent(entry.name)
                try? FileManager.default.removeItem(at: url)
                try data.write(to: url, options: .atomic)
                sharePayload = FileSharePayload(url: url)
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

struct FileSharePayload: Identifiable {
    let id = UUID()
    let url: URL
}
