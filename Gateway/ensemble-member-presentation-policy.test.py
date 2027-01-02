"""Friendly member display is separate from routing, identity and attribution."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
desk = (root/'Sources/Views/CodexDesk.swift').read_text()
model = (root/'Sources/Models/EnsembleMemberPresentation.swift').read_text()
history = (root/'Sources/Models/ProcessHistory.swift').read_text()
ci = (root/'codemagic.yaml').read_text()
assert 'ensembleSender: api.engineID == "ensemble" ? EnsembleMemberPresentation.resolve(item: item, turn: turn) : nil' in desk
assert 'Text(verbatim: sender.name(localize: CatalogLanguage.text))' in desk
assert 'modelLabel: MessageModelLabel.desk(engineID: api.engineID, engine: api.engineName, turn: turn, item: item' in desk
assert 'ModelAttributionCaption(label: item.modelLabel' in desk
assert 'history.append(DeskMessage(id: messageKey, kind: .assistant' in desk
assert 'identity?.name(localize: CatalogLanguage.text)' in history
assert 'EnsembleMemberPresentation.startedMembers(item: item, turn: turn)' in history
assert 'summary.steps.append(.init(id: key' in history
assert 'openedRoleNames' in model and 'openedMemberName' in model
assert 'openedMemberRole' in model and 'openedMemberProgram' in model
assert 'id + "-event"' in model and 'openedStartedMembers' in model
assert 'EnsembleMemberPresentation.swift Support/ensemble-member-presentation.test.swift' in ci
print('Ensemble friendly member labels: separate attribution, stable IDs, actual roster and snapshot names')
