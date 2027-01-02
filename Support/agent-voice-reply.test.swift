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
        let plainCommand = "voicestudio-speech’Привет, как дела?’"
        let command = AgentVoiceReplyPolicy.command(plainCommand)
        require(command == .init(provider: "voicestudio", text: "Привет, как дела?"), "right-curly command")
        require(AgentVoiceReplyPolicy.command("auto-speech‘П’ять’") == nil, "unescaped interior closing delimiter")
        require(AgentVoiceReplyPolicy.command("supertonic-speech‘П'ять’")?.text == "П'ять", "Ukrainian apostrophe with curly delimiters")
        require(AgentVoiceReplyPolicy.command("auto-speech'It\\'s good'")?.text == "It's good", "escaped straight apostrophe")
        let literal = AgentVoiceReplyPolicy.literalPrefix + plainCommand
        require(AgentVoiceReplyPolicy.command(literal) == nil, "literal prefix disarms")
        require(AgentVoiceReplyPolicy.speechText(literal) == nil, "literal prefix disarms auto mode")
        require(AgentVoiceReplyPolicy.displayText(literal) == plainCommand, "literal prefix invisible")
        require(AgentVoiceReplyPolicy.displayText(plainCommand) == command?.text, "visible command payload")
        require(AgentVoiceReplyPolicy.displayText("voicestudio-speech’Привет", isFinal: false).isEmpty, "partial code not exposed")
        for bad in ["voicestudio-speech''", "voicestudio-speech’ ’", "voicestudio-speech’!!!’",
                    "voicestudio-speech’partial", "nonexistent-speech'Hello'", "    "+plainCommand,
                    "`"+plainCommand+"`", "> "+plainCommand, "Example: "+plainCommand,
                    plainCommand+" and other text", "voicestudio-speech'auto-speech’Nested’'",
                    "voicestudio-speech'https://example.com'", "voicestudio-speech'sk-thisisasecretkey123'"] {
            require(AgentVoiceReplyPolicy.command(bad) == nil, "unsafe command: "+bad)
            require(AgentVoiceReplyPolicy.speechText(bad) == nil, "unsafe auto candidate: "+bad)
        }
        let candidate = AgentVoiceReplyCandidate(messageID: "command-answer", text: plainCommand, isFinal: true, turnID: "accepted")
        var commandOnly = AgentVoiceReplyMode(baselineAssistantIDs: ["history"], automaticReplies: false)
        require(!commandOnly.reserve(candidate), "never execute historical/unarmed command")
        commandOnly.prepareCommands(baseline: ["history"], turnID: "accepted")
        require(!commandOnly.reserve(AgentVoiceReplyCandidate(messageID: "other", text: plainCommand, isFinal: true, turnID: "remote")), "other turn cannot trigger")
        require(!commandOnly.reserve(AgentVoiceReplyCandidate(messageID: "history", text: plainCommand, isFinal: true, turnID: "accepted")), "historical candidate blocked despite baseline turn")
        require(!commandOnly.reserve(AgentVoiceReplyCandidate(messageID: "partial", text: plainCommand, isFinal: false, turnID: "accepted")), "stream never executes")
        require(!commandOnly.reserve(reply), "ordinary text remains text in command-only chat")
        require(commandOnly.reserve(candidate), "accepted explicit provider command once")
        require(!commandOnly.reserve(AgentVoiceReplyCandidate(messageID: "duplicate-new-id", text: plainCommand, isFinal: true, turnID: "accepted")), "one command per turn")
        require(!commandOnly.reserve(candidate), "duplicate snapshot")
        let saved = try JSONEncoder().encode(commandOnly)
        var decoded = try JSONDecoder().decode(AgentVoiceReplyMode.self, from: saved)
        decoded.recoverInterruptedAttempts()
        require(decoded.reserveExplicitRetry(candidate), "explicit retry persists")
        require(!decoded.reserveExplicitRetry(candidate), "one retry at a time")
        commandOnly.prepareCommands(baseline: [], turnID: "literal-turn")
        let literalCandidate = AgentVoiceReplyCandidate(messageID: "literal-answer", text: literal, isFinal: true, turnID: "literal-turn")
        require(!commandOnly.reserve(literalCandidate), "literal no audio")
        require(commandOnly.consumeFinalWithoutSpeech(literalCandidate), "literal consumes exact turn")
        require(!commandOnly.reserve(AgentVoiceReplyCandidate(messageID: "edited-literal", text: plainCommand, isFinal: true, turnID: "literal-turn")), "final literal cannot later trigger")
        var legacyAutomatic = AgentVoiceReplyMode(baselineAssistantIDs: [])
        require(!legacyAutomatic.reserve(candidate), "legacy automatic journal cannot reinterpret historical commands")
        require(legacyAutomatic.reserve(reply), "legacy automatic remains active")
        require(AgentVoiceReplyPolicy.displayText("Example: "+plainCommand+"[[internal]]", fallback: "Example: "+plainCommand) == "Example: "+plainCommand, "invalid mixed text does not reveal otherwise hidden markers")
        let user: [String: Any] = ["type":"userMessage", "id":"u"]
        let final: [String: Any] = ["type":"agentMessage", "id":"a", "phase":"final_answer", "text":plainCommand]
        let tool: [String: Any] = ["type":"mcpToolCall", "id":"tool", "status":"completed"]
        let progress: [String: Any] = ["type":"agentMessage", "id":"p", "phase":"commentary", "text":"Thinking"]
        let empty: [String: Any] = ["type":"agentMessage", "id":"e", "text":"  "]
        require(AgentVoiceReplyPolicy.finalManagedAssistantID(items: [user,tool,final], turnID:"t",ensemble:false) == "a", "tool before final allowed")
        require(AgentVoiceReplyPolicy.finalManagedAssistantID(items: [user,final,tool], turnID:"t",ensemble:false) == nil, "tool after old answer blocks selection")
        require(AgentVoiceReplyPolicy.finalManagedAssistantID(items: [user,final,progress], turnID:"t",ensemble:false) == nil, "last nonfinal blocks preceding command")
        require(AgentVoiceReplyPolicy.finalManagedAssistantID(items: [user,final,empty], turnID:"t",ensemble:false) == nil, "last empty blocks preceding command")
        require(AgentVoiceReplyPolicy.finalManagedAssistantID(items: [user,final], turnID:"t",ensemble:true) == nil, "ensemble requires recipient proof")
        let event: [String: Any] = ["type":"ensembleAgentEvent", "id":"a-event", "openedPhase":"reply"]
        require(AgentVoiceReplyPolicy.finalManagedAssistantID(items: [user,event,final,progress], turnID:"t",ensemble:true) == "a", "public ensemble reply only, coordination ignored")
        let summary: [String: Any] = ["type":"agentMessage", "id":"t-summary", "text":plainCommand]
        require(AgentVoiceReplyPolicy.finalManagedAssistantID(items: [user,summary], turnID:"t",ensemble:true) == "t-summary", "legacy team summary only")
        let ready = ["preferred", "second", "third"]
        let routes = AgentVoiceReplyPolicy.fallbackRoutes(initial:"preferred",allowFallback:true,limit:3,
            provider:{$0},next:{ excluded in ready.first { !excluded.contains($0) } })
        require(routes == ready, "unique ranked routes, preferred first")
        require(AgentVoiceReplyPolicy.fallbackRoutes(initial:"preferred",allowFallback:false,limit:3,
            provider:{$0},next:{_ in "second"}) == ["preferred"], "named command never falls back")
        require(AgentVoiceReplyPolicy.fallbackRoutes(initial:"preferred",allowFallback:true,limit:3,
            provider:{$0},next:{_ in "preferred"}) == ["preferred"], "duplicate resolver terminates")
        require(AgentVoiceReplyPolicy.fallbackRoutes(initial:"preferred",allowFallback:true,limit:2,
            provider:{$0},next:{ excluded in ready.first { !excluded.contains($0) } }) == ["preferred","second"], "hard provider bound")
        // Real clients may return a successful error document rather than
        // audio. Classify it as a provider failure before merging or saving.
        let invalidBody = Data(("{\"error\":\"" + String(repeating: "x", count: 80) + "\"}").utf8)
        require(AgentVoiceReplyPolicy.audioContainerExtension(invalidBody) == nil, "JSON response cannot become WAV")
        require(AgentVoiceReplyPolicy.audioContainerExtension(Data(repeating: 0, count: 128)) == nil, "arbitrary body is not audio")
        let wavPrefix = Data("RIFF".utf8) + Data(repeating: 0, count: 4) + Data("WAVE".utf8)
        require(AgentVoiceReplyPolicy.audioContainerExtension(wavPrefix + Data(repeating: 0, count: 32)) == nil, "header-only WAV fails")
        require(AgentVoiceReplyPolicy.audioContainerExtension(wavPrefix + Data(repeating: 0, count: 34)) == "wav", "WAV goes to native decoder")
        let cafPrefix = Data("caff".utf8)
        require(AgentVoiceReplyPolicy.audioContainerExtension(cafPrefix + Data(repeating: 0, count: 16)) == nil, "header-only CAF fails")
        require(AgentVoiceReplyPolicy.audioContainerExtension(cafPrefix + Data(repeating: 0, count: 30)) == "caf", "native CAF goes to decoder")
        let text = "Привет! Як справи? This is a voice reply."
        let chunks = AgentVoiceReplyPolicy.chunks(text, limit: 16)
        require(chunks.allSatisfy { !$0.isEmpty && $0.count <= 16 }, "bounded chunking")
        require(chunks.joined(separator: " ") == text, "no omitted speech")
        print("Agent voice reply mode: first actual voice only, terminal once, persisted interrupted explicit retry, one offer, protected text and intact chunks.")
    }
}
