from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(n): return (root/n).read_text()
picker=read('Sources/Views/AttachmentPickers.swift')
opencode=read('Sources/Views/ChatView.swift')
gateway=read('Sources/Views/CodexDesk.swift')
gallery=picker.split('struct ComposerPhotoPickerModifier',1)[1].split('struct AttachmentPickerModifier',1)[0]
# Regression: the system sheet could cover the entire chat with a black surface.
# Preserve Apple's inline privacy picker and constrain its host to the chat
# destination rather than the root NavigationStack or a full-screen modal.
assert '.sheet(' not in gallery and '.fullScreenCover(' not in gallery
assert 'GeometryReader' in gallery and 'ZStack(alignment: .bottom)' in gallery
assert 'Color.clear' in gallery and '.onTapGesture { close([]) }' in gallery
assert '.allowsHitTesting(overlayEngaged)' in gallery
assert 'availableHeight: max(1, geometry.size.height - 12)' in gallery
assert '.frame(height: height)' in gallery and '.clipShape(RoundedRectangle' in gallery
assert '.ultraThinMaterial' not in gallery and '.blur(' not in gallery
assert '180_000_000' in gallery and 'guard isPresented, !Task.isCancelled' in gallery
assert gallery.index('180_000_000') < gallery.index('showingGallery = true')
assert '.photosPickerStyle(.inline)' in gallery and '.photosPickerDisabledCapabilities(.selectionActions)' in gallery
assert 'DragGesture(minimumDistance: 8, coordinateSpace: .global)' in gallery
assert 'setExpanded(true)' in gallery and 'onCancel()' in gallery
assert 'Все фото' not in gallery and 'systemName: "xmark"' not in gallery
assert 'onPick(Array(items.prefix(maxSelectionCount)))' in gallery
assert 'pendingItems = Array(items.prefix(maxSelectionCount))' in gallery
assert 'if !confirmed.isEmpty { onPick(confirmed) }' in gallery
assert '.onDisappear' in gallery
destination=gateway.split('.navigationDestination(isPresented: $showingThread)',1)[1].split('.sheet(isPresented: $creating)',1)[0]
assert 'ComposerPhotoPickerModifier(isPresented: $choosePhoto' in destination
assert gateway.count('ComposerPhotoPickerModifier(isPresented: $choosePhoto') == 1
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
print('Attachment UI: native inline media grid in the bounded chat overlay, no global backdrop or duplicate header, owner-confirmed picks and shared attachment tiles')
