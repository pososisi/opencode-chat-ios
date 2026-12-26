from pathlib import Path
views = Path(__file__).resolve().parents[1] / 'Sources/Views'
for filename in ('ChatsView.swift','CodexDesk.swift'):
    source = (views / filename).read_text()
    assert 'WorkspaceBrandHeader(showsBeta: true)' in source
    assert source.index('WorkspaceBrandHeader(showsBeta: true)') < source.index('Button { showModels = true }')
header = (views/'ChatsView.swift').read_text().split('struct WorkspaceBrandHeader:',1)[1]
assert 'Text(verbatim: "Opened Chat")' in header and 'Text(verbatim: "BETA")' in header
assert header.index('Text(verbatim: "Opened Chat")') < header.index('Text(verbatim: "BETA")')
assert '.background(AppTheme.accent, in: Capsule())' in header and '.foregroundStyle(AppTheme.actionInk)' in header
assert 'paletteRevision' in header and '.minimumScaleFactor(showsBeta ? 0.58 : 0.75)' in header
assert '.fixedSize(horizontal: true, vertical: true)' in header
assert 'WorkspaceBrandHeader()' in (views/'RootView.swift').read_text()
print('Shared chat header: accent-colored BETA capsule, compact title, all engines')
