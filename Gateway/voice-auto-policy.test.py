"""Source-level integration contract for local recording and real chat send.

This does not claim runtime microphone, visual, or inference validation. Those
belong in an Xcode/iPhone test; guard against reconnecting the removed dialog
and bypassing our existing attachment/permission policy at source level.
"""
from pathlib import Path
r=Path(__file__).resolve().parents[1]
read=lambda n:(r/n).read_text()
opencode=read('Sources/Views/ChatView.swift')
desk=read('Sources/Views/CodexDesk.swift')
composer=read('Sources/Views/VoiceMessageComposer.swift')
recorder=read('Sources/Stores/VoiceMessageRecorder.swift')

for screen in (opencode, desk):
    assert '@StateObject private var voiceNotes = VoiceMessageRecorder()' in screen
    assert 'VoiceMessageComposer(recorder: voiceNotes' in screen
    assert 'onSendText: sendVoiceText, onSendAudio: sendVoiceAudio' in screen
    assert 'scopeID:' in screen
    assert 'voiceNotes.cancel()' in screen and '.background' in screen and '.onDisappear' in screen
    assert '.fullScreenCover(isPresented: $showVoice' not in screen
    assert 'openVoiceConversation()' not in screen and 'private func openVoice()' not in screen
    text=screen.split('private func sendVoiceText(',1)[1].split('private func sendVoiceAudio(',1)[0]
    assert 'transcript.trimmingCharacters' in text and '!text.isEmpty' in text
    assert 'draft =' in text and 'send(' in text
    assert 'recording.data' not in text
    audio=screen.split('private func sendVoiceAudio(',1)[1].split('\n    }',1)[0]
    assert 'PromptAttachment(name: recording.filename, mimeType: recording.mimeType, data: recording.data)' in audio
    assert 'recording.transcript' in audio and 'send(' in audio

# OpenCode must never route recognized speech into slash/shell/mention tooling,
# even when a failed message is retried.
assert 'forcePrompt ? .prompt : submission(for: text)' in opencode
assert 'forcePrompt ? [] : mentionReferences(in: text)' in opencode
assert 'forcePrompt: item.forcePrompt' in opencode
assert 'message: message, forcePrompt: forcePrompt' in opencode
assert 'send(forcePrompt: true)' in opencode
# Existing managed-server permission gate and real upload stay on the wire path.
assert 'guard confirmedNative || !needsNativeLaunchConfirmation else' in desk
assert 'guard api.nativeToolsAvailable else' in desk
assert 'recording.data' in desk and 'documentAttachments.append(item)' in desk
assert 'api.uploadChatAttachment(file, directory: directory' in desk
assert 'if !api.supportsFileAttachments' in desk

# The inline composer is present before relying on any screen-specific UI.
assert 'recorder.transcript' in composer and 'recorder.elapsed' in composer
assert 'recorder.begin()' in composer and 'recorder.finish()' in composer
assert 'recorder.cancel()' in composer and 'onSendAudio' in composer and 'onSendText' in composer
assert 'mic' in composer and 'private var canSendText:' in composer
assert 'Toggle(isOn:' not in composer
assert 'VoiceMessageDraft' in recorder
assert 'isRecording' in recorder and 'isStarting' in recorder and 'isFinishing' in recorder
assert 'transcript' in recorder and 'elapsed' in recorder
assert 'audio/mp4' in recorder and '.m4a' in recorder
assert 'TinyASR' in recorder
assert 'AVAudioSession' in recorder
assert 'removeItem' in recorder

