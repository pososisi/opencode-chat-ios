import Foundation
import CryptoKit

/// Process archives store generated labels, validated tool/model names,
/// outcome flags and counts. Full input/output previews are derived in memory
/// from the authorized server transcript, never copied to the local archive.
enum ProcessHistory {
    private static let archiveQueue = DispatchQueue(label: "openedchat.process-history", qos: .utility)
    // Live Ensemble trace derivation never waits behind unrelated disk writes
    // or OpenCode's history archive. View-level coalescing bounds submissions.
    private static let liveTraceQueue = DispatchQueue(label: "openedchat.process-history.live", qos: .userInitiated)

    static func archiveOpenCode(messages: [OpenCodeMessage], live: SessionProgress?, server: String,
                                sessionID: String, storageID: String) {
        archiveQueue.async {
            var fresh = openCode(sessionID: sessionID, messages: messages, includeDetails: false)
            if let live, !live.isRunning,
               let id = live.assistantMessageID,
               let index = fresh.lastIndex(where: { $0.assistantMessageID == id }),
               live.state == .interrupted || live.state == .failed {
                fresh[index].finish(state: live.state, now: live.finishedAt ?? live.updatedAt)
            }
            let old = load(backend: "opencode", server: server, sessionID: storageID)
            let merged = merge(old: old, fresh: fresh).map(metadataOnly)
            if merged != old { save(merged, backend: "opencode", server: server, sessionID: storageID) }
        }
    }

    static func loadQueued(backend: String, server: String, sessionID: String) async -> [SessionProgress] {
        await withCheckedContinuation { continuation in
            archiveQueue.async {
                continuation.resume(returning: load(backend: backend, server: server, sessionID: sessionID))
            }
        }
    }

    static func saveQueued(_ history: [SessionProgress], backend: String, server: String, sessionID: String) {
        archiveQueue.async {
            let metadata = history.map(metadataOnly)
            if metadata != load(backend: backend, server: server, sessionID: sessionID) {
                save(metadata, backend: backend, server: server, sessionID: sessionID)
            }
        }
    }

    static func loadDetailedOpenCodeQueued(messages: [OpenCodeMessage], live: SessionProgress?, backend: String, server: String, sessionID: String, storageID: String) async -> [SessionProgress] {
        await withCheckedContinuation { continuation in
            archiveQueue.async {
                let old = load(backend: backend, server: server, sessionID: storageID)
                var fresh = openCode(sessionID: sessionID, messages: messages)
                if let live, !live.isRunning, let assistant = live.assistantMessageID,
                   let index = fresh.lastIndex(where: { $0.assistantMessageID == assistant }),
                   live.state == .interrupted || live.state == .failed {
                    fresh[index].finish(state: live.state, errorText: live.errorText, now: live.finishedAt ?? live.updatedAt)
                }
                continuation.resume(returning: merge(old: old, fresh: fresh))
            }
        }
    }

