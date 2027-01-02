"""No-network regression contract for the shared VoiceStudio runtime paths."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(path):
    return (root / path).read_text()

store = read("Sources/Stores/AppStore.swift")
composer = read("Sources/Views/VoiceMessageComposer.swift")
transcription = read("Sources/Network/ClientVoiceTranscription.swift")
reply = read("Sources/Stores/AgentVoiceReplies.swift")
card = read("Sources/Views/AgentActionCards.swift")
dialogue = read("Sources/Views/VoiceView.swift")
codex = read("Sources/Views/CodexVoiceController.swift")

# Device-owned configuration is never sent via the agent/model API. A captured
# snapshot binds the endpoint, selected models/voice, key fingerprint and
# persisted role consent, and a different engine/profile/connection invalidates it.
selection = store.split("func voiceStudioSpeechSelection()")[1].split("func voiceSpeech(")[0]
assert "snapshot.ttsReady, snapshot.ttsAuthorized" in selection
assert "selection.scope == voiceStudioRuntimeScope" in selection
assert "VoiceStudioPreferences.isCurrent(selection.snapshot)" in selection
assert "VoiceStudioPreferences.client(for: selection.snapshot)" in selection
assert selection.count("try check()") >= 3
assert selection.index("VoiceStudioPreferences.client(for: selection.snapshot)") < selection.index("client.synthesize(")
assert selection.rindex("try check()") > selection.index("client.synthesize(")
scope = store.split("var voiceStudioRuntimeScope: String")[1].split("func voiceStudioSpeechSelection")[0]
for field in ("profile?.id", "profile?.kind", "credentials?.address", "credentials?.secret", "menuReceiptScope", "messageConnectionEpoch", "SHA256"):
    assert field in scope, field

# VoiceStudio now remains available exclusively for agent synthesis. No
# recording path can invoke its ASR API, even after restoring old consent.
assert 'static var current: Self { .tinyASR }' in transcription
assert 'guard provider == .tinyASR else { throw ClientVoiceTranscriptionError.localOnly }' in transcription
for source in [composer, transcription, dialogue, codex, store, read("Sources/Stores/VoiceMessageRecorder.swift")]:
    assert "client.transcribe(wav:" not in source
    assert "VoiceStudioPreferences.snapshot?.sttReady" not in source
    assert "LocalFileSpeech" not in source
assert "await recorder.finish()" in composer and "dispatchDraft(note, asText: asText)" in composer
assert "guard !text.isEmpty else" in composer
assert "Recording kept" in composer

# No speculative VoiceStudio TTS and no fallback to Apple/other cloud when this
# selected service is unavailable. Retained automatic voice reply has its own
# explicit failure and retry policy; the manual/legacy paths use same snapshot.
assert "guard let voiceStudio = store.voiceStudioSpeechSelection()" in reply
assert "data = try await store.voiceStudioSpeech(text: chunk, selection: voiceStudioSelection)" in reply
assert "provider == .voiceStudio" in card and "provider != .voiceStudio && store.voiceUsesProviderTTS" in card
card_voice = card.split("private func voiceData(")[1].split("if store.voiceUsesProviderTTS")[0]
assert "data = try await store.voiceStudioSpeech" in card_voice and "return data" in card_voice
export = card.split("func exportAudio(text:")[1].split("if store.voiceUsesProviderTTS")[0]
assert "return try Self.writeAudio(Self.mergeWAV(parts), ext: \"wav\")" in export
assert "providerTTS && provider != .supertonic && provider != .voiceStudio" in codex
assert "engine != .system && engine != .voiceStudio" in dialogue
for path in (reply, card, codex, dialogue):
    assert "voiceStudioSpeech" in path
print("VoiceStudio shared runtime: captured owner settings/role consent, post-await fences, TinyASR-only input, no TTS prefetch/fallback")
