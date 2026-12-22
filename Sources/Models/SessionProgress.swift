import Foundation

struct SessionProgress: Identifiable, Equatable {
    enum State: String, Equatable {
        case running
        case finished
        case failed
        case interrupted
    }

    struct Step: Identifiable, Hashable {
        enum Kind: String, Hashable {
            case request
            case reasoning
            case tool
            case answer
            case event
        }

        let id: String
        let kind: Kind
        let title: String
        let subtitle: String?
        let detail: String?
        let icon: String
        let startedAt: Date?
        let finishedAt: Date?
        let isRunning: Bool
        let isFailed: Bool
    }

    let sessionID: String
    let startedAt: Date
    var updatedAt: Date
    var finishedAt: Date?
    var state: State
    var phase: String
    var detail: String?
    var steps: [Step]
    var assistantMessageID: String?
    var baselineIDs: Set<String>
    var toolCount: Int
    var reasoningCount: Int
    var answerCharacters: Int
    var errorText: String?

    var id: String { sessionID }
    var isRunning: Bool { state == .running }

    init(sessionID: String, baselineIDs: Set<String>, startedAt: Date) {
        self.sessionID = sessionID
        self.startedAt = startedAt
        self.updatedAt = startedAt
        self.finishedAt = nil
        self.state = .running
        self.phase = "Думаю…"
        self.detail = nil
        self.steps = [
            Step(
                id: "request",
                kind: .request,
                title: "Запрос отправлен",
                subtitle: "OpenCode принял сообщение",
                detail: "OpenCode принял сообщение и начал обработку.",
                icon: "paperplane.fill",
                startedAt: startedAt,
                finishedAt: startedAt,
                isRunning: false,
                isFailed: false
            )
        ]
        self.assistantMessageID = nil
        self.baselineIDs = baselineIDs
        self.toolCount = 0
        self.reasoningCount = 0
        self.answerCharacters = 0
        self.errorText = nil
    }

    func elapsed(at date: Date = Date()) -> TimeInterval {
        max(0, (finishedAt ?? date).timeIntervalSince(startedAt))
    }

