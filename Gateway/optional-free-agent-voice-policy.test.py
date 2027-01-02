"""Source contracts for optional free-tier cloud and local neural TTS."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def source(path):
    return (root / path).read_text()

azure = source("Sources/Network/AzureSpeechVoiceClient.swift")
assert "enum AzureSpeechRegion: String, CaseIterable" in azure
assert 'rawValue + ".tts.speech.microsoft.com"' in azure
assert '"https://" + host' in azure
assert "opened.voice.azure.credentials.speech" in azure
assert "KeychainStore.save(encoded, for: credentialsName)" in azure
assert 'request.setValue(key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")' in azure
assert 'request.setValue(credentials.key, forHTTPHeaderField: "Ocp-Apim-Subscription-Key")' in azure
assert 'request.httpMethod = "GET"' in azure.split("static func speak(")[0]
assert 'request.httpMethod = "POST"' not in azure.split("static func speak(")[0]
assert 'request.httpMethod = "POST"' in azure.split("static func speak(")[1]
assert 'voice.status == "GA" && voice.voiceType == "Neural"' in azure
assert 'locale(for: voiceID)' in azure and 'escapedXML(input)' in azure
for entity in ("&amp;", "&lt;", "&gt;", "&quot;", "&apos;"):
    assert entity in azure
assert 'NoRedirect(pin: nil)' in azure
assert 'http.url?.host == region.host' in azure and 'request.url?.host == region.host' in azure
assert 'riff-24khz-16bit-mono-pcm' in azure
assert 'Data("RIFF".utf8)' in azure and 'Data("WAVE".utf8)' in azure
assert "data.count < limit" in azure
print("optional cloud TTS: Azure fixed HTTPS endpoint, GET verify, SSML and WAV guards passed")

import re
supertonic = source("Sources/Network/SupertonicVoiceClient.swift")
supertonic_ui = source("Sources/Views/SupertonicVoiceSettings.swift")
azure_ui = source("Sources/Views/AzureSpeechVoiceSettings.swift")
store = source("Sources/Stores/AppStore.swift")
player = source("Sources/Views/AgentActionCards.swift")
project = source("project.yml")
ci = source("codemagic.yaml")
prepare = source("Support/prepare-supertonic-package.sh")
assert "e26051d312031b0c1238f6114ab4ce899c31a148" in prepare
assert "path: ThirdParty/SupertonicPackage" in project
assert "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/" in prepare
assert "782564d3d68e87269ea1812cc94710ad06fe014faf093f01a6f89d0bd58719d3" in prepare
assert "a161fe8628ed3bf8d97915bd34063fe115f58a1b9b0f4f0baec78c62487ac3ee" in prepare
assert "ORT_SHA512" in prepare and 'ACTUAL_SHA512' in prepare
assert "--proto '=https' --proto-redir '=https'" in prepare
assert "--insecure" not in prepare and "curl -k" not in prepare
assert "cmp " in prepare and "onnxruntime_c_api.h" in prepare and "onnxruntime_ep_c_api.h" in prepare
assert "prepare-supertonic-package.sh" in ci
assert "aafc6e32416a594460b32413efc49d7fe4ce6d46" in supertonic
files = re.findall(r'\.init\(path: "([^"]+)", size: (\d+), sha256: "([0-9a-f]{64})"\)', supertonic)
assert len(files) == 17 and len({x[0] for x in files}) == 17
assert sum(int(x[1]) for x in files) == 401_291_751
assert all(len(x[2]) == 64 for x in files)
assert "hash.finalize()" in supertonic and "file.verify(in:" in supertonic
assert "isExcludedFromBackup = true" in supertonic
assert "SupertonicModelManifest.promote()" in supertonic
assert "Supertonic(assets: ModelAssets(directory:" in supertonic
assert "Supertonic.load(" not in supertonic and "ModelAssets.download(" not in supertonic
assert "engine.synthesize(" in supertonic and "return audio.wavData" in supertonic
assert ".alert(" in supertonic_ui and "confirmInstall = true" in supertonic_ui
assert "SupertonicVoiceClient.install" in supertonic_ui and "startInstall()" in supertonic_ui
assert "SupertonicVoiceClient.synthesize" in supertonic_ui and "OpenRAIL-M" in supertonic_ui
assert "Wi-Fi" in supertonic_ui and "401 MB" in supertonic_ui
assert "volumeAvailableCapacityForImportantUsage" in supertonic
assert "activeCount += 1" in supertonic and "activeCount -= 1" in supertonic
assert "notification.object as? UUID != previewID" in supertonic_ui
assert "NotificationCenter.default.post(" in supertonic_ui
assert "!VoiceMessageRecorder.microphoneInUse" in supertonic_ui
for name in ("Model-OpenRAIL-M-LICENSE", "Swift-wrapper-LICENSE", "ONNX-LICENSE", "ONNX-ThirdPartyNotices.txt"):
    assert (root / "ThirdParty" / "SupertonicNotices" / name).stat().st_size > 100
assert "SupertonicNotices" in project and "SupertonicNotices" in ci
assert "S0 resources may incur charges" in azure_ui and "500,000" in azure_ui
assert "Key verification does not synthesize audio" in azure_ui
assert "Preview · uses quota" in azure_ui
assert "case .supertonic: return try await SupertonicVoiceClient.synthesize" in store
assert "case .azureSpeech: return try await azureSpeech" in store
assert "speechProvider != .supertonic && voiceUsesProviderTTS(for: text)" in store
assert "store.manualReadAloudProvider(for: text)" in player
assert "prefetchChunk" not in player and "selectionIsCurrent" in player
assert "for chunk in chunks" in player and "parts.append(part)" in player
assert "fallbackNotice" not in player and "try await store.voiceSpeech(text: text, language: currentLanguage, provider: provider)" in player
assert "playbackTicket == token" in player and "player === completedPlayer" in player
assert "VoiceMessageRecorder.microphoneInUse" in player and ".openedVoicePlaybackStop" in player
audio_engine = source("Sources/Stores/VoiceAudioEngine.swift")
assert "func stopAll(releaseAudioSession: Bool = true)" in audio_engine
assert "if releaseAudioSession" in audio_engine
assert "systemVoice.stopAll(releaseAudioSession: false)" in player
assert "withTaskCancellationHandler(operation:" in audio_engine
assert "renderer.cancel()" in audio_engine and "guard renderer.begin(continuation)" in audio_engine
assert "synthesizer.stopSpeaking(at: .immediate)" in audio_engine
assert "if speechRenderer === renderer" in audio_engine
assert "guard !finished" in audio_engine and "continuation = nil" in audio_engine
assert "currentLanguage" in player and "store.voiceSpeech(text: chunk, language: language, provider: provider)" in player
print("optional on-device TTS: pinned local model, explicit download, license, routing and player guards passed")
