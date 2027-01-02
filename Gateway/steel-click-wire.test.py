"""Compile the actual Steel click-pair implementation with a mock socket.

No Steel provider/network, UIKit, account or browser access. The real function
must write down/up before receiving a response, then independently correlate
both acknowledgments, preserve uncertain releases, and never write to a new
target after cancellation.
"""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
r=Path(__file__).resolve().parents[1]
source=(r/"Sources/Views/SteelManualBrowser.swift").read_text()
click=source[source.index("    private func clickPair("):source.index("    private func clearHeldMouse()",source.index("    private func clickPair("))]
cancel=source[source.index("    private func cancelPending(target:"):source.index("    private func request(",source.index("    private func cancelPending(target:"))]
parse=source[source.index("private struct SteelControlEnvelope:"):source.index("/// CoreGraphics images are immutable.")]
receiver=source[source.index("        receiver = Task.detached"):source.index("        do {\n            _ = try? await request(\"Target.setDiscoverTargets\"",source.index("        receiver = Task.detached"))]
fixture='''import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
typealias CodexJSON = [String:Any]
enum SteelPerformanceTrace { static func event(_ name: StaticString) {} }
struct GatewayError: Error { let message: String; init(_ message:String) { self.message = message } }
'''+parse+'''
@MainActor final class MockSocket {
    var sent: [CodexJSON]=[]
    var onSend: ((CodexJSON) -> Void)?
    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        guard case .string(let string)=message,
              let decoded=try JSONSerialization.jsonObject(with:Data(string.utf8)) as? CodexJSON else { fatalError() }
        sent.append(decoded)
        onSend?(decoded)
    }
}

// Exercise the actual detached receive loop and ACK writes while the main
// actor is intentionally stalled. No Apple UI, provider, credential or network.
private actor MockIncomingSocket {
    let messages: [URLSessionWebSocketTask.Message]
    let fullyAcknowledged: DispatchSemaphore
    let expectedAcks: Int
    private var index = 0
    private(set) var sent: [Int] = []
    private let holdLastWrite: Bool
    private var pendingWrite: CheckedContinuation<Void,Never>?
    init(messages: [URLSessionWebSocketTask.Message], expectedAcks: Int, fullyAcknowledged: DispatchSemaphore, holdLastWrite: Bool = false) {
        self.messages = messages; self.expectedAcks = expectedAcks; self.fullyAcknowledged = fullyAcknowledged
        self.holdLastWrite = holdLastWrite
    }
    func receive() async throws -> URLSessionWebSocketTask.Message {
        guard index < messages.count else { throw CancellationError() }
        defer { index += 1 }
        return messages[index]
    }
    func send(_ message: URLSessionWebSocketTask.Message) async throws {
        guard case .string(let text) = message,
              let wire = try JSONSerialization.jsonObject(with:Data(text.utf8)) as? CodexJSON,
              wire["method"] as? String == "Page.screencastFrameAck",
              let params=wire["params"] as? CodexJSON, params["sessionId"] is Int,
              wire["sessionId"] is String, let id=wire["id"] as? Int else { fatalError("Invalid frame ACK") }
        sent.append(id)
        if sent.count == expectedAcks {
            if holdLastWrite {
                // Model a socket write that completes despite cancellation.
                await withCheckedContinuation { continuation in
                    pendingWrite = continuation
                    fullyAcknowledged.signal()
                }
            } else { fullyAcknowledged.signal() }
        }
    }
    func releaseWrite() { pendingWrite?.resume(); pendingWrite = nil }
}
@MainActor private final class ReceiveBrowser {
    var receiver: Task<Void,Never>?
    let generation = UUID()
    let pageSession: String? = "active"
    var finishing = false
    var frames: [Int] = []
    var controls: [Int] = []
    func start(_ ws: MockIncomingSocket) {
        let stamp = generation
        let ingress = SteelFrameIngress<SteelFramePacket>()
        ingress.setScope(pageSession)
'''+receiver+'''
    }
    func enqueueFrame(_ packet: SteelFramePacket) { frames.append(packet.cast) }
    func receiveControl(_ envelope: SteelControlEnvelope, stamp: UUID) {
        guard stamp == generation, let id = envelope.value["id"] as? Int else { return }
        controls.append(id)
    }
    func receiverFailed(_ stamp: UUID) {}
}

@MainActor final class Browser {
    var pageSession: String? = "flat-target"
    var activeTab: String? = "page-id"
    var socket: MockSocket? = MockSocket()
    var viewport=CGSize(width:900,height:1600)
    var generation=UUID()
    var sequence=SteelCommandSequence()
    var mouseHeld=false
    var lastMouse:CGPoint?
    var heldButton="left"
    var heldTarget:String?
    var pending: [Int: CheckedContinuation<CodexJSON,Error>] = [:]
    var pendingTargets: [Int:String]=[:]
    var timeouts: [Int:Task<Void,Never>]=[:]
    var clickPending: [Int:(Bool)->Void]=[:]
    func releaseHeldMouse(page:String) async -> Bool { clearHeldMouse();return true }
    func clearHeldMouse(){mouseHeld=false;lastMouse=nil;heldTarget=nil;heldButton="left"}
'''+click+cancel+'''
    func key() async throws -> (Bool,Bool) {
        try await orderedInputPair("Input.dispatchKeyEvent", ["type":"rawKeyDown","key":"Backspace"],
            ["type":"keyUp","key":"Backspace"], page:"flat-target")
    }
    func tap() async throws {try await clickPair(CGPoint(x:400,y:800),button:"left",page:"flat-target")}
    func ack(_ id:Int,success:Bool){completeClick(id,success:success)}
    func switchTarget(){pageSession="different-target";cancelPending(target:"flat-target")}
}
@main struct Tests {
    @MainActor static func main() async throws {
        // The actual detached decoder's JSON envelope keeps the CDP target
        // and integer cast separate, and malformed image data remains ACKable.
        let event = #"{"method":"Page.screencastFrame","sessionId":"flattened-page","params":{"sessionId":17,"metadata":{"deviceWidth":900,"deviceHeight":1600,"pageScaleFactor":1}}}"#
        let parsed=await Task.detached { SteelIncoming.parse(.string(event)) }.value
        guard case .frame(let packet)?=parsed else { fatalError("Not a frame") }
        precondition(packet.target=="flattened-page" && packet.cast==17 && packet.base64==nil)
        precondition(packet.metaViewport == CGSize(width:900,height:1600))
        let oversized=String(repeating:"x",count:8*1024*1024+1)
        precondition(SteelIncoming.parse(.string(oversized)) == nil)
        let ackGate = DispatchSemaphore(value: 0)
        let frameCount = 800
        func frame(_ target:String, _ cast:Int) throws -> URLSessionWebSocketTask.Message {
            let data = try JSONSerialization.data(withJSONObject:["method":"Page.screencastFrame", "sessionId":target,
                "params":["sessionId":cast,"data":"AA=="]] as CodexJSON)
            return .data(data)
        }
        var messages: [URLSessionWebSocketTask.Message] = []
        for number in 0..<frameCount {
            // Alternate obsolete and active CDP targets; malformed/obsolete
            // frames still require ACK, but must not reach the decode queue.
            messages.append(try frame(number.isMultiple(of:2) ? "active" : "obsolete", number))
        }
        messages.append(.string(#"{"id":1,"result":{}}"#))  // frame ACK reply: no UI hop
        messages.append(.string(#"{"id":2,"result":{}}"#))  // actual control reply
        let network = MockIncomingSocket(messages:messages, expectedAcks:frameCount, fullyAcknowledged:ackGate)
        let receiveBrowser=ReceiveBrowser()
        receiveBrowser.start(network)
        // This deliberately blocks the main actor while Chrome needs ACKs.
        // The legacy receive loop (await MainActor for every frame ACK) cannot pass.
        func waitWhileMainActorStalls() -> DispatchTimeoutResult { ackGate.wait(timeout: .now()+5) }
        precondition(waitWhileMainActorStalls() == .success)
        await receiveBrowser.receiver?.value
        // Drain task can finish before/after control response; give it one turn.
        for _ in 0..<10 where receiveBrowser.frames.isEmpty { await Task.yield() }
        let sentAcks=await network.sent
        precondition(sentAcks==Array(0..<frameCount).map{2*$0+1})
        precondition(receiveBrowser.frames==[frameCount-2])
        precondition(receiveBrowser.controls==[2])
        let cancellationGate=DispatchSemaphore(value:0)
        let lateSocket=MockIncomingSocket(messages:[try frame("active",1),try frame("active",2)], expectedAcks:1,
            fullyAcknowledged:cancellationGate, holdLastWrite:true)
        let canceledBrowser=ReceiveBrowser()
        canceledBrowser.start(lateSocket)
        func waitForInFlightAck() -> DispatchTimeoutResult { cancellationGate.wait(timeout:.now()+5) }
        precondition(waitForInFlightAck() == .success)
        canceledBrowser.receiver?.cancel()
        await lateSocket.releaseWrite()
        await canceledBrowser.receiver?.value
        let lateAcks=await lateSocket.sent
        precondition(lateAcks==[1] && canceledBrowser.frames.isEmpty && canceledBrowser.controls.isEmpty)
        print("Actual Steel receive loop: all 800 ordered ACKs while main actor stalled; one latest active frame, obsolete frames and ACK replies do not reach UI; late canceled write cannot deliver or read another frame")
        for result in [(true,true),(false,true),(true,false)] {
            let browser=Browser(), socket=browser.socket!
            socket.onSend={message in
                if socket.sent.count==1 {
                    // The first response intentionally waits for the second
                    // write. A sequential down-await-ack-up implementation
                    // cannot pass this fixture.
                    precondition(browser.mouseHeld)
                } else if socket.sent.count==2 {
                    browser.ack(socket.sent[1]["id"] as! Int,success:result.1)
                    browser.ack(socket.sent[0]["id"] as! Int,success:result.0)
                }
            }
            do {
                try await browser.tap()
                precondition(result.0 && result.1)
            } catch {
                if result.0 && result.1 { print("Unexpected error:", error, "sent", socket.sent.count) }
                precondition(!result.0 || !result.1)
            }
            precondition(socket.sent.count==2)
            let args=socket.sent.compactMap{$0["params"] as? CodexJSON}
            precondition(args.map{$0["type"] as! String}==["mousePressed","mouseReleased"])
            precondition(args.map{$0["buttons"] as! Int}==[1,0])
            precondition(browser.mouseHeld == !result.1)
            precondition(browser.pendingTargets.isEmpty && browser.clickPending.isEmpty && browser.timeouts.isEmpty)
        }
        let keyboard=Browser(), keyboardSocket=keyboard.socket!
        keyboardSocket.onSend={_ in
            if keyboardSocket.sent.count==2 {
                keyboard.ack(keyboardSocket.sent[1]["id"] as! Int,success:true)
                keyboard.ack(keyboardSocket.sent[0]["id"] as! Int,success:true)
            }
        }
        let keyed=try await keyboard.key()
        precondition(keyed.0 && keyed.1 && !keyboard.mouseHeld)
        precondition(keyboardSocket.sent.map{$0["method"] as! String} == ["Input.dispatchKeyEvent","Input.dispatchKeyEvent"])
        let keyArgs=keyboardSocket.sent.compactMap{$0["params"] as? CodexJSON}
        precondition(keyArgs.map{$0["type"] as! String} == ["rawKeyDown","keyUp"])
        precondition(keyboard.clickPending.isEmpty && keyboard.pendingTargets.isEmpty && keyboard.timeouts.isEmpty)
        let switched=Browser(), socket=switched.socket!
        socket.onSend={_ in if socket.sent.count==1 { switched.switchTarget() }}
        do {try await switched.tap();fatalError("Expected target cancellation")} catch {}
        precondition(socket.sent.count==1 && switched.mouseHeld)
        precondition(switched.clickPending.isEmpty && switched.timeouts.isEmpty)
        print("Actual Steel click pair: down/up before ACK, out-of-order ACK correlation, release uncertainty, target cancellation cleanly preserved")
    }
}
'''
compiler=os.environ.get("SWIFTC") or shutil.which("swiftc")
if not compiler:
    print("SKIP Steel click wire fixture: swiftc unavailable")
    raise SystemExit(0)
with tempfile.TemporaryDirectory() as tmp:
    tmp=Path(tmp)
    generated=tmp/"wire.swift";generated.write_text(fixture)
    binary=tmp/"wire"
    subprocess.run([compiler,"-parse-as-library","-module-cache-path",str(tmp/"modules"),
        str(r/"Sources/Models/SteelFrameBackpressure.swift"),str(r/"Sources/Models/SteelGestureGeometry.swift"),
        str(generated),"-o",str(binary)],check=True)
    subprocess.run([str(binary)],check=True,timeout=20)
