from pathlib import Path

root = Path(__file__).resolve().parent.parent
view = (root/'Sources/Views/ProcessSummaryView.swift').read_text()
history = (root/'Sources/Models/ProcessHistory.swift').read_text()
trace = (root/'Sources/Models/ProcessTrace.swift').read_text()
progress = (root/'Sources/Models/SessionProgress.swift').read_text()
actions = (root/'Sources/Models/ProcessActionKind.swift').read_text()
assert 'step.kind != .request && step.kind != .answer' in view
assert 'step.title != "Сообщение о ходе работы"' in view
assert 'evidenceCard(' not in view
assert 'UIPasteboard' not in view
assert 'Цель действия' not in view and 'Код выхода' not in view
assert '[.tool, .exitCode, .model, .resultSize].contains(field.kind)' in view
assert 'if shell { return nil }' in view
assert 'step.kind == .reasoning && step.evidence.isEmpty' not in view
assert 'type == "userMessage" || type == "agentCommentary" { continue }' in history
assert 'case "userMessage", "agentMessage", "agentCommentary":\n            return []' in trace
assert 'ProcessActionKind.command(item["command"] as? String' in history
assert 'item["commandActions"]' in history
assert 'ProcessActionKind.command(input?["command"]?.stringValue' in progress
assert 'request.displayText' not in progress
assert 'ChatContextTitle.stripping(from: text)' not in progress
assert 'case "rg": return args.contains("--files") ? .list : .search' in actions
assert '.textSelection(.enabled)' in view
assert '@StateObject private var detailSource = ProcessDetailSource()' in view
assert '@ObservedObject var source: ProcessDetailSource' in view
assert 'source.progress?.steps.first(where: { $0.id == initialStep.id })' in view
assert '.onChange(of: progress) { _, next in detailSource.progress = next }' in view
assert 'HermesApprovalCard' in view
for lang in ('ru','en','uk'):
    strings = (root/f'Resources/{lang}.lproj/Localizable.strings').read_text()
    for label in ['Список файлов','Запуск тестов','Сборка проекта','Работа с Git','Установка зависимостей']:
        assert f'"{label}" =' in strings
assert 'Sources/Models/ProcessActionKind.swift Support/process-action-kind.test.swift' in (root/'codemagic.yaml').read_text()
print('Process summary policy passed')
