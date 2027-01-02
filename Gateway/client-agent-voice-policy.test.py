"""TinyASR-only client transcription, independent synthesis, and scoped provider access."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def source(name): return (root / name).read_text()
settings = source("Sources/Views/VoiceSettingsView.swift")
metadata = source("Sources/Views/IntegrationServiceRow.swift")
store = source("Sources/Stores/AppStore.swift")
client = source("Sources/Network/ClientVoiceTranscription.swift")
tts = source("Sources/Network/ElevenLabsVoiceClient.swift")
engine = source("Sources/Stores/VoiceAudioEngine.swift")
transport = source("Sources/Network/VoiceProviderHTTPS.swift")
composer = source("Sources/Views/VoiceMessageComposer.swift")
assert '.pickerStyle(.segmented)' not in settings and 'tinyASRSection' in settings
assert 'clientRow(' not in settings and 'TinyASRVoiceSettings()' in settings
for provider in ("system", "elevenLabs", "openAI", "groq", "speechmatics", "deepgram", "supertonic", "azureSpeech", "voiceStudio"):
    assert f"agentRow(.{provider}," in settings
assert "AssemblyAI" not in settings and "store.selectAgentVoice(provider)" not in settings
assert "store.agentVoiceReady(provider)" in settings and "store.setAgentVoiceEnabled(provider, enabled: enabled)" in settings
studio = source('Sources/Views/VoiceStudioSettings.swift')
assert 'VoiceStudioPreferences.authorize(tts: true' in studio and 'VoiceStudioPreferences.authorize(tts: false' not in studio
assert 'store.selectAgentVoice(.voiceStudio)' not in studio
for key, required, forbidden in [
    ("tinyasr", ["stt", "clientVoice", "#local", "#english", "#Russia", "#Ukraine"], ["tts", "agentVoice"]),
    ("apple-voice", ["#local", "tts", "agentVoice"], ["clientVoice", "stt"]),
    ("elevenlabs", ["#api", "tts", "agentVoice", "#Russia"], ["clientVoice", "stt"]),
    ("supertonic", ["#local", "tts", "agentVoice"], ["clientVoice", "stt"]),
    ("azure-speech", ["#F0", "#api", "tts", "agentVoice"], ["clientVoice", "stt"]),
]:
    row = next(line for line in metadata.splitlines() if f'case "{key}"' in line)
    assert all(x in row for x in required) and all(x not in row for x in forbidden), row
assert 'case "assemblyai"' not in metadata
for key in ("openai-voice", "groq", "speechmatics", "deepgram", "voicestudio"):
    row = next(line for line in metadata.splitlines() if f'case "{key}"' in line)
    assert all(x in row for x in ("agentVoice", "tts")) and all(x not in row for x in ("clientVoice", "stt"))
assert "SystemVoicePreferences.voice(language:" in engine and "SystemVoicePreferences.rate" in engine
assert "case .elevenLabs: return try await elevenLabsSpeech" in store
assert "effectiveAgentVoiceProvider" in store and "rankedAgentVoiceProviders" in store and "agentVoiceProvider(for text:" in store
assert "opened.voice.elevenlabs.api.key" in tts and "KeychainStore.read(keyName)" in tts
assert 'https://api.elevenlabs.io' in tts and 'eleven_flash_v2_5' in tts
assert 'request.httpMethod = "GET"' in tts.split("static func speak(")[0]
assert 'request.httpMethod = "POST"' not in tts.split("static func speak(")[0]
assert 'request.httpMethod = "POST"' in tts.split("static func speak(")[1]
assert 'NoRedirect(pin: nil)' in tts and 'request.setValue(key, forHTTPHeaderField: "xi-api-key")' in tts
assert 'OpenAIVoiceClient.wave(pcm)' in tts
assert 'completionHandler(nil)' in transport and 'url.scheme?.lowercased() == "https"' in transport
assert "GroqClient(baseURL: endpoint).transcribe" not in source("Sources/Network/OpenAIVoiceClient.swift")
for file in ("GroqClient", "SpeechmaticsClient", "DeepgramClient"):
    assert "VoiceProviderHTTPS" in source("Sources/Network/" + file + ".swift"), file
assert "ClientVoiceTranscription.refine" not in composer
assert "recorder.finish" in composer and "draft.transcript" in composer
for file in ("Sources/Models/OpenedMenuRequest.swift", "Gateway/agent-instructions.mjs", "Sources/Views/OpenedMenuEvidence.swift"):
    text = source(file)
    for key in ("tinyasr", "apple-voice", "elevenlabs", "supertonic", "azure-speech", "voicestudio"):
        assert '"' + key + '"' in text or "'" + key + "'" in text, (file, key)
assert '"assemblyai"' not in source('Sources/Models/OpenedMenuRequest.swift')
assert "'assemblyai'" not in source('Gateway/agent-instructions.mjs')
print("TinyASR-only client and TTS catalogue, independent voice selection, language tags and HTTPS policy passed")
