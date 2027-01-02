"""Compile the actual OpenCode prompt function against a captured HTTP fixture.

No network, provider call, account, synthetic audio sent or app framework.
The source function is not reimplemented. The fixture injects only the transport.
Usage: SWIFTC=/path/to/swiftc python Gateway/voice-note-wire.test.py
"""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
r=Path(__file__).resolve().parents[1]
swift=(r/"Sources/Network/OpenCodeClient.swift").read_text()
models=(r/"Sources/Models/Models.swift").read_text()
method=swift[swift.index("    func sendPrompt("):swift.index("    func fetchCommands(",swift.index("    func sendPrompt("))]
receipt=models[models.index("struct PromptReceipt {"):models.index("struct Project:",models.index("struct PromptReceipt {"))]
fixture='''import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
struct PromptAttachment { var name: String; var mimeType: String; var data: Data }
struct PromptFileReference { var uri: String; var name: String }
enum OpenCodeError: Error { case server(String) }
final class Client {
    var captured: [String:Any] = [:]
    var response = Data()
    func perform(path: String, method: String, query: [URLQueryItem], body: [String:Any], timeout: Int) async throws -> Data {
        precondition(path == "/api/session/chat/prompt" && method == "POST")
        captured=body
        return response
    }
'''+method+''' }
'''+receipt+'''
@main struct Test {
    static func main() async throws {
        let client = Client()
        let id = "msg_001122334455abcdefABCDEF12"
        let text = "Шо ты? /command"
        client.response=Data(("{" + "\\\"data\\\":{\\\"id\\\":\\\"" + id + "\\\",\\\"sessionID\\\":\\\"chat\\\",\\\"type\\\":\\\"user\\\"}}").utf8)
        let sent=try await client.sendPrompt(sessionID:"chat",text:text,clientMessageID:id)
        precondition(sent.authoritative && sent.id == id)
        precondition(client.captured.count==2 && client.captured["id"] as? String == id &&
                     client.captured["text"] as? String == text && client.captured["files"] == nil)
        // The exact same recording retries using the same caller ID.
        _=try await client.sendPrompt(sessionID:"chat",text:text,clientMessageID:id)
        precondition(client.captured["id"] as? String == id)
        client.response=Data("{}".utf8)
        let unknown=try await client.sendPrompt(sessionID:"chat",text:text,clientMessageID:id)
        precondition(!unknown.authoritative && unknown.id == id)
        client.response=Data(#"{"data":{"id":"msg_wrong","sessionID":"another-chat","type":"user"}}"#.utf8)
        let foreign=try await client.sendPrompt(sessionID:"chat",text:text,clientMessageID:id)
        precondition(!foreign.authoritative && foreign.id == id)
        client.response=Data(#"{"data":{"id":"msg_legacy","sessionID":"chat","type":"user"}}"#.utf8)
        let legacy=try await client.sendPrompt(sessionID:"chat",text:text,clientMessageID:id)
        precondition(legacy.authoritative && legacy.id == "msg_legacy")
        let attachment = PromptAttachment(name:"ordinary.txt",mimeType:"text/plain",data:Data("file".utf8))
        do {
            _=try await client.sendPrompt(sessionID:"chat",text:text,attachments:[attachment],clientMessageID:id)
            fatalError("Voice ID accepted an attachment")
        } catch OpenCodeError.server {}
        _=try await client.sendPrompt(sessionID:"chat",text:"ordinary",attachments:[attachment])
        precondition(client.captured["id"] == nil && client.captured["files"] != nil && client.captured["text"] as? String == "ordinary")
        print("OpenCode real wire function: exact ID, text-only voice, idempotent retry shape, foreign receipt refusal, ordinary attachment unchanged")
    }
}
'''
compiler=os.environ.get("SWIFTC") or shutil.which("swiftc")
if not compiler:
    print("SKIP real Swift wire fixture: swiftc unavailable")
    raise SystemExit(0)
with tempfile.TemporaryDirectory() as tmp:
    tmp=Path(tmp)
    source=tmp/"main.swift"; source.write_text(fixture)
    binary=tmp/"test"
    subprocess.run([compiler,"-parse-as-library","-module-cache-path",str(tmp/"modules"),str(source),"-o",str(binary)],check=True)
    subprocess.run([str(binary)],check=True)
