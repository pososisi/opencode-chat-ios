import Foundation
import CryptoKit

/// Process archives store only generated labels, counts and timestamps. The
/// transcript stays on its own server: no requests, arguments, outputs or
/// reasoning text are copied into this device's process archive.
enum ProcessHistory {
    private static let archiveQueue = DispatchQueue(label: "openedchat.process-history", qos: .utility)

    static func archiveOpenCode(messages: [OpenCodeMessage], live: SessionProgress?, server: String,
                                sessionID: String, storageID: String) {
        archiveQueue.async {
            var fresh = openCode(sessionID: sessionID, messages: messages)
            if let live, !live.isRunning,
               let id = live.assistantMessageID,
               let index = fresh.lastIndex(where: { $0.assistantMessageID == id }),
               live.state == .interrupted || live.state == .failed {
                fresh[index].finish(state: live.state, now: live.finishedAt ?? live.updatedAt)
            }
            let old = load(backend: "opencode", server: server, sessionID: storageID)
            let merged = merge(old: old, fresh: fresh)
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
            save(history, backend: backend, server: server, sessionID: sessionID)
        }
    }

    static func openCode(sessionID: String, messages: [OpenCodeMessage]) -> [SessionProgress] {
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
            summary.update(messages: group, waitingForPermission: false, now: end ?? start ?? .distantPast)
            summary.assistantMessageID = assistants.last(where: { $0.isVisible })?.id ?? last.id
            let finished = final != nil || (last.isFinished && last.finish != "tool-calls")
            if last.isTerminalError || final?.outcome == "failed" {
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

    static func codex(sessionID: String, turns: [CodexJSON]) -> [SessionProgress] {
        turns.enumerated().map { index, turn in
            let identity = turn["id"] as? String ?? "turn:" + String(index)
            let items = turn["items"] as? [CodexJSON] ?? []
            let started = date(turn["startedAt"]) ?? date(turn["createdAt"])
            let ended = date(turn["completedAt"]) ?? date(turn["finishedAt"])
            let running = turn["status"] as? String == "inProgress"
            let failed = turn["status"] as? String == "failed" || (turn["error"] as? CodexJSON) != nil
            let interrupted = ["interrupted", "cancelled", "aborted"].contains(turn["status"] as? String ?? "")
            var summary = SessionProgress(sessionID: sessionID, baselineIDs: [], startedAt: started ?? .distantPast)
            summary.turnID = identity
            summary.timingKnown = started != nil && (running || ended != nil)
            summary.updatedAt = ended ?? started ?? .distantPast
            summary.steps = []
            for (itemIndex, item) in items.enumerated() {
                let key = item["id"] as? String ?? identity + ":" + String(itemIndex)
                let type = item["type"] as? String ?? ""
                let status = item["status"] as? String ?? ""
                let itemStart = date(item["startedAt"]) ?? date(item["createdAt"])
                let itemEnd = date(item["completedAt"]) ?? date(item["finishedAt"])
                let executing = running && ["inProgress", "running"].contains(status)
                let itemFailed = ["failed", "error", "declined"].contains(status)
                let kind: SessionProgress.Step.Kind
                let title: String
                let icon: String
                switch type {
                case "userMessage":
                    kind = .request; title = "Запрос отправлен"; icon = "paperplane.fill"
                case "agentMessage":
                    kind = .answer; title = running ? "Пишу ответ…" : "Ответ готов"; icon = "text.bubble"
                    summary.answerCharacters += (item["text"] as? String ?? "").count
                    summary.assistantMessageID = key
                case "reasoning":
                    kind = .reasoning; title = "Размышление"; icon = "brain.head.profile"
                    summary.reasoningCount += 1
                case "commandExecution":
                    kind = .tool; title = "Выполняю команду"; icon = "terminal"
                    summary.toolCount += 1
                case "fileChange":
                    kind = .tool; title = "Редактирую код"; icon = "square.and.pencil"
                    summary.toolCount += 1
                case "webSearch":
                    kind = .tool; title = "Поиск в интернете"; icon = "globe"
                    summary.toolCount += 1
                case "dynamicToolCall":
                    kind = .tool
                    switch item["tool"] as? String {
                    case "opened_generate_image": title = "Генерация изображения"; icon = "photo"
                    case "opened_web_search", "opened_research_search": title = "Поиск в интернете"; icon = "globe"
                    case "opened_browser", "mcp__steel__opened_browser": title = "Браузер Steel"; icon = "safari"
                    case "opened_design": title = "Генерация дизайна"; icon = "paintbrush"
                    case "xtool_build": title = "Сборка приложений"; icon = "hammer"
                    default: title = "Инструмент"; icon = "wrench.and.screwdriver"
                    }
                    summary.toolCount += 1
                case "mcpToolCall", "collabAgentToolCall", "imageView", "imageGeneration", "toolCall":
                    kind = .tool; title = "Инструмент"; icon = "wrench.and.screwdriver"
                    summary.toolCount += 1
                case "plan", "enteredReviewMode", "exitedReviewMode", "contextCompaction":
                    kind = .event; title = "Событие"; icon = "checklist"
                default:
                    continue
                }
                summary.steps.append(.init(id: key, kind: kind, title: title, subtitle: nil, detail: nil,
                    icon: icon, startedAt: itemStart, finishedAt: itemEnd,
                    isRunning: executing, isFailed: itemFailed))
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

    /// Codex returns Unix timestamps only on server versions supporting them.
    /// Do not invent completion timestamps or elapsed durations on older ones.
    private static func date(_ value: Any?) -> Date? {
        if let text = value as? String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: text) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: text)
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
        for summary in fresh {
            var incoming = metadataOnly(summary)
            let match = merged.firstIndex {
                $0.id == summary.id || (summary.assistantMessageID != nil && $0.assistantMessageID == summary.assistantMessageID)
            }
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
                    incoming = metadataOnly(incoming)
                }
                merged[match] = incoming
            } else {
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
        copy.steps = summary.steps.map { step in
            // No text from prompts, commands, tool args/output, reasoning or errors.
            SessionProgress.Step(id: step.id, kind: step.kind, title: step.title,
                subtitle: nil, detail: nil, icon: step.icon,
                startedAt: step.startedAt == Date.distantPast ? nil : step.startedAt,
                finishedAt: step.finishedAt == Date.distantPast ? nil : step.finishedAt,
                isRunning: step.isRunning, isFailed: step.isFailed)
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
