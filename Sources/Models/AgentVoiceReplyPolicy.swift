import Foundation

/// Durable mode is conversation-scoped, never a global preference. A first
/// recording sent as text, or an arbitrary audio attachment, is not a trigger.
enum AgentVoiceReplyPolicy {
    static let maximumCharacters = 4_000
    static func shouldActivate(actualVoice: Bool, authoritativeEmpty: Bool) -> Bool {
        actualVoice && authoritativeEmpty
    }

    /// A complete, standalone final assistant message is the only executable
    /// speech command. U+2060 marks a visible example, never a request.
    static let literalPrefix = "\u{2060}"
    static let commandProviders = Set(["auto", "system", "voicestudio", "supertonic",
        "openai", "elevenlabs", "azurespeech", "groq", "speechmatics", "deepgram"])
    static func isLiteral(_ raw: String) -> Bool {
        raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(literalPrefix)
    }

    static func containsCommandSyntax(_ raw: String) -> Bool {
        // Unknown providers and examples must never fall back to automatic speech.
        guard raw.localizedCaseInsensitiveContains("-speech") else { return false }
        if commandProviders.contains(where: { raw.localizedCaseInsensitiveContains($0 + "-speech") }) { return true }
        return raw.range(of: #"(?i)[a-z][a-z0-9-]*-speech\s*['‘’]"#, options: .regularExpression) != nil
    }

    struct Command: Equatable {
        let provider: String
        let text: String
    }

    static func command(_ raw: String) -> Command? {
        guard raw.utf8.count <= 16_100, raw.contains("-speech"), !isLiteral(raw),
              raw.first.map({ !$0.isWhitespace }) == true else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let separator = value.range(of: "-speech"), separator.lowerBound > value.startIndex else { return nil }
        let provider = String(value[..<separator.lowerBound])
        guard commandProviders.contains(provider) else { return nil }
        let quoted = value[separator.upperBound...]
        guard let start = quoted.first, ["'", "‘", "’"].contains(start) else { return nil }
        let end: Character = start == "‘" ? "’" : start
        var payload = ""
        var escaped = false
        let body = quoted.dropFirst()
        for index in body.indices {
            let character = body[index]
            if escaped {
                guard character == end || character == "\\" else { return nil }
                payload.append(character)
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if character == end {
                // Do not execute a command inside prose, a code example, or a
                // list of commands, even if it has a valid opening delimiter.
                guard body.index(after: index) == body.endIndex,
                      !containsCommandSyntax(payload), let text = speechText(payload) else { return nil }
                return Command(provider: provider, text: text)
            } else {
                payload.append(character)
            }
        }
        return nil
    }

    /// The agent's text remains on the server for context. On screen a valid
    /// command shows its actual words until replaced by one playable note;
    /// escaped examples are shown verbatim without the invisible prefix.
    static func displayText(_ raw: String, isFinal: Bool = true, fallback: String? = nil) -> String {
        if isLiteral(raw) {
            var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            text.removeFirst()
            return text
        }
        if !isFinal, commandProviders.contains(where: { raw.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix($0 + "-speech") }) {
            return ""
        }
        return command(raw)?.text ?? fallback ?? raw
    }

    /// Managed engines can report an intermediate assistant message followed by
    /// more tool work. Do not select the last *eligible* earlier response. A
    /// non-final or empty last assistant item blocks any preceding command;
    /// tool/command/file actions after prose block it too. Ensemble feed events
    /// are metadata, not work after the public reply: require recipient proof
    /// or the explicit team summary, and ignore unaddressed coordination rows.
    static func finalManagedAssistantID(items: [[String: Any]], turnID: String, ensemble: Bool) -> String? {
        let workTypes: Set<String> = ["commandExecution", "dynamicToolCall", "toolCall", "mcpToolCall", "fileChange",
            "reasoning", "webSearch", "webSearchCall", "browserToolCall", "collabToolCall", "collabAgentToolCall",
            "imageGeneration", "contextCompaction", "plan", "userMessage"]
        var publicReplies = Set<String>()
        if ensemble {
            for item in items where item["type"] as? String == "ensembleAgentEvent" && item["openedPhase"] as? String == "reply" {
                if let id = item["id"] as? String, id.hasSuffix("-event") { publicReplies.insert(String(id.dropLast(6))) }
            }
        }
        for item in items.reversed() {
            guard let type = item["type"] as? String else { continue }
            if type == "agentMessage" {
                guard let id = item["id"] as? String, !id.isEmpty else { return nil }
                if ensemble, id != turnID + "-summary", !publicReplies.contains(id) { continue }
                guard item["phase"] == nil || item["phase"] is NSNull || ["final_answer", "final", "answer"].contains(item["phase"] as? String ?? ""),
                      let text = item["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return id
            }
            if workTypes.contains(type) { return nil }
        }
        return nil
    }

    static func candidateText(raw: String, processed: String) -> String {
        isLiteral(raw) || containsCommandSyntax(raw) ? raw : processed
    }

    /// Never speak internal markers, URLs, source code or a truncated
    /// substitute for a reply. Code/link-bearing responses retain their text.
    static func speechText(_ raw: String) -> String? {
        guard !isLiteral(raw), !containsCommandSyntax(raw),
              raw.unicodeScalars.count <= maximumCharacters,
              raw.utf8.count <= 16_000,
              !raw.unicodeScalars.contains(where: { $0.value == 96 }),
              !raw.contains("~~~"), !raw.contains("[["), !raw.contains("]]"),
              !raw.localizedCaseInsensitiveContains("http://"),
              !raw.localizedCaseInsensitiveContains("https://"),
              !raw.contains("]("),
              raw.range(of: "(?i)(?:sk-[A-Za-z0-9_-]{12,}|gsk_[A-Za-z0-9_-]{12,}|gh[pousr]_[A-Za-z0-9_-]{12,}|AIza[A-Za-z0-9_-]{20,}|Bearer\\s+\\S{16,}|-----BEGIN [A-Z ]+PRIVATE KEY-----)", options: .regularExpression) == nil else { return nil }
        let text = raw
            .replacingOccurrences(of: "(?m)^\\s{0,3}#{1,6}\\s+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "(?m)^\\s*[-+*]\\s+", with: "", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.rangeOfCharacter(from: .alphanumerics) != nil else { return nil }
        return text
    }

    /// Plan distinct eligible provider routes once before synthesis. A named
    /// command uses only its exact route. A misbehaving resolver that returns
    /// an already excluded provider cannot create an unbounded retry loop.
    static func fallbackRoutes<Provider: Hashable, Route>(initial: Route, allowFallback: Bool, limit: Int,
        provider: (Route) -> Provider, next: (Set<Provider>) -> Route?) -> [Route] {
        guard allowFallback, limit > 1 else { return [initial] }
        var routes = [initial]
        var excluded: Set<Provider> = [provider(initial)]
        while routes.count < limit, let route = next(excluded), excluded.insert(provider(route)).inserted {
            routes.append(route)
        }
        return routes
    }

    /// Recognition only of the containers accepted by the local merger.
    /// A nonempty HTTP success body may still contain JSON/HTML or an empty
    /// header rather than audio. Reject it as a provider response failure
    /// before local export; native decoding separately validates actual frames.
    static func audioContainerExtension(_ data: Data) -> String? {
        if data.count > 44, data.starts(with: Data("RIFF".utf8)),
           data.dropFirst(8).prefix(4) == Data("WAVE".utf8) { return "wav" }
        // CAF begins with an eight-byte file header and at least one
        // 12-byte chunk header; neither header alone is playable audio.
        if data.count > 20, data.starts(with: Data("caff".utf8)) { return "caf" }
        return nil
    }

    /// All text must be included; never truncate paid provider requests into a
    /// misleading short audio bubble. Chunk only at safe character boundaries.
    static func chunks(_ text: String, limit: Int) -> [String] {
        guard limit > 0 else { return [] }
        var remaining = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var chunks: [String] = []
        while !remaining.isEmpty {
            if remaining.count <= limit { chunks.append(remaining); break }
            let boundary = remaining.index(remaining.startIndex, offsetBy: limit)
            let prefix = remaining[..<boundary]
            let start = remaining.index(remaining.startIndex, offsetBy: max(0, limit / 2))
            let end = remaining[start..<boundary]
            let split = end.lastIndex(where: { ".!?…;".contains($0) }).map { remaining.index(after: $0) }
                ?? prefix.lastIndex(where: { $0.isWhitespace }) ?? boundary
            let cut = split == remaining.startIndex ? boundary : split
            let chunk = String(remaining[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !chunk.isEmpty { chunks.append(chunk) }
            remaining = String(remaining[cut...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return chunks
    }
}

struct AgentVoiceReplyCandidate: Equatable {
    let messageID: String
    let text: String
    let isFinal: Bool
    var turnID: String? = nil
    var command: AgentVoiceReplyPolicy.Command? {
        guard isFinal, !messageID.isEmpty, messageID.utf8.count <= 1024 else { return nil }
        return AgentVoiceReplyPolicy.command(text)
    }
    var speechText: String? {
        guard isFinal, !messageID.isEmpty, messageID.utf8.count <= 1024 else { return nil }
        return command?.text ?? AgentVoiceReplyPolicy.speechText(text)
    }
}

struct AgentVoiceOffer: Codable, Equatable, Identifiable {
    let messageID: String
    var language: String? = nil
    var id: String { messageID }
}

/// A queued/started request is persisted *before* synthesis. An interrupted or
/// failed paid request is never automatically submitted a second time.
struct AgentVoiceReplyMode: Codable, Equatable {
    var baselineAssistantIDs: Set<String>
    var attemptedMessageIDs: Set<String> = []
    var failedMessageIDs: Set<String> = []
    var pendingMessageIDs: Set<String> = []
    var offer: AgentVoiceOffer? = nil
    // Optional so prior journals decode as automatic voice conversations.
    var automaticReplies: Bool? = nil
    // Commands are armed only after an authoritative baseline on a new send;
    // old voice journals and imported history cannot trigger new syntax.
    var authorizedCommandTurns: Set<String>? = nil

    mutating func prepareCommands(baseline: Set<String>, turnID: String) {
        guard !turnID.isEmpty, turnID.utf8.count <= 1024 else { return }
        var turns = authorizedCommandTurns ?? []
        guard turns.count < 8192 else { return }
        turns.insert(turnID)
        authorizedCommandTurns = turns
        baselineAssistantIDs.formUnion(baseline.subtracting(attemptedMessageIDs))
    }

    /// A final non-speech or malformed response closes the accepted command
    /// turn too. A later edit/replayed snapshot cannot turn it into a command.
    mutating func consumeFinalWithoutSpeech(_ candidate: AgentVoiceReplyCandidate) -> Bool {
        guard candidate.isFinal, let turnID = candidate.turnID,
              authorizedCommandTurns?.remove(turnID) != nil else { return false }
        return true
    }

    private func allows(_ candidate: AgentVoiceReplyCandidate) -> Bool {
        if candidate.command != nil {
            return candidate.turnID.map { authorizedCommandTurns?.contains($0) == true } == true
                || attemptedMessageIDs.contains(candidate.messageID)
        }
        return automaticReplies != false
    }

    mutating func reserve(_ candidate: AgentVoiceReplyCandidate) -> Bool {
        guard allows(candidate), candidate.speechText != nil,
              !baselineAssistantIDs.contains(candidate.messageID),
              !attemptedMessageIDs.contains(candidate.messageID),
              attemptedMessageIDs.count < 8192 else { return false }
        attemptedMessageIDs.insert(candidate.messageID)
        if let turnID = candidate.turnID { authorizedCommandTurns?.remove(turnID) }
        pendingMessageIDs.insert(candidate.messageID)
        return true
    }

    mutating func markFailed(_ messageID: String) {
        guard attemptedMessageIDs.contains(messageID) else { return }
        failedMessageIDs.insert(messageID)
        pendingMessageIDs.remove(messageID)
    }

    mutating func markSucceeded(_ messageID: String) {
        pendingMessageIDs.remove(messageID)
        failedMessageIDs.remove(messageID)
    }

    mutating func recoverInterruptedAttempts() {
        failedMessageIDs.formUnion(pendingMessageIDs)
        pendingMessageIDs.removeAll()
    }

    mutating func reserveExplicitRetry(_ candidate: AgentVoiceReplyCandidate) -> Bool {
        guard allows(candidate), candidate.speechText != nil, attemptedMessageIDs.contains(candidate.messageID),
              failedMessageIDs.contains(candidate.messageID), !baselineAssistantIDs.contains(candidate.messageID) else { return false }
        failedMessageIDs.remove(candidate.messageID)
        pendingMessageIDs.insert(candidate.messageID)
        return true
    }

    @discardableResult
    mutating func proposeSetup(messageID: String, language: String? = nil) -> Bool {
        guard offer == nil, attemptedMessageIDs.contains(messageID) else { return false }
        offer = AgentVoiceOffer(messageID: messageID, language: language)
        return true
    }
}
