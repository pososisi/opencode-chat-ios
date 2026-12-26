from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(n): return (root/n).read_text()
picker=read('Sources/Views/AttachmentPickers.swift')
opencode=read('Sources/Views/ChatView.swift')
gateway=read('Sources/Views/CodexDesk.swift')
gallery=picker.split('struct ComposerPhotoPickerModifier',1)[1].split('struct AttachmentPickerModifier',1)[0]
# Regression: retain the pre-83 system sheet, not a floating custom overlay.
assert '.sheet(isPresented: $showingGallery' in gallery
assert '.presentationDetents([.fraction(0.52), .large], selection: $detent)' in gallery
assert '.presentationDragIndicator(.visible)' in gallery
assert '.presentationBackground(AppTheme.chatBackground)' in gallery
assert '.presentationBackgroundInteraction(.enabled(upThrough: .large))' in gallery
assert '.overlay {' not in gallery and 'GeometryReader' not in gallery and 'DragGesture' not in gallery
assert '.ultraThinMaterial' not in gallery and '.blur(' not in gallery
assert '220_000_000' in gallery and 'guard isPresented, !Task.isCancelled' in gallery
assert gallery.index('220_000_000') < gallery.index('showingGallery = true')
assert '.photosPickerStyle(.inline)' in gallery and 'detent = .large' in gallery
assert 'onPick(Array(items.prefix(maxSelectionCount)))' in gallery
assert 'pendingItems = items' in gallery and 'showingGallery = false' in gallery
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
print('Attachment UI: original native sheet with undimmed chat and delayed native presentation, owner-confirmed picks, common document/media tiles, no integration or clear-all entry')
