import SwiftUI

// Presentation only. The stored message, tool markers, actions and speech
// remain authoritative and are never changed or delayed by the animation.
final class ChatWordLedger {
    private var revealed: [String: String] = [:]

    func value(_ key: String) -> String? { revealed[key] }
    func set(_ text: String, for key: String) { revealed[key] = text }
}

struct ChatWordScope {
    let ledger: ChatWordLedger
    let messageID: String
    let isEnsembleSnapshot: Bool

    init(ledger: ChatWordLedger, messageID: String, isEnsembleSnapshot: Bool = false) {
        self.ledger = ledger
        self.messageID = messageID
        self.isEnsembleSnapshot = isEnsembleSnapshot
    }

    func key(_ field: String) -> String { messageID + "\u{1f}" + field }
}

private struct ChatWordScopeKey: EnvironmentKey {
    static let defaultValue: ChatWordScope? = nil
}

extension EnvironmentValues {
    var chatWordScope: ChatWordScope? {
        get { self[ChatWordScopeKey.self] }
        set { self[ChatWordScopeKey.self] = newValue }
    }
}

// A small, bounded word queue follows real server snapshots. A large incoming
// chunk catches up in a handful of frames, rather than forcing a fixed typing
// speed on the model. The text is never retyped when reading old history.
struct ChatWordReveal<Content: View>: View {
    @Environment(\.chatWordScope) private var scope
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let text: String
    let field: String
    let content: (String) -> Content

    init(text: String, field: String, @ViewBuilder content: @escaping (String) -> Content) {
        self.text = text
        self.field = field
        self.content = content
    }

    @State private var shown: String?
    @State private var shownKey: String?

    private var key: String? { scope?.key(field) }

    private struct Job: Equatable {
        let text: String
        let key: String?
        let reduceMotion: Bool
        let ensembleSnapshot: Bool
    }

    private var immediateSnapshot: Bool {
        scope?.isEnsembleSnapshot == true && !EnsembleWordRevealPolicy.shouldAnimate(text)
    }

    private var display: String {
        guard let scope, let key, !reduceMotion, !voiceOver, !immediateSnapshot else { return text }
        if shownKey == key, let shown, text.hasPrefix(shown) { return shown }
        if let previous = scope.ledger.value(key), text.hasPrefix(previous) { return previous }
        return ""
    }

    var body: some View {
        content(display)
            .task(id: Job(text: text, key: key, reduceMotion: reduceMotion || voiceOver, ensembleSnapshot: scope?.isEnsembleSnapshot == true)) {
                await reveal()
            }
            .onDisappear {
                // Scrolling a lazy row out of view must not replay it later.
                if let scope, let key { scope.ledger.set(text, for: key) }
            }
    }

    @MainActor private func reveal() async {
        guard let scope, let key, !reduceMotion, !voiceOver, !immediateSnapshot else {
            shown = text
            shownKey = key
            if let scope, let key { scope.ledger.set(text, for: key) }
            return
        }
        var previous = scope.ledger.value(key) ?? ""
        if !text.hasPrefix(previous) {
            // Rewritten server text replaces the stale prefix atomically.
            previous = text
        }
        shownKey = key
        shown = previous
        guard previous != text else { return }

        if scope.isEnsembleSnapshot {
            // A delivered snapshot gets a brief, bounded word reveal. This
            // is animation only; lifecycle is driven by server observations.
            guard let plan = EnsembleWordRevealPolicy.plan(text: text, previous: previous) else {
                shown = text
                scope.ledger.set(text, for: key)
                return
            }
            for (index, value) in plan.frames.enumerated() {
                guard !Task.isCancelled else { return }
                shown = value
                scope.ledger.set(value, for: key)
                if index + 1 < plan.frames.count {
                    do { try await Task.sleep(nanoseconds: plan.delayNanoseconds) }
                    catch { return }
                }
            }
            return
        }

        var index = text.index(text.startIndex, offsetBy: previous.count)
        var boundaries: [String.Index] = []
        // Preserve newlines, Markdown syntax and Unicode word boundaries.
        while index < text.endIndex {
            while index < text.endIndex && text[index].isWhitespace { index = text.index(after: index) }
            while index < text.endIndex && !text[index].isWhitespace { index = text.index(after: index) }
            boundaries.append(index)
        }
        if boundaries.isEmpty { boundaries.append(text.endIndex) }
        // At most ~12 updates for an arbitrarily large server snapshot.
        let frames = 12
        let delay: UInt64 = 24_000_000
        let stride = max(1, (boundaries.count + frames - 1) / frames)
        var count = 0
        while count < boundaries.count {
            guard !Task.isCancelled else { return }
            count = min(boundaries.count, count + stride)
            let value = String(text[..<boundaries[count - 1]])
            shown = value
            scope.ledger.set(value, for: key)
            if count < boundaries.count {
                do { try await Task.sleep(nanoseconds: delay) }
                catch { return }
            }
        }
    }
}

struct ChatWordText: View {
    let text: String
    let field: String

    init(_ text: String, field: String) {
        self.text = text
        self.field = field
    }

    var body: some View {
        ChatWordReveal(text: text, field: field) { Text(verbatim: $0) }
    }
}
