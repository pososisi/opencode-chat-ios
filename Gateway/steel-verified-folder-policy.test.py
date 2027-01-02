"""Source-level wiring for the executable verified-folder cache tests."""
from pathlib import Path
repo = Path(__file__).resolve().parents[1]
store = (repo / 'Sources/Stores/AppStore.swift').read_text()
client = (repo / 'Sources/Network/OpenCodeClient.swift').read_text()
cache = (repo / 'Sources/Models/SteelVerifiedFolderLookup.swift').read_text()
ci = (repo / 'codemagic.yaml').read_text()

record = store.split('private func steelBrowserRecord(', 1)[1].split('func steelBrowserView(', 1)[0]
assert 'steelVerifiedFolders.resolve(scope: scope, sessionID: sessionID, allowTerminal: allowTerminal' in record
assert 'self.currentMessageClient(client) && scope == self.menuReceiptScope' in record
assert 'discover: {' in record and 'client.fetchConfigDocuments()' in record
assert 'try await client.readSteelSessionFile(folder: folder, sessionID: sessionID)' in record
assert 'try? await client.readSteelSessionFile' not in record
assert store.count('steelVerifiedFolders.reset()') >= 2
assert 'currentMessageClient(client), currentMessageClient(updatedClient), currentMessageClient(finalClient)' in store
# Scope/status are fresh reads, not cached authority; the old control owner
# recheck and fresh token exchange are still necessary.
assert 'private var folders: [String: String]' in cache
assert 'private var order: [String]' in cache
assert 'let text = try await read(folder)' in cache
assert 'record["sessionId"] as? String == sessionID' in cache
assert 'if status != "live" || expiration <= now()' in cache
assert 'catch SteelRecordLookupFailure.missing' in cache
assert 'catch SteelRecordLookupFailure.invalid' in cache
assert 'writeRevision == revision' in cache
read = client.split('func readSteelSessionFile(',1)[1].split('private func configExists(',1)[0]
assert 'detectMissingSteelRecord: true' in read
assert 'catch SteelRecordLookupFailure.missing' in read
assert 'catch OpenCodeError.server {' in read
assert 'catch OpenCodeError.server(let message)' not in read
assert 'detectMissingSteelRecord && http.statusCode == 404' in client
assert 'SteelVerifiedFolderLookup.swift Support/steel-verified-folder.test.swift' in ci
print('Steel verified folder cache source wiring, actual HTTP 404 and authority fence checks passed')
