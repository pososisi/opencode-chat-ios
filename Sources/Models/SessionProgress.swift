import Foundation

struct SessionProgress: Identifiable, Equatable, Codable {
    enum State: String, Equatable, Codable {
        case running
        case finished
        case failed
        case interrupted
    }

    struct Step: Identifiable, Hashable, Codable {
        enum Kind: String, Hashable, Codable {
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
        var fields: [ProcessTrace.Field]? = nil
        var outcome: ProcessTrace.Outcome? = nil

        var evidence: [ProcessTrace.Field] { fields ?? [] }
        var reportedOutcome: ProcessTrace.Outcome {
            outcome ?? (isFailed ? .failed : (isRunning ? .running : .unknown))
        }
    }

    let sessionID: String
    var turnID: String? = nil
    var timingKnown = true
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
    var reportedModel: String? = nil
    var outcomeKnown: Bool? = nil

    var id: String { turnID ?? sessionID }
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
                title: "Подготовка запроса",
                subtitle: nil,
                detail: nil,
                icon: "paperplane.fill",
                startedAt: startedAt,
                finishedAt: nil,
                isRunning: true,
                isFailed: false,
                fields: [], outcome: .running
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
        now: Date = Date(),
        includeDetails: Bool = true
    ) {
        let newMessages = messages.filter { message in
            guard message.isAssistant, !baselineIDs.contains(message.id) else { return false }
            guard let created = message.createdAt else { return true }
            return created >= startedAt.addingTimeInterval(-5)
        }

        let request = messages.last { message in
            message.isUser && !message.isAgentEvent && !baselineIDs.contains(message.id) &&
            (message.createdAt.map { $0 >= startedAt.addingTimeInterval(-5) } ?? true)
        }
        var requestFields: [ProcessTrace.Field] = []
        if includeDetails, let request {
            if let field = ProcessTrace.field(.request, request.displayText, limit: 1000) { requestFields.append(field) }
            if let count = request.files?.count, count > 0 { requestFields.append(.init(kind: .attachments, value: String(count))) }
        }
        var steps: [Step] = [
            Step(id: "request", kind: .request, title: "Запрос отправлен",
                subtitle: ProcessTrace.preview(requestFields), detail: nil, icon: "paperplane.fill",
                startedAt: request?.createdAt ?? startedAt, finishedAt: nil, isRunning: false, isFailed: false,
                fields: requestFields, outcome: .completed)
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
            if let model = message.model?.id { reportedModel = ProcessTrace.name(model) ?? reportedModel }
            if let retry = message.retry {
                var trace: [ProcessTrace.Field] = []
                if let attempt = retry.attempt { trace.append(.init(kind: .status, value: String(attempt))) }
                if includeDetails, let field = ProcessTrace.field(.error, retry.error?.message) { trace.append(field) }
                steps.append(.init(id: message.id + "-retry", kind: .event, title: "Повтор запроса", subtitle: nil,
                    detail: nil, icon: "arrow.clockwise", startedAt: nil, finishedAt: nil, isRunning: false, isFailed: false,
                    fields: trace, outcome: .unknown))
            }
            let parts = message.content ?? []
            for (index, part) in parts.enumerated() {
                lastPart = part

                switch part.type {
                case "reasoning":
                    reasoningCount += 1
                    let created = date(from: part.time?.created) ?? message.createdAt
                    let completed = date(from: part.time?.completed)
                    let running = completed == nil && !message.isFinished
                    steps.append(
                        Step(
                            id: "\(message.id)-reasoning-\(index)",
                            kind: .reasoning,
                            title: "Анализ модели",
                            subtitle: nil,
                            detail: nil,
                            icon: "brain.head.profile",
                            startedAt: created,
                            finishedAt: completed,
                            isRunning: running,
                            isFailed: false,
                            fields: [], outcome: running ? .running : (completed != nil || message.isFinished ? .completed : .unknown)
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
                    let trace = includeDetails ? ProcessTrace.openCodeFields(part) : [ProcessTrace.field(.tool, name)].compactMap { $0 }
                    let preview = includeDetails ? ProcessTrace.preview(trace) : nil
                    if running, lastRunningTool == nil {
                        lastRunningTool = (part, presentation.phase, preview)
                    }
                    if ["write", "edit", "patch", "apply_patch"].contains(name.lowercased()) {
                        hasCodeActivity = true
                    }
                    steps.append(
                        Step(
                            id: "\(message.id)-tool-\(index)-\(part.id ?? name)",
                            kind: .tool,
                            title: presentation.title,
                            subtitle: preview,
                            detail: nil,
                            icon: presentation.icon,
                            startedAt: created,
                            finishedAt: completed,
                            isRunning: running,
                            isFailed: part.isFailedTool,
                            fields: trace,
                            outcome: ProcessTrace.outcome(part.state?.status, executing: running, failed: part.isFailedTool)
                        )
                    )

                case "text":
                    guard let text = part.text, !text.isEmpty else { continue }
                    if part.isTool { continue }
                    answerCharacters += text.count
                    let finished = message.isFinished
                    let visible = ChatContextTitle.stripping(from: text)
                    let trace: [ProcessTrace.Field] = includeDetails ? [ProcessTrace.field(.response, visible, limit: 2000), ProcessTrace.field(.model, message.model?.id)].compactMap { $0 } : [ProcessTrace.field(.model, message.model?.id)].compactMap { $0 }
                    steps.append(
                        Step(
                            id: "\(message.id)-answer-\(index)",
                            kind: .answer,
                            title: finished ? "Ответ готов" : "Пишу ответ…",
                            subtitle: includeDetails ? ProcessTrace.preview(trace) : nil,
                            detail: nil,
                            icon: "text.bubble",
                            startedAt: message.createdAt,
                            finishedAt: message.completedAt,
                            isRunning: !finished,
                            isFailed: message.error != nil || message.finish == "error",
                            fields: trace,
                            outcome: (message.error != nil || message.finish == "error") ? .failed : (finished ? .completed : .running)
                        )
                    )

                default:
                    continue
                }
            }
            if !parts.contains(where: { $0.type == "text" && !($0.text ?? "").isEmpty }),
               let text = message.text, !text.isEmpty {
                answerCharacters += text.count
                let fields = includeDetails ? [ProcessTrace.field(.response, ChatContextTitle.stripping(from: text), limit: 2000),
                                               ProcessTrace.field(.model, message.model?.id)].compactMap { $0 } : []
                steps.append(.init(id: message.id + "-answer-text", kind: .answer,
                    title: "Ответ агента", subtitle: ProcessTrace.preview(fields), detail: nil, icon: "text.bubble",
                    startedAt: message.createdAt, finishedAt: message.completedAt,
                    isRunning: !message.isFinished, isFailed: message.error != nil, fields: fields,
                    outcome: message.error != nil ? .failed : (message.isFinished ? .completed : .running)))
            }
            if let files = message.files, !files.isEmpty {
                let fields: [ProcessTrace.Field] = [.init(kind: .attachments, value: String(files.count))]
                steps.append(.init(id: message.id + "-attachments", kind: .event, title: "Вложения в ответе",
                    subtitle: nil, detail: nil, icon: "paperclip", startedAt: nil, finishedAt: nil,
                    isRunning: false, isFailed: false, fields: fields, outcome: .completed))
            }
        }

        if let assistant = lastAssistant, (assistant.error != nil || assistant.finish == "error"), let error = assistant.errorText {
            steps.append(.init(id: assistant.id + "-error", kind: .event, title: "Ошибка модели",
                subtitle: nil, detail: nil, icon: "exclamationmark.triangle", startedAt: nil, finishedAt: nil,
                isRunning: false, isFailed: true,
                fields: includeDetails ? [ProcessTrace.field(.error, error)].compactMap { $0 } : [], outcome: .failed))
        }
        if waitingForPermission {
            steps.append(.init(id: "permission", kind: .event, title: "Ожидается разрешение",
                subtitle: nil, detail: nil, icon: "hand.raised", startedAt: nil, finishedAt: nil,
                isRunning: true, isFailed: false, fields: [], outcome: .running))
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

        if assistant.errorText != nil {
            phase = assistant.isTerminalError ? "Произошла ошибка" : "Повторяю запрос…"
            detail = "Модель вернула ошибку."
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
                isFailed: state == .failed || step.isFailed,
                fields: step.fields,
                outcome: state == .failed ? .failed : (state == .interrupted ? .interrupted : (step.kind == .answer ? .completed : .unknown))
            )
        }
        switch state {
        case .finished:
            phase = "Готово"
            detail = "Ответ получен"
        case .failed:
            phase = "Ошибка"
            detail = "Не удалось получить ответ"
        case .interrupted:
            phase = "Остановлено"
            detail = "Вы прервали ответ"
        case .running:
            phase = "Думаю…"
        }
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
        let detail: String? = nil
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
