"""UI source regression for the separate 12-icon page and durable selection receipt."""
from pathlib import Path
import re
root = Path(__file__).resolve().parents[1]
grid = (root/'Sources/Views/AppIconGrid.swift').read_text()
appearance = (root/'Sources/Views/AccentColorView.swift').read_text()
about = (root/'Sources/Views/AboutOpenedChatView.swift').read_text()
variants = re.search(r'^    case ([^\n]+)', grid, re.M).group(1).split(', ')
assert len(variants) == 12 and variants[0] == 'standard'
assert 'count: 3)' in grid and 'ForEach(AppIconVariant.allCases)' in grid
for variant in variants:
    assert list((root/'Resources').rglob('icon-preview-'+variant+'.imageset')), variant
assert 'NavigationLink { ScreenshotBadgeSettings() }' in appearance
assert 'NavigationLink { AppIconSettings() }' in appearance
assert appearance.index('NavigationLink { ScreenshotBadgeSettings() }') < appearance.index('NavigationLink { AppIconSettings() }') < appearance.index('Section("Акцентные цвета")')
assert 'AppIconGrid()' not in appearance
assert 'AppIconGrid()' in grid.split('struct AppIconSettings', 1)[1]
sync = grid.split('func sync()', 1)[1].split('func choose', 1)[0]
assert sync.index('UserDefaults.standard.string(forKey: Self.confirmedKey)') < sync.index('UIApplication.shared.alternateIconName')
assert 'selected = .standard' not in sync
choose = grid.split('func choose(', 1)[1].split('func clearError', 1)[0]
assert 'setAlternateIconName(variant.alternateName)' in choose and 'if let failure' in choose
assert 'else {\n                    self.remember(variant)' in choose
assert 'UserDefaults.standard.set(variant.rawValue, forKey: Self.confirmedKey)' in grid
assert 'selection.selected == variant' in grid
assert 'iconSelection.selected.previewName' in appearance and 'iconSelection.selected.previewName' in about
print('App icons: 12 assets, separate 3-column page, confirmed state shared and persisted')