# Recording permission, generation fence, exclusive mic and real source samples.
assert 'requestRecordPermission' in recorder and 'token == current' in recorder
assert 'microphoneOwner' in recorder and 'microphoneInUse' in recorder
assert 'installTap(onBus: 0' in recorder and 'removeTap(onBus: 0)' in recorder
assert 'AVAudioConverter' in recorder and '16_000.0' in recorder
assert 'AVAudioFile(forWriting:' in recorder and 'kAudioFormatMPEG4AAC' in recorder
assert 'recognizer.push(samples)' in recorder and 'recognizer.finish()' in recorder
assert 'committed += event.words ?? []' in recorder
assert 'committed = event.words ?? []' in recorder
assert 'partial = (event.open ?? []) + (event.tail ?? [])' in recorder
assert 'recoverTranscript(model: model, fileURL: fileURL)' in recorder
assert 'model.makeFileRecognizer(language: language)' in recorder
assert 'file.read(into: buffer, frameCount:' in recorder  # bounded complete local recovery
assert 'DispatchSemaphore' in recorder and 'maximumDuration: TimeInterval = 300' in recorder
assert 'isPaused' in recorder and 'func pause()' in recorder and 'func resume()' in recorder
assert 'recorder.pause()' in composer and 'recorder.resume()' in composer
assert 'recorder.transcriptCommitted' in composer and 'recorder.transcriptPartial' in composer
assert 'if accepted {' in composer and 'Recording kept. Try sending again.' in composer
assert 'onSendText: (String) -> Bool' in composer and 'onSendAudio: (VoiceMessageDraft) -> Bool' in composer
assert 'sendingDraft' in composer and 'operationID' in composer
# Telegram-style genuine hold release is the send action; short taps and
# locked recordings retain explicit preview/send, cancel gesture resets.
assert 'duration < 0.25 || !recorder.isRecording || recorder.elapsed < 0.20' in composer
assert 'finish(sendImmediately: true, asText: false)' in composer
assert 'finish(sendImmediately: true, asText: true)' in composer
assert 'private func finish(sendImmediately: Bool = false, asText: Bool = false)' in composer
assert 'guard sendImmediately, let result else { return }' in composer
assert 'selectedProvider == releasedProvider' in composer
assert 'ClientVoiceProvider.current == releasedProvider' in composer
assert 'sendAsText == releasedTextMode' in composer
assert 'No transcript. Recording kept; choose audio.' in composer
assert 'Sending will share audio with ' in composer


# Real bundled models, pinned compatible model commit and both immutable hashes.
project = read('project.yml')
ci = read('codemagic.yaml')
fetch = read('Support/fetch-tinyasr-models.sh')
assert 'revision: 706a0c8591e524e80a542babc6b07658ccfcd8cb' in project
assert 'product: TinyASR' in project
assert '0b8ad96c026b90e3d47e20fa2b3d7b0c87a68239' in fetch
assert 'check_sha "$compressed_sha"' in fetch and 'check_sha "$decompressed_sha"' in fetch
assert ci.index('bash Support/fetch-tinyasr-models.sh') < ci.index('xcodegen generate --spec project.yml')
for sha in ('78ab8bfdf294829dcc804ec9403283bb9ce4e69483ea59812c49ea5934b7ee69',
            'f6f4407b41e05e277e7f5cfd9b9ae957b1dfe763c6076a934734c0b448e09b31'):
    assert sha in fetch and sha in ci

# History playback from real audio data, not an audio-like placeholder.
assert 'data:audio/' in read('Sources/Models/Models.swift')
assert 'SentVoiceMessageTile' in read('Sources/Views/AttachmentPickers.swift')
assert 'DeskVoiceReference.extract' in desk and 'file.id == pickedVoice?.id' in desk
assert 'reference.validated(result)' in desk and 'SHA256.hash(data: bytes)' in desk
network = read('Sources/Network/CodexGateway.swift')
assert 'readVoiceAttachment(path:' in network and 'requiredScope: expectedScope' in network
assert 'nativeAuthScope == expectedScope' in network
player = read('Sources/Views/SentVoiceMessageTile.swift')
assert 'AVAudioPlayer(data: bytes)' in player and 'microphoneInUse' in player
assert '.onDisappear { stop() }' in player

print('Voice notes: one shared inline composer, local recorder, audio + transcript, plain-text speech, existing consent/scope safeguards')
