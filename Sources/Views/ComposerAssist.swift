import SwiftUI

/// The `@`, `/` or `!` token the caret is currently inside.
enum ComposerTrigger: Equatable {
    case file(String)
    case command(String)
    case shell(String)

    var query: String {
        switch self {
        case .file(let value), .command(let value), .shell(let value):
            return value
        }
    }

    var symbol: String {
        switch self {
        case .file: return "@"
        case .command: return "/"
        case .shell: return "!"
        }
    }

    var tokenLength: Int {
        query.count + 1
    }

    /// Finds the unfinished token at the very end of the draft. Suggestions
    /// only appear for that token, so normal prose with an e-mail address or
    /// a path in the middle of a sentence is left alone.
    static func active(in text: String) -> ComposerTrigger? {
        guard let last = text.last, !last.isWhitespace else { return nil }

        var start = text.endIndex
        while start > text.startIndex {
            let previous = text.index(before: start)
            if text[previous].isWhitespace { break }
            start = previous
        }

        let token = String(text[start...])
        guard let first = token.first else { return nil }
        let query = String(token.dropFirst())

        switch first {
        case "@": return .file(query)
        case "/": return .command(query)
        case "!": return .shell(query)
        default: return nil
        }
    }
}

struct ComposerAssistPanel: View {
    @Environment(\.paletteRevision) private var paletteRevision
    let trigger: ComposerTrigger
    let commands: [CommandInfo]
    let files: [FileSearchEntry]
    let isLoadingFiles: Bool
    let onPickCommand: (CommandInfo) -> Void
    let onPickFile: (FileSearchEntry) -> Void
    let onPickShellExample: (String) -> Void

    private static let shellExamples = [
        "pwd",
        "ls -la",
        "git status",
        "git diff --stat",
        "git log --oneline -5"
    ]

    var body: some View {
        let _ = paletteRevision
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 12)
                .padding(.top, 9)
                .padding(.bottom, 5)

            ScrollView {
                LazyVStack(spacing: 2) {
                    content
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 6)
            }
            .frame(maxHeight: 216)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Matte instead of a live blur: the panel slides/fades in while the
        // chat is scrolling behind it, and animating `.ultraThinMaterial`
        // re-samples the backdrop on every frame (the source of the visible
        // stutter reported on device). A near-opaque surface keeps the
        // transition at display refresh rate.
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(AppTheme.cardBackground.opacity(0.97))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.8)
        )
    }

    @ViewBuilder
    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: headerIcon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(AppTheme.accent)

            Text(headerTitle)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)

            Spacer(minLength: 0)

            Text(trigger.symbol)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
    }

    private var headerIcon: String {
        switch trigger {
        case .file: return "doc.text.magnifyingglass"
        case .command: return "terminal"
        case .shell: return "chevron.left.forwardslash.chevron.right"
        }
    }

    private var headerTitle: String {
        switch trigger {
        case .file: return "Файлы проекта"
        case .command: return "Команды OpenCode"
        case .shell: return "Терминал проекта"
        }
    }

    @ViewBuilder
    private var content: some View {
        switch trigger {
        case .command:
            if commands.isEmpty {
                emptyRow("Команд не найдено")
            } else {
                ForEach(commands) { command in
                    commandRow(command)
                }
            }

        case .file:
            if files.isEmpty {
                if isLoadingFiles {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.mini)
                        Text("Ищу файлы…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 10)
                } else if trigger.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    emptyRow("Начните вводить имя файла")
                } else {
                    emptyRow("Файлов не найдено")
                }
            } else {
                ForEach(files) { file in
                    fileRow(file)
                }
            }

        case .shell:
            Text("Выполнится в папке проекта. Это обычный терминал, а не подключение к GitHub. Если репозиторий вложен — начните с cd папка && …")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)

            ForEach(filteredShellExamples, id: \.self) { example in
                Button {
                    onPickShellExample(example)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "chevron.left.forwardslash.chevron.right")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 20)

                        Text("!" + example)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var filteredShellExamples: [String] {
        let query = trigger.query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else { return Self.shellExamples }
        return Self.shellExamples.filter { $0.lowercased().contains(query) }
    }

    private func commandRow(_ command: CommandInfo) -> some View {
        Button {
            onPickCommand(command)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "terminal")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(AppTheme.accent)
                    .frame(width: 20)

                VStack(alignment: .leading, spacing: 1) {
                    Text("/" + command.name)
                        .font(.system(.caption, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.primary)

                    if !command.displayDescription.isEmpty {
                        Text(command.displayDescription)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func fileRow(_ file: FileSearchEntry) -> some View {
        Button {
            onPickFile(file)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: file.isDirectory ? "folder" : "doc.text")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(file.isDirectory ? AppTheme.accent : Color.secondary)
                    .frame(width: 20)

                Text(file.path)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func emptyRow(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 10)
    }
}

/// Fade + short upward move and a barely visible scale, matching
/// `TabScreenAppearance` (the tab/chat opening animation) instead of a hard
/// pop. Only render properties animate, so the composer inset keeps its layout.
extension AnyTransition {
    static var composerPanel: AnyTransition {
        .asymmetric(
            insertion: .modifier(
                active: ComposerPanelTransition(offset: 16, opacity: 0, scale: 0.985),
                identity: ComposerPanelTransition(offset: 0, opacity: 1, scale: 1)
            ),
            removal: .modifier(
                active: ComposerPanelTransition(offset: 8, opacity: 0, scale: 0.99),
                identity: ComposerPanelTransition(offset: 0, opacity: 1, scale: 1)
            )
        )
    }
}

private struct ComposerPanelTransition: ViewModifier {
    let offset: CGFloat
    let opacity: Double
    let scale: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(opacity)
            .scaleEffect(scale, anchor: .bottom)
            .offset(y: offset)
    }
}
