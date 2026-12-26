from pathlib import Path
s=(Path(__file__).resolve().parents[1]/'Sources/Views/PluginCatalogViews.swift').read_text()
packages=s.split('private var matchingPackages:',1)[1].split('private var activeAppRows:',1)[0]
assert 'entries.filter' in packages and 'item.name' in packages and 'item.category' in packages
assert 'matchingPackages.filter { !$0.installed }' in packages
assert 'matchingPackages.filter { $0.installed }' in packages
apps=s.split('private var matchingApps:',1)[1].split('private var catalogLoading:',1)[0]
assert '(activeAppRows + discoverableAppRows).filter' in apps
assert 'query.matches([app.name, app.status, app.installURL?.path' in apps
sections=s.split('private var nativeSections:',1)[1].split('private var nativeAppsSection:',1)[0]
assert 'else if !matchingApps.isEmpty' in sections
assert 'ForEach(matchingApps) { app in nativeAppRow(app) }' in sections
assert 'matchingPackages.isEmpty && matchingApps.isEmpty' in sections and 'catalogIncomplete' in sections and 'catalogLoading' in sections
layout=s.split('private var packageSections:',1)[1].split('private var upgradeSection:',1)[0]
assert layout.index('Каталоги плагинов') < layout.index('CatalogSearchField') < layout.index('ForEach(visible)')
search=layout.split('CatalogSearchField',1)[1].split('ForEach(visible)',1)[0]
assert '.listRowBackground(Color.clear)\n        }\n        if' in search
assert 'Section {' in search # separate native grouped card, top corners restored
print('Plugin search: packages and both app groups, direct matches, native rounded result section, incomplete inventory handled')
