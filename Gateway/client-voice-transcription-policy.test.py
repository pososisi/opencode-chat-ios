"""TinyASR-only client voice runtime and legacy selection compatibility."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(name): return (root / name).read_text()
client = read("Sources/Network/ClientVoiceTranscription.swift")
composer = read("Sources/Views/VoiceMessageComposer.swift")
recorder = read("Sources/Stores/VoiceMessageRecorder.swift")
store = read("Sources/Stores/AppStore.swift")
legacy = [read("Sources/Views/VoiceView.swift"), read("Sources/Views/CodexVoiceController.swift"), read("Sources/Views/CodexDictation.swift")]

# Old enum values and key slots can still be read; they never become runtime
# recognizers or surface as active client choices.
assert 'case tinyASR, openAI, groq, speechmatics, deepgram, assemblyAI, voiceStudio' in client
assert 'static let allCases: [Self] = [.tinyASR]' in client
assert 'static var current: Self { .tinyASR }' in client
assert 'opened.voiceMessage.clientProvider' in client and 'opened.voice.assemblyai.key' in client
assert 'func isConfigured(store: AppStore) -> Bool { self == .tinyASR }' in client
refine = client[client.index('static func refine('):client.index('/// Legacy AssemblyAI')]
assert 'guard provider == .tinyASR else { throw ClientVoiceTranscriptionError.localOnly }' in refine
assert 'try Task.checkCancellation()' in refine and 'guard isCurrentScope()' in refine and 'return draft' in refine
assert not any(x in refine for x in ['transcribe(', 'URLSession', 'ClientVoiceWAV', 'await', 'Data(contentsOf:'])
assert '@available(*, unavailable, message: "Client transcription uses TinyASR only.")' in client
assert 'method: "POST"' not in client and 'method: "DELETE"' not in client

# Actual chat and legacy dialog/dictation paths use one local recorder and do
# not reread a stale provider preference, send raw audio for ASR, or call Apple.
assert 'VoiceMessageRecorder' in composer and 'await recorder.finish()' in composer
assert 'dispatchDraft(note, asText: asText)' in composer
assert 'let accepted = asText ? onSendText(text) : onSendAudio(note)' in composer
assert 'guard !text.isEmpty else' in composer and 'Recording kept' in composer
for source in [composer, recorder, store, *legacy]:
    for forbidden in ('ClientVoiceTranscription.refine', 'LocalFileSpeech', 'voiceTranscribe(', 'AssemblyAIClient.transcribe(', 'OpenAIVoiceClient.transcribe(', 'groqTranscribe(', 'speechmaticsTranscribe(', 'deepgramTranscribe(', 'client.transcribe(wav:'):
        assert forbidden not in source, forbidden
for source in legacy:
    assert 'VoiceMessageRecorder()' in source
    assert 'await recorder.begin()' in source and 'await recorder.finish()' in source
    assert 'draft.transcript.trimmingCharacters' in source and 'failedVoiceDraft = draft' in source
    assert 'audio.startRecording(' not in source and 'audio.stopRecording(' not in source
assert 'SFSpeechRecognizer' not in read("Sources/Network/OpenAIVoiceClient.swift")
assert 'static func speak(text:' in read("Sources/Network/OpenAIVoiceClient.swift")
assert 'func voiceSpeech(text:' in store and 'func groqSpeech(' in store and 'func deepgramSpeech(' in store
print('TinyASR-only voice runtime: legacy preferences ignored, local draft preserved, all recording entry points local, TTS intact')
