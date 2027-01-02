import SwiftUI
import UIKit
import Combine
import QuartzCore
import ImageIO
import os

// Local Instruments Points of Interest, no page content, URLs, credentials,
// coordinates, or text. Static event labels make a device trace distinguish
// queue wait, transport/renderer ACK, and delivery of a later browser frame.
private enum SteelPerformanceTrace {
    private static let signposter = OSSignposter(subsystem: "com.openedchat", category: .pointsOfInterest)
    static func event(_ name: StaticString) { signposter.emitEvent(name) }
}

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

/// Only this detached receive loop owns the JSON object after parsing. It is
/// immutable Foundation JSON, sent to the main actor once for CDP control.
private struct SteelControlEnvelope: @unchecked Sendable {
    let value: CodexJSON
}

private struct SteelFramePacket: Sendable {
    let target: String
    let cast: Int
    let base64: String?
    let metaViewport: CGSize?
}

private enum SteelIncoming: Sendable {
    case frame(SteelFramePacket)
    case control(SteelControlEnvelope)

    static func parse(_ wire: URLSessionWebSocketTask.Message) -> SteelIncoming? {
        let bytes: Data
        switch wire {
        case .data(let data): bytes = data
        case .string(let text): bytes = Data(text.utf8)
        @unknown default: return nil
        }
        guard bytes.count <= 8 * 1024 * 1024,
              let message = try? JSONSerialization.jsonObject(with: bytes) as? CodexJSON else { return nil }
        if message["method"] as? String == "Page.screencastFrame",
           let params = message["params"] as? CodexJSON,
           let cast = params["sessionId"] as? Int, let target = message["sessionId"] as? String {
            var size: CGSize?
            if let meta = params["metadata"] as? CodexJSON,
               let w = meta["deviceWidth"] as? Double, let h = meta["deviceHeight"] as? Double,
               let scale = meta["pageScaleFactor"] as? Double, scale.isFinite, scale > 0 {
                let candidate = CGSize(width: w / scale, height: h / scale)
                if SteelGestureGeometry.validSize(candidate) { size = candidate }
            }
            let encoded = params["data"] as? String
            // Ack even a malformed/obsolete frame; only bounded images decode.
            return .frame(.init(target: target, cast: cast,
                                base64: encoded.flatMap { $0.utf8.count <= 8 * 1024 * 1024 ? $0 : nil },
                                metaViewport: size))
        }
        return .control(.init(value: message))
    }
}

/// CoreGraphics images are immutable. ImageIO eagerly decompresses on this
/// actor, not on the SwiftUI/UIKit main thread. The actor serializes decoder
/// work even if a session switch cancels an earlier decode.
private struct SteelDecodedFrame: @unchecked Sendable {
    let pixels: CGImage
}
private actor SteelFrameDecoder {
    func decode(_ text: String) -> SteelDecodedFrame? {
        guard !Task.isCancelled, text.utf8.count <= 8 * 1024 * 1024,
              let data = Data(base64Encoded: text), !data.isEmpty,
              let source = CGImageSourceCreateWithData(data as CFData,
                    [kCGImageSourceShouldCache: false] as CFDictionary),
              let type = CGImageSourceGetType(source), type == "public.jpeg" as CFString,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              w > 0, h > 0, w <= 8192, h <= 8192, w * h <= 20_000_000 else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1600, kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: false]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return SteelDecodedFrame(pixels: image)
    }
}

