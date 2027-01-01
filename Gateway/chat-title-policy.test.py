"""Verify the real title call sites, manual ownership and no extra request."""
from pathlib import Path
root = Path(__file__).resolve().parents[1]
title = (root / 'Sources/Models/ChatContextTitle.swift').read_text()
store = (root / 'Sources/Stores/AppStore.swift').read_text()
desk = (root / 'Sources/Views/CodexDesk.swift').read_text()
gateway = (root / 'Gateway/agent-instructions.mjs').read_text()
server = (root / 'Gateway/server.mjs').read_text()

assert 'language of the opening conversation' in title and 'language of the opening conversation' in gateway
assert 'Short contextual title]]' not in title and 'Short contextual title]]' not in gateway
assert 'AppLanguage.current' not in title and 'Locale.current' not in title
assert 'trimmed.lowercased().hasPrefix(prefix)' in title
assert 'isExampleTitle(value)' in title
assert 'languageSource(question)' in title and 'openingAnswer ?? answer' in title
assert 'return "Приветствие"' in title and 'return "Привітання"' in title
assert 'return "Greeting"' in title

create = store[store.index('    func createSession('):store.index('    func fetchProcessMessages(')]
assert 'setTitleOwnership(.pending' in create and 'currentMessageClient(client)' in create
needs = store[store.index('    private func needsContextualTitle('):store.index('    func autoTitleSession(')]
assert 'case .manual, .resolved: return false' in needs
assert 'case .pending: return true' in needs
assert 'case nil: return ChatContextTitle.isPlaceholder' in needs
rename = store[store.index('    func renameSession('):store.index('    func listFiles(',store.index('    func renameSession('))]
assert 'automatically: Bool = false' in rename
assert rename.index('setTitleOwnership(.manual') < rename.index('while namingSessions.contains')
assert 'titleOwnership(sessionID: session.id, scope: scope) != .manual' in rename
auto = store[store.index('    func autoTitleSession('):store.index('    func clearError()',store.index('    func autoTitleSession('))]
assert auto.index('let openingQuestion, let openingAnswer') < auto.index('client.fetchSessions')
assert 'guard needsContextualTitle(current)' in auto
assert 'ChatContextTitle.isLanguageCompatible(native' in auto
assert 'automatically: true' in auto
assert 'sendPrompt(' not in auto and 'generateTitle(' not in auto
sync = store[store.index('    func syncProjectInstructions(sessionID:'):store.index('        let agentMCP',store.index('    func syncProjectInstructions(sessionID:'))]
assert 'needsContextualTitle' in sync and 'ChatContextTitle.instruction' in sync
assert 'buildAgentInstructions({enabled:publicIntegrations(),confirmedTools:true' in server
assert 'buildAgentInstructions({ enabled:publicIntegrations(), dynamicTools:true })' in server

desk_title = desk[desk.index('    private func updateContextualTitle('):desk.index('    private func refresh()',desk.index('    private func updateContextualTitle('))]
assert desk_title.index('if let current = titles[index], !current.isEmpty') < desk_title.index('ChatContextTitle.make(')
assert 'preserveNativeTitle: titles[index] == nil' in desk_title
assert 'openingAnswer: openingAnswer' in desk_title
assert 'parts.compactMap { $0["text"] as? String }' in desk_title
assert 'api.call(' not in desk_title
assert 'if wasNew { markNewTitle(key) }' in desk
assert 'updateContextualTitle(for: expected, turns: turns, thread: thread)' in desk
print('Chat titles: opening language, manual title fences, no extra model request, both send/history routes.')
