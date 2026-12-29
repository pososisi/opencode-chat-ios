from pathlib import Path
root = Path(__file__).resolve().parents[1]
view = (root / 'Sources/Views/CodexModelsView.swift').read_text()
engine = (root / 'Gateway/ensemble-engine.mjs').read_text()
section = view.split('    private struct EnsembleTeam:',1)[1].split('    private func providerSnapshot',1)[0]
assert 'ensembleRoster' not in view and 'DisclosureGroup' not in section
assert 'members.count == 2' in section and 'members[0] != members[1]' in section
assert 'seen.insert(id).inserted' in section and 'openedEnsembleMembers' in section
assert 'catalogMembers.union(reported)' in section and '$0.value != "notConfigured"' in section
assert 'ForEach(members' not in section and 'ForEach(teams)' not in section
assert 'CatalogQuery(ensembleSearchBinding.wrappedValue)' in section
assert 'query.matches([model, provider, selectedProgramTitle])' in section
assert 'ensembleRoleTab == .main ? $ensembleMainSearch : $ensembleReviewerSearch' in section
assert 'let searchBinding: Binding<String> = api.engineID == "ensemble" ? ensembleSearchBinding : $search' in view
assert 'ModelCatalogSurface(search: searchBinding, refresh: refreshModels)' in view
surface = (root / 'Sources/Views/ModelsView.swift').read_text()
assert 'var showsSearch = true' in surface and 'if showsSearch {' in surface
assert 'ModelCatalogSurface(search: $search, refresh:' in surface
assert 'selectedEnsembleTeam?.members[1 - ensembleRoleIndex]' in section
assert 'opposite == nil || $0.members[1 - ensembleRoleIndex] == opposite' in section
assert 'ensembleRoleCandidates.contains(where: { $0.id == team.id })' in section
assert 'api.select(team.id)' in section and 'api.setModelVisible(team.id, true)' in section
assert 'reverseEnsembleTeam?.id == team.id' in section and 'Array(current.members.reversed())' in section
card=section.split('private func ensembleEngineCard(_ candidates:',1)[1].split('private var ensembleCatalogContent:',1)[0]
assert card.count('Menu {')==1
assert 'ensembleSelectedMember.map(ensembleMemberTitle)' in card
assert 'ensembleMemberStatus(program)' in card and 'Button { selectEnsembleRole(pair) }' in card
assert 'selectedEnsembleTeam == nil' in card and 'pair.members[1 - ensembleRoleIndex]' in card
assert 'Поменять роли' in card
catalog=section.split('private var ensembleCatalogContent:',1)[1].split('private func openEnsembleMemberConnection',1)[0]
assert 'ensembleEngineCard(candidates)' in catalog and 'ensembleMemberConnectionRow' not in view
assert 'Выбрать движок' not in catalog and 'Подключение и API-ключи' not in catalog
assert 'Button { openEnsembleMemberConnection(program, expectedScope: actionScope) }' in catalog and 'ModelProviderMenuIcon()' in catalog
assert 'if let program = ensembleSelectedMember { openEnsembleMemberConnection(program) }' in view
assert 'ensembleSelectedMember == program' in section and 'expectedScope == nil || expectedScope == ensembleRoleScope' in section
assert 'ModelProviderHeader' in catalog and 'ModelToggleRow' in catalog
assert 'allEntries.filter { api.ensembleRoleModelVisible($0, role: role, program: program) }' in catalog
assert 'api.setEnsembleRoleModelsVisible(allEntries, role: role, program: program' in catalog
assert 'api.setEnsembleRoleModelVisible(model, role: role, program: program' in catalog
assert 'EnsembleMemberConnectionTarget(program: program, scope: ensembleScope,' in section
assert 'team: api.model, role: ensembleRoleTab.rawValue' in section and 'api.call(' not in section and 'api.run' not in section
assert '.sheet(item: $ensembleMemberConnection' in view and 'ensembleRoleScope == scope' in view
assert 'ensembleScope + "|" + String(scenePhase == .active)' in view
assert 'selection: $ensembleRoleTab' in view and '.pickerStyle(.segmented)' in view
assert '.tag(EnsembleRoleTab.main)' in view and '.tag(EnsembleRoleTab.reviewer)' in view
surface_body = view.split('private var catalogSurface:',1)[1].split('private var catalogToolbar:',1)[0]
assert 'if api.engineID == "ensemble" {\n                    ensembleCatalogContent\n                } else {\n                    regularCatalogContent(groups)' in surface_body
regular_body = view.split('private func regularCatalogContent(',1)[1].split('private var catalogSurface:',1)[0]
assert 'providerSection(group)' in regular_body
snapshot = view.split('private func catalogSnapshot(',1)[1].split('    var body:',1)[0]
assert 'api.profileScope' in snapshot and 'scopedEnsembleStates.sorted' in snapshot
assert 'ensembleRoleTab.rawValue' in snapshot and 'api.ensembleRoleVisibilityRevision' in snapshot
assert 'ensembleStatusLoading' in snapshot and 'ensembleStatusFailed' in snapshot
assert 'api.visibleIDs.sorted(), api.model' in snapshot
refresh = view.split('private func refreshEnsembleStatus() async',1)[1].split('private func providerSection',1)[0]
assert 'ensembleScope == scope, ensembleStatusRequest == request' in refresh
assert 'api.isNetworkActive' in refresh and '!Task.isCancelled' in refresh
assert 'ensembleStatusFailed = true' in refresh
assert '"authenticated": return' in refresh and '"loginRequired": return' in refresh
assert '"notConfigured": return' in refresh and '"missingCLI": return' in refresh
role_refresh=view.split('private func refreshEnsembleRoleModels() async',1)[1].split('private func refreshEnsembleStatus()',1)[0]
assert '["team": team, "role": role], allowWakeRetry: false' in role_refresh
assert 'ensembleRoleScope == scope, ensembleRoleCatalogLoad == operation' in role_refresh
assert '($0["role"] as? String) == role && ($0["program"] as? String) == program' in role_refresh
assert 'for(const lead of programs)for(const worker of programs)if(lead!==worker)' in engine
assert "role:i===0?'lead':'worker'" in engine
print('Ensemble Settings: two scoped role tabs, one current-engine card selector, explicit swap, real model and connection controls')
# Chat controls select models of existing roles, never the engine pair.

