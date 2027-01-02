"""Source wiring; network contract separately tested with mock responses."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(p): return (root / p).read_text()
card = read("Sources/Views/VoiceStudioReferenceCard.swift")
for fragment in ("VoiceStudioReferenceRequest", "candidate.record.matchesTranscript(candidate.transcript)",
                 "candidate.record.belongsTo(scope: scope, conversationID: conversationID)",
                 "VoiceStudioPreferences.isCurrent(value)", "VoiceStudioReferenceJournal.reserve",
                 "beforeUpload: {", "beforeGeneration: {", "deletePendingReference",
                 "speakerPermission"):
    assert fragment in card, fragment
assert "Button(t(\"Это мой голос\"" in card
assert "Button(t(\"У меня есть разрешение\"" in card
assert card.count("client.uploadReference(")==1
for file in ("Sources/Stores/AppStore.swift", "Sources/Stores/VoiceMessageRecorder.swift",
             "Sources/Views/VoiceMessageComposer.swift", "Sources/Views/CodexDesk.swift", "Sources/Views/ChatView.swift"):
    assert ".uploadReference(" not in read(file), file
for file in ("Sources/Views/CodexDesk.swift","Sources/Views/ChatView.swift"):
    text=read(file)
    assert "VoiceStudioReferenceRequest.extract(" in text and "VoiceStudioReferenceCard(" in text
    assert "VoiceStudioReferenceCandidate(" in text and "matchesTranscript(" in text
assert "opened-voice-reference:" in read("Gateway/agent-instructions.mjs")
assert "opened-voice-reference:" in read("Sources/Stores/AppStore.swift")
assert "isExcludedFromBackup = true" in card
print("VoiceStudio only on final agent proposal + owner confirmation; scoped local reference / persistent server profile lifecycle")
