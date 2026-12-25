import Foundation

/// Classifies observed calls for display only. Never executes shell input or
/// substitutes inferred operations for actual results/status.
enum ProcessActionKind: String, Equatable {
    case terminal, read, list, search, edit, test, build, git, install, web, browser, image, imageView, plan, subtask, mcp, design, openUI, tool

    var title: String {
        switch self {
        case .terminal: return "Команда терминала"
        case .read: return "Чтение файлов"
        case .list: return "Список файлов"
        case .search: return "Поиск в проекте"
        case .edit: return "Изменения файлов"
        case .test: return "Запуск тестов"
        case .build: return "Сборка проекта"
        case .git: return "Работа с Git"
        case .install: return "Установка зависимостей"
        case .web: return "Поиск в интернете"
        case .browser: return "Браузер Steel"
        case .image: return "Генерация изображения"
        case .imageView: return "Просмотр изображения"
        case .plan: return "План работы"
        case .subtask: return "Подзадача агента"
        case .mcp: return "MCP-инструмент"
        case .design: return "Генерация дизайна"
        case .openUI: return "Open UI"
        case .tool: return "Инструмент"
        }
    }

    var icon: String {
        switch self {
        case .terminal: return "terminal"
        case .read: return "doc.text.magnifyingglass"
        case .list: return "folder"
        case .search: return "magnifyingglass"
        case .edit: return "square.and.pencil"
        case .test: return "checkmark.seal"
        case .build: return "hammer"
        case .git: return "arrow.triangle.branch"
        case .install: return "shippingbox"
        case .web: return "globe"
        case .browser: return "safari"
        case .image: return "photo.badge.plus"
        case .imageView: return "photo"
        case .plan: return "checklist"
        case .subtask: return "person.2"
        case .mcp: return "puzzlepiece.extension"
        case .design: return "paintbrush"
        case .openUI: return "rectangle.on.rectangle.angled"
        case .tool: return "wrench.and.screwdriver"
        }
    }

    static func named(_ name: String) -> Self? {
        let lower = name.lowercased()
        let leaf = lower.components(separatedBy: "__").last ?? lower
        switch leaf {
        case "command", "commandexecution", "bash", "shell", "terminal", "exec", "exec_command", "run_command": return .terminal
        case "read", "read_file", "read_file_content", "readfile": return .read
        case "list", "list_files", "list_directory", "ls": return .list
        case "glob", "grep", "search", "search_files", "search_file", "search_code": return .search
        case "write", "write_file", "edit", "edit_file", "patch", "apply_patch", "filechange", "multiedit", "replace": return .edit
        case "websearch", "webfetch", "fetch", "web_search", "web_extract", "opened_web_search", "opened_research_search": return .web
        case "opened_browser", "opened_search_steel": return .browser
        case "opened_generate_image", "imagegeneration": return .image
        case "imageview", "view_image": return .imageView
        case "task", "spawn_agent", "delegate_task": return .subtask
        case "todo", "todowrite", "todoread", "update_plan", "plan": return .plan
        case "xtool_build": return .build
        case "opened_design": return .design
        case "opened_open_ui": return .openUI
        default: return lower.hasPrefix("mcp__") ? .mcp : nil
        }
    }

    /// Native structured actions are more reliable than a shell preview.
    static func command(_ raw: String?, nativeActions: [[String: Any]] = []) -> Self {
        let parsed = nativeActions.map { action -> Self? in
            switch (action["type"] as? String ?? "").lowercased() {
            case "read": return .read
            case "listfiles", "list_files": return .list
            case "search": return .search
            default: return nil
            }
        }
        if let first = parsed.first.flatMap({ $0 }),
           parsed.allSatisfy({ $0 == first }) { return first }

        guard let raw, raw.count <= 4096 else { return .terminal }
        var cmd = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // Codex wraps ordinary commands in a login shell. Only unwrap a
        // complete single/double-quoted payload; complex scripts stay terminal.
        if let range = cmd.range(of: #"^(?:/[^\s]+/)?(?:bash|zsh|sh)\s+-[a-z]*c\s+"#, options: .regularExpression) {
            let inner = String(cmd[range.upperBound...])
            guard let quote = inner.first, quote == "'" || quote == "\"", inner.last == quote, inner.count >= 2 else { return .terminal }
            cmd = String(inner.dropFirst().dropLast())
        }
        guard !cmd.contains("\n"), !cmd.contains(";"), !cmd.contains("&"),
              !cmd.contains(">"), !cmd.contains("<"), !cmd.contains("`"),
              !cmd.contains("$("), !cmd.contains("…") else { return .terminal }
        let stages = cmd.components(separatedBy: "|")
        let words = stages[0].split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard let executable = words.first, !executable.isEmpty else { return .terminal }
        // Simple output filters don't change the observed primary operation.
        guard stages.dropFirst().allSatisfy({ stage in
            let head = stage.split(whereSeparator: { $0.isWhitespace }).first.map(String.init)
            return ["head", "tail", "sort", "uniq", "wc"].contains(head ?? "")
        }) else { return .terminal }
        let args = Array(words.dropFirst())
        switch executable {
        case "rg": return args.contains("--files") ? .list : .search
        case "grep", "egrep", "fgrep": return .search
        case "ls", "tree", "pwd": return .list
        case "find": return args.contains(where: { ["-exec", "-execdir", "-delete", "-ok", "-okdir", "-fprint", "-fprintf", "-fls"].contains($0) }) ? .terminal : .search
        case "cat", "head", "tail", "less", "more", "nl", "stat", "wc": return .read
        case "sed": return args.contains(where: { $0.hasPrefix("-i") }) ? .edit : (args.contains("-n") ? .read : .terminal)
        case "apply_patch", "touch", "mkdir", "rmdir", "cp", "mv", "rm": return .edit
        case "git": return .git
        case "pytest", "jest", "vitest", "xctest": return .test
        case "swift", "cargo", "go", "npm", "pnpm", "yarn":
            if args.first == "test" || Array(args.prefix(2)) == ["run", "test"] { return .test }
            if args.first == "build" || Array(args.prefix(2)) == ["run", "build"] { return .build }
            if ["npm", "pnpm", "yarn"].contains(executable), ["install", "ci", "add"].contains(args.first ?? "") { return .install }
        case "pip", "pip3", "apt", "apt-get", "brew":
            if args.first == "install" { return .install }
        case "swiftc", "make", "cmake", "xcodebuild", "xtool":
            return args.contains("test") ? .test : (executable == "swiftc" || args.contains("build") || args.contains("--build") ? .build : .terminal)
        default: break
        }
        return .terminal
    }
}
