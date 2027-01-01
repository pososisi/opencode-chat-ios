"""Static regression contract for independent client/agent provider catalog."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def source(name):
    return (root / name).read_text()
settings = source("Sources/Views/VoiceSettingsView.swift")
metadata = source("Sources/Views/IntegrationServiceRow.swift")
store = source("Sources/Stores/AppStore.swift")
client = source("Sources/Network/ClientVoiceTranscription.swift")
tts = source("Sources/Network/ElevenLabsVoiceClient.swift")
engine = source("Sources/Stores/VoiceAudioEngine.swift")
transport = source("Sources/Network/VoiceProviderHTTPS.swift")
composer = source("Sources/Views/VoiceMessageComposer.swift")

assert "case client, agent" in settings and ".pickerStyle(.segmented)" in settings
clientRows = settings.split("private var clientSection:")[1].split("private var agentSection:")[0]
agentRows = settings.split("private var agentSection:")[1].split("private func clientRow")[0]
for provider in ("tinyASR", "assemblyAI", "openAI", "groq", "speechmatics", "deepgram"):
    assert f"clientRow(.{provider}," in clientRows
for provider in ("system", "elevenLabs", "openAI", "groq", "speechmatics", "deepgram", "supertonic", "azureSpeech"):
    assert f"agentRow(.{provider}," in agentRows
assert "agentRow(.assemblyAI" not in agentRows and "clientRow(.elevenLabs" not in clientRows
assert "ClientVoiceProvider.tinyASR.rawValue" in settings
assert "store.selectAgentVoice(provider)" in settings
assert "confirmationDialog" in settings and "API credits may be used" in settings

for key, required, forbidden in [
    ("tinyasr", ["stt", "clientVoice", "#local"], ["tts", "agentVoice"]),
    ("assemblyai", ["#api", "stt", "clientVoice"], ["agentVoice", "tts"]),
    ("apple-voice", ["#local", "tts", "agentVoice"], ["clientVoice", "stt"]),
    ("elevenlabs", ["#api", "tts", "agentVoice"], ["clientVoice", "stt"]),
    ("supertonic", ["#local", "tts", "agentVoice"], ["clientVoice", "stt"]),
    ("azure-speech", ["#F0", "#api", "tts", "agentVoice"], ["clientVoice", "stt"]),
]:
    row = next(line for line in metadata.splitlines() if f'case "{key}"' in line)
    assert all(x in row for x in required) and all(x not in row for x in forbidden), row
for key in ("openai-voice", "groq", "speechmatics", "deepgram"):
    row = next(line for line in metadata.splitlines() if f'case "{key}"' in line)
    assert all(x in row for x in ("clientVoice", "agentVoice", "stt", "tts"))

assert "SystemVoicePreferences.voice(language:" in engine
assert "SystemVoicePreferences.rate" in engine
assert "case .elevenLabs: return try await elevenLabsSpeech" in store
assert "effectiveAgentVoiceProvider" in store
assert "opened.voice.elevenlabs.api.key" in tts and "KeychainStore.read(keyName)" in tts
assert 'https://api.elevenlabs.io' in tts and 'eleven_flash_v2_5' in tts
assert 'request.httpMethod = "GET"' in tts.split("static func speak(")[0]
assert 'request.httpMethod = "POST"' not in tts.split("static func speak(")[0]
assert 'request.httpMethod = "POST"' in tts.split("static func speak(")[1]
assert 'NoRedirect(pin: nil)' in tts
assert 'request.setValue(key, forHTTPHeaderField: "xi-api-key")' in tts
assert 'OpenAIVoiceClient.wave(pcm)' in tts
assert 'completionHandler(nil)' in transport and 'url.scheme?.lowercased() == "https"' in transport
assert "GroqClient(baseURL: endpoint).transcribe" in source("Sources/Network/OpenAIVoiceClient.swift")
for file in ("GroqClient", "SpeechmaticsClient", "DeepgramClient"):
    assert "VoiceProviderHTTPS" in source("Sources/Network/" + file + ".swift"), file
assert composer.split("private func sendDraft(asText: Bool)")[0].count("ClientVoiceTranscription.refine") == 0
assert composer.count("ClientVoiceTranscription.refine") == 1
assert "ClientVoiceProvider.current == provider" in composer
assert "refinedProvider == provider" in composer

for file in ("Sources/Models/OpenedMenuRequest.swift", "Gateway/agent-instructions.mjs", "Sources/Views/OpenedMenuEvidence.swift"):
    text = source(file)
    for key in ("tinyasr", "assemblyai", "apple-voice", "elevenlabs", "supertonic", "azure-speech"):
        assert '"' + key + '"' in text or "'" + key + "'" in text, (file, key)
print("client/agent voice catalog, provider selection and HTTPS policy: passed")