    mutating func update(
        messages: [OpenCodeMessage],
        waitingForPermission: Bool,
        now: Date = Date()
    ) {
        let newMessages = messages.filter { message in
            guard message.isAssistant, !baselineIDs.contains(message.id) else { return false }
            guard let created = message.createdAt else { return true }
            return created >= startedAt.addingTimeInterval(-5)
        }

        var steps: [Step] = [
            Step(
                id: "request",
                kind: .request,
                title: "Запрос отправлен",
                subtitle: "OpenCode принял сообщение",
                detail: "OpenCode принял сообщение и начал обработку.",
                icon: "paperplane.fill",
                startedAt: startedAt,
                finishedAt: startedAt.addingTimeInterval(0.2),
                isRunning: false,
                isFailed: false
            )
        ]

        var toolCount = 0
        var reasoningCount = 0
        var answerCharacters = 0
        var hasCodeActivity = false
        var lastAssistant: OpenCodeMessage?
        var lastPart: OpenCodeMessage.ContentPart?
        var lastRunningTool: (OpenCodeMessage.ContentPart, String, String?)?

        for message in newMessages {
            lastAssistant = message
            let parts = message.content ?? []
            for (index, part) in parts.enumerated() {
                lastPart = part

                switch part.type {
                case "reasoning":
                    reasoningCount += 1
                    let created = date(from: part.time?.created) ?? message.createdAt
                    let completed = date(from: part.time?.completed)
                    let running = completed == nil && !message.isFinished
                    let reasoning = part.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    steps.append(
                        Step(
                            id: "\(message.id)-reasoning-\(index)",
                            kind: .reasoning,
                            title: running ? "Размышляю…" : "Размышление",
                            subtitle: running ? "Анализ задачи и контекста" : durationText(created, completed),
                            detail: reasoning.isEmpty
                                ? (running ? "Модель анализирует задачу и контекст." : durationText(created, completed))
                                : reasoning,
                            icon: "brain.head.profile",
                            startedAt: created,
                            finishedAt: completed,
                            isRunning: running,
                            isFailed: false
                        )
                    )

                case "tool":
                    toolCount += 1
                    let name = part.toolName
                    let presentation = toolPresentation(name: name, state: part.state)
                    let created = date(from: part.time?.created) ?? message.createdAt
                    let completed = date(from: part.time?.completed)
                    let running = part.isRunningTool
                        || (part.state?.status == nil && !message.isFinished)
                    if running, lastRunningTool == nil {
                        lastRunningTool = (part, presentation.phase, presentation.detail)
                    }
                    if ["write", "edit", "patch", "apply_patch"].contains(name.lowercased()) {
                        hasCodeActivity = true
                    }
                    steps.append(
                        Step(
                            id: "\(message.id)-tool-\(index)-\(part.id ?? name)",
                            kind: .tool,
                            title: presentation.title,
                            subtitle: presentation.detail,
                            detail: toolDetailFull(part.state?.input) ?? presentation.detail,
                            icon: presentation.icon,
                            startedAt: created,
                            finishedAt: completed,
                            isRunning: running,
                            isFailed: part.isFailedTool
                        )
                    )

                case "text":
                    guard let text = part.text, !text.isEmpty else { continue }
                    if part.isTool { continue }
                    answerCharacters += text.count
                    let finished = message.isFinished
                    steps.append(
                        Step(
                            id: "\(message.id)-answer-\(index)",
                            kind: .answer,
                            title: finished ? "Ответ готов" : "Пишу ответ…",
                            subtitle: "\(text.count) симв.",
                            detail: text,
                            icon: "text.bubble",
                            startedAt: message.createdAt,
                            finishedAt: message.completedAt,
                            isRunning: !finished,
                            isFailed: message.isTerminalError
                        )
                    )

                default:
                    continue
                }
            }
        }

        self.steps = steps
        self.updatedAt = now
        self.toolCount = toolCount
        self.reasoningCount = reasoningCount
        self.answerCharacters = answerCharacters
        self.assistantMessageID = newMessages
            .last(where: { $0.isVisible })?.id
            ?? newMessages.last?.id
            ?? assistantMessageID

        if waitingForPermission {
            phase = "Жду разрешения…"
            detail = "Нужен доступ, чтобы продолжить"
            return
        }

        guard let assistant = lastAssistant else {
            phase = "Думаю…"
            detail = now.timeIntervalSince(startedAt) > 4 ? "Модель обрабатывает запрос" : "Связываюсь с моделью"
            return
        }

        if let runningTool = lastRunningTool {
            phase = runningTool.1
            detail = runningTool.2
            return
        }

        if assistant.hasRunningTool {
            phase = toolPhase(for: assistant, fallback: "Работаю с инструментами…")
            detail = nil
            return
        }

        if let errorText = assistant.errorText {
            phase = assistant.isTerminalError ? "Произошла ошибка" : "Повторяю запрос…"
            detail = errorText
            return
        }

        let hasText = (assistant.content ?? []).contains {
            $0.type == "text" && !($0.text ?? "").isEmpty
        }
        let hasReasoning = (assistant.content ?? []).contains {
            $0.type == "reasoning" && !($0.text ?? "").isEmpty
        }

        if !assistant.isFinished {
            if hasText {
                phase = hasCodeActivity ? "Пишу код…" : "Пишу ответ…"
                detail = nil
            } else if hasReasoning {
                phase = "Думаю…"
                detail = "Разбираюсь в задаче"
            } else if assistant.finish == "tool-calls" {
                phase = "Думаю…"
                detail = "Проверяю результат инструмента"
            } else {
                phase = "Думаю…"
                detail = "Модель готовит ответ"
            }
            return
        }

        if assistant.finish == "tool-calls" {
            phase = "Думаю…"
            detail = "Планирую следующий шаг"
            return
        }

        if let lastPart, lastPart.type == "tool" {
            phase = "Завершаю…"
            detail = "Собираю итоговый ответ"
        } else {
            phase = "Завершаю…"
            detail = "Ответ готов"
        }
    }

    mutating func finish(state: State, errorText: String? = nil, now: Date = Date()) {
        self.state = state
        self.finishedAt = now
        self.updatedAt = now
        self.errorText = errorText
        self.steps = steps.map { step in
            guard step.isRunning else { return step }
            return Step(
                id: step.id,
                kind: step.kind,
                title: step.title,
                subtitle: step.subtitle,
                detail: step.detail,
                icon: step.icon,
                startedAt: step.startedAt,
                finishedAt: state == .finished ? now : step.finishedAt,
                isRunning: false,
                isFailed: state == .failed || step.isFailed
            )
        }
        switch state {
        case .finished:
            phase = "Готово"
            detail = "Ответ получен"
        case .failed:
            phase = "Ошибка"
            detail = errorText
        case .interrupted:
            phase = "Остановлено"
            detail = "Вы прервали ответ"
        case .running:
            phase = "Думаю…"
        }
    }

    private func durationText(_ start: Date?, _ finish: Date?) -> String? {
        guard let start else { return nil }
        let end = finish ?? updatedAt
        let seconds = max(0, Int(end.timeIntervalSince(start).rounded()))
        if seconds < 1 {
            return "мгновенно"
        }
        return formatDuration(seconds)
    }

