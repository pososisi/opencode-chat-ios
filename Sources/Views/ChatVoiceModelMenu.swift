import AVFoundation
import SwiftUI

/// The shared native voice selector for all chat headers. Like the text-model
/// picker, it uses inline provider sections and checkmarks, not a separate
/// settings screen. Building it only reads local verified catalogues/settings.
@MainActor
struct ChatVoiceModelMenu {
    let store: AppStore
    let scope: String
    let currentScope: () -> String
    let canAct: () -> Bool
    let onVoiceStudioConsent: (VoiceStudioPreferences.Snapshot, String, String) -> Void

    private struct Row: Equatable {
        let provider: SpeechProvider
        let id: String
        let title: String
        let model: String
        let voice: String
        let language: String
        let fingerprint: String
        let checked: Bool

        var actionID: String { "voice." + provider.rawValue + "." + id }
        func sameChoice(_ other: Self) -> Bool {
            provider == other.provider && id == other.id && model == other.model &&
            voice == other.voice && language == other.language && fingerprint == other.fingerprint
        }
    }

    private func t(_ ru: String, _ en: String, _ uk: String) -> String { CatalogLanguage.text(ru, en, uk) }

    private func fingerprint(_ provider: SpeechProvider) -> String? {
        guard store.agentVoiceReady(provider) else { return nil }
        switch provider {
        case .system: return "local"
        case .supertonic: return SupertonicVoiceClient.isInstalled ? "local" : nil
        case .openAI: guard store.openAIVoiceKeyPresent && OpenAIVoiceClient.hasKey else { return nil }
        case .groq: guard store.groqKeyPresent else { return nil }
        case .speechmatics: guard store.speechmaticsKeyPresent else { return nil }
        case .deepgram: guard store.deepgramKeyPresent else { return nil }
        case .elevenLabs: guard store.elevenLabsKeyPresent && ElevenLabsVoiceClient.hasKey else { return nil }
        case .azureSpeech: guard store.azureSpeechKeyPresent && AzureSpeechVoiceClient.hasKey else { return nil }
        case .voiceStudio: return VoiceStudioPreferences.snapshot?.credentialFingerprint
        }
        return store.agentVoiceCredentialFingerprint(for: provider)
    }

