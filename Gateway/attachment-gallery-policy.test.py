from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(n): return (root/n).read_text()
picker=read('Sources/Views/AttachmentPickers.swift')
opencode=read('Sources/Views/ChatView.swift')
gateway=read('Sources/Views/CodexDesk.swift')
gallery=picker.split('struct ComposerPhotoPickerModifier',1)[1].split('struct AttachmentPickerModifier',1)[0]
# Regression: the system sheet could cover the entire chat with a black surface.
# The primary fixed grid stays inside the chat; a system privacy picker is
# an explicit alternative only, not a second embedded remote view.
assert '.sheet(' not in gallery and '.fullScreenCover(' not in gallery
assert 'GeometryReader' in gallery and 'ZStack(alignment: .bottom)' in gallery
assert 'Color.clear' in gallery and '.onTapGesture { close([]) }' in gallery
assert '.allowsHitTesting(overlayEngaged)' in gallery
assert 'availableHeight: max(1, geometry.size.height - 12)' in gallery
assert '.frame(height: height)' in gallery and '.clipShape(RoundedRectangle' in gallery
assert '.ultraThinMaterial' not in gallery and '.blur(' not in gallery
assert '180_000_000' in gallery and 'guard isPresented, !Task.isCancelled' in gallery
assert gallery.index('180_000_000') < gallery.index('showingGallery = true')
assert '.photosPicker(isPresented: $nativePresented' in gallery
assert 'if system { nativePresented = true }' in gallery
assert 'onSystem: { close([], system: true) }' in gallery
assert 'library.requestAccess()' in gallery and 'library.authorization == .notDetermined' in gallery
assert 'ComposerLibraryGrid(assets: assets, selection: items' in gallery
assert 'expanded ? maximumHeight : compactHeight' in gallery
assert 'panelVisible = false' in gallery and '280_000_000' in gallery
close_flow=gallery.split('} else if overlayEngaged {',1)[1].split('.photosPicker(',1)[0]
assert close_flow.index('panelVisible = false') < close_flow.index('280_000_000') < close_flow.index('showingGallery = false') < close_flow.index('onPick(confirmed)')
assert 'DragGesture' not in gallery.split('ComposerLibraryGrid(assets:',1)[1]
library=read('Sources/Views/ComposerLibraryGallery.swift')
assert 'count: 3)' in library and 'LazyVGrid(columns: columns, spacing: 2)' in library
assert 'ScrollView(.vertical)' in library and '.aspectRatio(1, contentMode: .fit)' in library
assert 'items.count < maxSelectionCount' in gallery
# Keep the compact Grok-style action pill while applying the user-selected
# accent to Add; retain explicit system-picker access with limited access.
footer=gallery.split('if library.canBrowse {\n                HStack',1)[1].split('.padding(.bottom, 10)',1)[0]
assert 'if library.authorization == .limited' in footer and 'Button(action: onSystem)' in footer
assert 'if items.isEmpty' in footer and 'GlassPillBackground()' in footer
assert 'Выберите не более \\(maxSelectionCount) фото или видео' in footer
assert '\\(items.count) выбрано' in footer and 'Text(verbatim: t("Добавить", "Add", "Додати"))' in footer
gallery_pill=gallery.split('private struct GalleryAddPillButtonStyle: ButtonStyle',1)[1].split('struct AttachmentPickerModifier',1)[0]
assert '.buttonStyle(GalleryAddPillButtonStyle(delivered: delivered))' in footer
assert 'let fill = delivered ? AppTheme.controlFill : AppTheme.accent' in gallery_pill
assert gallery_pill.count('Capsule().fill(fill)') == 2
assert '.foregroundStyle(delivered ? Color.secondary : AppTheme.actionInk)' in footer and '.disabled(delivered)' in footer
assert 'Добавить (' not in footer and '.padding(.horizontal, 22).padding(.vertical, 12)' in footer
assert '.frame(maxWidth: .infinity, alignment: .center)' in footer and '.frame(minHeight: 54)' in footer
thumbnail=library.split('private struct ComposerLibraryThumbnail: View',1)[1].split('enum ComposerLibraryResource',1)[0]
assert '.background(Color.white.opacity(0.94), in: Circle())' in thumbnail
assert 'Rectangle().strokeBorder(AppTheme.accent' not in thumbnail
assert 'PHPhotoLibrary.requestAuthorization(for: .readWrite)' in library
# Revoked library access must remove the fetch result, stop observation and
# clear reusable thumbnails; late callbacks cannot repopulate that cache.
refresh=library.split('func refresh()',1)[1].split('func requestAccess()',1)[0]
revoke=refresh.split('guard canBrowse else {',1)[1].split('}',1)[0]
assert all(token in revoke for token in ('assets = nil','thumbnails.removeAll()','unobserve()','return'))
assert refresh.index('thumbnails.removeAll()') < refresh.index('guard canBrowse')
assert 'generation = UUID(); cache.removeAllObjects()' in library
assert 'guard self.generation == generation else { return }' in library
assert 'if status == .authorized, let cached = thumbnails.image(for: key)' in thumbnail
assert 'if final && status == .authorized' in thumbnail
assert thumbnail.count('guard status == .authorized || status == .limited else') >= 2
assert 'guard generation == current else { return }' in thumbnail
assert 'options.isNetworkAccessAllowed = false' in library and 'cancelImageRequest' in library
assert 'PHAsset.fetchAssets(withLocalIdentifiers: [asset.localIdentifier]' in library
assert 'PHAssetResourceManager.default().requestData' in library
assert 'data.count <= ComposerLibraryResource.limit - bytes.count' in library
assert 'cancelDataRequest(id)' in library and 'done = true' in library
assert 'options.isNetworkAccessAllowed = true' in library
assert 'ComposerPickedMovie.fromData' in library
assert 'case .asset(let asset): return try await ComposerLibraryResource.attachment(asset)' in picker
assert 'case .system(let item): return try await attachment(from: item)' in picker
assert 'DragGesture(minimumDistance: 8, coordinateSpace: .global)' in gallery
assert 'setExpanded(true)' in gallery and 'onCancel()' in gallery
assert 'Все фото' not in gallery and 'systemName: "xmark"' not in gallery
assert 'onPick(Array(items.prefix(maxSelectionCount)))' in gallery
assert 'pendingItems = Array(items.prefix(maxSelectionCount))' in gallery
assert 'if !confirmed.isEmpty { onPick(confirmed) }' in gallery
assert '.onDisappear' in gallery
destination=gateway.split('.navigationDestination(isPresented: $showingThread)',1)[1].split('.sheet(isPresented: $creating)',1)[0]
assert 'ComposerPhotoPickerModifier(isPresented: $choosePhoto' in destination
assert 'maxSelectionCount: max(1, gallerySlots)' in destination
assert 'allowsVideos: galleryVideos, allowsImages: galleryImages' in destination
assert 'maxSelectionCount: max(1, maxSelectionCount)' in gallery
assert 'selectionBehavior: .ordered' in gallery
assert 'importMedia(items)' in destination
assert 'photo = item' not in gateway and '.onChange(of: photo)' not in gateway
assert 'for item in items.prefix(slots)' in gateway
assert 'ComposerMediaImporter.attachment(from: item)' in gateway and 'ComposerMediaImporter.attachment(from: item)' in opencode
assert 'CatalogLanguage.text("Медиа", "Media", "Медіа")' in gateway and 'CatalogLanguage.text("Медиа", "Media", "Медіа")' in opencode
policy=read('Sources/Models/ComposerMediaPolicy.swift')
assert 'nativeImages || fileAttachments' in policy and 'videoAttachments || fileAttachments' in policy
assert 'route == .nativePhoto' in gateway and 'route == .videoWithFrames' in gateway
assert 'documentAttachments.append(attachment)' in gateway
assert 'guard image == nil || api.supportsImages' in gateway
assert "images:!['hermes','ensemble'].includes(openedEngine)" in read('Gateway/server.mjs')
assert 'ComposerMediaPolicy.swift Support/composer-media-policy.test.swift' in read('codemagic.yaml')
# Keep the OS-granted provider lifetime: real loads start before onDrop returns.
drop=picker.split('enum ComposerDropReader',1)[1].split('struct CameraPicker',1)[0]
assert 'start(provider)' in drop and 'group.notify(queue: .main)' in drop
assert drop.index('start(provider)') < drop.index('group.notify(queue: .main)')
assert 'provider.loadDataRepresentation' in drop and 'provider.loadObject(ofClass: UIImage.self)' in drop
assert 'provider.loadFileRepresentation' in drop and 'ComposerPickedMovie.readFile(url)' in drop
assert 'ImageRace' in drop and 'guard !finished else' in drop and 'group.leave()' in drop
assert 'url.isFileURL' in drop and 'TelegramSessionAttachment' in drop
assert 'byteLimit' in drop and 'DispatchQueue.main.asyncAfter' in drop
for screen in (opencode, gateway):
    assert '.onDrop(of: ComposerDropReader.types, isTargeted: $isTranscriptDropTargeted)' in screen
    assert '.onDrop(of: ComposerDropReader.types, isTargeted: $isDropTargeted)' in screen
    drop_handler=screen.split('private func handleDrop(_ providers: [NSItemProvider]) -> Bool',1)[1]
    assert 'return ComposerDropReader.load(providers,' in drop_handler
assert 'try await addMedia(attachment' in gateway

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
print('Attachment UI: fixed three-column gallery at both detents, compact neutral selection pill, scrolling and smooth dismissal, opt-in PhotoKit and privacy picker fallback, bounded selected resource reads and shared attachment tiles')