    private func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 {
            return L10n.format("%d с", seconds)
        }
        let minutes = seconds / 60
        let rest = seconds % 60
        return rest == 0 ? L10n.format("%d мин", minutes) : L10n.format("%d мин %d с", minutes, rest)
    }

    private func date(from milliseconds: Double?) -> Date? {
        guard let milliseconds else { return nil }
        return Date(timeIntervalSince1970: milliseconds / 1000)
    }

    private func toolPhase(for message: OpenCodeMessage, fallback: String) -> String {
        guard let tool = message.content?.last(where: { $0.isTool }) else { return fallback }
        return toolPresentation(name: tool.toolName, state: tool.state).phase
    }

    private func toolPresentation(name: String, state: ToolState?) -> (title: String, phase: String, detail: String?, icon: String) {
        let lower = name.lowercased()
        let detail = toolDetail(state?.input)
        let running = state?.status == "running" || state?.status == "streaming"

        switch lower {
        case "read", "list":
            return (
                running ? "Читаю файлы" : "Прочитал файлы",
                running ? "Читаю файлы…" : "Читаю файлы…",
                detail,
                "doc.text.magnifyingglass"
            )
        case "write":
            return (
                running ? "Пишу файл" : "Записал файл",
                "Пишу код…",
                detail,
                "square.and.pencil"
            )
        case "edit", "patch", "apply_patch":
            return (
                running ? "Редактирую код" : "Изменил код",
                "Пишу код…",
                detail,
                "square.and.pencil"
            )
        case "bash", "shell":
            return (
                running ? "Выполняю команду" : "Выполнил команду",
                "Выполняю команду…",
                detail,
                "terminal"
            )
        case "grep", "glob", "search", "list_files":
            return (
                running ? "Ищу в проекте" : "Поиск завершён",
                "Ищу в проекте…",
                detail,
                "magnifyingglass"
            )
        case "webfetch", "websearch", "fetch":
            return (
                running ? "Ищу в интернете" : "Нашёл информацию",
                "Ищу в интернете…",
                detail,
                "globe"
            )
        case "task":
            return (
                running ? "Запускаю подзадачу" : "Подзадача завершена",
                "Запускаю подзадачу…",
                detail,
                "person.2"
            )
        case "todowrite", "todoread", "todo":
            return (
                running ? "Обновляю план" : "План обновлён",
                "Планирую шаги…",
                detail,
                "checklist"
            )
        default:
            return (
                running ? "Работаю с инструментом" : "Инструмент завершён",
                running ? "Работаю с инструментом…" : "Обрабатываю результат…",
                detail,
                "wrench.and.screwdriver"
            )
        }
    }

    private func toolDetail(_ input: JSONValue?) -> String? {
        guard let input = input?.objectValue else { return nil }
        let keys = ["command", "filePath", "file_path", "path", "pattern", "query", "url", "description", "prompt", "task"]
        for key in keys {
            if let value = input[key]?.stringValue, !value.isEmpty {
                return clipped(value)
            }
        }
        return nil
    }

    private func toolDetailFull(_ input: JSONValue?) -> String? {
        guard let object = input?.objectValue else { return input?.stringValue }
        let keys = [
            "command", "filePath", "file_path", "path", "pattern", "query", "url",
            "description", "prompt", "task", "content", "oldString", "newString", "diff"
        ]
        var chunks: [String] = []
        var used: Set<String> = []
        for key in keys {
            guard let value = object[key] else { continue }
            let text = value.stringValue ?? value.displayText
            guard !text.isEmpty else { continue }
            chunks.append("\(key):\n\(text)")
            used.insert(key)
        }
        for key in object.keys.sorted() where !used.contains(key) {
            guard let value = object[key] else { continue }
            let text = value.stringValue ?? value.displayText
            guard !text.isEmpty else { continue }
            chunks.append("\(key):\n\(text)")
        }
        return chunks.isEmpty ? nil : chunks.joined(separator: "\n\n")
    }

    private func clipped(_ value: String) -> String {
        let singleLine = value.replacingOccurrences(of: "\n", with: " ")
        if singleLine.count <= 140 {
            return singleLine
        }
        return String(singleLine.prefix(137)) + "…"
    }

    private typealias ToolState = OpenCodeMessage.ToolState
}

enum AppFormat {
    static func elapsed(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval))
        if seconds < 60 {
            return L10n.format("%d с", seconds)
        }
        let minutes = seconds / 60
        let rest = seconds % 60
        if minutes < 60 {
            return rest == 0 ? L10n.format("%d мин", minutes) : "\(minutes):\(String(format: "%02d", rest))"
        }
        let hours = minutes / 60
        let remainingMinutes = minutes % 60
        return "\(hours):\(String(format: "%02d", remainingMinutes)):\(String(format: "%02d", rest))"
    }

    static func countdown(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded(.up)))
        if seconds >= 3600 {
            let hours = seconds / 3600
            let minutes = (seconds % 3600) / 60
            return minutes == 0 ? L10n.format("%d ч", hours) : L10n.format("%d ч %d мин", hours, minutes)
        }
        if seconds >= 60 {
            let minutes = seconds / 60
            let rest = seconds % 60
            return String(format: "%d:%02d", minutes, rest)
        }
        return L10n.format("%d с", seconds)
    }

    static func bytes(_ value: Int) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(value), countStyle: .file)
    }

    static func shortDate(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.setLocalizedDateFormatFromTemplate("dMMMjm")
        return formatter.string(from: date)
    }
}
