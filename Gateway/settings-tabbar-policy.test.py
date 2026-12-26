from pathlib import Path

root = Path(__file__).resolve().parents[1]
views = root / 'Sources/Views'
about = (views / 'AboutOpenedChatView.swift').read_text()
settings = (views / 'SettingsView.swift').read_text()
gateway = (views / 'CodexTabs.swift').read_text()
# Both engine settings routes share the same About destination. It must inherit
# native tab-bar visibility rather than changing it during pushes or pops.
assert 'NavigationLink { AboutOpenedChatView() }' in settings
assert 'SettingsAbout()' in settings and 'SettingsAbout()' in gateway
assert 'for: .tabBar' not in about
assert 'for: .tabBar' not in settings
assert 'for: .tabBar' not in gateway
print('Settings/About share native tab-bar visibility across engines')
