import SwiftUI
import UIKit
import Combine
import QuartzCore

// Keep only a short-lived arbitration ID so closing a chat or restarting the
// app does not strand owner control. No Steel credentials or page data are saved.
@MainActor
enum SteelOwnerLeaseRegistry {
    private static let key = "opened.steel.owner.leases.v1"
    private static func current() -> [String: [String: String]] {
        let raw = UserDefaults.standard.dictionary(forKey:key) as? [String: [String:String]] ?? [:]
        let now = Date().timeIntervalSince1970 * 1000
        return raw.filter { _, record in
            guard let deadline = record["expiresAt"].flatMap(Double.init) else { return false }
            return deadline > now && deadline <= now + 300_000
        }
    }
    static func lease(for session: String) -> String? {
        let records = current()
        UserDefaults.standard.set(records,forKey:key)
        guard let value = records[session]?["lease"], UUID(uuidString:value) != nil else { return nil }
        return value
    }
    static func save(_ lease: String, session: String, expiresAt: Double) {
        var records = current()
        records[session] = ["lease":lease,"expiresAt":String(expiresAt)]
        UserDefaults.standard.set(records,forKey:key)
    }
    static func clear(_ session: String) {
        var records = current(); records.removeValue(forKey:session)
        UserDefaults.standard.set(records,forKey:key)
    }
}

// A session-scoped owner connection, separate from the read-only Steel player.
// No organization key, clipboard data, or input events pass through agent tools.
@MainActor
final class SteelManualBrowser: ObservableObject {
    struct Tab: Identifiable, Equatable {
        let id: String
        var title: String
        var url: String
    }
    @Published private(set) var image: UIImage?
    @Published private(set) var viewport = CGSize.zero
    @Published private(set) var tabs: [Tab] = []
    @Published private(set) var activeTab: String?
    @Published private(set) var connected = false
    @Published private(set) var failed = false
    @Published private(set) var dialog: String?
    private var lastMouse: CGPoint?
    private var mouseHeld = false
    private var heldButton = "left"
    private var heldTarget: String?
    private var transport: URLSession?
    private var socket: URLSessionWebSocketTask?
    private var receiver: Task<Void, Never>?
    private var sequence = 0
    private var pending: [Int: CheckedContinuation<CodexJSON, Error>] = [:]
    private var pendingTargets: [Int: String] = [:]
    private var timeouts: [Int: Task<Void, Never>] = [:]
    private var pageSession: String?
    private var generation = UUID()
    private var inputBuffer = SteelInputBuffer()
    private var inputWorker: Task<Void, Never>?
    private var dragQueued = false
    private var viewportTask: Task<Void, Never>?
    private var viewportRefreshID = UUID()
    private var lastViewportCheck: TimeInterval = 0
    private var lastMetaViewport: CGSize?
    private var dialogTask: Task<Void, Never>?
    @Published private(set) var changingTab = false
    private var finishing = false
    private var finishTask: Task<Bool, Never>?

    nonisolated static func controlURL(_ value: String, sessionID: String) -> URL? {
        guard UUID(uuidString: sessionID) != nil,
              let c = URLComponents(string: value), c.scheme == "wss", c.host == "connect.steel.dev",
              c.user == nil, c.password == nil, c.port == nil, c.fragment == nil,
              c.path.isEmpty || c.path == "/", let items = c.queryItems,
              items.count == 2, items.filter({ $0.name == "sessionId" && $0.value == sessionID }).count == 1,
              items.filter({ $0.name == "token" && !($0.value ?? "").isEmpty }).count == 1 else { return nil }
        return c.url
    }

    var activeURL: String { tabs.first { $0.id == activeTab }?.url ?? "" }
    var inputReady: Bool {
        connected && !failed && (image.map { SteelGestureGeometry.sameAspect(viewport,$0.size) } ?? false)
    }

