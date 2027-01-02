"""Static integration guards alongside Support/agent-voice-reply.test.swift."""
from pathlib import Path
root=Path(__file__).resolve().parents[1]
coordinator=(root/'Sources/Stores/AgentVoiceReplies.swift').read_text()
policy=(root/'Sources/Models/AgentVoiceReplyPolicy.swift').read_text()
chat=(root/'Sources/Views/ChatView.swift').read_text()
desk=(root/'Sources/Views/CodexDesk.swift').read_text()
app=(root/'Sources/Stores/AppStore.swift').read_text()
assert 'mode.reserve(candidate)' in coordinator and 'guard commit(mode, key: key, notify: false)' in coordinator
assert coordinator.index('guard commit(mode, key: key, notify: false)') < coordinator.index('start(scope: scope, conversationID: conversationID')
assert 'recoverInterruptedAttempts()' in coordinator and 'mode.reserveExplicitRetry(candidate)' in coordinator
assert '.atomic, .completeFileProtectionUntilFirstUserAuthentication' in coordinator
assert 'flags.isExcludedFromBackup = true' in coordinator
assert 'VoiceNoteStore.save(data: rendered.data' in coordinator and 'messageID: "assistant:" + candidate.messageID' in coordinator
assert 'VoiceNoteStore.record(scope:' in coordinator and 'AVAudioPlayer(data: rendered.data)' in coordinator
assert 'mode.proposeSetup(messageID:' in coordinator and 'mode.markFailed(candidate.messageID)' in coordinator
assert 'VoiceSettingsView(initialAgentCategory: true)' in coordinator
assert 'selection == AgentVoiceSelection.make(store: store, text: text)' in coordinator
assert 'voiceUsesProviderTTS(for: text, language: language)' in coordinator and 'agentVoiceCredentialFingerprint()' in app
assert 'self == Self.make(store: store, text: text)' in coordinator and 'valid()' in coordinator
assert 'store.voiceSpeech(text: chunk, language: language)' in coordinator
assert 'VoiceAudioEngine().synthesizeSystemSpeech(text: chunk, voice: voice, rate: appleRate)' in coordinator
assert 'Task.detached(priority: .utility)' in coordinator and 'conversion.cancel()' in coordinator
assert 'try? await store.voiceSpeech' not in coordinator
assert 'player.play()' not in coordinator and 'post(' not in coordinator
assert 'raw.unicodeScalars.count <= maximumCharacters' in policy and 'raw.range(of:' in policy
assert 'guard agentVoiceIsCurrent(scope: scope, conversationID: conversation)' in chat
assert 'message.isFinished, message.effectiveError == nil' in chat and 'isTerminalError' in chat
assert 'store.messagesBySession[conversation]' in chat and 'store.menuReceiptScope' in chat
assert 'for turn in rawTurns' in desk and 'openedFinalPending' in desk
assert 'event["openedPhase"] as? String == "reply"' in desk and 'messageID == turnKey + "-summary"' in desk
assert 'agentVoiceFinalMessageIDs.contains(item.id)' in desk and 'api.nativeAuthScope' in desk
assert 'cancelAgentVoiceReplies()' in chat and 'cancelAgentVoiceReplies()' in desk
print('Agent voice reply: scoped durable attempt before synthesis, no automatic retry/fallback, actual audio persistence, terminal replies only, explicit setup and retry.')
