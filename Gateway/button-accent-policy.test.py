#!/usr/bin/env python3
"""Verify contextual action tint, without changing the saved palette or menu/input behavior."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
def read(name):
    return (root / name).read_text()
app = read('Sources/App/OpenedChatApp.swift')
assert '.tint(theme.accent)' in app and r'.environment(\.paletteRevision, theme.revision)' in app
helper = read('Sources/Views/AccentActionForeground.swift')
for token in ('AppTheme.accent', 'AppTheme.accentBright', 'UIColor(AppTheme.chatBackground)',
              'resolvedColor(with: traits)', 'Color(uiColor: resolved)', 'minimumContrast: Double = 3',
              'contrast == .increased', 'Color.secondary', r'@Environment(\.isEnabled)',
              r'@Environment(\.paletteRevision)', r'@Environment(\.colorSchemeContrast)',
              'semanticTint ?? AccentActionForeground.color'):
    assert token in helper, token
assert 'ThemeStore.shared.' not in helper and 'UserDefaults' not in helper
chat = read('Sources/Views/ChatView.swift')
header = chat.split('struct ChatHeaderButtonGlyph:', 1)[1].split('struct ChatHeaderChrome', 1)[0]
assert '.accentActionForeground()' in header and '.frame(width: 44, height: 44)' in header
assert '.glassEffect(reduceMotion ? .regular : .regular.interactive(), in: Circle())' in header
assert 'AppTheme.controlFill' not in header
native = read('Sources/Views/PersistentNativeMenu.swift')
assert 'UIButton.Configuration.glass()' in native and 'configuration.baseForegroundColor = accent' in native
assert 'glassSymbol: "ellipsis"' in chat and 'glassSymbol: "ellipsis"' in read('Sources/Views/CodexModelsView.swift')
attachment = read('Sources/Views/ComposerAttachmentMenu.swift')
assert 'Image(systemName: "paperclip")' in attachment and '.accentActionForeground()' in attachment
composer = chat.split('struct ChatComposerGlyph:', 1)[1]
assert 'var tint: Color? = nil' in composer and '.accentActionForeground(semanticTint: tint)' in composer
voice = read('Sources/Views/VoiceMessageComposer.swift')
assert 'AppTheme.actionGradient' in voice or 'AppTheme.accent' in voice
assert 'mic' in voice and ('Color.red' in voice or '.red' in voice)
assert 'AppTheme.actionGradient' in chat
welcome = read('Sources/Views/ServicePicker.swift').split('struct WelcomeAction: View', 1)[1].split('extension View', 1)[0]
assert '.buttonStyle(AccentGradientPillButtonStyle())' in welcome
assert 'AppTheme.actionGradient' in read('Sources/Views/AccentGradientPillButtonStyle.swift')
for filename, action in [
    ('CatalogSearch', 'Image(systemName: "xmark.circle.fill")'),
    ('IntegrationCredentialControls', 'Image(systemName: revealed ? "eye.slash" : "eye")'),
    ('MarkdownText', 'Image(systemName: copied ? "checkmark" : "doc.on.doc")'),
    ('ReasoningSlider', 'private func stepButton'),
    ('SteelBrowserCard', 'private func circleButton'),
    ('ProjectVideoCard', 'Image(systemName: "xmark.circle.fill")'),
    ('CodexLimits', 'Image(systemName: "gauge")')
]:
    code = read('Sources/Views/' + filename + '.swift')
    assert action in code and '.accentActionForeground(' in code.split(action, 1)[1][:700], filename
assert '.refreshable { if isConnected && !isRefreshingTools { await refreshTools() } }' in read('Sources/Views/ExaSettingsView.swift')
# The provider picker now uses the shared search field; its clear action is
# covered by the CatalogSearch assertion above.
assert 'CatalogSearchField(text: $search' in read('Sources/Views/AddProviderView.swift')
preview = read('Sources/Views/InteractiveImagePreview.swift')
assert 'button.tintColor = UIColor(AccentActionForeground.color(darkSurface: true))' in preview
gallery = read('Sources/Views/AttachmentPickers.swift')
assert '.buttonStyle(GalleryAddPillButtonStyle(delivered: delivered))' in gallery
assert 'let fill = delivered ? AppTheme.controlFill : AppTheme.accent' in gallery and gallery.count('Capsule().fill(fill)') >= 2
assert 'delivered ? Color.secondary : AppTheme.actionInk' in gallery
assert 'onRemove' in gallery
# Native toolbar text had remained white on Liquid Glass in Build88 despite
# the app tint. Explicitly color ordinary labels while keeping system roles.
for name in ('ModelsView', 'CodexDesk', 'CodexModelsView', 'EnsembleMemberConnectionView',
             'ClaudeAccountLoginView', 'CustomProviderView', 'AddProviderView', 'ProviderAPIsView'):
    code = read('Sources/Views/' + name + '.swift')
    assert '.cancellationAction' in code and '.accentActionForeground(minimumContrast: 4.5)' in code, name
for name in ('ModelsView', 'CodexModelsView'):
    code = read('Sources/Views/' + name + '.swift')
    assert 'Image(systemName: "plus.circle").accentActionForeground()' in code, name
    assert 'PersistentNativeMenu(scope:' in code and ('provider-add' in code or '|add|' in code)
for name in ('CustomProviderView', 'CodexModelsView'):
    assert "CustomKeySaveButton(enabled: canSave" in read("Sources/Views/" + name + ".swift")
print('Button accents: native tint, custom action foreground/fallback, semantic recording and disabled, media add, fixed chrome and unchanged gradient')
