"""Compile the actual shared async menu lifecycle against an offline local fixture."""
from pathlib import Path
import os, subprocess, tempfile
root=Path(__file__).resolve().parents[1]
source=(root/'Sources/Views/ChatProjectBookMenu.swift').read_text()
start=source.index('@MainActor\nfinal class ChatProjectBookMenuState')
end=source.index('@MainActor\nstruct ChatProjectBookMenuControls')
fixture=r'''
import Foundation
protocol ObservableObject {}
@propertyWrapper struct Published<T> { var wrappedValue: T }
struct NativeMenuTree {
    var action: (() -> Void)?
    mutating func item(_ id:String,_ title:String,symbol:String,enabled:Bool,action:@escaping ()->Void) { self.action=enabled ? action : nil }
}
enum CatalogLanguage { static func text(_ a:String,_ b:String,_ c:String)->String { b } }
'''+source[start:end]+r'''
@MainActor @main struct Test {
    static func main() async throws {
        let state=ChatProjectBookMenuState()
        let a=ChatProjectBookScope(auth:"server-1",project:"/work/a",chat:"chat-1")
        let b=ChatProjectBookScope(auth:"server-2",project:"/work/b",chat:"chat-2")
        var scope:ChatProjectBookScope?=a
        let current:ChatProjectBookMenuState.Current={scope==$0}
        var next:ProjectBookReceipt = .current(.absent), calls:[Bool]=[]
        let request:ChatProjectBookMenuState.Request={ _,enable in calls.append(enable); return next }
        func action(_ context:ChatProjectBookScope?) -> (() -> Void)? {
            var tree=NativeMenuTree()
            state.append(to:&tree,scope:context,enabled:true,current:current)
            return tree.action
        }
        precondition(action(a)==nil)
        await state.refresh(scope:a,current:current,request:request)
        precondition(action(a) != nil && calls == [false])
        let oldAction=action(a)!
        scope=b
        next = .current(.ready)
        await state.refresh(scope:b,current:current,request:request)
        oldAction()
        precondition(state.confirmation==nil && action(b)==nil)
        // Old scope refresh arriving now cannot erase new scope receipt.
        await state.refresh(scope:a,current:current,request:request)
        precondition(state.observation?.scope==b)
        for receipt in [ProjectBookReceipt.legacy,.current(.conflict),.current(.ready)] {
            next=receipt
            await state.refresh(scope:b,current:current,request:request)
            precondition(action(b)==nil)
        }
        next = .current(.absent)
        await state.refresh(scope:b,current:current,request:request)
        action(b)!()
        precondition(state.confirmation==b)
        // Cancel does not run even a status/enable request.
        state.cancelConfirmation()
        let cancelCount=calls.count
        state.confirm(b,current:current,request:request)
        await Task.yield()
        precondition(calls.count==cancelCount)
        action(b)!()
        // If external creation happened after menu opened, the fresh check
        // prevents a second enable, and action vanishes immediately.
        next = .current(.ready)
        state.confirm(b,current:current,request:request)
        while state.connecting { await Task.yield() }
        precondition(calls.last==false && !calls.contains(true) && action(b)==nil)
        next = .current(.absent)
        await state.refresh(scope:b,current:current,request:request)
        action(b)!()
        let create:ChatProjectBookMenuState.Request={ _,enable in calls.append(enable); return enable ? .current(.ready) : .current(.absent) }
        state.confirm(b,current:current,request:create)
        state.confirm(b,current:current,request:create)
        while state.connecting { await Task.yield() }
        precondition(calls.suffix(2)==[false,true] && calls.filter{$0}.count==1 && action(b)==nil)
        // Hold a stale read until a new scope has a committed result.
        state.reset();scope=a
        var oldContinuation: CheckedContinuation<ProjectBookReceipt,Never>?
        let held:ChatProjectBookMenuState.Request={_,_ in await withCheckedContinuation{oldContinuation=$0} }
        let old=Task { await state.refresh(scope:a,current:current,request:held) }
        while oldContinuation==nil { await Task.yield() }
        scope=b;next = .current(.ready)
        await state.refresh(scope:b,current:current,request:request)
        oldContinuation?.resume(returning:.current(.absent))
        await old.value
        precondition(state.observation?.scope==b && state.observation?.receipt == .current(.ready) && action(b)==nil)
        // If the selected authentication/project changes while the fresh
        // pre-creation status is in flight, no mutation is issued at all.
        scope=b;next = .current(.absent)
        await state.refresh(scope:b,current:current,request:request)
        action(b)!()
        let priorCreates=calls.filter{$0}.count
        let switched:ChatProjectBookMenuState.Request={_,enable in
            calls.append(enable);scope=a;return .current(.absent)
        }
        state.confirm(b,current:current,request:switched)
        while state.connecting { await Task.yield() }
        precondition(calls.filter{$0}.count==priorCreates && action(a)==nil)
        let failing:ChatProjectBookMenuState.Request={_,_ in throw CancellationError()}
        await state.refresh(scope:a,current:current,request:failing)
        precondition(action(a)==nil)
        print("Obsidian chat action: exact receipt/scope, stale read and tap rejection, cancellation, recheck, one enable, ready hides, legacy/conflict/unknown hidden passed.")
    }
}
'''
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)
    (path/'fixture.swift').write_text(fixture)
    cmd=[os.environ.get('SWIFTC','swiftc'),'-module-cache-path',str(path/'modules'),str(root/'Sources/Models/ProjectBookReceipt.swift'),str(root/'Sources/Models/ChatProjectBookPolicy.swift'),str(path/'fixture.swift'),'-o',str(path/'test')]
    subprocess.run(cmd,check=True)
    subprocess.run([str(path/'test')],check=True)

# Actual routed entry points. The two OpenCode engines share ChatView; the
# four managed engines share CodexDesk/CodexModelMenu rather than fake menus.
chat=(root/'Sources/Views/ChatView.swift').read_text()
desk=(root/'Sources/Views/CodexDesk.swift').read_text()
managed=(root/'Sources/Views/CodexModelsView.swift').read_text()
native=(root/'Sources/Views/PersistentNativeMenu.swift').read_text()
assert 'store.obsidianVault(project: expected.project, enable: enable, expectedScope: expected.auth)' in chat
assert 'store.visibleProjects.contains(where: { $0.canonical == directory })' in chat
assert 'sessionDirectory == directory' in chat
assert 'bookProject: projects.contains(currentFolder)' in desk
assert 'ProjectLayout.isDirectChild(bookProject, root: api.cwd)' in managed
assert 'api.call("workspace/obsidianVault", params, allowWakeRetry: false)' in managed
assert 'ProjectBookReceipt.parse(project: expected.project, response: result)' in managed
for view in (chat, managed):
    assert 'projectBookMenu.append(to: &management' in view
    assert 'ChatProjectBookMenuControls(state: projectBookMenu' in view
    assert 'projectBookMenu.refresh(scope: scope' in view
assert '.menuActionTriggered' in native
assert '.task(id: scope)' in source and 'while true' not in source
print("All shared chat paths are scoped to actual projects and use the native read/enable protocol.")