    func connect(to url: URL, preferredURL: String) async {
        if let finishTask { _ = await finishTask.value }
        else if socket != nil { _ = await finish() }
        disconnect()
        failed = false
        let stamp = generation
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.timeoutIntervalForRequest = 12
        let transport = URLSession(configuration: config, delegate: SteelSocketNoRedirect(), delegateQueue: nil)
        self.transport = transport
        let ws = transport.webSocketTask(with: url)
        ws.maximumMessageSize = 8 * 1024 * 1024
        socket = ws
        ws.resume()
        receiver = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    let frame = try await ws.receive()
                    guard let self, self.generation == stamp else { return }
                    self.receive(frame)
                } catch {
                    guard let self, self.generation == stamp else { return }
                    self.failConnection()
                    return
                }
            }
        }
        do {
            _ = try? await request("Target.setDiscoverTargets", ["discover": true])
            guard generation == stamp, socket != nil else { return }
            let result = try await request("Target.getTargets")
            guard generation == stamp else { return }
            tabs = (result["targetInfos"] as? [CodexJSON] ?? []).compactMap(Self.tab)
            let held = mouseHeld ? tabs.first(where: { $0.id == heldTarget }) : nil
            if mouseHeld && held == nil {
                // The actual target was closed, so its held pointer no longer exists.
                clearHeldMouse()
            }
            guard let target = held ?? tabs.first(where: { !$0.url.isEmpty && $0.url == preferredURL }) ?? tabs.last else {
                throw GatewayError("Browser has no page")
            }
            try await attach(target.id, activate: false)
            guard generation == stamp else { return }
            connected = true
        } catch {
            if generation == stamp { failConnection() }
        }
    }

    func disconnect() {
        generation = UUID()
        receiver?.cancel(); receiver = nil
        inputWorker?.cancel(); inputWorker = nil; inputBuffer.removeAll(); dragQueued = false
        viewportRefreshID = UUID(); viewportTask?.cancel(); viewportTask = nil
        lastViewportCheck = 0; lastMetaViewport = nil
        dialogTask?.cancel(); dialogTask = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        transport?.invalidateAndCancel(); transport = nil
        let old = pending; pending.removeAll(); pendingTargets.removeAll()
        for timer in timeouts.values { timer.cancel() }
        timeouts.removeAll()
        for waiter in old.values { waiter.resume(throwing: CancellationError()) }
        pageSession = nil
        connected = false
        changingTab = false; finishing = false
        image = nil
        viewport = .zero
        tabs = []
        activeTab = nil
        dialog = nil
        // Keep a possibly held remote pointer until an acknowledged release
        // on the same target, or proof that target no longer exists.
    }

    // Drop unsent motion, wait for the one in-flight action, then release
    // any held remote button before detaching and returning control.
    @discardableResult
    func finish() async -> Bool {
        if let finishTask { return await finishTask.value }
        let task = Task { await performFinish() }
        finishTask = task
        let released = await task.value
        finishTask = nil
        return released
    }

    private func performFinish() async -> Bool {
        finishing = true
        inputBuffer.removeAll(); dragQueued = false
        if let dialogTask { await dialogTask.value }
        if let inputWorker { await inputWorker.value }
        connected = false
        var released = !mouseHeld
        if let pageSession {
            released = await releaseHeldMouse(page: pageSession)
            _ = try? await request("Page.stopScreencast", session: pageSession)
            _ = try? await request("Target.detachFromTarget", ["sessionId": pageSession])
        }
        disconnect()
        return released
    }

    private func failConnection() {
        disconnect()
        failed = true
    }

    private static func tab(_ info: CodexJSON) -> Tab? {
        guard info["type"] as? String == "page", let id = info["targetId"] as? String else { return nil }
        return Tab(id: id, title: info["title"] as? String ?? "", url: info["url"] as? String ?? "")
    }

    private func receive(_ frame: URLSessionWebSocketTask.Message) {
        let bytes: Data
        switch frame {
        case .data(let data): bytes = data
        case .string(let text): bytes = Data(text.utf8)
        @unknown default: return
        }
        guard bytes.count <= 8 * 1024 * 1024,
              let message = try? JSONSerialization.jsonObject(with: bytes) as? CodexJSON else { return }
        if let id = message["id"] as? Int, let waiter = pending.removeValue(forKey: id) {
            pendingTargets.removeValue(forKey:id)
            timeouts.removeValue(forKey:id)?.cancel()
            if message["error"] != nil { waiter.resume(throwing: GatewayError("Browser command failed")) }
            else { waiter.resume(returning: message["result"] as? CodexJSON ?? [:]) }
            return
        }
        let method = message["method"] as? String
        let params = message["params"] as? CodexJSON ?? [:]
        if method == "Target.targetCreated" || method == "Target.targetInfoChanged" {
            if let info = params["targetInfo"] as? CodexJSON, let tab = Self.tab(info) {
                if let index = tabs.firstIndex(where: { $0.id == tab.id }) { tabs[index] = tab }
                else { tabs.append(tab) }
            }
        } else if method == "Target.targetDestroyed", let id = params["targetId"] as? String {
            tabs.removeAll { $0.id == id }
            if heldTarget == id { clearHeldMouse() }
            if activeTab == id {
                if let old = pageSession {
                    pageSession = nil
                    cancelPending(target:old)
                }
                inputBuffer.removeAll(); dragQueued = false
                image = nil; viewport = .zero; connected = false
                if !changingTab && !finishing {
                    if let next = tabs.last { Task { await self.switchTab(next.id) } }
                    else {
                        // A website can close the final page. No fake blank
                        // tab: show retry/return control instead of spinning.
                        failConnection()
                    }
                }
            }
        } else if method == "Target.detachedFromTarget",
                  let target = params["sessionId"] as? String, target == pageSession,
                  !changingTab, !finishing {
            // An unexpected CDP detach invalidates the manual connection,
            // not the server's explicit owner lease.
            failConnection()
        } else if method == "Page.screencastFrame", let cast = params["sessionId"] as? Int,
                  let target = message["sessionId"] as? String {
            // Chromium uses an integer frame sessionId, not the CDP target ID.
            fire("Page.screencastFrameAck", ["sessionId": cast], session: target)
            guard target == pageSession,
                  let data = params["data"] as? String, let jpeg = Data(base64Encoded: data),
                  let frame = UIImage(data: jpeg) else { return }
            image = frame
            // Frame dimensions are encoded pixels, not guaranteed CSS
            // coordinates. Only confirmed Page.getLayoutMetrics may update
            // the pointer mapping; a changed aspect disables input until
            // fresh matching metrics arrive.
            if !SteelGestureGeometry.sameAspect(viewport, frame.size) {
                viewport = .zero
                refreshViewport(session: target)
            } else if let meta = params["metadata"] as? CodexJSON,
                      let w = meta["deviceWidth"] as? Double, let h = meta["deviceHeight"] as? Double,
                      let scale = meta["pageScaleFactor"] as? Double, scale.isFinite, scale > 0 {
                let candidate = CGSize(width: w / scale, height: h / scale)
                if SteelGestureGeometry.sameAspect(candidate, frame.size) {
                    // Physical monitor metadata can differ consistently
                    // from the CSS viewport. Recheck on a change in metadata,
                    // not repeatedly on a stable device-to-CSS scale.
                    let changed = lastMetaViewport.map { abs(candidate.width / $0.width - 1) > 0.03
                        || abs(candidate.height / $0.height - 1) > 0.03 } ?? true
                    lastMetaViewport = candidate
                    if changed && (abs(candidate.width / viewport.width - 1) > 0.08
                        || abs(candidate.height / viewport.height - 1) > 0.08) {
                        viewport = .zero
                        refreshViewport(session: target)
                    }
                }
            }
        } else if method == "Page.javascriptDialogOpening", message["sessionId"] as? String == pageSession {
            dialog = (params["message"] as? String ?? "Browser dialog")
        } else if method == "Page.javascriptDialogClosed", message["sessionId"] as? String == pageSession {
            dialog = nil
        }
    }

    private func cancelPending(target: String) {
        let ids = pendingTargets.compactMap { $0.value == target ? $0.key : nil }
        for id in ids {
            pendingTargets.removeValue(forKey:id)
            timeouts.removeValue(forKey:id)?.cancel()
            pending.removeValue(forKey:id)?.resume(throwing:CancellationError())
        }
    }

    private func request(_ method: String, _ params: CodexJSON = [:], session: String? = nil) async throws -> CodexJSON {
        guard let socket else { throw CancellationError() }
        if method.hasPrefix("Input.") || method == "Runtime.evaluate" {
            guard session != nil, session == pageSession else { throw CancellationError() }
        }
        sequence += 1
        let id = sequence, stamp = generation
        var value: CodexJSON = ["id":id, "method":method, "params":params]
        if let session { value["sessionId"] = session }
        let data = try JSONSerialization.data(withJSONObject: value)
        let message = URLSessionWebSocketTask.Message.string(String(decoding: data, as: UTF8.self))
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            if let session { pendingTargets[id] = session }
            Task {
                do { try await socket.send(message) }
                catch {
                    if generation == stamp, let waiter = pending.removeValue(forKey: id) {
                        pendingTargets.removeValue(forKey:id)
                        timeouts.removeValue(forKey:id)?.cancel()
                        waiter.resume(throwing: error)
                    }
                }
            }
            timeouts[id] = Task {
                do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
                if generation == stamp, let waiter = pending.removeValue(forKey: id) {
                    pendingTargets.removeValue(forKey:id)
                    timeouts.removeValue(forKey:id)
                    waiter.resume(throwing: GatewayError("Browser command timed out"))
                }
            }
        }
    }

    private func fire(_ method: String, _ params: CodexJSON, session: String) {
        guard let socket else { return }
        sequence += 1
        let value: CodexJSON = ["id":sequence, "method":method, "params":params, "sessionId":session]
        guard let data = try? JSONSerialization.data(withJSONObject: value) else { return }
        let stamp = generation
        Task {
            do { try await socket.send(.string(String(decoding: data, as: UTF8.self))) }
            catch { if generation == stamp { failConnection() } }
        }
    }

    private static func cssViewport(_ metrics: CodexJSON) -> CGSize? {
        guard let visual = metrics["cssVisualViewport"] as? CodexJSON,
              let width = visual["clientWidth"] as? Double, let height = visual["clientHeight"] as? Double,
              SteelGestureGeometry.validSize(CGSize(width:width,height:height)) else { return nil }
        return CGSize(width:width,height:height)
    }

    private func refreshViewport(session target: String) {
        guard viewportTask == nil else { return }
        let stamp = generation, refresh = UUID()
        viewportRefreshID = refresh
        viewportTask = Task {
            defer { if viewportRefreshID == refresh { viewportTask = nil } }
            // Schedule, rather than discard, a throttled refresh if the
            // final repaint arrives just after another resize.
            let delay = max(0, 0.7 - (CACurrentMediaTime() - lastViewportCheck))
            if delay > 0 {
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                catch { return }
            }
            guard generation == stamp, viewportRefreshID == refresh, !Task.isCancelled, pageSession == target else { return }
            lastViewportCheck = CACurrentMediaTime()
            guard let metrics = try? await request("Page.getLayoutMetrics", session: target),
                  generation == stamp, viewportRefreshID == refresh, !Task.isCancelled, pageSession == target,
                  let size = Self.cssViewport(metrics), let frame = image?.size,
                  SteelGestureGeometry.sameAspect(size, frame) else { return }
            viewport = size
        }
    }

    private func attach(_ id: String, activate: Bool) async throws {
        let stamp = generation
        func checkAttachment() throws {
            guard generation == stamp, socket != nil, !finishing else { throw CancellationError() }
        }
        try checkAttachment()
        viewportRefreshID = UUID(); viewportTask?.cancel(); viewportTask = nil
        lastViewportCheck = 0; lastMetaViewport = nil
        if let old = pageSession {
            guard await releaseHeldMouse(page:old) else { throw GatewayError("Browser button release not confirmed") }
            _ = try? await request("Page.stopScreencast", session: old)
            try checkAttachment()
            _ = try? await request("Target.detachFromTarget", ["sessionId":old])
            try checkAttachment()
        }
        pageSession = nil; image = nil; viewport = .zero
        if activate {
            _ = try await request("Target.activateTarget", ["targetId":id])
            try checkAttachment()
        }
        let response = try await request("Target.attachToTarget", ["targetId":id, "flatten":true])
        try checkAttachment()
        guard let target = response["sessionId"] as? String else { throw GatewayError("Browser page unavailable") }
        pageSession = target; activeTab = id
        _ = try await request("Page.enable", session: target)
        try checkAttachment()
        var metrics = try await request("Page.getLayoutMetrics", session: target)
        try checkAttachment()
        // New Steel sessions request a 900×1600 desktop display. For a
        // legacy landscape session, resize the *same* Chrome window first.
        // If the host's window manager cannot expand it, change the actual
        // page CSS viewport (not the screenshot) via standard CDP emulation;
        // desktop UA, mouse input and page/tab identity stay unchanged.
        if let size = Self.cssViewport(metrics), size.width >= size.height {
            if let window = try? await request("Browser.getWindowForTarget", ["targetId":id]),
               let windowID = window["windowId"] as? Int {
                try checkAttachment()
                if let bounds = window["bounds"] as? CodexJSON, bounds["windowState"] as? String != "normal" {
                    _ = try? await request("Browser.setWindowBounds", ["windowId":windowID,"bounds":["windowState":"normal"]])
                    try checkAttachment()
                }
                _ = try? await request("Browser.setWindowBounds", ["windowId":windowID,"bounds":["width":900,"height":1600]])
                try checkAttachment()
                if let resized = try? await request("Page.getLayoutMetrics", session:target) { metrics = resized }
                try checkAttachment()
            }
            // Standard Chrome desktop emulation alters window.innerWidth/
            // innerHeight and media queries. It is not a crop/rotation.
            if let resized = Self.cssViewport(metrics), resized.width >= resized.height {
                _ = try? await request("Emulation.setDeviceMetricsOverride", [
                    "width":900,"height":1600,"deviceScaleFactor":1,"mobile":false,
                    "screenWidth":900,"screenHeight":1600,
                    "screenOrientation":["type":"portraitPrimary","angle":0]
                ], session:target)
                try checkAttachment()
                if let emulated = try? await request("Page.getLayoutMetrics", session:target) { metrics = emulated }
                try checkAttachment()
            }
        }
        if let size = Self.cssViewport(metrics) { viewport = size }
        if mouseHeld && heldTarget == id {
            guard await releaseHeldMouse(page:target) else { throw GatewayError("Browser button release not confirmed") }
            try checkAttachment()
        }
        _ = try await request("Page.startScreencast", ["format":"jpeg", "quality":80, "maxWidth":1440, "maxHeight":1800, "everyNthFrame":1], session: target)
        try checkAttachment()
        // A static document may produce no further screencast repaint. Seed
        // the first image from the page viewport if the stream has not yet
        // provided one (never substitute the browser's full desktop image).
        if image == nil,
           let result = try? await request("Page.captureScreenshot", ["format":"jpeg","quality":80,"fromSurface":true,"captureBeyondViewport":false], session:target),
           let encoded = result["data"] as? String, encoded.utf8.count <= 8 * 1024 * 1024,
           let bytes = Data(base64Encoded:encoded), let screenshot = UIImage(data:bytes) {
            try checkAttachment()
            if image == nil { image = screenshot }
        }
        try checkAttachment()
        if image == nil {
            try await Task.sleep(nanoseconds:1_500_000_000)
            try checkAttachment()
            guard image != nil else { throw GatewayError("Browser frame unavailable") }
        }
        if let frame = image?.size, !SteelGestureGeometry.sameAspect(viewport, frame) {
            let updated = try await request("Page.getLayoutMetrics", session: target)
            try checkAttachment()
            guard let size = Self.cssViewport(updated), SteelGestureGeometry.sameAspect(size, frame)
                else { throw GatewayError("Browser viewport unavailable") }
            viewport = size
        }
    }

    func switchTab(_ id: String) async {
        guard !changingTab, !finishing, dialog == nil, tabs.contains(where: { $0.id == id }), socket != nil, activeTab != id else { return }
        changingTab = true
        let stamp = generation
        defer { if generation == stamp { changingTab = false } }
        inputBuffer.removeAll(); dragQueued = false
        if let inputWorker { await inputWorker.value }
        guard !finishing, generation == stamp, socket != nil, dialog == nil else { return }
        do {
            try await attach(id, activate: true)
            if generation == stamp && !finishing { connected = true; failed = false }
        } catch { if generation == stamp && !finishing { failConnection() } }
    }

    func newTab() async {
        guard connected, !changingTab, !finishing, dialog == nil else { return }
        changingTab = true
        let stamp = generation
        defer { if generation == stamp { changingTab = false } }
        inputBuffer.removeAll(); dragQueued = false
        if let inputWorker { await inputWorker.value }
        guard !finishing, generation == stamp, socket != nil, dialog == nil else { return }
        do {
            let result = try await request("Target.createTarget", ["url":"about:blank"])
            guard generation == stamp, !finishing else { return }
            if let id = result["targetId"] as? String {
                if !tabs.contains(where: { $0.id == id }) { tabs.append(Tab(id: id, title: "", url: "about:blank")) }
                try await attach(id, activate: true)
                if generation == stamp && !finishing { connected = true; failed = false }
            }
        } catch { if generation == stamp && !finishing { failConnection() } }
    }

    @discardableResult
    private func enqueue(_ event: SteelQueuedInput) -> Bool {
        guard connected, !changingTab, !finishing, !failed, dialog == nil, let pageSession,
              inputBuffer.append(event) else { return false }
        if inputWorker == nil {
            let stamp = generation
            inputWorker = Task {
                defer { if generation == stamp { inputWorker = nil } }
                while !Task.isCancelled, !finishing, !changingTab,
                      generation == stamp, self.pageSession == pageSession,
                      let event = inputBuffer.pop() {
                    do { try await executeInput(event, page: pageSession) }
                    catch {
                        if generation == stamp, self.pageSession == pageSession {
                            _ = await releaseHeldMouse(page: pageSession)
                            inputBuffer.removeAll(); dragQueued = false; failed = true
                        }
                        return
                    }
                }
            }
        }
        return true
    }

    private func enqueue(_ operation: @escaping @MainActor (String) async throws -> Void) {
        _ = enqueue(.action(operation))
    }

    private func clearHeldMouse() {
        mouseHeld = false; lastMouse = nil; heldTarget = nil; heldButton = "left"
    }

    private func mouseDown(_ point: CGPoint, button: String, page: String) async throws {
        guard pageSession == page, SteelGestureGeometry.validPoint(point, viewport:viewport),
              let activeTab else { throw GatewayError("Browser viewport unavailable") }
        if mouseHeld, !(await releaseHeldMouse(page:page)) { throw GatewayError("Browser button release not confirmed") }
        // Mark before transmission. A lost acknowledgement may still mean
        // Chromium received the press, so release even on timeout.
        lastMouse = point; mouseHeld = true; heldButton = button; heldTarget = activeTab
        _ = try await request("Input.dispatchMouseEvent", ["type":"mousePressed","x":point.x,"y":point.y,
            "button":button,"buttons":button == "right" ? 2 : 1,"clickCount":1], session:page)
    }

    private func mouseUp(_ point: CGPoint, page: String) async throws {
        guard mouseHeld else { return }
        guard pageSession == page, heldTarget == activeTab else { throw CancellationError() }
        let stamp = generation
        // Use last confirmed point if viewport metadata is being refreshed.
        guard let release = SteelGestureGeometry.clamp(point, viewport:viewport) ?? lastMouse else {
            throw GatewayError("Browser button release unavailable")
        }
        _ = try await request("Input.dispatchMouseEvent", ["type":"mouseReleased","x":release.x,"y":release.y,
            "button":heldButton,"buttons":0,"clickCount":1], session:page)
        guard generation == stamp, pageSession == page else { throw CancellationError() }
        clearHeldMouse()
    }

    private func releaseHeldMouse(page: String) async -> Bool {
        guard mouseHeld else { return true }
        guard heldTarget == activeTab, let point = lastMouse else { return false }
        do { try await mouseUp(point, page:page); return !mouseHeld }
        catch { return false }
    }

    private func executeInput(_ event: SteelQueuedInput, page: String) async throws {
        switch event {
        case .action(let action):
            if mouseHeld, !(await releaseHeldMouse(page:page)) { throw GatewayError("Browser button release not confirmed") }
            try await action(page)
        case .dragBegin(let point):
            try await mouseDown(point, button:"left", page:page)
        case .dragMove(let point):
            guard mouseHeld, heldButton == "left", heldTarget == activeTab,
                  SteelGestureGeometry.validPoint(point, viewport:viewport) else { return }
            lastMouse = point
            _ = try await request("Input.dispatchMouseEvent", ["type":"mouseMoved","x":point.x,"y":point.y,
                "button":"left","buttons":1,"clickCount":1], session:page)
        case .dragEnd(let point):
            try await mouseUp(point, page:page)
        case .wheel(let point, let delta):
            guard SteelGestureGeometry.validPoint(point, viewport:viewport),
                  delta.x.isFinite, delta.y.isFinite else { return }
            if mouseHeld, !(await releaseHeldMouse(page:page)) { throw GatewayError("Browser button release not confirmed") }
            var x = max(-4500,min(4500,delta.x)), y = max(-4500,min(4500,delta.y))
            for _ in 0..<3 where abs(x) + abs(y) > 0.01 {
                let dx = max(-1500,min(1500,x)), dy = max(-1500,min(1500,y))
                _ = try await request("Input.dispatchMouseEvent", ["type":"mouseWheel","x":point.x,"y":point.y,
                    "deltaX":dx,"deltaY":dy], session:page)
                x -= dx; y -= dy
                if finishing || changingTab { break }
            }
        }
    }

    func click(_ point: CGPoint, right: Bool = false) {
        guard SteelGestureGeometry.validPoint(point, viewport:viewport) else { return }
        enqueue { page in
            try await self.mouseDown(point, button:right ? "right" : "left", page:page)
            try await self.mouseUp(point, page:page)
        }
    }
    func wheel(at point: CGPoint, dx: CGFloat, dy: CGFloat) {
        guard SteelGestureGeometry.validPoint(point, viewport:viewport), dx.isFinite, dy.isFinite else { return }
        _ = enqueue(.wheel(point:point, delta:CGPoint(x:dx,y:dy)))
    }
    func drag(_ point: CGPoint, phase: String) {
        switch phase {
        case "begin":
            guard !dragQueued, SteelGestureGeometry.validPoint(point, viewport:viewport) else { return }
            dragQueued = enqueue(.dragBegin(point))
        case "move":
            guard dragQueued, SteelGestureGeometry.validPoint(point, viewport:viewport) else { return }
            _ = enqueue(.dragMove(point))
        case "end":
            guard dragQueued else { return }
            dragQueued = false
            _ = enqueue(.dragEnd(point))
        default: break
        }
    }
    func text(_ text: String) {
        guard !text.isEmpty, text.utf8.count <= 65_536 else { return }
        enqueue { page in _ = try await self.request("Input.insertText", ["text":text], session: page) }
    }
    func answerDialog(accept: Bool) {
        guard dialog != nil, connected, !finishing, dialogTask == nil, let page = pageSession else { return }
        let stamp = generation
        dialogTask = Task { @MainActor in
            defer { if generation == stamp { dialogTask = nil } }
            guard !Task.isCancelled, generation == stamp, pageSession == page else { return }
            do { _ = try await request("Page.handleJavaScriptDialog", ["accept":accept], session:page) }
            catch { if generation == stamp && !finishing { failed = true } }
        }
    }
    func key(_ key: String) {
        if dialog != nil, key == "Enter" || key == "Escape" { answerDialog(accept:key == "Enter"); return }
        let codes = ["Enter":13,"Backspace":8,"Escape":27,"Tab":9,"ArrowLeft":37,"ArrowUp":38,"ArrowRight":39,"ArrowDown":40,"Delete":46]
        guard let code = codes[key] else { return }
        enqueue { page in
            var down: CodexJSON = ["type":"rawKeyDown","key":key,"code":key,"windowsVirtualKeyCode":code,"nativeVirtualKeyCode":code]
            if key == "Enter" { down["text"] = "\r"; down["unmodifiedText"] = "\r"; down["type"] = "keyDown" }
            _ = try await self.request("Input.dispatchKeyEvent", down, session: page)
            _ = try await self.request("Input.dispatchKeyEvent", ["type":"keyUp","key":key,"code":key,"windowsVirtualKeyCode":code], session: page)
        }
    }
    func copySelection() {
        enqueue { page in
            // Read the owner's explicit selection, never an entire input or a password.
            let js = """
            (()=>{const e=document.activeElement;if(e&&e.tagName==='INPUT'&&e.type==='password')return '';
              if(e&&(e.tagName==='INPUT'||e.tagName==='TEXTAREA')&&typeof e.selectionStart==='number')
                return e.value.slice(e.selectionStart,e.selectionEnd).slice(0,65536);
              return String(window.getSelection()||'').slice(0,65536)})()
            """
            let result = try await self.request("Runtime.evaluate", ["expression":js,"returnByValue":true], session: page)
            if let object = result["result"] as? CodexJSON, let value = object["value"] as? String, !value.isEmpty {
                UIPasteboard.general.string = value
            }
        }
    }
    func paste() {
        if let value = UIPasteboard.general.string { text(value) }
    }
    func navigate(_ value: String) {
        let raw = value.contains("://") ? value : "https://" + value
        guard let url = URL(string: raw), raw.utf8.count <= 2000, ["http","https"].contains(url.scheme ?? ""),
              let host = url.host?.lowercased(), host.contains("."), !host.hasSuffix(".local"), !host.hasSuffix(".internal"),
              !host.contains(":"), !host.split(separator:".").allSatisfy({ $0.allSatisfy(\.isNumber) }),
              url.user == nil, url.password == nil else { return }
        enqueue { page in _ = try await self.request("Page.navigate", ["url":url.absoluteString], session: page) }
    }
    func reload() { enqueue { page in _ = try await self.request("Page.reload", session: page) } }
    func back() {
        enqueue { page in
            let history = try await self.request("Page.getNavigationHistory", session: page)
            if let index = history["currentIndex"] as? Int, index > 0,
               let entries = history["entries"] as? [CodexJSON], entries.indices.contains(index-1),
               let entry = entries[index-1]["id"] as? Int {
                _ = try await self.request("Page.navigateToHistoryEntry", ["entryId":entry], session: page)
            }
        }
    }
}

