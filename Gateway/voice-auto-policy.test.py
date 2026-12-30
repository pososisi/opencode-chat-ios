from pathlib import Path
r=Path(__file__).resolve().parents[1]
read=lambda n:(r/n).read_text()
local=read('Sources/Views/VoiceView.swift')
gateway=read('Sources/Views/CodexVoiceController.swift')
desk=read('Sources/Views/CodexDesk.swift')
policy=read('Sources/Models/VoiceTurnPolicy.swift')
caption=read('Sources/Views/VoiceOrb.swift')
audio=read('Sources/Stores/VoiceAudioEngine.swift')
for src in (local,gateway):
    assert 'VoiceTurnDetector()' in src and 'VoiceTurnDetector.intervalNanoseconds' in src
    assert 'case .recycleSilence:' in src and 'audio.discardRecording()' in src
    assert 'VoiceSpeechText.chunks' in src
    assert '180_000_000' in src
    assert 'scenePhase' in src and '.background' in src
assert 'if automatic {' in policy and 'return .recycleSilence' in policy
assert 'if heardSpeech && (quiet >= 12 || afterOnset >= 750)' in policy
assert 'remaining.index(after: $0)' in policy and 'cut == remaining.startIndex ? limit : cut' in policy
assert 'self.phase = .waiting' in gateway and 'phase == .waiting' in gateway
assert 'voice.beginConversation(store: store, submit: submit)' in gateway
assert 'submit: submitVoiceTranscript' in desk and 'voiceNeedsNativeConfirmation = true' in desk
assert 'nativeConfirmation: $voiceNeedsNativeConfirmation' in desk and 'send(confirmedNative: true)' in desk
assert 'guard confirmedNative || !needsNativeLaunchConfirmation else' in desk
assert 'api.nativeAccessRequired && !["hermes", "ensemble"].contains(api.engineID)' in desk
assert "guard api.nativeToolsAvailable else" in desk
assert 'speakNextReply = false' in desk and 'voice.conversationFailed' in desk
assert 'showVoiceMode ? 700_000_000 : 2_000_000_000' in desk
assert 'Вам отвечает' in caption and 'Под управлением' in caption and 'speechModel' in caption
assert 'discardRecording()' in audio
assert 'Support/voice-turn-policy.test.swift' in read('codemagic.yaml')
assert 'api.supportsVoiceConversationContext' in desk
assert 'openedVoiceConversation === true' in read('Gateway/server.mjs')
print('Voice auto policy: shared detector, silent rollover, bounded chunks, gateway reply latch, explicit native permissions, labelled provider/model')