// A session-scoped owner connection, separate from the read-only Steel player.
// No organization key, clipboard data, or input events pass through agent tools.
@MainActor
final class SteelManualBrowser: ObservableObject {
    typealias Tab = SteelPageTarget
    // Published image is the geometry/availability anchor, not a video
    // stream. The native surface subscribes to frames directly so an entire
    // chat/card/toolbar doesn't re-render at display cadence.
    @Published private(set) var image: UIImage?
    private(set) var currentFrame: UIImage?
    let framePublisher = PassthroughSubject<UIImage, Never>()
    private let decoder = SteelFrameDecoder()
    private var frameBuffer = SteelLatestFrameBuffer<SteelFramePacket>()
    private var frameWorker: Task<Void, Never>?
    private var frameSeedTask: Task<Void, Never>?
    private var geometryRevision: UInt64 = 0
    private var frameEpoch = UUID()
    private var lastDecodeStart: TimeInterval?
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
    private var frameIngress: SteelFrameIngress<SteelFramePacket>?
    private var sequence = SteelCommandSequence()
    private var pending: [Int: CheckedContinuation<CodexJSON, Error>] = [:]
    private var pendingTargets: [Int: String] = [:]
    private var clickPending: [Int: (Bool) -> Void] = [:]
    private var timeouts: [Int: Task<Void, Never>] = [:]
    private var pageSession: String? {
        didSet { frameIngress?.setScope(pageSession) }
    }
    private var generation = UUID()
    private var rememberedTarget: String?
    private var rememberedURL = ""
    private var rememberedSession: String?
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
    var controlTargetHint: String? { activeTab ?? rememberedTarget }
    var controlPageHint: String { activeURL.isEmpty ? rememberedURL : activeURL }
    var inputReady: Bool {
        connected && !failed && (currentFrame.map { SteelGestureGeometry.sameAspect(viewport,$0.size) } ?? false)
    }

    func clearSelection() {
        rememberedTarget = nil
        rememberedURL = ""
        rememberedSession = nil
    }

