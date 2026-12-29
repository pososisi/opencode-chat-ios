import Foundation

/// No UIKit dependency: proves that a SwiftUI ancestor may refresh many
/// times without reinstalling the native menu, while each tap uses the latest
/// valid callback. The bridge itself is exercised by the iOS build.
@main
struct NativeMenuTreeTest {
    static func main() {
        let revision = NativeMenuRevision()
        var effect = ""
        var liveScope = "profile|chatA"
        func tree(value: String, selected: Bool = false, enabled: Bool = true, guardedScope: String = "profile|chatA") -> NativeMenuTree {
            var tree = NativeMenuTree()
            tree.submenu("Model", symbol: "cpu") { child in
                child.section("Provider") { rows in
                    rows.item("model.test", "Test model", checked: selected, enabled: enabled) {
                        effect = value
                    }
                }
            }
            return tree.guarding { liveScope == guardedScope }
        }
        precondition(revision.update(scope: liveScope, tree: tree(value: "initial")))
        let original = revision.generation
        for i in 0..<100 {
            precondition(!revision.update(scope: liveScope, tree: tree(value: "poll-\(i)")))
            precondition(revision.generation == original)
        }
        revision.perform("model.test", generation: original)
        precondition(effect == "poll-99", "old action closure retained")
        liveScope = "profile|chatB"
        effect = "unchanged"
        // Native tap racing a profile/chat change before updateUIView.
        revision.perform("model.test", generation: original)
        precondition(effect == "unchanged", "scope guard must fail closed")
        precondition(revision.update(scope: liveScope, tree: tree(value: "chatB", guardedScope: liveScope)))
        let next = revision.generation
        revision.perform("model.test", generation: original)
        precondition(effect == "unchanged", "stale generation invoked")
        revision.perform("model.test", generation: next)
        precondition(effect == "chatB")
        precondition(!revision.update(scope: liveScope, tree: tree(value: "new callback", guardedScope: liveScope)))
        precondition(revision.update(scope: liveScope, tree: tree(value: "selected", selected: true, guardedScope: liveScope)))
        let selected = revision.generation
        precondition(selected != next, "checkmark changes are real menu changes")
        revision.perform("model.test", generation: selected)
        precondition(effect == "selected")
        precondition(revision.update(scope: liveScope, tree: tree(value: "blocked", selected: true, enabled: false, guardedScope: liveScope)))
        let disabledItem = revision.generation
        revision.perform("model.test", generation: disabledItem)
        precondition(effect == "selected")
        precondition(revision.update(scope: liveScope, tree: tree(value: "disabled root", guardedScope: liveScope), enabled: false))
        let disabledRoot = revision.generation
        revision.perform("model.test", generation: disabledRoot)
        precondition(effect == "selected")
        precondition(revision.update(scope: liveScope, tree: tree(value: "enabled", guardedScope: liveScope), enabled: true))
        let enabledRoot = revision.generation
        revision.perform("model.test", generation: enabledRoot)
        precondition(effect == "enabled")
        revision.invalidate()
        revision.perform("model.test", generation: enabledRoot)
        precondition(effect == "enabled")
        precondition(revision.update(scope: liveScope, tree: tree(value: "mounted again", guardedScope: liveScope)))
        revision.perform("model.test", generation: revision.generation)
        precondition(effect == "mounted again")
        print("Native menu generation, unchanged callbacks, real updates, scope races, disabled actions and dismantle guards passed")
    }
}