    static func openCode(sessionID: String, messages: [OpenCodeMessage], includeDetails: Bool = true) -> [SessionProgress] {
        var result: [SessionProgress] = []
        var group: [OpenCodeMessage] = []
        var request: OpenCodeMessage?
        var index = 0

        func close() {
            defer { group = []; request = nil }
            let assistants = group.filter(\.isAssistant)
            guard let first = assistants.first, let last = assistants.last else { return }
            let start = request?.createdAt ?? first.createdAt
            let end = group.compactMap { $0.completedAt ?? ($0.isIdle ? $0.createdAt : nil) }.max()
            let identity = request?.id ?? "partial:" + first.id
            let final = group.last(where: { $0.isIdle })
            var summary = SessionProgress(sessionID: sessionID, baselineIDs: [], startedAt: start ?? .distantPast)
            summary.turnID = identity
            summary.timingKnown = start != nil && end != nil
            summary.update(messages: group, waitingForPermission: false, now: end ?? start ?? .distantPast, includeDetails: includeDetails)
            summary.assistantMessageID = assistants.last(where: { $0.isVisible })?.id ?? last.id
            let finished = final != nil || (last.isFinished && last.finish != "tool-calls")
            if final?.outcome == "failed" || last.error != nil || last.finish == "error" {
                summary.finish(state: .failed, now: end ?? .distantPast)
            } else if final?.outcome == "interrupted" || final?.outcome == "aborted" {
                summary.finish(state: .interrupted, now: end ?? .distantPast)
            } else if finished {
                summary.finish(state: .finished, now: end ?? .distantPast)
            }
            if !summary.timingKnown { summary.finishedAt = nil }
            result.append(summary)
        }

        // The server returns messages in chronological order. Ignore hidden
        // client signal messages so they cannot split a real model turn.
        while index < messages.count {
            let message = messages[index]
            index += 1
            if message.isUser && !message.isAgentEvent {
                close()
                request = message
            }
            group.append(message)
            if message.isIdle { close() }
        }
        close()
        return result
    }

    static func codexQueued(sessionID: String, turns: [CodexJSON]) async -> [SessionProgress] {
        await withCheckedContinuation { continuation in
            archiveQueue.async { continuation.resume(returning: codex(sessionID: sessionID, turns: turns)) }
        }
    }

    static func codexLiveQueued(sessionID: String, turns: [CodexJSON]) async -> [SessionProgress] {
        await withCheckedContinuation { continuation in
            liveTraceQueue.async { continuation.resume(returning: codex(sessionID: sessionID, turns: turns)) }
        }
    }

