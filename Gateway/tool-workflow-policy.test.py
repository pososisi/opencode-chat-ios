"""Verify both chat entry points use the same project-scoped workflow picker."""
from pathlib import Path
root = Path(__file__).resolve().parent.parent
model = (root / "Sources/Models/ToolWorkflow.swift").read_text()
picker = (root / "Sources/Views/ToolWorkflowPicker.swift").read_text()
oc = (root / "Sources/Views/ChatView.swift").read_text()
gateway = (root / "Sources/Views/CodexDesk.swift").read_text()
assert 'static let maximumSteps = 8' in model and '16 * 1024' in model
assert 'ToolWorkflow.id(from: file)' in picker and 'ToolWorkflow.parse(bytes, file: file)' in picker
assert 'workspace/attachmentInfo' in picker and 'workspace/attachmentChunk' in picker
assert 'store.projectAttachmentInfo(directory: project, path: file)' in picker
assert 'store.projectAttachmentChunk(directory: project, path: file' in picker
assert 'api.importWorkspaceFile(path: (project as NSString).appendingPathComponent(recipe.fileName), fullAccess: false' in picker
assert 'store.importWorkspaceFile(directory: project, path: recipe.fileName' in picker
assert 'let received = try await read(recipe.fileName)' in picker and 'received == recipe' in picker
assert 'scopeIsCurrent' in picker and 'EngineRegistry.shared.activeProfile?.id == profile' in picker
assert 'metadata = try? await api.call("custom/list", allowWakeRetry: false)' in picker
assert 'onDraft(prompt)' in picker and 'let prompt = recipe.launchMessage' in picker
assert 'terminal/start' not in picker and 'runShell(' not in picker and 'URLSession' not in picker
assert 'send(' not in picker and 'thread/start' not in picker and 'turn/start' not in picker
for screen in (oc, gateway):
    assert 'ComposerAttachmentAction(id: "workflows"' in screen
    assert 'ToolWorkflowPicker(api:' in screen
    assert 'draft = prompt + (draft.isEmpty ? "" : "\\n\\n" + draft)' in screen
assert 'currentProjectBook(expected)' in oc
assert 'opened == selection && scope == api.profileScope && directory == currentFolder' in gateway
assert 'projects.contains(directory)' in gateway
assert 'No hidden retries or automatic continuation' in model
assert 'MCP always-ask' in model and 'POST' in model
print("Workflow library: both chat shells, scoped read/import, explicit draft only, existing permission gates")
