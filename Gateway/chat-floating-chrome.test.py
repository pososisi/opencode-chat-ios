"""Source regression: chat surfaces must scroll below floating chrome on both engine paths."""
from pathlib import Path
r = Path(__file__).resolve().parents[1]
def read(path): return (r/path).read_text()
chrome=read('Sources/Views/GlassChrome.swift')
opencode=read('Sources/Views/ChatView.swift')
codex=read('Sources/Views/CodexDesk.swift')
observer=read('Sources/Views/ChatScrollObserver.swift')
open_body=opencode.split('private var mainContent: some View {',1)[1].split('private var scrollingMessages:',1)[0]
gateway_body=codex.split('.navigationDestination(isPresented: $showingThread)',1)[1].split('.alert("Переименовать чат"',1)[0]
for body,focus in [(open_body,'composerFocused'),(gateway_body,'focus')]:
    assert '.chatFloatingChrome(keyboardFocused: '+focus+')' in body
    assert '.clipped()' not in body
    assert '.toolbar('+focus+' ? .hidden : .visible, for: .tabBar)' in body
assert 'safeAreaInset(edge: .top, spacing: 0)' in chrome
assert 'safeAreaInset(edge: .bottom, spacing: 0)' in chrome
assert '.padding(.bottom, keyboardFocused ? 6 : 14)' in chrome
assert '.scrollEdgeEffectHidden(true, for: .vertical)' in chrome
assert 'self.scrollClipDisabled()' in chrome
assert '.chatTranscriptEdges()' in opencode and '.chatTranscriptEdges()' in codex
assert 'scrollView.clipsToBounds = false' in observer
assert 'scrollView.adjustedContentInset' in observer
assert 'ChatBottomAnchor(state: chatScroll)' in opencode and 'ChatBottomAnchor(state: chatScroll)' in codex
print('Chat chrome: both engines have floating top/bottom controls, no hard clipping, 14pt composer lift and preserved keyboard/bottom anchoring')
assert 'ChatHeaderButtonGlyph(symbol: "chevron.left")' in opencode
assert 'ChatHeaderButtonGlyph(symbol: "ellipsis")' in opencode
# The matte circles no longer paint a gray controlFill over the material.
glyph=opencode.split('struct ChatHeaderButtonGlyph: View',1)[1].split('struct ChatHeaderChrome',1)[0]
assert '.frame(width: 44, height: 44)' in glyph and '.contentShape(Circle())' in glyph
assert '.accentActionForeground()' in glyph
assert 'glyph.glassEffect(reduceMotion ? .regular : .regular.interactive(), in: Circle())' in glyph
assert 'if reduceTransparency {' in glyph and 'Circle().fill(Color(uiColor: .secondarySystemBackground))' in glyph
assert 'glyph.background(Circle().fill(.regularMaterial))' in glyph
assert 'ChromeCircleBackground(' not in glyph
# Both engine paths give the visible native glass button its own UIMenu.
header=opencode.split('private var topBar: some View',1)[1].split('private var bottomInset:',1)[0]
managed=read('Sources/Views/CodexModelsView.swift').split('private var headerMenu:',1)[1].split('private func',1)[0]
assert 'glassSymbol: "ellipsis"' in header and 'glassSymbol: "ellipsis"' in managed
menu=read('Sources/Views/PersistentNativeMenu.swift')
modern=menu.split('if #available(iOS 26.0, *), let glassSymbol, !reduceTransparency {',1)[1].split('} else {',1)[0]
assert 'NativeButton(' in modern and '.frame(width: 44, height: 44)' in modern
assert '.overlay' not in modern and 'label()' not in modern
assert 'var configuration = UIButton.Configuration.glass()' in menu
assert 'configuration.cornerStyle = .capsule' in menu and 'configuration.contentInsets = .zero' in menu
assert 'button.configuration = configuration' in menu and 'button.showsMenuAsPrimaryAction = true' in menu
assert 'configuration.baseForegroundColor = accent' in menu
# Keep the existing quota chip and older header/control materials untouched.
assert '.background(GlassPillBackground())' in read('Sources/Views/CodexLimits.swift')
assert '.refreshable { await api.loadLimits(force: true) }' in read('Sources/Views/CodexLimits.swift')
assert 'else if floatsOverContent {\n                Circle().fill(.regularMaterial)' in chrome
assert 'Circle().fill(Color(uiColor: .secondarySystemBackground))' in chrome
print('Shared chat header: matte circular back button and native visible iOS 26 glass ellipsis menu anchor; legacy and accessibility fallback preserved.')
