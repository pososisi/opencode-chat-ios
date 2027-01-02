import Foundation

/// Durable mode is conversation-scoped, never a global preference. A first
/// recording sent as text, or an arbitrary audio attachment, is not a trigger.
enum AgentVoiceReplyPolicy {
    static let maximumCharacters = 4_000
    static func shouldActivate(actualVoice: Bool, authoritativeEmpty: Bool) -> Bool {
        actualVoice && authoritativeEmpty
    }

    /// Never speak internal markers, URLs, source code or a truncated
    /// substitute for a reply. Code/link-bearing responses retain their text.
    static func speechText(_ raw: String) -> String? {
        guard raw.unicodeScalars.count <= maximumCharacters,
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
    var speechText: String? {
        guard isFinal, !messageID.isEmpty, messageID.utf8.count <= 1024 else { return nil }
        return AgentVoiceReplyPolicy.speechText(text)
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

    mutating func reserve(_ candidate: AgentVoiceReplyCandidate) -> Bool {
        guard candidate.speechText != nil,
              !baselineAssistantIDs.contains(candidate.messageID),
              !attemptedMessageIDs.contains(candidate.messageID),
              attemptedMessageIDs.count < 8192 else { return false }
        attemptedMessageIDs.insert(candidate.messageID)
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
        guard candidate.speechText != nil, attemptedMessageIDs.contains(candidate.messageID),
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