    static func codex(sessionID: String, turns: [CodexJSON]) -> [SessionProgress] {
        // These are invocation-local, not shared between archive/live queues.
        // One formatter per format rather than two constructions per timestamp.
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        func date(_ value: Any?) -> Date? {
            timestamp(value, fractional: fractional, plain: plain)
        }
        return turns.enumerated().map { index, turn in
            let identity = turn["id"] as? String ?? "turn:" + String(index)
            let items = turn["items"] as? [CodexJSON] ?? []
            let started = date(turn["startedAt"]) ?? date(turn["createdAt"])
            let ended = date(turn["completedAt"]) ?? date(turn["finishedAt"])
            let running = ["inProgress", "running", "pending", "queued", "stopping"].contains(turn["status"] as? String ?? "")
            let failed = turn["status"] as? String == "failed" || (turn["error"] as? CodexJSON) != nil
            let interrupted = ["interrupted", "cancelled", "aborted"].contains(turn["status"] as? String ?? "")
            var summary = SessionProgress(sessionID: sessionID, baselineIDs: [], startedAt: started ?? .distantPast)
            summary.turnID = identity
            summary.timingKnown = started != nil && (running || ended != nil)
            summary.updatedAt = ended ?? started ?? .distantPast
            summary.steps = []
            let ensembleTeam = turn["openedTeam"] as? String != nil
            summary.reportedModel = ensembleTeam ? nil : ProcessTrace.name(turn["model"] as? String)
            summary.outcomeKnown = running || failed || interrupted || ["completed", "finished", "success"].contains(turn["status"] as? String ?? "")
            for (itemIndex, item) in items.enumerated() {
                let key = item["id"] as? String ?? identity + ":" + String(itemIndex)
                let type = item["type"] as? String ?? ""
                let status = item["status"] as? String ?? ""
                let itemStart = date(item["startedAt"]) ?? date(item["createdAt"])
                let itemEnd = date(item["completedAt"]) ?? date(item["finishedAt"])
                let executing = running && ["inProgress", "running", "pending", "queued", "streaming"].contains(status)
                let exitFailed = type == "commandExecution" && status.isEmpty && ((item["exitCode"] as? Int).map { $0 != 0 } ?? false)
                let itemFailed = ["failed", "error", "declined", "denied", "rejected"].contains(status) || item["success"] as? Bool == false || exitFailed
                let toolName = item["tool"] as? String ?? item["name"] as? String ?? type
                if !ensembleTeam && summary.reportedModel == nil { summary.reportedModel = ProcessTrace.name(item["model"] as? String) }
                if type == "userMessage" || type == "agentCommentary" { continue }
                if type == "agentMessage" {
                    summary.answerCharacters += (item["text"] as? String ?? "").count
                    summary.assistantMessageID = key
                    continue
                }
                var fields = ProcessTrace.codexFields(item: item, type: type, tool: toolName)
                let kind: SessionProgress.Step.Kind
                let title: String
                let icon: String
                switch type {
                case "reasoning":
                    kind = .reasoning; title = "Анализ модели"; icon = "brain.head.profile"
                    summary.reasoningCount += 1
                case "commandExecution":
                    kind = .tool
                    let action = ProcessActionKind.command(item["command"] as? String,
                        nativeActions: item["commandActions"] as? [CodexJSON] ?? item["parsedCmd"] as? [CodexJSON] ?? [])
                    title = action.title; icon = action.icon
                    summary.toolCount += 1
                case "fileChange", "webSearch", "dynamicToolCall", "mcpToolCall", "collabAgentToolCall", "imageView", "imageGeneration", "toolCall":
                    kind = .tool
                    let action: ProcessActionKind
                    switch type {
                    case "fileChange": action = .edit
                    case "webSearch": action = .web
                    case "collabAgentToolCall": action = .subtask
                    case "imageView": action = .imageView
                    case "imageGeneration": action = .image
                    default:
                        let named = ProcessActionKind.named(toolName)
                            ?? (type == "mcpToolCall" ? .mcp : .tool)
                        if named == .terminal {
                            let input = (item["arguments"] as? CodexJSON) ?? (item["input"] as? CodexJSON) ?? [:]
                            action = ProcessActionKind.command(input["command"] as? String ?? input["cmd"] as? String
                                ?? fields.first(where: { $0.kind == .request })?.value)
                        } else { action = named }
                    }
                    title = action.title; icon = action.icon
                    summary.toolCount += 1
                case "ensembleAgentEvent":
                    guard ensembleTeam, ProcessTrace.name(item["openedMember"] as? String) != nil,
                          let phase = item["openedPhase"] as? String else { continue }
                    let identity = EnsembleMemberPresentation.resolve(item: item, turn: turn)
                    let preferred = identity?.name(localize: CatalogLanguage.text)
                    // Older unproven roles stay generic, never guess based on
                    // a native nickname suffix. Keep actual step IDs untouched.
                    let member = preferred.flatMap { ProcessTrace.text($0, limit: 40) == $0 ? $0 : nil }
                        ?? identity?.role.defaultName(localize: CatalogLanguage.text)
                        ?? CatalogLanguage.text("Агент", "Agent", "Агент")
                    let action: String
                    switch phase {
                    case "launch":
                        action = CatalogLanguage.text("Запуск", "Launch", "Запуск"); icon = "person.badge.plus"
                    case "delivery":
                        switch item["openedDelivery"] as? String {
                        case "confirmed": action = CatalogLanguage.text("Запрос принят", "Request confirmed", "Запит прийнято")
                        case "delivered": action = CatalogLanguage.text("Запрос отправлен", "Request delivered", "Запит надіслано")
                        case "pending": action = CatalogLanguage.text("Доставка запроса", "Sending request", "Доставка запиту")
                        case "silent": action = CatalogLanguage.text("Нет подтверждения", "No confirmation", "Немає підтвердження")
                        case "failed": action = CatalogLanguage.text("Ошибка доставки", "Delivery failed", "Помилка доставки")
                        default: continue
                        }
                        icon = "paperplane"
                    case "coordination":
                        action = CatalogLanguage.text("Координация", "Coordination", "Координація"); icon = "bubble.left.and.bubble.right"
                    case "reply":
                        action = CatalogLanguage.text("Ответ", "Reply", "Відповідь"); icon = "bubble.left"
                    case "completion":
                        action = CatalogLanguage.text("Завершение", "Completion", "Завершення"); icon = "checkmark.circle"
                    default: continue
                    }
                    kind = .event
                    title = member + " · " + action
                    fields = [
                        ProcessTrace.field(.agent, member),
                        ProcessTrace.field(.summary, phase == "coordination" ? item["text"] as? String : nil)
                    ].compactMap { $0 }
                case "teamStart":
                    kind = .event
                    if let primary = EnsembleClientObservation.primaryMember(turn),
                       item["members"] as? [String] == [primary] {
                        title = executing
                            ? CatalogLanguage.text("Запуск агента", "Starting agent", "Запуск агента")
                            : itemFailed
                                ? CatalogLanguage.text("Ошибка запуска агента", "Agent launch failed", "Помилка запуску агента")
                                : CatalogLanguage.text("Агент запущен", "Agent started", "Агента запущено")
                        icon = "person"
                    } else {
                        title = executing
                            ? CatalogLanguage.text("Запуск команды", "Starting team", "Запуск команди")
                            : itemFailed
                                ? CatalogLanguage.text("Ошибка запуска команды", "Team launch failed", "Помилка запуску команди")
                                : CatalogLanguage.text("Команда агентов запущена", "Agent team started", "Команду агентів запущено")
                        icon = "person.2"
                    }
                    let members = EnsembleMemberPresentation.startedMembers(item: item, turn: turn)
                    if !members.isEmpty {
                        fields.removeAll { $0.kind == .agent }
                        let names = members.map { $0.name(localize: CatalogLanguage.text) }
                        if let roster = ProcessTrace.field(.agent, names.joined(separator: ", "), limit: 100) {
                            fields.append(roster)
                        }
                    }
                    // Actual gateway observations only. Not inferred model
                    // latency, not estimated progress, and no raw secrets.
                    if let latency = ensembleTimingDescription(turn),
                       let detail = ProcessTrace.field(.summary, latency, limit: 1200) {
                        fields.append(detail)
                    }
                case "plan": kind = .event; title = "План работы"; icon = "checklist"
                case "enteredReviewMode", "exitedReviewMode": kind = .event; title = "Проверка кода"; icon = "checkmark.seal"
                case "contextCompaction": kind = .event; title = "Сжатие контекста"; icon = "arrow.down.right.and.arrow.up.left"
                default:
                    continue
                }
                let state = ProcessTrace.outcome(status, executing: executing, failed: itemFailed)
                summary.steps.append(.init(id: key, kind: kind, title: title, subtitle: ProcessTrace.preview(fields), detail: nil,
                    icon: icon, startedAt: itemStart, finishedAt: itemEnd,
                    isRunning: state == .running, isFailed: state == .failed, fields: fields, outcome: state))
            }
            if let error = turn["error"], let field = ProcessTrace.field(.error, ProcessTrace.display(error)) {
                summary.steps.append(.init(id: identity + ":failure", kind: .event, title: "Ошибка модели",
                    subtitle: nil, detail: nil, icon: "exclamationmark.triangle", startedAt: nil, finishedAt: nil,
                    isRunning: false, isFailed: true, fields: [field], outcome: .failed))
            }
            if summary.steps.isEmpty && running {
                summary.steps.append(.init(id: identity + ":request", kind: .request,
                    title: "Запрос отправлен", subtitle: nil, detail: nil, icon: "paperplane.fill",
                    startedAt: started, finishedAt: nil, isRunning: false, isFailed: false))
            }
            if !running {
                summary.finish(state: failed ? .failed : (interrupted ? .interrupted : .finished),
                               now: ended ?? started ?? .distantPast)
            }
            if !summary.timingKnown { summary.finishedAt = nil }
            return summary
        }
    }

