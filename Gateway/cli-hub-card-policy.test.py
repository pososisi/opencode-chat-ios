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

assert '.navigationTitle("CLI")' in view and 'IntegrationDetailHeader(title: "CLI"' in view
assert 'tool.privacyNotice' in view and 'https://reverseapi.dev/' in view
assert 'Python 3.11+' in view and 'Node.js 20.19+' in view
assert 'pypiWheel' in catalog and 'be3438ec3e0f8fe1f57ce4df9a1f3fc3e21da1a1b32761685f45a0ffbfdbd8bd' in catalog
assert r'stage \(engine)' in catalog and 'PIP_CONFIG_FILE' in (root/'Gateway/integration-isolator.py').read_text() and '--only-binary=:all:' in catalog
for name in ('Sources/Cloud/CloudBackupPrivacy.swift','Gateway/server.mjs','Sources/Network/OpenCodeClient.swift','Gateway/agent-instructions.mjs'):
    assert '.reverse-api' in (root/name).read_text(),name
assert 'n.hasSuffix(".har")' in (root/'Sources/Cloud/CloudBackupPrivacy.swift').read_text()
print('Reverse API Engineer: pinned separate PyPI package, explicit owner confirmation, isolated test-browser warning, protected capture backup policy')
