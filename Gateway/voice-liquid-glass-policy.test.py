"""Static contract for independent voice/text actions and recording-only glow."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Views/VoiceMessageComposer.swift').read_text()
glass = (root / 'Sources/Views/GlassChrome.swift').read_text()
text_button = source[source.index('private var transcriptCard:'):source.index('private var refinementDisclosure:')]
assert 'sendDraft(asText: true)' in text_button
assert 'finish(sendImmediately: true, asText: true)' in text_button
assert 'guard canSendText else' in text_button
assert '.disabled(!canSendText)' in text_button
assert 'Toggle(' not in text_button
assert 'without the voice message' in text_button
assert 'locked && recorder.isRecording && press == nil' in source
release = source[source.index('private func handleRelease'):source.index('private func activateWithAccessibility')]
assert 'reset()' in release and 'releaseLocks' in release
assert 'finish(sendImmediately: true, asText: false)' in release
assert 'case .send:' in release and 'sendDraft(asText: false)' in release
assert 'Stop and preview' in source and 'guard press == nil else' in source
assert 'VoiceTranscriptGlass(active: recorder.isRecording && !recorder.isPaused && !finalizing && draft == nil)' in source
assert 'active && !reduceMotion && !reduceTransparency' in source
assert 'if animateGlow {' in source and 'TimelineView(.animation(minimumInterval: 1.0 / 24.0))' in source
assert 'theme.accent.opacity' in source and 'theme.secondary.opacity' in source
assert 'GlassRoundedBackground(cornerRadius: 25)' in source and 'glassEffect(.regular, in: shape)' in glass
assert 'else if !reduceTransparency' in source and '.allowsHitTesting(false)' in source
assert 'isCurrentScope(), !finalizing, !preparing, !sendingDraft' in source
assert 'guard let note = draft, canSendDraft(asText: asText)' in source
assert source.count('ClientVoiceTranscription.refine') == 1
print('Independent text/voice actions, preserved lock/cancel/preview and recording-only themed glass glow: passed')
