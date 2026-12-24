import ActivityKit
import Foundation
import UIKit

/// Best-effort, device-local Live Activity. The system presentation adapts to
/// the phone (Dynamic Island where supported, Lock Screen otherwise).
/// We deliberately do not claim server updates after iOS suspends the app.
@MainActor
enum LiveWork {
    enum Kind: String { case chat, build, setup }

    static func set(_ source: String, kind: Kind, count: Int) {
        if #available(iOS 16.2, *) { LiveWorkCoordinator.shared.set(source, kind: kind, count: count) }
    }
    static func clear(prefix: String) {
        if #available(iOS 16.2, *) { LiveWorkCoordinator.shared.clear(prefix: prefix) }
    }
    static var hasActiveWork: Bool {
        if #available(iOS 16.2, *) { return LiveWorkCoordinator.shared.hasActiveWork }
        return false
    }

    static func reconcile() {
        if #available(iOS 16.2, *) { LiveWorkCoordinator.shared.reconcile() }
    }
}

@available(iOS 16.2, *)
@MainActor
private final class LiveWorkCoordinator {
    static let shared = LiveWorkCoordinator()
    private struct Source {
        let kind: LiveWork.Kind
        let count: Int
        let observed: Date
    }
    private var sources: [String: Source] = [:]
    var hasActiveWork: Bool { sources.values.contains { Date().timeIntervalSince($0.observed) < 180 && $0.count > 0 } }
    private var activity: Activity<OpenedWorkAttributes>?
    private var job: Task<Void, Never>?
    private var lastState: OpenedWorkAttributes.ContentState?
    private var lastUpdate = Date.distantPast
    private var started = Date()
    private var revision = 0
    private var userDismissed = false

    func set(_ source: String, kind: LiveWork.Kind, count: Int) {
        if count > 0 { sources[source] = Source(kind: kind, count: count, observed: Date()) }
        else { sources.removeValue(forKey: source) }
        reconcile()
    }

    func clear(prefix: String) {
        sources = sources.filter { !$0.key.hasPrefix(prefix) }
        reconcile()
    }

    func reconcile() {
        revision += 1
        if job == nil {
            job = Task { @MainActor in
                var seen = -1
                while seen != self.revision {
                    seen = self.revision
                    await self.apply()
                }
                self.job = nil
            }
        }
    }

    private func apply() async {
        // End remnants from a previous app process, rather than pretending we
        // have recovered its server session. Keep a single aggregate activity.
        let endedStates: [ActivityState] = [.ended, .dismissed]
        if let current = activity, endedStates.contains(current.activityState) {
            if current.activityState == .dismissed { userDismissed = true }
            activity = nil
            lastState = nil
            lastUpdate = .distantPast
        }
        for old in Activity<OpenedWorkAttributes>.activities where old.id != activity?.id {
            // On launch, old activities have no confirmed local owner.
            await old.end(nil, dismissalPolicy: .immediate)
        }
        // A locally cached active state may be stale; don't keep reviving it.
        sources = sources.filter { Date().timeIntervalSince($0.value.observed) < 180 }
        if sources.isEmpty { userDismissed = false }
        guard !sources.isEmpty, !userDismissed, ActivityAuthorizationInfo().areActivitiesEnabled else {
            if let activity {
                await activity.end(nil, dismissalPolicy: .immediate)
                self.activity = nil
            }
            lastState = nil
            lastUpdate = .distantPast
            return
        }
        let kind: LiveWork.Kind = sources.values.contains(where: { $0.kind == .build }) ? .build :
            sources.values.contains(where: { $0.kind == .setup }) ? .setup : .chat
        let count = sources.values.reduce(0) { $0 + $1.count }
        if activity == nil { started = Date() }
        let label: String
        switch kind {
        case .chat: label = L10n.text("Агент работает")
        case .build: label = L10n.text("Сборка приложений")
        case .setup: label = L10n.text("Установка инструментов")
        }
        let title = count > 1 ? "\(label) · \(count)" : label
        let state = OpenedWorkAttributes.ContentState(kind: kind.rawValue, title: title,
            staleTitle: L10n.text("Откройте приложение для обновления"), count: count,
            accentHex: ThemeStore.hex(from: ThemeStore.shared.accentBright) ?? "#9EA7F5", startedAt: started)
        // Local activity has no push token; stale content must show this fact.
        let freshest = sources.values.map(\.observed).max() ?? Date()
        let content = ActivityContent(state: state, staleDate: freshest.addingTimeInterval(60))
        if let activity {
            guard lastState != state || Date().timeIntervalSince(lastUpdate) >= 20 else { return }
            await activity.update(content)
            lastState = state
            lastUpdate = Date()
        } else if UIApplication.shared.applicationState == .active {
            do {
                activity = try Activity.request(attributes: OpenedWorkAttributes(identity: "opened.work"),
                                                content: content, pushType: nil)
                lastState = state
                lastUpdate = Date()
            } catch {
                // Live Activities can be disabled; chat and build behavior must not depend on them.
            }
        }
    }
}
