from pathlib import Path
root=Path(__file__).resolve().parent.parent
picker=(root/'Sources/Views/DirectoryPickerView.swift').read_text().split('struct NewProjectView',1)[1]
chat=(root/'Sources/Views/ChatsView.swift').read_text()
desk=(root/'Sources/Views/CodexDesk.swift').read_text()
gateway=(root/'Sources/Network/CodexGateway.swift').read_text()
open_code=(root/'Sources/Network/OpenCodeClient.swift').read_text()
store=(root/'Sources/Stores/AppStore.swift').read_text()
backup=(root/'Sources/Cloud/PortableServerBackup.swift').read_text()
server=(root/'Gateway/server.mjs').read_text()
assert 'Section("Папки")' not in picker
assert 'ProjectLayout.slug(name)' in picker
assert 'NewProjectView(loadRoot:' in desk and 'NewProjectView(loadRoot:' in chat
assert '.alert("Новый проект"' not in desk
assert 'Среда по умолчанию' not in desk
assert 'let paths = projects' in desk and '[home] + projects' not in desk
assert 'ProjectLayout.defaultPath(root: home)' in desk
assert 'projectDirectories()' in desk and 'project/list' in gateway
assert 'try await ensureDefaultProject(root: root)' in open_code
assert 'ProjectLayout.ordered(children.filter(\\.isDirectory)' in open_code
assert 'ProjectLayout.path(directory) == project.canonical' in open_code
assert 'ProjectLayout.isDirectChild(directoryValue, root: root)' in store
assert 'root = api.cwd' in backup and 'root = try await store.openCodeBackupRoot()' in backup
assert 'sourceRoot: root' in backup
assert 'ProjectLayout.restoredDirectory' in backup and 'ProjectLayout.restoredDirectory' in store
assert 'projectSlug(params?.name)' in server
assert 'newThreadFolder(params?.cwd)' in server
assert 'thread.cwd=restoredProjectFolder' in server
print('All engine project layout and MEGA source policies passed')