    private func rows(voiceStudio: VoiceStudioPreferences.Snapshot?) -> [Row] {
        var result: [Row] = []
        let active = store.manualAgentVoiceProvider
        func add(_ provider: SpeechProvider, title: String, model: String = "", voice: String = "",
                 language: String = "", languages: [String] = [], id: String, fingerprint: String, checked: Bool) {
            result.append(.init(provider: provider, id: id, title: title + VoiceLanguageTags.suffix(for: languages), model: model,
                                voice: voice, language: language, fingerprint: fingerprint,
                                checked: active == provider && checked))
        }

        if let key = fingerprint(.system) {
            // Apple remains available offline. Keep the existing per-language
            // settings: picking a Russian voice must not replace English/Ukraine.
            let preferences = SystemVoicePreferences.languages
            let appleVoices = AVSpeechSynthesisVoice.speechVoices()
            let configuredAppleLanguages = preferences.filter { setting in
                appleVoices.contains { $0.language.split(separator: "-").first == setting.split(separator: "-").first }
            }
            // This selects the saved local voice settings, not a reset of them.
            add(.system, title: t("Выбранные голоса iOS", "Selected iOS voices", "Вибрані голоси iOS"),
                languages: configuredAppleLanguages, id: "default", fingerprint: key, checked: true)
            for language in preferences {
                let code = language.split(separator: "-").first
                let selected = SystemVoicePreferences.voice(language: language)?.identifier
                let explicit = UserDefaults.standard.string(forKey: SystemVoicePreferences.voiceKey(language)) ?? ""
                let voices = appleVoices.filter { $0.language.split(separator: "-").first == code }
                for voice in voices.sorted(by: { menuNameOrder($0.name, $0.identifier, $1.name, $1.identifier) }) {
                    add(.system, title: voice.name + " · " + voice.language, voice: voice.identifier, language: language,
                        languages: [voice.language], id: language + "|" + voice.identifier, fingerprint: key,
                        checked: !explicit.isEmpty && selected == voice.identifier)
                }
            }
        }

        if let key = fingerprint(.supertonic) {
            for voice in SupertonicVoiceClient.voices {
                add(.supertonic, title: voice, voice: voice,
                    languages: VoiceLanguageTags.coreMultilingual.filter { SupertonicVoiceClient.supports(language: $0) },
                    id: voice, fingerprint: key,
                    checked: SupertonicVoiceClient.selectedVoice == voice)
            }
        }
        if let key = fingerprint(.openAI) {
            for voice in OpenAIVoiceClient.voices {
                add(.openAI, title: "gpt-realtime-2.1-mini · " + voice.capitalized + " · #multilingual", voice: voice,
                    id: voice, fingerprint: key, checked: store.openAIVoice == voice)
            }
        }
        if let key = fingerprint(.groq) {
            // The public TTS registry is deliberately intersected with the
            // compatible known voice list; never expose a text/STT model or an
            // arbitrary voice just because its provider is configured.
            let known = GroqCatalog.speechModels.filter { model in
                store.groqModels.first(where: { $0.id == model.id })?.active != false
            }
            for model in known {
                for voice in GroqCatalog.voicesByModel[model.id] ?? [] {
                    add(.groq, title: model.displayName + " · " + voice.title,
                        model: model.id, voice: voice.id, languages: [voice.language], id: model.id + "|" + voice.id, fingerprint: key,
                        checked: store.groqTTSModel == model.id && store.groqTTSVoice == voice.id)
                }
            }
        }
        if let key = fingerprint(.speechmatics) {
            for voice in SpeechmaticsVoice.allCases {
                add(.speechmatics, title: voice.title + " · " + voice.subtitle, voice: voice.rawValue, languages: ["en"],
                    id: voice.id, fingerprint: key, checked: store.speechmaticsVoice == voice)
            }
        }
        if let key = fingerprint(.deepgram) {
            for voice in DeepgramVoice.allCases {
                add(.deepgram, title: voice.title + " · " + voice.rawValue,
                    model: voice.rawValue, voice: voice.rawValue, language: voice.language.rawValue, languages: [voice.language.rawValue],
                    id: voice.id, fingerprint: key, checked: voice.language == .russian
                        ? store.deepgramRussianVoice == voice : store.deepgramEnglishVoice == voice)
            }
        }
        if let key = fingerprint(.elevenLabs), store.elevenLabsVoiceCatalogFingerprint == key {
            for voice in store.elevenLabsVoices where ElevenLabsVoiceClient.validVoiceID(voice.voiceID) {
                add(.elevenLabs, title: "Flash v2.5 · " + voice.name, model: ElevenLabsVoiceClient.modelID,
                    voice: voice.voiceID, languages: ["en", "ru", "uk", "ar"], id: voice.voiceID, fingerprint: key,
                    checked: store.elevenLabsVoiceID == voice.voiceID)
            }
        }
        if let key = fingerprint(.azureSpeech), store.azureSpeechVoiceCatalogFingerprint == key {
            for voice in store.azureSpeechVoices where AzureSpeechVoiceClient.voiceID(voice.shortName, matches: voice.language) {
                add(.azureSpeech, title: voice.name + " · " + voice.locale, voice: voice.shortName,
                    language: voice.language, languages: [voice.locale], id: voice.shortName, fingerprint: key,
                    checked: store.azureSpeechVoiceIDs[voice.language] == voice.shortName)
            }
        }
        if let snapshot = voiceStudio, fingerprint(.voiceStudio) != nil {
            // A connected endpoint is not the same as consent to send text.
            // Only choices advertised by the verified catalogue appear here.
            for model in snapshot.ttsModels {
                for voice in snapshot.voices(for: model.id) {
                    add(.voiceStudio, title: model.name + " · " + voice.name, model: model.id, voice: voice.id,
                        languages: model.languages ?? [], id: String(model.id.utf8.count) + ":" + model.id + voice.id,
                        fingerprint: snapshot.credentialFingerprint, checked: snapshot.ttsAuthorized &&
                        snapshot.configuration.ttsModel == model.id && snapshot.configuration.voiceID == voice.id)
                }
            }
        }
        var seen = Set<String>()
        return result.filter { seen.insert($0.actionID).inserted }
    }

