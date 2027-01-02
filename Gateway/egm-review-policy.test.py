from pathlib import Path
r=Path(__file__).resolve().parents[1]
read=lambda n:(r/n).read_text()
ui=read('Sources/Views/AgentSkillsSettings.swift')
gateway=read('Gateway/server.mjs')
assert '!["codex", "claude"].contains(api?.engineID ?? "opencode")' in ui
assert 'if skill == "elephant-goldfish-model", experimentalEGM' in ui
assert '"Экспериментально", "Experimental", "Експериментально"' in ui
assert '["codex", "claude", "ensemble"].contains(api.engineID)' in ui
assert 'confirmedEvidence = evidence' in ui and 'confirmedReviewer = selected' in ui
assert 'confirmedScope' in ui and 'requestId' in ui and '["confirmed"] = true' in ui
assert 'route.host' in ui and 'transportReady' in ui
assert 'egm/cancel' in ui and 'egm/status' in ui and 'allowWakeRetry: false' in ui
assert gateway.index("if(['egm/options','egm/status','egm/cancel'].includes(method))")<gateway.index('const account = await accountFor(method)')
assert "newThreadFolder(params.cwd)!==params.cwd" in gateway
assert 'egm-review.mjs' in read('setup.sh') and 'egm-review.mjs' in read('Gateway/install.sh') and 'egm-review.mjs' in read('project.yml')
assert '"egm-review"' in read('Sources/Models/OpenedMenuRequest.swift') and 'case "egm-review":' in read('Sources/Views/CodexIntegrations.swift')
assert 'case "egm-review": return Result(state: .unverified)' in read('Sources/Views/OpenedMenuEvidence.swift')
assert 'OPENED_CATALOG_REVISION"] = "20"' in read('Sources/Stores/AppStore.swift')
menu=read('Sources/Views/CodexModelsView.swift')
desk=read('Sources/Views/CodexDesk.swift')
assert 'modelChoices(&menu, reviewer: true)' in menu and 'modelChoices(&menu)' in menu
assert 'tree.guarding { reviewerScope == scope && actionScopeIsCurrent() }' in menu
assert 'enabled: selectedReviewer != nil' in menu and 'enabled: selectedEnsembleReviewer != nil' in menu
assert 'reviewerInstalled' in menu and 'showNativeReviewer' in menu
assert '["codex", "claude"].contains(api.engineID)' in menu
assert 'egm/pluginStatus' in menu and 'egm/options' in menu
assert 'egm/pluginInstall' in ui and 'EGMIntegrationSettings' in ui
assert 'reviewerScope' in menu and 'scopedReviewerOptions' in menu
assert 'preferredReviewer' in ui and 'reviewSheet' in menu and 'reviewChat:' in desk
assert 'Основной агент' in menu and 'Ревьюер' in menu and 'roleTeams' in menu
assert 'api.egmBundled' in menu and "egmBundled:openedEngine==='ensemble'" in gateway
assert 'p.chat' in read('Gateway/egm-review.mjs') and 'job.chat!==p.chat' in read('Gateway/egm-review.mjs')
print('EGM policy: engine-specific badges, explicit plan/host confirmation, scoped no-wake status/cancel, menu and installer parity')

assert 'egm/pluginToggle' in ui and 'canToggle' in ui
assert "case 'egm/pluginToggle'" in read('Gateway/claude-engine.mjs')
assert "['plugin',p.enabled?'enable':'disable','egm@egm']" in read('Gateway/egm-review.mjs')