    private static func ensembleTimingDescription(_ turn: CodexJSON) -> String? {
        let measurements = EnsembleClientObservation.latencyMeasurements(turn)
        guard !measurements.isEmpty else { return nil }
        let elapsedHeader = CatalogLanguage.text("Наблюдения шлюза, не время модели", "Gateway observations, not model latency", "Спостереження шлюзу, не час моделі")
        func label(_ key: String) -> String {
            switch key {
            case "preflightMs": return CatalogLanguage.text("Проверки перед запуском", "Preflight duration", "Перевірки перед запуском")
            case "instructionsMs": return CatalogLanguage.text("Подготовка инструкций", "Instructions duration", "Підготовка інструкцій")
            case "launchRequestMs": return CatalogLanguage.text("Ответ на запрос запуска", "Launch request duration", "Відповідь на запит запуску")
            case "formationReceiptObservedMs": return CatalogLanguage.text("Запуск подтверждён от начала", "Launch confirmed since start", "Запуск підтверджено від початку")
            case "firstSnapshotObservedMs": return CatalogLanguage.text("Первое состояние от начала", "First snapshot since start", "Перший стан від початку")
            case "firstDeliveryObservedMs": return CatalogLanguage.text("Первая доставка от начала", "First delivery since start", "Перша доставка від початку")
            case "firstMemberFeedObservedMs": return CatalogLanguage.text("Первое сообщение агента от начала", "First member feed since start", "Перше повідомлення агента від початку")
            case "firstUserReplyObservedMs": return CatalogLanguage.text("Первый ответ пользователю от начала", "First user reply since start", "Перша відповідь користувачу від початку")
            case "completionObservedMs": return CatalogLanguage.text("Завершение от начала", "Completion since start", "Завершення від початку")
            default: return ""
            }
        }
        let lines = measurements.map { observation in
            let value = observation.milliseconds
            let unit = value < 1000 ? CatalogLanguage.text("мс", "ms", "мс") : CatalogLanguage.text("с", "s", "с")
            let amount = value < 1000 ? String(value) : String(format: "%.1f", Double(value) / 1000)
            return label(observation.key) + ": " + amount + " " + unit
        }
        return ([elapsedHeader] + lines).joined(separator: "\n")
    }

