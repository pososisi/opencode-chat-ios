"""Source contract for client-voice selection/transcription (no network/API calls)."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
client = (root / "Sources/Network/ClientVoiceTranscription.swift").read_text()
settings = (root / "Sources/Views/AssemblyAIVoiceSettings.swift").read_text()
composer = (root / "Sources/Views/VoiceMessageComposer.swift").read_text()
record = (root / "Sources/Stores/VoiceMessageRecorder.swift").read_text()

assert 'case tinyASR, openAI, groq, speechmatics, deepgram, assemblyAI' in client
assert '?? .tinyASR' in client
assert 'opened.voiceMessage.clientProvider' in client
assert 'guard provider.isRemote else { return draft }' in client
assert 'guard provider.isConfigured(store: store)' in client
assert 'KeychainStore.read(keyName)' in client
assert 'KeychainStore.save(value, for: AssemblyAIClient.keyName)' in settings
assert 'confirmationDialog' in settings
assert 'opened.voice.assemblyai.key' in client

# Real provider contract, exact HTTPS origin and no cross-origin redirects.
assert 'https://api.assemblyai.com/v2' in client
assert 'baseURL.appendingPathComponent("upload")' in client
assert 'baseURL.appendingPathComponent("transcript")' in client
assert 'method: "POST", key: key, body: audio, contentType: "application/octet-stream"' in client
assert 'request.setValue(key, forHTTPHeaderField: "Authorization")' in client
assert 'components.host == "cdn.assemblyai.com"' in client
assert 'components.path.hasPrefix("/upload/")' in client
assert 'completionHandler(nil)' in client
assert 'URLSessionConfiguration.ephemeral' in client
assert 'maximumJobSeconds: TimeInterval = 75' in client
assert 'Task.checkCancellation()' in client
assert 'method: "DELETE"' in client

# Model selection covers Ukrainian with Universal-2 fallback. A new
# incomplete job must never trigger another potentially billable submit.
assert '["assemblyai-stt-3-7", "universal-2"]' in client
assert 'language_detection = true' in client
assert client.count('method: "POST"') == 2
transcribe = client[client.index("static func transcribe(audio:"):client.index("private static func validID")]
assert transcribe.count('method: "POST"') == 2
polling = transcribe[transcribe.index('for _ in 0..<48'):]
assert 'method: "GET"' in polling and 'method: "POST"' not in polling

# Existing clients expect actual WAV bytes, not renamed M4A.
assert 'AVAudioFile(forReading: sourceURL, commonFormat: .pcmFormatInt16' in client
assert 'AVAudioFile(forWriting: outputURL' in client
assert 'kAudioFormatLinearPCM' in client
assert 'VoiceMessageDraft(data: draft.data, transcript: cleaned' in client
assert 'defer { try? FileManager.default.removeItem(at: wav.deletingLastPathComponent()) }' in client
assert 'withTaskCancellationHandler' in client

# No cloud final-pass in recorder or while preparing the preview. Explicit
# send owns refinement, with preserved draft and cancellation/scope fence.
assert 'ClientVoiceTranscription.refine' not in record
send = composer[composer.index('private func sendDraft(asText: Bool)'):]
assert 'ClientVoiceTranscription.refine' in send
assert 'localDraft ?? note' in send
assert 'refinedProvider == provider' in send
assert 'guard id == operationID, !Task.isCancelled' in send
assert 'draft = source' in send
print('client voice transcription source contract: passed')
