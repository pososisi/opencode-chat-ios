"""Static contract for independent voice/text actions and recording-only glow."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
source = (root / 'Sources/Views/VoiceMessageComposer.swift').read_text()
glass = (root / 'Sources/Views/GlassChrome.swift').read_text()
text_button = source[source.index('private var transcriptCard:'):source.index('private var transcriptText:')]
assert 'sendDraft(asText: true)' in text_button
assert 'finish(sendImmediately: true, asText: true)' in text_button
assert 'guard canSendText else' in text_button
assert '.disabled(!canSendText)' in text_button
assert 'Toggle(' not in text_button
assert 'without the voice message' in text_button
assert 'return recorder.isRecording && !cancelArmed' in source
assert 'if showingVoice {' in text_button
assert 'ignoreMicUntilRelease = press != nil || fingerDown' in text_button
assert 'guard !ignoreMicUntilRelease else { return }' in source
assert 'if ignoreMicUntilRelease {' in source
release = source[source.index('private func handleRelease'):source.index('private func activateWithAccessibility')]
assert 'reset()' in release and 'releaseLocks' in release
assert 'finish(sendImmediately: true, asText: false)' in release
assert 'case .send:' in release and 'sendDraft(asText: false)' in release
assert 'Preview recording' in source and 'guard press == nil else' in source
assert 'finish(previewPlayback: true)' in source and 'togglePlayback(result)' in source
assert 'VoiceTranscriptGlass(active: activeRecording, level: recorder.meter)' in source
assert 'active && !reduceMotion && !reduceTransparency' in source
assert 'if animateGlow {' in source and 'TimelineView(.animation(minimumInterval: 1.0 / 30.0))' in source
assert 'light(color: theme.accent' in source and 'light(color: theme.secondary' in source
assert 'RadialGradient' in source and 'perimeterPoint' in source
assert 'GlassRoundedBackground(cornerRadius: 20)' in source and 'glassEffect(.regular, in: shape)' in glass
assert 'else if active && !reduceTransparency' in source and '.allowsHitTesting(false)' in source
assert 'isCurrentScope(), !finalizing, !preparing, !sendingDraft' in source
assert 'guard let note = draft, canSendDraft(asText: asText)' in source
assert 'ClientVoiceTranscription.refine' not in source
print('Independent text/voice actions, preserved lock/cancel/preview and recording-only themed glass glow: passed')

recorder = (root / 'Sources/Stores/VoiceMessageRecorder.swift').read_text()
geometry = (root / 'Sources/Models/VoiceComposerGeometry.swift').read_text()
assert 'TranscriptTailLayout' in source and 'bounds.maxY - measured.height' in source
assert 'TimelineView(.periodic' in source and 'cursorOn' in source
assert 'heldRecording ? VoiceComposerGeometry.heldOrb' in source
assert 'let heldOrb: CGFloat = 92' in geometry and 'let sendOrb: CGFloat = 44' in geometry
assert 'let fieldMinimum: CGFloat = 40' in geometry and 'let transportHeight: CGFloat = 44' in geometry
assert 'VoiceClipWaveform(samples: recorder.waveformSamples' in source and 'seekPlayback' in source
assert 'waveformSamples[index] = max(self.waveformSamples[index], CGFloat(level))' in recorder
assert 'lockGuide' in source and 'lock.fill' in source
assert 'Text(verbatim: tr("Текст", "Text", "Текст"))' not in text_button
