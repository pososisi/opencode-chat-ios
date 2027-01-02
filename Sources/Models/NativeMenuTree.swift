import Foundation

/// The value tree is separate from its closures. Rebuilding a SwiftUI parent
/// (heartbeat, streaming, timer, unchanged catalogue) refreshes action targets
/// without assigning UIButton.menu again. UIKit keeps the presented native
/// menu/submenu/scroll position; only a changed value tree replaces it.
indirect enum NativeMenuNode: Equatable {
    case action(id: String, title: String, symbol: String?, checked: Bool, enabled: Bool, destructive: Bool)
    case submenu(title: String, symbol: String?, enabled: Bool, children: [NativeMenuNode])
    case section(title: String, children: [NativeMenuNode])
    case text(String)
}

struct NativeMenuTree {
    private(set) var nodes: [NativeMenuNode] = []
    fileprivate var actionHandlers: [String: () -> Void] = [:]
    fileprivate var scopeGuard: (() -> Bool)?

    var actions: [String: () -> Void] {
        guard let scopeGuard else { return actionHandlers }
        return actionHandlers.mapValues { action in { if scopeGuard() { action() } } }
    }

    private mutating func materializeGuard() {
        if scopeGuard != nil {
            actionHandlers = actions
            scopeGuard = nil
        }
    }

    mutating func item(_ id: String, _ title: String, symbol: String? = nil, checked: Bool = false,
                       enabled: Bool = true, destructive: Bool = false, action: @escaping () -> Void) {
        nodes.append(.action(id: id, title: title, symbol: symbol, checked: checked,
                             enabled: enabled, destructive: destructive))
        if enabled {
            materializeGuard()
            actionHandlers[id] = action
        }
    }

    mutating func text(_ value: String) { nodes.append(.text(value)) }

    /// Validate again at tap time, even if SwiftUI has not yet delivered
    /// the next representable update for a changed chat/provider.
    func guarding(_ isCurrent: @escaping () -> Bool) -> Self {
        var tree = self
        if let previous = scopeGuard {
            tree.scopeGuard = { isCurrent() && previous() }
        } else {
            tree.scopeGuard = isCurrent
        }
        return tree
    }

    mutating func submenu(_ title: String, symbol: String? = nil, enabled: Bool = true,
                          content: (inout Self) -> Void) {
        guard enabled else {
            nodes.append(.submenu(title: title, symbol: symbol, enabled: false, children: []))
            return
        }
        var child = Self()
        content(&child)
        nodes.append(.submenu(title: title, symbol: symbol, enabled: true, children: child.nodes))
        materializeGuard()
        actionHandlers.merge(child.actions) { _, new in new }
    }

    /// Inline native groups create real menu separators and optional headings.
    mutating func section(_ title: String = "", content: (inout Self) -> Void) {
        var child = Self()
        content(&child)
        guard !child.nodes.isEmpty else { return }
        nodes.append(.section(title: title, children: child.nodes))
        materializeGuard()
        actionHandlers.merge(child.actions) { _, new in new }
    }
}

/// Keeps the latest callbacks independently of the menu generation. A late
/// tap from a menu belonging to an old chat/network/provider is rejected.
final class NativeMenuRevision {
    private(set) var scope: String?
    private(set) var nodes: [NativeMenuNode] = []
    private(set) var generation: UInt64 = 0
    private var enabled = true
    private var actions: [String: () -> Void] = [:]
    private var scopeGuard: (() -> Bool)?

    @discardableResult
    func update(scope: String, tree: NativeMenuTree, enabled: Bool = true) -> Bool {
        actions = enabled ? tree.actionHandlers : [:]
        scopeGuard = enabled ? tree.scopeGuard : nil
        guard self.scope != scope || nodes != tree.nodes || self.enabled != enabled else { return false }
        self.scope = scope
        self.enabled = enabled
        nodes = tree.nodes
        generation &+= 1
        return true
    }

    func invalidate() {
        actions.removeAll()
        scopeGuard = nil
        scope = nil
        generation &+= 1
    }

    func perform(_ id: String, generation: UInt64) {
        guard self.generation == generation, let action = actions[id],
              scopeGuard?() != false else { return }
        action()
    }
}
