"""Shared user/agent bubble waveform and original chat voice shortcut style."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def view(name): return (root / "Sources" / "Views" / name).read_text()
def region(text, start, end): return text.split(start,1)[1].split(end,1)[0]
composer=view("VoiceMessageComposer.swift")
idle=region(composer, "private var microphoneSymbol:", "private var microphoneLabel:")
assert 'return "waveform"' in idle and 'return "arrow.up"' in idle
mic=region(composer, "private var microphone:", "private var microphoneSymbol:")
assert '.foregroundStyle(.white)' in mic and 'AppTheme.actionGradient' in mic
assert '.onChanged(handlePress)' in mic and '.onEnded(handleRelease)' in mic
assert '.foregroundStyle(.white)' in region(composer, "private func sendGlyph(", "private var transcriptText")
chat=view("ChatView.swift")
desk=view("CodexDesk.swift")
assert 'sendIsAccent ? .white : Color.white.opacity' in chat
assert 'canSend ? .white : Color.white.opacity' in desk
assert 'AppTheme.actionGradient' in chat and 'AppTheme.actionGradient' in desk
assert '.foregroundStyle(.white)' in region(view("AccentColorView.swift"), 'Image(systemName: "arrow.up")', '.frame(width: 34')
assert '.foregroundStyle(.white)' in region(view("TerminalTabView.swift"), 'Image(systemName: "arrow.up")', '.frame(width: 29')
tile=view("SentVoiceMessageTile.swift")
assert 'VoiceWaveformPresentation.barCount' in tile and 'VoiceComposerGeometry.waveformBins' in tile
assert 'VoiceWaveformPresentation.isPlayed' in tile and 'VoiceComposerGeometry.seekFraction' in tile
assert 'AVAudioFile(forReading:' in tile and 'abs(channels[channel][sample])' in tile
assert 'duration > 0 ? time' in tile and 'Slider(' not in tile
assert 'waveformTask?.cancel()' in tile and 'let loadData' in tile and 'player?.currentTime = elapsed' in tile
assert 'ScopedVoiceNoteBubble(record: note, isUser: isUser' in chat and 'ScopedVoiceNoteBubble(record: note, isUser: isUser' in desk
manual=region(view("AgentActionCards.swift"), "struct SpeakMessageCard: View", "private func exportAudio()")
assert 'Text("Голосовое сообщение")' not in manual and 'speaker.wave.2.fill' not in manual
assert 'player.toggle(id: id, text: text, store: store)' in manual and 'exportAudio()' in manual
print("Voice message UI: original waveform button, white send glyphs, shared real waveform scrubber, retained playback and explicit manual synthesis")
