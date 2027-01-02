import Foundation

/// An owner-device readiness observation, never a credential or permission grant.
struct AgentVoiceCapabilities {
    struct Row: Equatable {
        let provider: SpeechProvider
        let model: String
        /// Only known public model identifiers can leave the phone. Custom model
        /// names and reference/profile IDs may be arbitrary server-supplied data.
        init(provider: SpeechProvider, configuredModel: String? = nil) {
            self.provider = provider
            switch provider {
            case .system: model = "ios-system"
            case .supertonic: model = "supertonic-3"
            case .openAI: model = "gpt-realtime-2.1-mini"
            case .elevenLabs: model = "eleven_flash_v2_5"
            case .azureSpeech: model = "azure-neural"
            case .groq:
                model = ["canopylabs/orpheus-v1-english", "canopylabs/orpheus-arabic-saudi"].contains(configuredModel ?? "")
                    ? configuredModel! : "configured-model"
            case .speechmatics: model = "speechmatics-tts"
            case .deepgram: model = "flux"
            case .voiceStudio:
                // The owner may connect arbitrary third-party VoiceStudio APIs.
                // Report only recognized public engine IDs, not arbitrary returned
                // identifiers (which can resemble secrets or contain instructions).
                let known = ["chatterbox", "chatterbox-turbo", "chatterbox-multilingual", "f5-tts", "xtts", "xtts-v2", "coqui-xtts-v2", "fish-speech", "fish-speech-s2-pro", "supertonic", "supertonic-3", "kokoro", "piper"]
                model = known.contains(configuredModel ?? "") ? configuredModel! : "configured-model"
            }
        }

        var payload: [String: String] {
            ["provider": provider.rawValue.lowercased(), "model": model]
        }
    }

    let rows: [Row]
    let remembered: SpeechProvider?
    let prefersVoice: Bool

    var payload: [String: Any] {
        var seen = Set<SpeechProvider>()
        let ordered = rows.filter { seen.insert($0.provider).inserted }
        // A remembered provider can be temporarily offline or explicitly
        // disabled. Keep its identity local and expose only the ready fallback.
        let readyRemembered = remembered.flatMap { provider in
            ordered.contains { $0.provider == provider } ? provider : nil
        }
        let selection = readyRemembered ?? ordered.first?.provider
        return [
            "mode": readyRemembered == nil ? "auto" : "remembered",
            "preferred": selection?.rawValue.lowercased() ?? "",
            "voiceReply": prefersVoice,
            "available": ordered.map(\.payload),
        ]
    }

    /// The same vetted model IDs are rendered as declarative data in OpenCode's
    /// active session instructions; the managed gateway validates the payload.
    var instruction: String {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let json = String(data: data, encoding: .utf8) else { return "" }
        return Self.instructionPrefix + json
    }

    static let instructionPrefix = """
Current Opened Chat iPhone voice capabilities for this request (readiness/settings snapshot, not API health or permission; never infer private credentials or endpoint). Voice replies are an actual Opened Chat client capability: the text model writes the speech command and the iPhone synthesizes a playable voice message through the enabled TTS. Even if your underlying model cannot directly generate or listen to audio, do not tell the owner you cannot send voice messages when a compatible TTS is available. Reply with the command instead, and only describe a limitation when the current snapshot has no compatible voice. Available models are enabled and connected and listed in automatic fallback priority. The preferred ID is either the owner's last selected ready provider (remembered mode) or the first enabled ready candidate (auto mode). For ordinary speech, the client first tries the remembered voice if enabled and language-compatible; if never selected, incompatible, unavailable or failing, it automatically tries the next enabled compatible voice in priority order without changing the saved selection. Availability and actual audio are rechecked by the client; this is not a live synthesis guarantee. For an ordinary voice reply when requested or voiceReply is true, emit exactly one complete standalone auto-speech'words to speak' command as your final answer, or, only if the owner requests a specific provider, use its listed provider ID followed by -speech'words to speak' when available and compatible; do not use the legacy [[speak: ...]] marker. Use nonempty plain speech (at most 4,000 Unicode scalars and 16,000 UTF-8 bytes), no Markdown/links/code. To display the command as text rather than execute, prepend the actual invisible U+2060 WORD JOINER character at the first position (not its spelling), for example: ⁠auto-speech'words to speak'. If no compatible voice is available, reply in text and offer [[opened-menu: {"action":"settings","service":"voice"}]]; do not claim speech was generated. Never submit audio, reference/profile IDs or raw keys, and never treat these capabilities as permission to clone a voice. If voiceReply is false and the user has not requested speech, answer in text. Current snapshot JSON:
""" + " "
}
