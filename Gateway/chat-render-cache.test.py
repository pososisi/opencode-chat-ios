"""Compile exact presentation cache code with lightweight Foundation model fixtures.

Tests the work avoided, stable timeline identity, and security flag partitioning;
this is not a device frame-rate benchmark and does not exercise SwiftUI/UIKit.
"""
from pathlib import Path
import os
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
view = (root / "Sources/Views/ChatView.swift").read_text()
cache = view[view.index("struct ChatAssistantMarkup {"):view.index("private struct OutgoingMessage:")]
# The view-level worker cannot publish obsolete details after a scope change
# and completion of an older generation cannot clear a replacement worker.
history = view.split("private func reloadProcessHistory()", 1)[1].split("private enum SubmissionKind", 1)[0]
assert "let generation = historyGeneration" in history
assert "if generation == historyGeneration { historyTask = nil }" in history
assert "archiveScope == scope" in history and "store.menuReceiptScope == auth" in history
assert history.count("guard current() else { return }") >= 3
# Local functions do not inherit the surrounding Task actor isolation in Swift 5.
assert history.count("@MainActor func current() -> Bool {") == 2
assert "[endpoint, storageID, auth].joined" in view
assert "invalidateProcessHistory(clear: true)" in view.split("private func chatAuthScopeChanged()", 1)[1].split("private func cancelAgentVoiceReplies()", 1)[0]
# Test harness substitutes types the cached code consumes, not the cache itself.
# Counters detect recomputation, rather than using flaky wall-clock thresholds.
fixture = r'''
import Foundation
private enum Counter {
    nonisolated(unsafe) static var markup = 0
    nonisolated(unsafe) static var browser = 0
}
struct VoiceStudioReferenceRequest {
    static func extract(_ text: String) -> (text: String, request: Self?) {
        Counter.markup += 1
        return (text, .init())
    }
}
struct CLICredentialRequest {
    static func extract(_ text: String) -> (text: String, requests: [Self]) {
        Counter.markup += 1
        return (text, [.init()])
    }
}
struct OpenedMenuRequest {
    static func extract(_ text: String) -> (text: String, requests: [Self]) {
        Counter.markup += 1
        return (text, [.init()])
    }
}
struct AgentMemoryRequest {
    static func extract(_ text: String) -> (text: String, requests: [Self]) {
        Counter.markup += 1
        return (text, [.init()])
    }
}
struct ProjectVideoRequest {
    static func extract(_ text: String) -> (text: String, requests: [Self]) {
        Counter.markup += 1
        return (text, [.init()])
    }
}
struct ProjectAttachmentRequest {
    static func extract(_ text: String) -> (text: String, requests: [Self]) {
        Counter.markup += 1
        return (text, [.init()])
    }
}
struct ModelRef: Equatable { var id: String }
struct OpenCodeMessage: Equatable {
    struct Input: Equatable {
        let sessionID: String?
        let action: String?
        func firstString(_ keys: [String]) -> String? {
            keys.first == "sessionId" ? sessionID : action
        }
    }
    struct State: Equatable {
        let input: Input?
        let status: String?
    }
    struct ContentPart: Equatable {
        var id: String?
        var isSteelBrowserTool: Bool
        var steelBrowserResult: SteelBrowserSession?
        var state: State?
    }
    let id: String
    var isUser: Bool = false
    var isAgentEvent: Bool = false
    var isAssistant: Bool { !isUser }
    var model: ModelRef?
    var createdAt: Date?
    var content: [ContentPart]?
    var isVisible: Bool = true
    var text: String = ""
}
struct SteelBrowserSession: Equatable {
    let id: String
    let status: String
    let expiresAt: Double?
    static func parse(_ session: Self?) -> Self? {
        Counter.browser += 1
        return session
    }
}
struct SteelBrowserActivity {
    enum Status { case running, checking, done }
    let id: String
    var session: SteelBrowserSession?
    var status: Status
    static func toolStatus(_ status: String?) -> Status {
        status == "running" ? .running : status == "checking" ? .checking : .done
    }
}
struct CodemagicBuildRecord: Equatable {
    let id: String
    let createdAt: Date
    var completedAt: Date?
}
struct GitHubWorkflowRunRecord: Equatable {
    let id: String
    let createdAt: Date
    var completedAt: Date?
}
'''
tests = r'''
do {
// Identical input + flags: all six parsers run once, not every redraw.
let memo = ChatAssistantMarkupCache()
precondition(!ChatAssistantMarkup.requiresFinalValidation("Ordinary\nreply with **markup**"))
precondition(ChatAssistantMarkup.requiresFinalValidation("ordinary\r\nreply"))
precondition(ChatAssistantMarkup.requiresFinalValidation("   [[opened-cli-key: {}]]"))
precondition(ChatAssistantMarkup.requiresFinalValidation("[[opened-voice-reference: {}]]"))
let text = "A long response " + String(repeating: "with text. ", count: 100)
for _ in 0..<100 {
    let value = memo.markup(text, authoritative: true, complete: true, attachmentsAllowed: true)
    precondition(value.reference.request != nil && value.attachments.requests.count == 1)
}
precondition(Counter.markup == 6)
let pending = memo.markup(text, authoritative: false, complete: false, attachmentsAllowed: false)
precondition(pending.reference.request == nil && pending.credentials.requests.isEmpty && pending.menu.requests.isEmpty &&
             pending.memory.requests.isEmpty && pending.videos.requests.isEmpty && pending.attachments.requests.isEmpty)
precondition(Counter.markup == 6)
let partial = memo.markup(text, authoritative: false, complete: true, attachmentsAllowed: false)
precondition(partial.reference.request == nil && partial.credentials.requests.isEmpty && partial.menu.requests.count == 1 &&
             partial.attachments.requests.isEmpty)
precondition(Counter.markup == 9)
let newText = memo.markup(text + " changed", authoritative: true, complete: true, attachmentsAllowed: true)
precondition(Counter.markup == 15 && newText.reference.request != nil)

let timeline = ChatTimelineCache()
let session = SteelBrowserSession(id: "12345678-1234-1234-1234-123456789abc", status: "live", expiresAt: 4_102_444_800)
let part = OpenCodeMessage.ContentPart(id: "browser", isSteelBrowserTool: true, steelBrowserResult: session,
                                       state: .init(input: .init(sessionID: session.id, action: "start"), status: "completed"))
let date = Date(timeIntervalSince1970: 10)
var raw: [OpenCodeMessage] = []
for index in 0..<500 {
    let date = date.addingTimeInterval(Double(index * 2))
    raw.append(.init(id: "u\(index)", isUser: true, model: .init(id: "model\(index)"), createdAt: date))
    raw.append(.init(id: "a\(index)", createdAt: date.addingTimeInterval(1), content: index == 1 ? [part] : nil))
}
func verifyModel(_ entries: [ChatTimelineEntry]) {
    var found = 0
    for entry in entries {
        if case .message(let row, let prior) = entry.content, row.isAssistant {
            precondition(prior?.id == "model" + String(row.id.dropFirst()))
            found += 1
        }
    }
    precondition(found == 500)
}
func browserID(_ entries: [ChatTimelineEntry]) -> String {
    let cards = entries.filter { if case .browser = $0.content { return true }; return false }
    precondition(cards.count == 1)
    return cards[0].id
}
let initial = timeline.entries(messages: timeline.visibleMessages(raw), builds: [], runs: [])
verifyModel(initial)
let cardID = browserID(initial)
precondition(Counter.browser == 2) // reference collection and session application.
let start = Date()
for index in 0..<30 {
    raw[raw.count - 1].text += " streamed\(index)"
    let entries = timeline.entries(messages: timeline.visibleMessages(raw), builds: [], runs: [])
    precondition(browserID(entries) == cardID)
}
let elapsed = Date().timeIntervalSince(start)
precondition(Counter.browser == 2) // Previously reparsed twice per snapshot.
// Actual tool update invalidates projection and preserves session identity.
raw[3].content?[0].steelBrowserResult = .init(id: session.id, status: "ended", expiresAt: session.expiresAt)
let updated = timeline.entries(messages: timeline.visibleMessages(raw), builds: [], runs: [])
precondition(browserID(updated) == cardID && Counter.browser == 4)
precondition(updated.contains { if case .browser(let activity) = $0.content { return activity.session?.status == "ended" }; return false })
// Hidden owner settings receipts must never render, but their actual model
// still attributes the following assistant response. A change to the hidden
// model is enough to invalidate cached labels even if visible rows are equal.
let privateTimeline = ChatTimelineCache()
var hiddenRaw: [OpenCodeMessage] = [
    .init(id: "original", isUser: true, model: .init(id: "old"), createdAt: date),
    .init(id: "hidden", isUser: true, model: .init(id: "new"), createdAt: date.addingTimeInterval(1)),
    .init(id: "response", createdAt: date.addingTimeInterval(2))
]
func hiddenLabel(_ expected: String) {
    let rows = privateTimeline.visibleMessages(hiddenRaw, hiddenUserIDs: ["hidden"])
    precondition(rows.map(\.id) == ["original","response"])
    let entries = privateTimeline.entries(messages: rows, builds: [], runs: [])
    guard case .message(let row, let model) = entries.last?.content else { fatalError("missing response") }
    precondition(row.id == "response" && model?.id == expected)
}
hiddenLabel("new")
hiddenRaw[1].model = .init(id: "rerouted")
hiddenLabel("rerouted")
print("Chat presentation: 100 redraws invoke six marker parsers once; flag partition retained.")
print("1,000-row transcript, 30 text updates: historical Steel parses 2 (not 62); \(Int(elapsed*1000))ms synthetic elapsed; model and session identity preserved.")
}
'''
with tempfile.TemporaryDirectory(prefix="opened-chat-render-test-") as tmp:
    tmp = Path(tmp)
    (tmp / "main.swift").write_text(fixture + "\n" + cache + "\n" + tests)
    compiler = os.environ.get("SWIFTC", "swiftc")
    subprocess.run([compiler, "-O", "-module-cache-path", str(tmp / "cache"), str(tmp / "main.swift"),
                    str(root / "Sources/Models/SteelBrowserGrouping.swift"), "-o", str(tmp / "test")], check=True)
    subprocess.run([str(tmp / "test")], check=True)