    /// Codex returns Unix timestamps only on server versions supporting them.
    /// Do not invent completion timestamps or elapsed durations on older ones.
    private static func timestamp(_ value: Any?, fractional: ISO8601DateFormatter, plain: ISO8601DateFormatter) -> Date? {
        if let text = value as? String {
            return fractional.date(from: text) ?? plain.date(from: text)
        }
        guard let n = value as? NSNumber else { return nil }
        let seconds = n.doubleValue
        guard seconds.isFinite, seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: seconds > 10_000_000_000 ? seconds / 1000 : seconds)
    }

    /// Retain previous turns even if a later history fetch is limited to the
    /// latest messages. A partial leading turn shares its assistant identity
    /// with the existing record, so it must not erase earlier steps.
    static func merge(old: [SessionProgress], fresh: [SessionProgress]) -> [SessionProgress] {
        var merged = old
        var turns: [String: Int] = [:]
        var assistants: [String: Int] = [:]
        func index(_ summary: SessionProgress, at offset: Int) {
            if turns[summary.id] == nil { turns[summary.id] = offset }
            if let assistant = summary.assistantMessageID, assistants[assistant] == nil {
                assistants[assistant] = offset
            }
        }
        for (offset, summary) in merged.enumerated() { index(summary, at: offset) }
        for summary in fresh {
            var incoming = summary
            let byTurn = turns[summary.id]
            let byAssistant = summary.assistantMessageID.flatMap { assistants[$0] }
            // Match the earliest index just like the original OR predicate,
            // even when the two IDs point to different existing records.
            let match = [byTurn, byAssistant].compactMap { $0 }.min()
            if let match {
                let existing = merged[match]
                if incoming.id.hasPrefix("partial:"), !existing.id.hasPrefix("partial:") {
                    if incoming.steps.count < existing.steps.count { continue }
                    incoming.turnID = existing.turnID
                }
                if existing.state != .running && incoming.state == .running { continue }
                // Preserve a locally observed interruption if the server's
                // final history later reports only a completed tool/answer.
                if existing.state == .interrupted && incoming.state == .finished {
                    incoming.finish(state: .interrupted, now: existing.finishedAt ?? existing.updatedAt)
                }
                // If the later payload lacks detail fields, keep the prior
                // observed record of the same event, never fabricate data.
                let previousSteps = Dictionary(existing.steps.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                for offset in incoming.steps.indices {
                    let prior = previousSteps[incoming.steps[offset].id]
                    if incoming.steps[offset].evidence.allSatisfy(\.isArchiveSafe), let prior,
                       prior.evidence.contains(where: { !$0.isArchiveSafe }) {
                        incoming.steps[offset].fields = prior.fields
                    }
                }
                merged[match] = incoming
                // Rare identity corrections can invalidate a first-index
                // mapping. Rebuild then, rather than ignoring a duplicate ID.
                if existing.id != incoming.id || existing.assistantMessageID != incoming.assistantMessageID {
                    turns.removeAll(keepingCapacity: true)
                    assistants.removeAll(keepingCapacity: true)
                    for (offset, summary) in merged.enumerated() { index(summary, at: offset) }
                }
            } else {
                index(incoming, at: merged.count)
                merged.append(incoming)
            }
        }
        return merged
    }

    private static func metadataOnly(_ summary: SessionProgress) -> SessionProgress {
        var copy = summary
        copy.baselineIDs = []
        copy.errorText = nil
        copy.detail = nil
        copy.reportedModel = ProcessTrace.name(summary.reportedModel)
        copy.steps = summary.steps.map { step in
            // No text from prompts, commands, tool args/output, reasoning or errors.
            SessionProgress.Step(id: step.id, kind: step.kind, title: step.title,
                subtitle: nil, detail: nil, icon: step.icon,
                startedAt: step.startedAt == Date.distantPast ? nil : step.startedAt,
                finishedAt: step.finishedAt == Date.distantPast ? nil : step.finishedAt,
                isRunning: step.isRunning, isFailed: step.isFailed,
                fields: step.evidence.filter(\.isArchiveSafe),
                outcome: step.outcome)
        }
        return copy
    }

    private static func url(backend: String, server: String, sessionID: String) -> URL? {
        guard !server.isEmpty, !sessionID.isEmpty else { return nil }
        let key = SHA256.hash(data: Data([backend, server, sessionID].joined(separator: "\u{1F}").utf8))
            .map { String(format: "%02x", $0) }.joined()
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("process-history", isDirectory: true).appendingPathComponent(key + ".json")
    }

    static func load(backend: String, server: String, sessionID: String) -> [SessionProgress] {
        guard let url = url(backend: backend, server: server, sessionID: sessionID),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([SessionProgress].self, from: data)) ?? []
    }

    static func save(_ history: [SessionProgress], backend: String, server: String, sessionID: String) {
        guard let url = url(backend: backend, server: server, sessionID: sessionID),
              let data = try? JSONEncoder().encode(history.map(metadataOnly)) else { return }
        do {
            let parent = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
            // The archive is a local cache of server history; keep it out of device backups.
            var directory = parent
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? directory.setResourceValues(values)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
        } catch {
            // Chat history is still usable from the server when storage is unavailable.
        }
    }

    static func remove(backend: String, server: String, sessionID: String) {
        archiveQueue.async {
            guard let url = url(backend: backend, server: server, sessionID: sessionID) else { return }
            try? FileManager.default.removeItem(at: url)
        }
    }
}