private final class SteelSocketNoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor
struct SteelManualSurface: UIViewRepresentable {
    let image: UIImage
    let viewport: CGSize
    let browser: SteelManualBrowser
    func makeUIView(context: Context) -> SteelTouchSurface { SteelTouchSurface() }
    func updateUIView(_ view: SteelTouchSurface, context: Context) {
        view.viewport = viewport
        view.onClick = { browser.click($0, right: $1) }
        view.onWheel = { browser.wheel(at: $0, dx: $1, dy: $2) }
        view.onDrag = { browser.drag($0, phase: $1) }
        view.updateImage(image)
    }
    static func dismantleUIView(_ uiView: SteelTouchSurface, coordinator: ()) { uiView.cancelInput() }
}

// Native gestures are defined on the image itself. Coordinates are transformed
// from the visible, zoomed image to remote CSS pixels; no movable cursor exists.
final class SteelTouchSurface: UIView, UIGestureRecognizerDelegate {
    private let pixels = UIImageView()
    private var zoom: CGFloat = 1
    private var offset = CGPoint.zero
    private var pinchStart: CGFloat = 1
    private var pinchOffset = CGPoint.zero
    private var pinchCenterStart = CGPoint.zero
    private enum TwoFingerMode: Equatable { case undecided, scroll, pinch }
    private var twoFingerMode: TwoFingerMode = .undecided
    private var lastScroll = CGPoint.zero
    private var lastScrollTime: TimeInterval = 0
    private var lastDragTime: TimeInterval = 0
    private var lastDrag: CGPoint?
    var viewport = CGSize.zero {
        didSet {
            if viewport != oldValue { cancelInput() }
        }
    }
    var onClick: ((CGPoint, Bool) -> Void)?
    var onWheel: ((CGPoint, CGFloat, CGFloat) -> Void)?
    var onDrag: ((CGPoint, String) -> Void)?
    private lazy var pinch = UIPinchGestureRecognizer(target:self,action:#selector(magnify(_:)))
    private lazy var wheel = UIPanGestureRecognizer(target:self,action:#selector(scrollRemote(_:)))
    private lazy var drag = UIPanGestureRecognizer(target:self,action:#selector(dragRemote(_:)))
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black; clipsToBounds = true
        pixels.contentMode = .scaleToFill
        addSubview(pixels)
        let tap = UITapGestureRecognizer(target:self,action:#selector(left(_:)))
        tap.numberOfTouchesRequired = 1
        let right = UITapGestureRecognizer(target:self,action:#selector(self.right(_:)))
        right.numberOfTouchesRequired = 2; tap.require(toFail:right)
        wheel.minimumNumberOfTouches = 2; wheel.maximumNumberOfTouches = 2
        drag.minimumNumberOfTouches = 1; drag.maximumNumberOfTouches = 1
        for gesture in [tap,right,pinch,wheel,drag] as [UIGestureRecognizer] { gesture.delegate = self; addGestureRecognizer(gesture) }
    }
    required init?(coder: NSCoder) { return nil }

    func updateImage(_ image: UIImage) {
        if let old = pixels.image?.size, !SteelGestureGeometry.sameAspect(old,image.size) {
            cancelInput(); zoom = 1; offset = .zero
        }
        if pixels.image?.size != image.size { pixels.image = image; setNeedsLayout() }
        else { pixels.image = image }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { cancelInput() }
    }
    func cancelInput() {
        if let point = lastDrag { onDrag?(point,"end"); lastDrag = nil }
        lastScroll = .zero
        twoFingerMode = .undecided
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard let size = pixels.image?.size else { return }
        let (rect, clamped) = SteelGestureGeometry.frame(image:size, in:bounds, zoom:zoom, offset:offset)
        pixels.frame = rect; offset = clamped
    }
    private func remote(_ p: CGPoint, clamp: Bool = false) -> CGPoint? {
        guard let size = pixels.image?.size, SteelGestureGeometry.sameAspect(size,viewport) else { return nil }
        return SteelGestureGeometry.point(p, imageRect:pixels.frame, viewport:viewport, clamp:clamp)
    }
    @objc private func left(_ gesture: UITapGestureRecognizer) {
        let p = gesture.location(in:self); if let remote = remote(p) { UIImpactFeedbackGenerator(style:.light).impactOccurred(); onClick?(remote,false) }
    }
    @objc private func right(_ gesture: UITapGestureRecognizer) {
        let p = gesture.location(in:self); if let remote = remote(p) { UIImpactFeedbackGenerator(style:.light).impactOccurred(); onClick?(remote,true) }
    }
    @objc private func magnify(_ gesture: UIPinchGestureRecognizer) {
        if gesture.state == .began {
            if wheel.state != .began && wheel.state != .changed { twoFingerMode = .undecided }
            pinchStart = zoom; pinchOffset = offset; pinchCenterStart = gesture.location(in:self)
        }
        if gesture.state == .changed {
            // Once classified, the two-finger interaction cannot change from
            // scroll to pinch (or vice versa) halfway through.
            if twoFingerMode == .undecided && abs(gesture.scale - 1) >= 0.045 { twoFingerMode = .pinch }
            guard twoFingerMode == .pinch else { return }
            let center = gesture.location(in:self)
            let next = min(5,max(1,pinchStart*gesture.scale)), ratio = next/pinchStart
            offset = CGPoint(x:(pinchOffset.x+bounds.midX-pinchCenterStart.x)*ratio+center.x-bounds.midX,
                             y:(pinchOffset.y+bounds.midY-pinchCenterStart.y)*ratio+center.y-bounds.midY)
            zoom = next; setNeedsLayout(); layoutIfNeeded()
        }
        if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            if wheel.state != .began && wheel.state != .changed { twoFingerMode = .undecided }
        }
    }
    @objc private func scrollRemote(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in:self)
        if gesture.state == .began {
            if pinch.state != .began && pinch.state != .changed { twoFingerMode = .undecided }
            lastScroll = .zero; lastScrollTime = CACurrentMediaTime()
        }
        if gesture.state == .changed || gesture.state == .ended {
            if twoFingerMode == .undecided {
                if (pinch.state == .began || pinch.state == .changed) && abs(pinch.scale - 1) >= 0.045 {
                    twoFingerMode = .pinch
                } else if hypot(translation.x, translation.y) >= 12 &&
                            (CACurrentMediaTime()-lastScrollTime >= 0.06 || gesture.state == .ended) {
                    twoFingerMode = .scroll
                }
            }
            if twoFingerMode == .scroll,
               let point = remote(gesture.location(in:self),clamp:true) {
                let delta = SteelGestureGeometry.wheel(from:lastScroll,to:translation,imageRect:pixels.frame,viewport:viewport)
                if (abs(delta.x)+abs(delta.y) > 8 && CACurrentMediaTime()-lastScrollTime >= 0.05) || gesture.state == .ended {
                    lastScroll = translation; lastScrollTime = CACurrentMediaTime()
                    if abs(delta.x)+abs(delta.y) > 0.01 { onWheel?(point,delta.x,delta.y) }
                }
            }
        }
        if gesture.state == .ended || gesture.state == .cancelled || gesture.state == .failed {
            if pinch.state != .began && pinch.state != .changed { twoFingerMode = .undecided }
            lastScroll = .zero
        }
    }
    @objc private func dragRemote(_ gesture: UIPanGestureRecognizer) {
        let p = gesture.location(in:self)
        switch gesture.state {
        case .began:
            let displacement = gesture.translation(in:self)
            let origin = CGPoint(x:p.x-displacement.x,y:p.y-displacement.y)
            if let point = remote(origin) {
                lastDrag = point; lastDragTime = CACurrentMediaTime(); onDrag?(point,"begin")
                if let moved = remote(p,clamp:true), moved != point { lastDrag = moved; onDrag?(moved,"move") }
            }
        case .changed:
            if lastDrag != nil, CACurrentMediaTime()-lastDragTime >= 0.05, let point = remote(p,clamp:true) {
                lastDrag = point; lastDragTime = CACurrentMediaTime(); onDrag?(point,"move")
            }
        case .ended:
            if let point = lastDrag { onDrag?(remote(p,clamp:true) ?? point,"end"); lastDrag = nil }
        case .cancelled,.failed:
            if let point = lastDrag { onDrag?(point,"end"); lastDrag = nil }
        default: break
        }
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        (gestureRecognizer === pinch && otherGestureRecognizer === wheel) || (gestureRecognizer === wheel && otherGestureRecognizer === pinch)
    }
}

@MainActor
struct SteelRemoteKeyboard: UIViewRepresentable {
    @Binding var visible: Bool
    let browser: SteelManualBrowser
    func makeUIView(context: Context) -> SteelKeyInput { SteelKeyInput() }
    func updateUIView(_ view: SteelKeyInput, context: Context) {
        view.onText = { browser.text($0) }; view.onKey = { browser.key($0) }
        DispatchQueue.main.async {
            if visible && !view.isFirstResponder { view.becomeFirstResponder() }
            if !visible && view.isFirstResponder { view.resignFirstResponder() }
        }
    }
    static func dismantleUIView(_ view: SteelKeyInput, coordinator: ()) { view.resignFirstResponder() }
}
final class SteelKeyInput: UIView, UIKeyInput {
    var onText: ((String) -> Void)?
    var onKey: ((String) -> Void)?
    override var canBecomeFirstResponder: Bool { true }
    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    func insertText(_ text: String) { if text == "\n" || text == "\r" { onKey?("Enter") } else { onText?(text) } }
    func deleteBackward() { onKey?("Backspace") }
}