    func append(to tree: inout NativeMenuTree, enabled: Bool) {
        tree.submenu(t("Голос", "Voice", "Голос"), symbol: "waveform", enabled: enabled) { menu in
            let runtimeScope = store.voiceStudioRuntimeScope
            let snapshot = VoiceStudioPreferences.snapshot
            let choices = Dictionary(grouping: rows(voiceStudio: snapshot), by: \.provider)
            menu.section(t("Выбор голоса", "Voice selection", "Вибір голосу")) { section in
                section.item("voice.auto", t("Авто · лучший из подключённых", "Auto · best connected", "Авто · найкращий з підключених"),
                             checked: store.manualAgentVoiceProvider.map { !store.agentVoiceReady($0) } ?? true) {
                    guard canAct(), currentScope() == scope, runtimeScope == store.voiceStudioRuntimeScope else { return }
                    store.selectAutomaticAgentVoice()
                }
            }
            for provider in SpeechProvider.agentVoicePriority {
                let items = choices[provider] ?? []
                guard !items.isEmpty else { continue }
                menu.section(provider.title) { section in
                    for row in items {
                        section.item(row.actionID, row.title, checked: row.checked) {
                            guard canAct(), currentScope() == scope,
                                  runtimeScope == store.voiceStudioRuntimeScope else { return }
                            pick(row, runtimeScope: runtimeScope, snapshot: snapshot)
                        }
                    }
                }
            }
        }
    }

    private func pick(_ row: Row, runtimeScope: String, snapshot: VoiceStudioPreferences.Snapshot?) {
        guard canAct(), currentScope() == scope, runtimeScope == store.voiceStudioRuntimeScope else { return }
        let currentSnapshot = VoiceStudioPreferences.snapshot
        // Re-evaluate the exact current provider credentials, model/voice and
        // catalogues on a late native menu tap, not just the captured label.
        guard rows(voiceStudio: currentSnapshot).contains(where: { row.sameChoice($0) }) else { return }
        switch row.provider {
        case .system:
            // Switching back to local synthesis preserves the owner's
            // previously chosen per-language voice settings.
            if row.id != "default" {
                guard let voice = AVSpeechSynthesisVoice(identifier: row.voice),
                      voice.language.split(separator: "-").first == row.language.split(separator: "-").first else { return }
                UserDefaults.standard.set(row.voice, forKey: SystemVoicePreferences.voiceKey(row.language))
            }
        case .supertonic:
            UserDefaults.standard.set(row.voice, forKey: SupertonicVoiceClient.voiceStorageKey)
        case .openAI:
            store.openAIVoice = row.voice
        case .groq:
            store.groqTTSModel = row.model
            store.groqTTSVoice = row.voice
        case .speechmatics:
            guard let voice = SpeechmaticsVoice(rawValue: row.voice) else { return }
            store.speechmaticsVoice = voice
        case .deepgram:
            guard let voice = DeepgramVoice(rawValue: row.voice) else { return }
            if voice.language == .russian { store.deepgramRussianVoice = voice }
            else { store.deepgramEnglishVoice = voice }
        case .elevenLabs:
            store.elevenLabsVoiceID = row.voice
        case .azureSpeech:
            store.azureSpeechVoiceIDs[row.language] = row.voice
        case .voiceStudio:
            guard let snapshot, snapshot == currentSnapshot, VoiceStudioPreferences.isCurrent(snapshot),
                  snapshot.ttsModels.contains(where: { $0.id == row.model }),
                  snapshot.voices(for: row.model).contains(where: { $0.id == row.voice }) else { return }
            if !snapshot.ttsAuthorized {
                onVoiceStudioConsent(snapshot, row.model, row.voice)
                return
            }
            do {
                _ = try VoiceStudioPreferences.select(ttsModel: row.model, voiceID: row.voice,
                    sttModel: snapshot.configuration.sttModel, expected: snapshot)
            } catch { return }
        }
        // Shared provider settings are the sole source of truth; no provider
        // request, credentials change, or chat-specific duplicate preference.
        store.selectAgentVoice(row.provider)
    }
}
