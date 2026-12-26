from pathlib import Path
root=Path(__file__).resolve().parents[1]
view=(root/'Sources/Views/CLIHubSettings.swift').read_text()
catalog=(root/'Sources/Models/CLIHubCatalog.swift').read_text()
assert view.count('embeddedInSection: true') == 2
assert 'Проверить зависимости' not in view and 'Нужна настройка' in view
assert 'Проверить программы на сервере' not in view and 'Для работы нужно' in view
assert 'Task { await prepareInstall() }' in view and 'confirmationCard(preview)' in view
assert 'dependencyRow("Python 3 + venv", found: probe.python)' in view
assert 'dependencyRow(name, found: !probe.missing.contains(dependency))' in view
assert 'dependencyRow("Chrome / Chromium", found: found)' in view
assert 'расширение в Chrome нужно подключить отдельно' in view
assert 'OPENED_CLI_BROWSER' in catalog and 'command -v "$app"' in catalog
assert 'CLIHubCatalog.plan(tool, packages: packages)' in view and 'approvedPlanHash: preview.hash' in view
print('CLI-Hub: unified header cards and explicit checked server dependencies; browser extension is separate')
