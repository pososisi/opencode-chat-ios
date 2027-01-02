import Foundation

@main struct Tests {
    static func main() throws {
        func require(_ condition: @autoclosure () -> Bool, _ message: String) {
            precondition(condition(), message)
        }
        require(AgentVoiceReplyPolicy.shouldActivate(actualVoice: true, authoritativeEmpty: true), "first real recording")
        require(!AgentVoiceReplyPolicy.shouldActivate(actualVoice: false, authoritativeEmpty: true), "text-only is not a trigger")
        require(!AgentVoiceReplyPolicy.shouldActivate(actualVoice: true, authoritativeEmpty: false), "existing context")
        var mode = AgentVoiceReplyMode(baselineAssistantIDs: ["old"])
        let reply = AgentVoiceReplyCandidate(messageID: "answer", text: "Привет! Как дела?", isFinal: true)
        require(!mode.reserve(AgentVoiceReplyCandidate(messageID: "old", text: "Old", isFinal: true)), "baseline excluded")
        require(!mode.reserve(AgentVoiceReplyCandidate(messageID: "answer", text: "Partial", isFinal: false)), "partial excluded")
        require(mode.reserve(reply), "final once")
        require(!mode.reserve(reply), "snapshot replay")
        let persisted = try JSONEncoder().encode(mode)
        var reopened = try JSONDecoder().decode(AgentVoiceReplyMode.self, from: persisted)
        reopened.recoverInterruptedAttempts()
        require(!reopened.reserve(reply), "crashed in-flight must not auto retry")
        require(reopened.failedMessageIDs.contains("answer"), "crashed explicit retry")
        require(reopened.reserveExplicitRetry(reply), "explicit retry")
        require(!reopened.reserveExplicitRetry(reply), "duplicate retry")
        reopened.markSucceeded("answer")
        require(!reopened.reserve(reply), "success not generated again")
        require(!reopened.reserveExplicitRetry(reply), "success not retryable")
        let other = AgentVoiceReplyCandidate(messageID: "other", text: "Hello", isFinal: true)
        require(reopened.reserve(other), "next final")
        reopened.markFailed("other")
        require(reopened.proposeSetup(messageID: "other", language: "en"), "single setup")
        require(!reopened.proposeSetup(messageID: "answer"), "no repeated setup")
        require(reopened.offer?.messageID == "other", "offer scoped to original response")
        require(AgentVoiceReplyPolicy.speechText("  **Привет!**  ") == "Привет!", "format cleaned")
        require(AgentVoiceReplyPolicy.speechText("https://example.org") == nil, "retain links visibly")
        require(AgentVoiceReplyPolicy.speechText(String(repeating: "a", count: 4001)) == nil, "never truncate")
        require(AgentVoiceReplyPolicy.speechText("sk-abcdefghijklmno") == nil, "no likely secret read aloud")
        require(AgentVoiceReplyPolicy.speechText("A " + String(UnicodeScalar(96)!) + "code") == nil, "retain code visibly")
        let text = "Привет! Як справи? This is a voice reply."
        let chunks = AgentVoiceReplyPolicy.chunks(text, limit: 16)
        require(chunks.allSatisfy { !$0.isEmpty && $0.count <= 16 }, "bounded chunking")
        require(chunks.joined(separator: " ") == text, "no omitted speech")
        print("Agent voice reply mode: first actual voice only, terminal once, persisted interrupted explicit retry, one offer, protected text and intact chunks.")
    }
}