chat=view.split('struct CodexModelMenu: View',1)[1]
role_menu=chat.split('private func visibleRoleChoices(_ role: String)',1)[1].split('private var menuSnapshot:',1)[0]
assert 'roleMenu("main")' in role_menu and 'roleMenu("reviewer")' in role_menu
assert 'chooseRoleModel(choice)' in role_menu and 'api.select(' not in role_menu
assert 'currentRoleOptions.filter { option in' in role_menu and 'option.role == role && api.ensembleRoleModelVisible' in role_menu
assert 'roleChoices[role]' in chat.split('private func roleSelected(_ role: String)',1)[1].split('private func chooseRoleModel',1)[0]
assert 'api.setEnsembleRoleSelection(chat: reviewChat, team: api.model, role: option.role, model: option.id)' in chat
assert 'api.call("ensemble/roleModels", ["team": team], allowWakeRetry: false)' in chat
assert 'reviewerLoadID == operation' in chat and 'response["team"] as? String == team' in chat
assert 'program == selectedTeam?.lead' in chat and 'program == selectedTeam?.reviewer' in chat
desk=(root/'Sources/Views/CodexDesk.swift').read_text()
assert 'let selectedEnsembleRoles' in desk and 'params["openedRoleModels"] = selectedEnsembleRoles' in desk
assert 'api.migrateEnsembleRoleSelections(from: opening.uuidString, to: key, team: model)' in desk
gate=(root/'Sources/Network/CodexGateway.swift').read_text()
assert '"opened.ensemble.roles." + nativeAuthScope + "." + chat + "." + team' in gate
assert 'UserDefaults.standard.removeObject(forKey: ensembleRolePreferenceKey(chat: draft, team: team))' in gate
settings=(root/'Sources/Views/AgentSkillsSettings.swift').read_text()
assert 'p["reviewerModel"] = ensembleReviewerModel' in settings
assert 'verifyRoleRuntime(stateDir)' in engine and "openedRoleModels" in engine
print('Ensemble chat role models: scope-bound actual member catalog, separate selection and request snapshot; Settings keeps engine pair')

assert '"opened.ensemble.hidden." + nativeAuthScope + "." + role + "." + program' in gate
assert 'hidden.subtract(models)' in gate and 'hidden.formUnion(models)' in gate
assert 'guard hidden != previous else { return }' in gate
assert 'api.ensembleRoleModelVisible(option.id, role: role, program: option.program)' in role_menu
assert 'api.ensembleRoleModelVisible(option.id, role: option.role, program: option.program)' in chat
assert 'api.ensembleRoleModelVisible($0.id, role: "reviewer", program: $0.program)' in chat
assert 'selectedEnsembleRoles.allSatisfy' in desk and 'api.ensembleRoleModelVisible(selected, role: role, program:' in desk
print('Ensemble visibility: preserved per profile/role/program, selected hidden model requires explicit recovery, no cross-role visibility mutation')

# Old gateways can ignore unknown turn fields; verify current capability before sending.
assert 'roleModelsAvailable,close()' in engine
server=(root/'Gateway/server.mjs').read_text()
assert "ensembleRoleModels:openedEngine==='ensemble'&&(await getAlternateEngine()).roleModelsAvailable===true" in server
preflight=gate.split('func confirmEnsembleRoleLaunch(',1)[1].split('private func ensembleRolePreferenceKey',1)[0]
assert 'call("status", allowWakeRetry: false)' in preflight
assert 'status["ensembleRoleModels"] as? Bool' in preflight
assert 'guard supported else { throw GatewayError(issue) }' in preflight
assert 'call("ensemble/roleModels", ["team": team], allowWakeRetry: false)' in preflight
assert 'result["available"] as? Bool == true' in preflight and 'selections.allSatisfy' in preflight
assert 'nativeAuthScope == expectedScope' in preflight
assert desk.index('api.confirmEnsembleRoleLaunch(team: model') < desk.index('params["openedRoleModels"] = selectedEnsembleRoles')
print('Ensemble explicit role launches: signed current-server capability check; legacy catalogue compatibility; no silent default on downgrade')
