from pathlib import Path
root=Path(__file__).resolve().parents[1]
def read(p): return (root/p).read_text()
desk=read('Sources/Views/CodexDesk.swift')
chat=read('Sources/Views/ChatView.swift')
card=read('Sources/Views/SteelBrowserCard.swift')
model=read('Sources/Models/Models.swift')
assert 'if isBrowserItem(item) { appendBrowser(); continue }' in desk
assert 'case "opened_browser", "mcp__steel__opened_browser": label' not in desk
assert 'guard !browserInserted, let activity' in desk
assert 'shownSessions.formUnion' in desk and 'referenced.isDisjoint(with: shownSessions)' in desk
assert 'grouping.group(for: turnID, session: reference)' in chat
assert 'sortedBrowserRevision != browserRevision' in chat
assert 'SteelBrowserCard(activity:' in chat and 'SteelBrowserCard(activity:' in desk
assert 'isSteelBrowserTool' in model and 'isSteelBrowserStart' not in model
assert '.fullScreenCover(isPresented: $expanded)' in card
assert 'SteelLiveView(url: viewer' in card and '.allowsHitTesting(false)' in card
assert 'if let viewer, let session, !expanded' in card
assert 'Link(destination:' not in card and 'app.steel.dev' not in card and 'Открыть в Steel' not in card
assert 'interactive", value: "false"' in card and '.nonPersistent()' in card
assert 'requestGeneration == generation' in card
assert 'integration/browserView' in card and 'integration/browserStop' in card
print('Steel live card: grouped chat steps, stable session identity, read-only native fullscreen, no dashboard link')
