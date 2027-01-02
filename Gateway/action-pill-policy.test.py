#!/usr/bin/env python3
"""Regression checks for the shared elongated accent CTA."""
from pathlib import Path

root = Path(__file__).resolve().parents[1]
def read(name):
    return (root / 'Sources/Views' / (name + '.swift')).read_text()

style = read('AccentGradientPillButtonStyle')
assert 'struct AccentGradientPillButtonStyle: ButtonStyle' in style
assert 'configuration.label' in style and 'configuration.isPressed' in style
assert '#available(iOS 26.0, *), enabled, !reduceMotion, !reduceTransparency' in style
assert '.glassEffect(.regular.interactive(), in: Capsule())\n                .background(AppTheme.actionGradient, in: Capsule())' in style
assert style.count('.background(AppTheme.actionGradient, in: Capsule())') == 2
assert '.foregroundStyle(AppTheme.actionInk)' in style
assert '.opacity(enabled ? (isPressed ? 0.88 : 1) : 0.45)' in style
assert 'enabled && isPressed && !reduceMotion' in style
assert '.animation(reduceMotion || !enabled ? nil' in style
for gesture in ('DragGesture(', 'onTapGesture', 'onLongPressGesture', 'PrimitiveButtonStyle', 'configuration.trigger'):
    assert gesture not in style, gesture

picker = read('ServicePicker')
welcome = picker.split('struct WelcomeAction: View {', 1)[1].split('extension View {', 1)[0]
assert 'Button(action: action)' in welcome
assert '.frame(maxWidth: .infinity, minHeight: 52)' in welcome
assert '.buttonStyle(AccentGradientPillButtonStyle())' in welcome
assert '.buttonStyle(.plain)' not in welcome and 'RoundedRectangle' not in welcome

# Shared component covers the real Connect flow, plus existing per-engine
# sign-in and save actions. Their closures and disabled conditions remain.
for name in ('LinkServerView', 'ServicePicker', 'ClaudeAccountLoginView', 'EnsembleMemberConnectionView'):
    assert 'WelcomeAction(title:' in read(name), name
assert 'WelcomeAction(title: isConnecting ? "Подключаемся…" : "Подключиться", action: connect)\n                    .disabled(!canConnect)' in read('LinkServerView')
assert "CustomKeySaveButton(enabled: providerCanSave, busy: busy)" in read("EnsembleMemberConnectionView")
assert "WelcomeAction(title: busy" in read("CustomKeyForm")
assert 'role: .destructive' in read('EnsembleMemberConnectionView')
about = read('AboutOpenedChatView')
assert 'Link(destination: repository)' in about and '.modifier(AccentGradientPillSurface())' in about
assert 'ShareLink(item: repository)' in about and '.modifier(InteractiveGlassPillSurface())' in about
# Existing elongated native action buttons opt into native glass with the same
# tint and capsule fallback. Compact toolbar and permission controls remain as-is.
native = read('NativeStretchActionButton')
assert '#available(iOS 26.0, *), enabled, !reduceMotion, !reduceTransparency' in native
for mode in ('.glassProminent', '.glass', '.borderedProminent', '.bordered'):
    assert f'content.buttonStyle({mode}).buttonBorderShape(.capsule)' in native
for flag in ('\\.isEnabled', '\\.accessibilityReduceMotion', '\\.accessibilityReduceTransparency'):
    assert flag in native, flag
assert '.tint(' not in native and 'AppTheme.' not in native
assert 'Gesture' not in native and 'Button(action:' not in native
for name, binding in (
    ('AgentIntegrationSettings', '.nativeStretchActionButton().tint(AppTheme.accent)'),
    ('CLIHubSettings', '.nativeStretchActionButton().tint(AppTheme.accent).disabled(!mayPrepare)'),
    ('XtoolImportControl', '.nativeStretchActionButton().tint(AppTheme.accent).disabled(disabled || unsupported)'),
    ('SteelBrowserCard', '.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)'),
    ('CodexDesk', '.nativeStretchActionButton().disabled(api.busy)'),
    ('ModelsView', '.nativeStretchActionButton()'),
):
    assert binding in read(name), (name, binding)
assert '.buttonBorderShape(.capsule)' not in read('ChatView') and '.nativeStretchActionButton(' not in read('ChatView')
assert '.nativeStretchActionButton(prominent: false).tint(AppTheme.primaryInk)' in read('IntegrationDependencyCard')
# The existing gallery delivery guard/fill/ink and browser action semantics are retained.
gallery = read('AttachmentPickers')
galleryStyle = gallery.split('private struct GalleryAddPillButtonStyle: ButtonStyle', 1)[1].split('struct AttachmentPickerModifier', 1)[0]
assert 'guard !delivered, !items.isEmpty else { return }' in gallery
assert 'GalleryAddPillButtonStyle(delivered: delivered)' in gallery and '.disabled(delivered)' in gallery
assert 'let fill = delivered ? AppTheme.controlFill : AppTheme.accent' in galleryStyle
assert '#available(iOS 26.0, *), enabled, !delivered, !reduceMotion, !reduceTransparency' in galleryStyle
assert 'label.glassEffect(.regular.interactive(), in: Capsule())' in galleryStyle
assert galleryStyle.count('.background(Capsule().fill(fill))') == 2
browser = read('SteelBrowserCard')
# Retry is only rendered in the branch after loading/controlBusy progress.
assert browser.index('else if loading || controlBusy') < browser.index('Button(CatalogLanguage.text("Повторить", "Retry"')
assert 'guard live, let session, !controlBusy else { return }' in browser
browserStyle = browser.split('private struct SteelControlPillButtonStyle: ButtonStyle', 1)[1].split('private struct SteelLiveView', 1)[0]
assert browser.count('.buttonStyle(SteelControlPillButtonStyle())') == 2
assert '.disabled(controlBusy || manual.changingTab || manual.dialog != nil)' in browser
assert '.disabled(controlBusy || loading)' in browser
assert '#available(iOS 26.0, *), enabled, !reduceMotion, !reduceTransparency' in browserStyle
assert 'label.glassEffect(.regular.interactive(), in: Capsule())' in browserStyle
assert '.background(.regularMaterial, in: Capsule())' not in browserStyle
assert 'label.background(GlassPillBackground())' in browserStyle
for custom in (galleryStyle, browserStyle):
    assert 'configuration.label' in custom and 'configuration.isPressed' in custom
    for gesture in ('DragGesture(', 'onTapGesture', 'onLongPressGesture', 'PrimitiveButtonStyle', 'configuration.trigger'):
        assert gesture not in custom, gesture
print('Action pill: shared gradient, native iOS26 interaction, accessible fallback, native activation, Connect/sign-in/save and native task CTA entry points')
