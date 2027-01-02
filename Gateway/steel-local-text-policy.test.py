from pathlib import Path

r=Path(__file__).resolve().parents[1]
def read(f): return (r/'Sources/Views'/f'{f}.swift').read_text()
card=read('SteelBrowserCard')
manual=read('SteelManualBrowser')
overlay=read('SteelFrozenTextOverlay')
full=card.split('private var fullScreenViewer:',1)[1].split('private func circleButton',1)[0]
chrome=card.split('private var manualChrome:',1)[1].split('@MainActor private func terminateSession',1)[0]
surface=manual.split('final class SteelTouchSurface:',1)[1].split('struct SteelRemoteKeyboard:',1)[0]
freeze=card.split('private func freezeVisiblePage()',1)[1].split('private var fullScreenViewer:',1)[0]
capture=surface.split('func snapshotVisiblePage()',1)[1].split('func updateImage',1)[0]

# User enters via the existing browser card, never a separate remote screenshot.
assert 'Button { freezeVisiblePage() }' in full
assert 'manual.copySelection()' not in card and 'func copySelection()' not in manual
assert 'guard live, ownerMode, attemptedTakeover, manual.connected, manual.inputReady' in freeze
assert '!manual.changingTab, !controlBusy, manual.dialog == nil' in freeze
assert 'let snapshot = visibleFrameSource.freeze()' in freeze
assert 'keyboardVisible = false' in freeze and 'frozenPage = snapshot' in freeze
assert 'weak var surface: SteelTouchSurface?' in overlay and 'surface?.snapshotVisiblePage()' in overlay
assert 'pixels.frame.intersection(bounds)' in capture and 'pixels.image' in capture
assert 'UIGraphicsImageRenderer(size: visible.size' in capture
assert 'image.draw(in: pixels.frame.offsetBy(dx: -visible.minX, dy: -visible.minY))' in capture
assert 'SteelGestureGeometry.frame(image:size, in:bounds, zoom:zoom, offset:offset)' in surface
assert 'SteelGestureGeometry.point(p, imageRect:pixels.frame, viewport:viewport' in surface

# Explicit local-only snapshot/text recognition; no image/data export or implicit copy.
assert 'UIImageView(image: image)' in overlay and '.scaleAspectFit' in overlay
assert 'ImageAnalyzer.Configuration([.text])' in overlay
assert 'interaction.allowLongPressForDataDetectorsInTextMode = false' in overlay
assert 'preferredInteractionTypes = .textSelection' in overlay
assert 'VNRecognizeTextRequest()' in overlay and 'VNImageRequestHandler(cgImage: image' in overlay
assert 'request.automaticallyDetectsLanguage = true' in overlay and '.textSelection(.enabled)' in overlay
assert 'withTaskCancellationHandler' in overlay and 'worker.cancel()' in overlay
assert 'task?.cancel()' in overlay and 'interaction.analysis = nil' in overlay and 'uiView.image = nil' in overlay
for forbidden in ('URLSession', 'FileManager', 'UIPasteboard', 'Data.write', 'write(to:', 'UIImageWriteToSavedPhotosAlbum', 'ShareLink', 'preferredInteractionTypes = .automatic', '.dataDetectors', 'Runtime.evaluate', 'Page.captureScreenshot', 'api.call', 'manual.paste'):
    assert forbidden not in overlay, forbidden
for forbidden in ('api.call', 'manual.copy', 'Page.captureScreenshot', 'Runtime.evaluate', 'UIPasteboard', 'URLSession'):
    assert forbidden not in freeze+capture, forbidden

# Hidden controls cannot turn a local selection into a remote action.
assert 'SteelFrozenTextOverlay(page: frozenPage)' in full
assert 'manual.inputReady && frozenPage == nil' in full
assert full.count('.disabled(frozenPage != nil)') >= 2
assert '.accessibilityHidden(frozenPage != nil)' in full
for trigger in ('controller', 'manual.activeTab', 'manual.changingTab', 'manual.connected', 'manual.dialog', 'live', 'scenePhase'):
    assert f'.onChange(of: {trigger})' in full
assert '.onDisappear { frozenPage = nil }' in full
assert 'frozenPage = nil; keyboardVisible = false' in card
assert 'view.onText = visible ?' in manual and 'view.onKey = visible ?' in manual
assert 'guard requestedVisibility != visible else { return }' in manual
assert 'self.requestedVisibility == visible' in manual and 'view.resetKeyboard()' in manual
assert 'Task { expanded = true; await takeControl() }' not in card
assert card.count('Button(action: openBrowser)') == 2
assert 'await show(fullScreen: true); await takeControl()' not in card
assert 'controller == "owner" || controller == "requested") ? 1_700_000_000 : 5_000_000_000' in card
assert 'controller != mode' in card and 'handoffReason != reason' in card and 'controlAvailable != available' in card

# Website geometry untouched. Local letterbox is adaptive/transparent; no
# opaque address-row slab or per-frame glass sampling of status overlays.
assert 'Color.black' not in full and 'backgroundColor = .clear; clipsToBounds = true' in surface
assert '.background { AppBackdrop().ignoresSafeArea() }' in full
assert '.background(.thinMaterial)' not in chrome and '.modifier(InteractiveGlassPillSurface())' in chrome
assert 'web.backgroundColor = .clear' in card and 'web.underPageBackgroundColor = .clear' in card
assert 'private struct SteelPanelBackground' in card and 'SteelPanelBackground(' in full
assert 'reduceMotion ? nil : .easeInOut(duration: 0.2)' in card
assert 'animation(chromeAnimation, value: manual.image)' not in card
assert 'animation(chromeAnimation, value: manual.viewport)' not in card
assert 'manual.copySelection()' not in card and 'manual.paste()' in card
print('Steel local text: visible cropped frame only, native Live Text and local OCR fallback, scope cleanup, disabled remote input, adaptive chrome and no frame animations')
