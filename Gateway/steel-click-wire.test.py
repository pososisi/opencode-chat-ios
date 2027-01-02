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
fixture='''import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
typealias CodexJSON = [String:Any]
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

@MainActor final class Browser {
    var pageSession: String? = "flat-target"
    var activeTab: String? = "page-id"
    var socket: MockSocket? = MockSocket()
    var viewport=CGSize(width:900,height:1600)
    var generation=UUID()
    var sequence=0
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
