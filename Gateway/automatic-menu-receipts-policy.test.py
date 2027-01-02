"""Pure client policy + entry-point checks; no live provider, no iOS required."""
from pathlib import Path
from tempfile import TemporaryDirectory
import subprocess, shutil, os
root=Path(__file__).resolve().parents[1]
def read(p): return (root/p).read_text()
receipt=read('Sources/Models/OpenedMenuReceipt.swift')
card=read('Sources/Views/OpenedMenuCard.swift')
assert 'Передать результат агенту' not in card
assert 'onReceipt(receipt, scope)' in card and 'wasAttempted(receipt, scope:' in card
assert 'publishReceipt' in card and 'OpenedMenuReceipt.afterDismissal' in card
assert 'markAttempted' not in card and 'lastAutomaticReceipt' not in card
assert 'beginSubmission()' not in card
for name in ('ChatView.swift','CodexDesk.swift'):
    s=read('Sources/Views/'+name)
    assert '.onChange(of: receiptBlockersCleared)' in s
    assert 'if ready { drainAutomaticReceipts() }' in s
    flow=s.split('private func queueAutomaticReceipt(',1)[1].split('private func send(',1)[0]
    assert 'OpenedMenuReceiptStore.record' in flow and 'pending.scope' in flow
    assert 'automaticReceipts.removeFirst()' in flow and 'draft =' not in flow
    assert 'pending.profile' in flow and 'pending.viewScope' in flow
    assert 'sourceID: sourceID' in flow and 'guard !pending.alreadyAttempted' in flow
    assert '$0.alreadyAttempted' in flow
    assert 'voiceNotes.busy' in flow and 'receipt.canNotifyAutomatically' in flow
    if name=='ChatView.swift':
        assert 'automaticReceipt: pending' in flow
        assert 'if hiddenUserIDs.contains(message.id) { continue }' in s
    else:
        assert 'openedAutomaticMenuReceipt' in flow and 'allowWakeRetry: false' in flow
        assert 'guard !hiddenReceiptTurn' in s
        assert 'nativeLaunchAllowed && !needsNativeLaunchConfirmation' in flow
        assert flow.index('guard current(), pending.beginSubmission()') < flow.index('let result = try await api.call("turn/start"')
        assert 'let voiceBaseline = Set(messages.filter { $0.kind == .assistant }' in flow
        assert flow.index('if confirmedVoiceHistory {') > flow.index('OpenedHiddenReceiptTurns.record(key, scope:')
        assert 'baselineAssistantIDs: voiceBaseline, turnID: key' in flow
app=read('Sources/Stores/AppStore.swift')
assert 'receiptIsCurrent(), currentMessageClient(client)' in app
assert 'OpenedHiddenReceiptTurns.record(hiddenID, scope:' in app
assert app.index('automaticReceipt.beginSubmission()') < app.index('OpenedHiddenReceiptTurns.record(hiddenID, scope:')
assert app.index('OpenedHiddenReceiptTurns.record(hiddenID, scope:') < app.index('clientMessageID: voiceNote?.openCodeMessageID ?? hiddenID')
assert 'clientMessageID: voiceNote?.openCodeMessageID ?? hiddenID' in app
cli=read('Sources/Views/CLICredentialRequestCard.swift')
assert 'onMutation:' in cli and 'onConfigured(changed)' in cli and 'Передать статус агенту' not in cli
assert 'operation.expectsConfigured != nil { onMutation?(result) }' in read('Sources/Views/CLICredentialsSection.swift')
swift=os.environ.get('SWIFTC') or shutil.which('swiftc')
if swift:
    fixture='''
struct OpenedMenuRequest {
  static let services=["xtool","cli-hub","plugins"]
  static let settings=["models"]
  static func validPluginSlug(_ value:String)->Bool { value == "ok" }
}
struct CLIHubCatalog {
  struct Tool { let canInstall:Bool }
  static func tool(_ name:String)->Tool? { name=="exa" ? Tool(canInstall:true) : nil }
}
@main struct Test {
  @MainActor static func main() {
    let scope=UUID().uuidString, thread=UUID().uuidString
    let a=OpenedMenuReceipt(service:"xtool",state:.verified)
    precondition(a.canNotifyAutomatically)
    precondition(!OpenedMenuReceipt(service:"xtool",state:.reviewed).canNotifyAutomatically)
    precondition(!OpenedMenuReceipt(service:"xtool",state:.canceled).canNotifyAutomatically)
    precondition(!OpenedMenuReceipt(service:"xtool",state:.unverified).canNotifyAutomatically)
    precondition(!OpenedMenuReceipt(service:"xtool",state:.verified,plugin:"secret").canNotifyAutomatically)
    let id=OpenedHiddenReceiptTurns.openCodeID()
    precondition(id.range(of:#"^msg_[a-f0-9]{12}[a-f0-9]{14}$"#,options:.regularExpression) != nil)
    OpenedHiddenReceiptTurns.record(id,scope:scope,session:thread)
    precondition(OpenedHiddenReceiptTurns.ids(scope:scope,session:thread)==[id])
    precondition(OpenedHiddenReceiptTurns.ids(scope:scope,session:"other").isEmpty)
    precondition(OpenedHiddenReceiptTurns.ids(scope:"other",session:thread).isEmpty)
    let profile=UUID()
    let queued=OpenedPendingReceipt(receipt:a,scope:scope,session:thread,viewScope:"view",profile:profile,sourceID:"message")
    // Leaving while blocked drops the in-memory queue only. Reopening the
    // same card may queue the same checked state again.
    var waiting=[queued]
    precondition(!queued.alreadyAttempted)
    waiting.removeAll()
    precondition(!OpenedHiddenReceiptTurns.wasAttempted(a,scope:scope,session:thread,source:"message"))
    waiting.append(queued)
    precondition(waiting.removeFirst().beginSubmission())
    // HTTP response lost or accepted: no automatic duplicate/replay.
    precondition(queued.alreadyAttempted && !queued.beginSubmission())
    precondition(OpenedHiddenReceiptTurns.wasAttempted(a,scope:scope,session:thread,source:"message"))
    let changed=OpenedPendingReceipt(receipt:.init(service:"xtool",state:.disabled),scope:scope,session:thread,viewScope:"view",profile:profile,sourceID:"message")
    precondition(!changed.alreadyAttempted)
    let manual=OpenedPendingReceipt(receipt:a,scope:scope,session:thread,viewScope:"view",profile:profile)
    precondition(!manual.alreadyAttempted && manual.beginSubmission())
    precondition(!OpenedHiddenReceiptTurns.wasAttempted(a,scope:scope,session:thread,source:"another-message"))
    precondition(!OpenedHiddenReceiptTurns.wasAttempted(.init(service:"xtool",state:.disabled),scope:scope,session:thread,source:"message"))
    precondition(a.notificationText.contains("not new permission"))
    print("Scoped exact receipt identities, verified state and deduplication passed")
  }
}
'''
    with TemporaryDirectory() as d:
        path=Path(d)
        (path/'Fixture.swift').write_text(receipt+'\n'+fixture)
        subprocess.run([swift,'-parse-as-library','-module-cache-path','/tmp/receipt93-module-cache',str(path/'Fixture.swift'),'-o',str(path/'test')],check=True)
        subprocess.run([str(path/'test')],check=True)
print('Automatic integration receipt entry-point policy passed')