    func connect(to url: URL, sessionID: String, preferredTargetID: String? = nil, preferredURL: String) async {
        if rememberedSession != sessionID { clearSelection(); rememberedSession = sessionID }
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
        let ingress = SteelFrameIngress<SteelFramePacket>()
        frameIngress = ingress
        receiver = Task.detached(priority: .userInitiated) { [weak self] in
            // ACK directly on the receive executor. A saturated SwiftUI main
            // thread must not delay Chrome's screencast acknowledgments.
            var ackSequence = SteelCommandSequence(acknowledgments: true)
            while !Task.isCancelled {
                do {
                    let wire = try await ws.receive()
                    guard !Task.isCancelled, self != nil else { return }
                    guard let incoming = SteelIncoming.parse(wire) else { continue }
                    switch incoming {
                    case .frame(let packet):
                        try Task.checkCancellation()
                        SteelPerformanceTrace.event("Steel Frame Received")
                        let ack: CodexJSON = ["id": ackSequence.next(), "method": "Page.screencastFrameAck",
                                              "params": ["sessionId": packet.cast], "sessionId": packet.target]
                        let bytes = try JSONSerialization.data(withJSONObject: ack)
                        // Exactly one ordered write per frame, including obsolete
                        // frames. Do not queue ACK tasks or wait for UI layout.
                        try await ws.send(.string(String(decoding: bytes, as: UTF8.self)))
                        try Task.checkCancellation()
                        if packet.base64 != nil, ingress.offer(packet, scope: packet.target) {
                            Task { @MainActor [weak self] in
                                guard let packet = ingress.take(), let self,
                                      self.generation == stamp, packet.target == self.pageSession,
                                      !self.finishing else { return }
                                self.enqueueFrame(packet)
                            }
                        }
                    case .control(let envelope):
                        if let id = envelope.value["id"] as? Int, SteelCommandSequence.isAcknowledgment(id) { continue }
                        await self?.receiveControl(envelope, stamp: stamp)
                    }
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    await self.receiverFailed(stamp)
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
            guard let target = SteelPageSelection.select(tabs, heldID: held?.id,
                preferredID: tabs.contains(where: { $0.id == rememberedTarget }) ? rememberedTarget : preferredTargetID,
                preferredURL: preferredURL) else {
                throw GatewayError("Browser active page could not be identified")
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
        frameIngress?.setScope(nil); frameIngress = nil
        inputWorker?.cancel(); inputWorker = nil; inputBuffer.removeAll(); dragQueued = false
        viewportRefreshID = UUID(); viewportTask?.cancel(); viewportTask = nil
        lastViewportCheck = 0; lastMetaViewport = nil
        dialogTask?.cancel(); dialogTask = nil
        socket?.cancel(with: .goingAway, reason: nil); socket = nil
        transport?.invalidateAndCancel(); transport = nil
        let old = pending; pending.removeAll(); pendingTargets.removeAll()
        let oldClicks = clickPending; clickPending.removeAll()
        for timer in timeouts.values { timer.cancel() }
        timeouts.removeAll()
        for waiter in old.values { waiter.resume(throwing: CancellationError()) }
        for completion in oldClicks.values { completion(false) }
        pageSession = nil
        connected = false
        changingTab = false; finishing = false
        resetFrames()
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

    private func receiverFailed(_ stamp: UUID) {
        if generation == stamp { failConnection() }
    }

    private func receiveControl(_ envelope: SteelControlEnvelope, stamp: UUID) {
        guard generation == stamp, socket != nil else { return }
        let message = envelope.value
        if let id = message["id"] as? Int, let completion = clickPending.removeValue(forKey: id) {
            pendingTargets.removeValue(forKey:id)
            timeouts.removeValue(forKey:id)?.cancel()
            completion(message["error"] == nil)
            return
        }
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
                if let index = tabs.firstIndex(where: { $0.id == tab.id }) { if tabs[index] != tab { tabs[index] = tab } }
                else { tabs.append(tab) }
                if tab.id == rememberedTarget { rememberedURL = tab.url }
            }
        } else if method == "Target.targetDestroyed", let id = params["targetId"] as? String {
            tabs.removeAll { $0.id == id }
            if rememberedTarget == id { rememberedTarget = nil; rememberedURL = "" }
            if heldTarget == id { clearHeldMouse() }
            if activeTab == id {
                if let old = pageSession {
                    pageSession = nil
                    cancelPending(target:old)
                }
                inputBuffer.removeAll(); dragQueued = false
                resetFrames(); viewport = .zero; connected = false
                if !changingTab && !finishing {
                    if let next = SteelPageSelection.select(tabs) { Task { await self.switchTab(next.id) } }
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
        } else if method == "Page.javascriptDialogOpening", message["sessionId"] as? String == pageSession {
            dialog = (params["message"] as? String ?? "Browser dialog")
        } else if method == "Page.javascriptDialogClosed", message["sessionId"] as? String == pageSession {
            dialog = nil
        }
    }

    private func resetFrames() {
        frameEpoch = UUID()
        frameWorker?.cancel(); frameWorker = nil
        frameSeedTask?.cancel(); frameSeedTask = nil
        geometryRevision &+= 1
        frameBuffer.clear(); lastDecodeStart = nil
        currentFrame = nil
        if image != nil { image = nil }
    }

    private func enqueueFrame(_ packet: SteelFramePacket) {
        frameBuffer.offer(packet)
        guard frameWorker == nil else { return }
        let stamp = generation, epoch = frameEpoch
        frameWorker = Task {
            defer { if frameEpoch == epoch { frameWorker = nil } }
            while !Task.isCancelled, generation == stamp, frameEpoch == epoch, frameBuffer.hasFrame {
                let delay = SteelFramePacing.delay(lastDecodeStart: lastDecodeStart, now: CACurrentMediaTime())
                if delay > 0 {
                    do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    catch { return }
                }
                // Select the NEWEST frame after the throttle, not the one
                // that originally woke the consumer.
                guard generation == stamp, frameEpoch == epoch, !Task.isCancelled,
                      let newest = frameBuffer.take(), let encoded = newest.base64 else { return }
                lastDecodeStart = CACurrentMediaTime()
                guard let decoded = await decoder.decode(encoded) else { continue }
                guard generation == stamp, frameEpoch == epoch, !Task.isCancelled,
                      newest.target == pageSession, !finishing else { return }
                publishFrame(UIImage(cgImage: decoded.pixels), metadata: newest.metaViewport, target: newest.target)
            }
        }
    }

    private func publishFrame(_ frame: UIImage, metadata candidate: CGSize?, target: String) {
        let previous = currentFrame?.size
        let metadataChanged: Bool
        if let candidate, SteelGestureGeometry.sameAspect(candidate, frame.size) {
            metadataChanged = lastMetaViewport.map { abs(candidate.width / $0.width - 1) > 0.03
                || abs(candidate.height / $0.height - 1) > 0.03 } ?? true
            lastMetaViewport = candidate
        } else { metadataChanged = false }
        if metadataChanged || previous.map({ !SteelGestureGeometry.sameAspect($0, frame.size) }) == true {
            geometryRevision &+= 1
        }
        // Invalidate pointer geometry before the native surface gets a frame.
        // No duplicate viewport=zero publication on every incoming video frame.
        if !SteelGestureGeometry.sameAspect(viewport, frame.size) {
            if viewport != .zero { viewport = .zero }
            refreshViewport(session: target)
        } else if metadataChanged, let candidate,
                  (abs(candidate.width / viewport.width - 1) > 0.08
                   || abs(candidate.height / viewport.height - 1) > 0.08) {
            if viewport != .zero { viewport = .zero }
            refreshViewport(session: target)
        }
        currentFrame = frame
        if image == nil || previous != frame.size { image = frame }
        framePublisher.send(frame)
        SteelPerformanceTrace.event("Steel Frame Delivered")
    }

    private func cancelPending(target: String) {
        let ids = pendingTargets.compactMap { $0.value == target ? $0.key : nil }
        for id in ids {
            pendingTargets.removeValue(forKey:id)
            timeouts.removeValue(forKey:id)?.cancel()
            pending.removeValue(forKey:id)?.resume(throwing:CancellationError())
            clickPending.removeValue(forKey:id)?(false)
        }
    }

    private func request(_ method: String, _ params: CodexJSON = [:], session: String? = nil) async throws -> CodexJSON {
        guard let socket else { throw CancellationError() }
        if method.hasPrefix("Input.") || method == "Runtime.evaluate" {
            guard session != nil, session == pageSession else { throw CancellationError() }
        }
        let id = sequence.next(), stamp = generation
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
            var checkedRevision: UInt64?
            defer {
                if viewportRefreshID == refresh {
                    viewportTask = nil
                    // A resize during the HTTP/CDP round trip invalidates
                    // the old metric. Schedule one fresh query, even if the
                    // website is now static and sends no further frames.
                    if generation == stamp, pageSession == target, viewport == .zero,
                       let checkedRevision, checkedRevision != geometryRevision, !Task.isCancelled {
                        refreshViewport(session: target)
                    }
                }
            }
            // Schedule, rather than discard, a throttled refresh if the
            // final repaint arrives just after another resize.
            let delay = max(0, 0.3 - (CACurrentMediaTime() - lastViewportCheck))
            if delay > 0 {
                do { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                catch { return }
            }
            guard generation == stamp, viewportRefreshID == refresh, !Task.isCancelled, pageSession == target else { return }
            lastViewportCheck = CACurrentMediaTime()
            checkedRevision = geometryRevision
            guard let metrics = try? await request("Page.getLayoutMetrics", session: target),
                  generation == stamp, viewportRefreshID == refresh, !Task.isCancelled, pageSession == target,
                  checkedRevision == geometryRevision, let size = Self.cssViewport(metrics), let frame = currentFrame?.size,
                  SteelGestureGeometry.sameAspect(size, frame) else { return }
            if viewport != size { viewport = size }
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
        pageSession = nil; resetFrames(); viewport = .zero
        if activate {
            _ = try await request("Target.activateTarget", ["targetId":id])
            try checkAttachment()
        }
        let response = try await request("Target.attachToTarget", ["targetId":id, "flatten":true])
        try checkAttachment()
        guard let target = response["sessionId"] as? String else { throw GatewayError("Browser page unavailable") }
        pageSession = target; activeTab = id; rememberedTarget = id
        rememberedURL = tabs.first(where: { $0.id == id })?.url ?? ""
        _ = try await request("Page.enable", session: target)
        try checkAttachment()
        // Attaching is observation only. Resizing an existing browser can
        // trigger responsive reloads or discard in-progress website state.
        // New sessions already request portrait bounds from Steel.
        let metrics = try await request("Page.getLayoutMetrics", session: target)
        try checkAttachment()
        if let size = Self.cssViewport(metrics) { viewport = size }
        if mouseHeld && heldTarget == id {
            guard await releaseHeldMouse(page:target) else { throw GatewayError("Browser button release not confirmed") }
            try checkAttachment()
        }
        _ = try await request("Page.startScreencast", ["format":"jpeg", "quality":68, "maxWidth":1080, "maxHeight":1600, "everyNthFrame":1], session: target)
        try checkAttachment()
        // A static document may produce no further screencast repaint. Seed
        // the first image from the page viewport if the stream has not yet
        // provided one (never substitute the browser's full desktop image).
        if currentFrame == nil {
            // Let the normal stream provide its first frame before spending
            // another round trip on a screenshot.
            try await Task.sleep(nanoseconds: 180_000_000)
            try checkAttachment()
        }
        if currentFrame == nil {
            let epoch = frameEpoch
            frameSeedTask = Task {
                defer { if frameEpoch == epoch { frameSeedTask = nil } }
                guard let result = try? await request("Page.captureScreenshot",
                          ["format":"jpeg","quality":68,"fromSurface":true,"captureBeyondViewport":false], session:target),
                      generation == stamp, frameEpoch == epoch, pageSession == target, !Task.isCancelled,
                      currentFrame == nil, let encoded = result["data"] as? String,
                      let screenshot = await decoder.decode(encoded),
                      generation == stamp, frameEpoch == epoch, pageSession == target, !Task.isCancelled,
                      currentFrame == nil else { return }
                publishFrame(UIImage(cgImage: screenshot.pixels), metadata: nil, target: target)
            }
            // Don't tie first-frame readiness to the potentially slow
            // screenshot response. A normal screencast frame wins immediately.
            for _ in 0..<60 {
                if currentFrame != nil { break }
                try await Task.sleep(nanoseconds: 100_000_000)
                try checkAttachment()
            }
            guard currentFrame != nil else { throw GatewayError("Browser frame unavailable") }
        }
        try checkAttachment()
        if let frame = currentFrame?.size, !SteelGestureGeometry.sameAspect(viewport, frame) {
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

    /// Press/release form one ordered write pair instead of two RTTs. Each
    /// CDP reply is still individually correlated, and unknown/failed release
    /// leaves the held pointer available for the normal recovery release.
    private func clickPair(_ point: CGPoint, button: String, page: String) async throws {
        guard pageSession == page, SteelGestureGeometry.validPoint(point, viewport: viewport),
              let activeTab, let socket else { throw GatewayError("Browser viewport unavailable") }
        if mouseHeld, !(await releaseHeldMouse(page: page)) { throw GatewayError("Browser button release not confirmed") }
        let stamp = generation
        guard pageSession == page, self.socket === socket else { throw CancellationError() }
        let down: CodexJSON = ["type": "mousePressed", "x": Double(point.x), "y": Double(point.y),
                               "button": button, "buttons": button == "right" ? 2 : 1, "clickCount": 1]
        let up: CodexJSON = ["type": "mouseReleased", "x": Double(point.x), "y": Double(point.y),
                             "button": button, "buttons": 0, "clickCount": 1]
        let result = try await orderedInputPair("Input.dispatchMouseEvent", down, up, page: page) {
            // Mark a possibly held pointer only after wire construction.
            lastMouse = point; mouseHeld = true; heldButton = button; heldTarget = activeTab
        }
        guard generation == stamp, pageSession == page else { throw CancellationError() }
        // Even a missing press acknowledgment doesn't strand the pointer
        // when Chromium explicitly confirms its release.
        if result.1 { clearHeldMouse() }
        guard result.0 && result.1 else { throw GatewayError("Browser click not confirmed") }
    }

    /// Both mouse and keyboard down/up are two ordered writes, not two RTTs.
    /// In particular Enter/Backspace no longer build a two-RTT input queue.
    private func orderedInputPair(_ method: String, _ down: CodexJSON, _ up: CodexJSON,
                                  page: String, prepare: () -> Void = {}) async throws -> (Bool, Bool) {
        guard pageSession == page, let socket else { throw CancellationError() }
        let stamp = generation
        let downID = sequence.next(), upID = sequence.next()
        func wire(_ id: Int, _ arguments: CodexJSON) throws -> URLSessionWebSocketTask.Message {
            let value: CodexJSON = ["id": id, "method": method, "params": arguments, "sessionId": page]
            return .string(String(decoding: try JSONSerialization.data(withJSONObject: value), as: UTF8.self))
        }
        let downWire = try wire(downID, down), upWire = try wire(upID, up)
        prepare()
        let result: (Bool, Bool) = await withCheckedContinuation { continuation in
            var replies: [Int: Bool] = [:]
            func finish(_ id: Int, _ success: Bool) {
                guard replies[id] == nil else { return }
                replies[id] = success
                if let pressed = replies[downID], let released = replies[upID] {
                    continuation.resume(returning: (pressed, released))
                }
            }
            for id in [downID, upID] {
                clickPending[id] = { finish(id, $0) }
                pendingTargets[id] = page
                timeouts[id] = Task {
                    do { try await Task.sleep(nanoseconds: 8_000_000_000) } catch { return }
                    if generation == stamp { completeClick(id, success: false) }
                }
            }
            Task {
                do {
                    guard generation == stamp, pageSession == page else { throw CancellationError() }
                    try await SteelOrderedInput.writePair(downWire, upWire) { message in
                        guard generation == stamp, pageSession == page,
                              clickPending[upID] != nil else { throw CancellationError() }
                        try await socket.send(message)
                    }
                    if method == "Input.dispatchMouseEvent" { SteelPerformanceTrace.event("Steel Click Pair Written") }
                } catch {
                    if generation == stamp {
                        completeClick(downID, success: false)
                        completeClick(upID, success: false)
                    }
                }
            }
        }
        guard generation == stamp, pageSession == page else { throw CancellationError() }
        if method == "Input.dispatchMouseEvent" {
            if result.0 && result.1 { SteelPerformanceTrace.event("Steel Click Acknowledged") }
            else { SteelPerformanceTrace.event("Steel Click Failed") }
        }
        return result
    }

    private func completeClick(_ id: Int, success: Bool) {
        pendingTargets.removeValue(forKey: id)
        timeouts.removeValue(forKey: id)?.cancel()
        clickPending.removeValue(forKey: id)?(success)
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
        _ = try await request("Input.dispatchMouseEvent", ["type":"mousePressed","x":Double(point.x),"y":Double(point.y),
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
        _ = try await request("Input.dispatchMouseEvent", ["type":"mouseReleased","x":Double(release.x),"y":Double(release.y),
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
            _ = try await request("Input.dispatchMouseEvent", ["type":"mouseMoved","x":Double(point.x),"y":Double(point.y),
                "button":"left","buttons":1,"clickCount":1], session:page)
        case .dragEnd(let point):
            try await mouseUp(point, page:page)
        case .wheel(let point, let delta):
            guard SteelGestureGeometry.validPoint(point, viewport:viewport),
                  delta.x.isFinite, delta.y.isFinite else { return }
            if mouseHeld, !(await releaseHeldMouse(page:page)) { throw GatewayError("Browser button release not confirmed") }
            // CDP supports a single bounded two-axis delta. Sending three
            // sequential wheel requests added as many unnecessary RTTs.
            let dx = max(-4500,min(4500,delta.x)), dy = max(-4500,min(4500,delta.y))
            if abs(dx) + abs(dy) > 0.01 {
                _ = try await request("Input.dispatchMouseEvent", ["type":"mouseWheel","x":Double(point.x),"y":Double(point.y),
                    "deltaX":Double(dx),"deltaY":Double(dy)], session:page)
            }
        }
    }

    func click(_ point: CGPoint, right: Bool = false) {
        guard SteelGestureGeometry.validPoint(point, viewport:viewport) else { return }
        let accepted = enqueue(.action { page in
            SteelPerformanceTrace.event("Steel Click Dequeued")
            try await self.clickPair(point, button: right ? "right" : "left", page: page)
        })
        if accepted { SteelPerformanceTrace.event("Steel Click Queued") }
        else { SteelPerformanceTrace.event("Steel Click Rejected") }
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
            let result = try await self.orderedInputPair("Input.dispatchKeyEvent", down,
                ["type":"keyUp","key":key,"code":key,"windowsVirtualKeyCode":code], page: page)
            guard result.0 && result.1 else { throw GatewayError("Browser key not confirmed") }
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
    let visibleFrameSource: SteelVisibleFrameSource
    @MainActor final class Coordinator {
        private weak var browser: SteelManualBrowser?
        private var frames: AnyCancellable?
        private var geometry: AnyCancellable?
        func attach(_ browser: SteelManualBrowser, to view: SteelTouchSurface) {
            guard self.browser !== browser || frames == nil else { return }
            self.browser = browser
            frames?.cancel(); geometry?.cancel()
            // framePublisher is sent by the main-actor browser. Avoid a
            // SwiftUI body update per frame; deliver to UIImageView directly.
            frames = browser.framePublisher.sink { [weak view, weak browser] frame in
                guard let view, let browser else { return }
                // Direct frames and pointer coordinates must be from the
                // same viewport even before SwiftUI reconciles its body.
                view.viewport = browser.viewport
                view.updateImage(frame)
            }
            geometry = browser.$viewport.sink { [weak view] size in view?.viewport = size }
        }
        func cancel() {
            frames?.cancel(); frames = nil
            geometry?.cancel(); geometry = nil
            browser = nil
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> SteelTouchSurface {
        let view = SteelTouchSurface()
        visibleFrameSource.surface = view
        context.coordinator.attach(browser, to: view)
        view.updateImage(browser.currentFrame ?? image)
        return view
    }
    func updateUIView(_ view: SteelTouchSurface, context: Context) {
        visibleFrameSource.surface = view
        context.coordinator.attach(browser, to: view)
        view.viewport = viewport
        view.onClick = { browser.click($0, right: $1) }
        view.onWheel = { browser.wheel(at: $0, dx: $1, dy: $2) }
        view.onDrag = { browser.drag($0, phase: $1) }
        view.updateImage(browser.currentFrame ?? image)
    }
    static func dismantleUIView(_ uiView: SteelTouchSurface, coordinator: Coordinator) {
        coordinator.cancel(); uiView.cancelInput()
    }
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
        backgroundColor = .clear; clipsToBounds = true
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

    /// Draw only the pixels currently visible in the manual viewport, including
    /// the current pinch/scroll crop. The frame and gesture geometry stay intact.
    func snapshotVisiblePage() -> UIImage? {
        guard window != nil, let image = pixels.image else { return nil }
        layoutIfNeeded()
        let visible = pixels.frame.intersection(bounds)
        guard !visible.isNull, !visible.isEmpty, visible.width.isFinite, visible.height.isFinite else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(1, min(3, contentScaleFactor))
        return UIGraphicsImageRenderer(size: visible.size, format: format).image { _ in
            image.draw(in: pixels.frame.offsetBy(dx: -visible.minX, dy: -visible.minY))
        }
    }

    func updateImage(_ image: UIImage) {
        guard pixels.image !== image else { return }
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
        view.onText = visible ? { browser.text($0) } : nil
        view.onKey = visible ? { browser.key($0) } : nil
        view.setKeyboardVisible(visible)
    }
    static func dismantleUIView(_ view: SteelKeyInput, coordinator: ()) { view.resetKeyboard() }
}
final class SteelKeyInput: UIView, UIKeyInput {
    private var requestedVisibility: Bool?
    var onText: ((String) -> Void)?
    var onKey: ((String) -> Void)?
    override var canBecomeFirstResponder: Bool { true }
    func setKeyboardVisible(_ visible: Bool) {
        guard requestedVisibility != visible else { return }
        requestedVisibility = visible
        DispatchQueue.main.async { [weak self] in
            guard let self, self.requestedVisibility == visible else { return }
            if visible && !self.isFirstResponder { self.becomeFirstResponder() }
            if !visible && self.isFirstResponder { self.resignFirstResponder() }
        }
    }
    func resetKeyboard() {
        requestedVisibility = false
        onText = nil; onKey = nil
        resignFirstResponder()
    }
    var hasText: Bool { true }
    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    func insertText(_ text: String) { if text == "\n" || text == "\r" { onKey?("Enter") } else { onText?(text) } }
    func deleteBackward() { onKey?("Backspace") }
}
