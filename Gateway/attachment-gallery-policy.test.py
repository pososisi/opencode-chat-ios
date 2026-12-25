from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(n): return (root/n).read_text()
picker=read('Sources/Views/AttachmentPickers.swift')
opencode=read('Sources/Views/ChatView.swift')
gateway=read('Sources/Views/CodexDesk.swift')
gallery=picker.split('struct ComposerPhotoPickerModifier',1)[1].split('struct AttachmentPickerModifier',1)[0]
assert '.overlay {' in gallery and 'GeometryReader' in gallery
assert 'Color.clear' in gallery and '.allowsHitTesting(overlayEngaged)' in gallery
assert '.sheet(' not in gallery and '.presentationDetents' not in gallery
assert '.ultraThinMaterial' not in gallery and '.blur(' not in gallery
assert '220_000_000' in gallery and '.move(edge: .bottom).combined(with: .opacity)' in gallery
assert '.photosPickerStyle(.inline)' in gallery
assert 'DragGesture' in gallery and 'setExpanded(true)' in gallery
assert 'onPick(Array(items.prefix(maxSelectionCount)))' in gallery
assert 'pendingItems = Array(items.prefix(maxSelectionCount))' in gallery
assert 'if !confirmed.isEmpty { onPick(confirmed) }' in gallery
for src in (opencode, gateway):
    assert 'showAttachmentIntegrations' not in src
    assert 'showPhotoPicker = true' in src or 'choosePhoto = true' in src
strip=opencode.split('private var attachmentStrip',1)[1].split('private func isComposerMedia',1)[0]
assert 'ComposerMediaTile(data: attachment.data' in strip
assert 'attachments.removeAll' in strip and 'Очистить' not in strip
assert 'attachmentChip' not in opencode
assert 'ComposerMediaTile(data: Data(), identity: attachmentImportToken' in gateway
tile=picker.split('struct ComposerMediaTile',1)[1].split('struct OpenCodeSentMediaTile',1)[0]
assert 'documentTile' in tile and 'var size: CGFloat = 88' in tile
assert 'Text(verbatim: name)' in tile and 'Button(action: onRemove)' in tile
assert 'else if isImage, !Task.isCancelled' in tile
print('Attachment UI: clear inline gallery with delayed slide, owner-confirmed picks, common document/media tiles, no integration or clear-all entry')
