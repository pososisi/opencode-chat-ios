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
        var guardedCalls = 0
        var innerAllowed = true, outerAllowed = true
        var nested = NativeMenuTree()
        nested.section { child in
            child.item("nested", "Nested") { guardedCalls += 1 }
            child = child.guarding { innerAllowed }
        }
        nested = nested.guarding { outerAllowed }
        nested.item("added", "Added after guard") { guardedCalls += 10 }
        let nestedRevision = NativeMenuRevision()
        precondition(nestedRevision.update(scope: "nested", tree: nested))
        innerAllowed = false
        nestedRevision.perform("nested", generation: nestedRevision.generation)
        precondition(guardedCalls == 0)
        innerAllowed = true
        outerAllowed = false
        nestedRevision.perform("nested", generation: nestedRevision.generation)
        precondition(guardedCalls == 0)
        nestedRevision.perform("added", generation: nestedRevision.generation)
        precondition(guardedCalls == 10)
        outerAllowed = true
        nestedRevision.perform("nested", generation: nestedRevision.generation)
        precondition(guardedCalls == 11)
        var doubleGuard = NativeMenuTree()
        doubleGuard.item("double", "Double guarded") { guardedCalls += 100 }
        doubleGuard = doubleGuard.guarding { innerAllowed }.guarding { outerAllowed }
        precondition(nestedRevision.update(scope: "double", tree: doubleGuard))
        innerAllowed = false
        nestedRevision.perform("double", generation: nestedRevision.generation)
        precondition(guardedCalls == 11)
        innerAllowed = true
        outerAllowed = false
        nestedRevision.perform("double", generation: nestedRevision.generation)
        precondition(guardedCalls == 11)
        outerAllowed = true
        nestedRevision.perform("double", generation: nestedRevision.generation)
        precondition(guardedCalls == 111)

        var constructionCount = 0
        func expensiveMenu(enabled: Bool, rows: Int) -> NativeMenuTree {
            var menu = NativeMenuTree()
            menu.submenu("Heavy catalogue", symbol: "cpu", enabled: enabled) { child in
                constructionCount += 1
                for id in 0..<rows {
                    child.item("model.\(id)", "Model \(id)") {}
                }
            }
            return menu
        }
        let catalogueRevision = NativeMenuRevision()
        precondition(catalogueRevision.update(scope: "chat", tree: expensiveMenu(enabled: false, rows: 10_000)))
        let disabledGeneration = catalogueRevision.generation
        for rows in 1...1000 {
            precondition(!catalogueRevision.update(scope: "chat", tree: expensiveMenu(enabled: false, rows: rows)))
        }
        precondition(constructionCount == 0 && catalogueRevision.generation == disabledGeneration)
        precondition(catalogueRevision.update(scope: "chat", tree: expensiveMenu(enabled: true, rows: 10_000)))
        precondition(constructionCount == 1 && catalogueRevision.generation != disabledGeneration)
        precondition(catalogueRevision.update(scope: "chat", tree: expensiveMenu(enabled: false, rows: 10_000)))
        precondition(constructionCount == 1)
        print("Native menu generation, unchanged callbacks, real updates, scope races, disabled actions, lazy disabled catalogues and dismantle guards passed")
    }
}
