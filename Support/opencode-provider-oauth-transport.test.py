"""Exercise the actual Swift client OAuth route/payload implementation with
an in-memory fake transport. No live provider calls, credentials, or login."""
import pathlib, tempfile, subprocess, os
root = pathlib.Path(__file__).resolve().parents[1]
src = (root / "Sources/Network/OpenCodeClient.swift").read_text()
start = src.index("    private func oauthPath(")
end = src.index("    func fetchSessions(project:", start)
methods = src[start:end]
fixture = """
import Foundation
enum OpenCodeError: Error { case decoding, server(String) }
final class MockTransport {
    var calls: [(String, String, [String: Any]?)] = []
    var reply = Data()
    var failure = false
}
struct OpenCodeClient {
    let mock: MockTransport
    func perform(path: String, method: String, query: [URLQueryItem], body: [String: Any]?, timeout: TimeInterval = 30) async throws -> Data {
        mock.calls.append((path, method, body))
        if mock.failure { throw OpenCodeError.server("PRIVATE_UPSTREAM_PAYLOAD") }
        return mock.reply
    }
""" + methods + """
}
@main struct Test {
    static func main() async throws {
        let mock = MockTransport(), client = OpenCodeClient(mock: mock)
        mock.reply = Data(#"{"data":[{"id":"openai","name":"OpenAI","methods":[{"type":"oauth","id":"device","label":"ChatGPT device"}],"connections":[]}]}"#.utf8)
        let catalog = try await client.nativeOAuthIntegrations()
        precondition(catalog[0].oauthMethods[0].providerID == "openai")
        mock.reply = Data(#"{"data":{"attemptID":"attempt123","url":"https://github.com/login/device","instructions":"Enter ABCD-EFGH","mode":"auto"}}"#.utf8)
        let attempt = try await client.startNativeOAuth(provider:"openai",method:"device",answer:["region":"eu"])
        precondition(attempt.attemptID == "attempt123")
        mock.reply = Data(#"{"data":{"status":"pending"}}"#.utf8)
        let pending = try await client.readNativeOAuth(provider:"openai",attempt:attempt.attemptID)
        precondition(pending.status == "pending")
        mock.reply = Data()
        try await client.completeNativeOAuth(provider:"openai",attempt:attempt.attemptID,code:"fake-code")
        try await client.cancelNativeOAuth(provider:"openai",attempt:attempt.attemptID)
        precondition(mock.calls.count == 5)
        precondition(mock.calls.map{$0.0} == [
            "/api/integration",
            "/api/integration/openai/connect/oauth",
            "/api/integration/openai/connect/oauth/attempt123",
            "/api/integration/openai/connect/oauth/attempt123/complete",
            "/api/integration/openai/connect/oauth/attempt123"])
        precondition(mock.calls.map{$0.1} == ["GET","POST","GET","POST","DELETE"])
        precondition(mock.calls[1].2?["methodID"] as? String == "device")
        precondition(mock.calls[1].2?["answer"] as? [String:String] == ["region":"eu"])
        precondition(mock.calls[3].2?["code"] as? String == "fake-code")
        for invalid in ["../other","a/b","a%2fb",".."] {
            do {
                _ = try await client.startNativeOAuth(provider:invalid,method:"device",answer:[:])
                preconditionFailure("path traversal accepted")
            } catch {}
        }
        precondition(mock.calls.count == 5)
        mock.failure = true
        do {
            _ = try await client.nativeOAuthIntegrations()
            preconditionFailure("raw failure accepted")
        } catch OpenCodeError.server(let message) {
            precondition(!message.contains("PRIVATE_UPSTREAM_PAYLOAD"))
        }
        print("OpenCode OAuth real client methods: exact routes, payloads, cancellation, error redaction passed")
    }
}
"""
with tempfile.TemporaryDirectory(prefix="oc-oauth-test-") as directory:
    folder = pathlib.Path(directory)
    harness = folder / "Harness.swift"
    harness.write_text(fixture)
    binary = folder / "test"
    subprocess.run([os.environ.get("SWIFTC", "swiftc"), "-module-cache-path", str(folder/"cache"),
                    str(root/"Sources/Models/ProviderOAuthCatalog.swift"), str(root/"Sources/Models/OpenCodeProviderOAuth.swift"),
                    str(harness), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
