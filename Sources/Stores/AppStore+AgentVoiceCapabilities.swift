import Foundation

extension AppStore {
    /// Use local readiness only; no discovery, model network calls or key access.
    func agentVoiceCapabilities(prefersVoice: Bool) -> AgentVoiceCapabilities {
        let available = rankedAgentVoiceProviders
        let rows = available.map { provider -> AgentVoiceCapabilities.Row in
            switch provider {
            case .groq: return .init(provider: provider, configuredModel: groqTTSModel)
            case .voiceStudio:
                return .init(provider: provider, configuredModel: VoiceStudioPreferences.snapshot?.configuration.ttsModel)
            default: return .init(provider: provider)
            }
        }
        return .init(rows: rows, remembered: manualAgentVoiceProvider, prefersVoice: prefersVoice)
    }
}
