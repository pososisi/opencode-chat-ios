"""Wire-level fixture of the actual Swift client CLI credential operations.

No live hosts/keys: the private transport records only fixture data. Tests
scope expiry, exact staging path, strict receipts and no shell secret.
"""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
r=Path(__file__).resolve().parents[1]
src=(r/'Sources/Network/OpenCodeClient.swift').read_text()
method=src[src.index('    @MainActor\n    func cliCredential('):src.index('    func requireIntegrationManager(engine:')]
fixture=r'''
import Foundation
struct CLIHubTool { let id: String; let canInstall: Bool }
enum OpenCodeError: Error { case insecureConnection, decoding }
@MainActor final class Client {
    let baseURL = URL(string:"https://example.invalid")!
    var shellCalls = [String]()
    var writes = [(String, String)]()
    var active = true
    var expireAfterWrite = false
    var foreignStage = false
    var wrongVariable = false
    var failWrite = false
    let key = "fixture-only-123"
    let stage = "/home/agent/.opened-chat/cli-credentials/opencode/exa/pending-0123456789abcdef0123456789abcdef"
    var configured = false
    func workspaceQuote(_ path: String) -> String { "'" + path + "'" }
    func workspaceShell(directory: String, command: String) async throws -> String {
        precondition(directory == "/")
        precondition(!command.contains(key))
        shellCalls.append(command)
        if command.contains("credential-prepare") {
            return "OPENED_CLI_CREDENTIAL_STAGING=" + (foreignStage ? stage.replacingOccurrences(of:"opencode",with:"codex") : stage)
        }
        if command.contains("credential-commit") {
            precondition(writes.last?.0 == stage && writes.last?.1 == key)
            configured = true
        }
        if command.contains("credential-delete") { configured = false }
        return "OPENED_CLI_CREDENTIAL_VARIABLE=" + (wrongVariable ? "WRONG_API_KEY" : "EXA_API_KEY") + "\nOPENED_CLI_CREDENTIAL_CONFIGURED=" + (configured ? "1" : "0")
    }
    func writeTextFile(path: String, text: String) async throws {
        precondition(path == stage)
        writes.append((path,text))
        if failWrite { throw OpenCodeError.decoding }
        if expireAfterWrite { active = false }
    }
    func verify() throws { if !active { throw CancellationError() } }
''' + method + r'''
}
@main struct Test {
    @MainActor static func main() async throws {
        let c = Client()
        let status = try await c.cliCredential(engine:"opencode",tool:"exa",operation:.status,verify:c.verify)
        precondition(!status && c.writes.isEmpty)
        let saved = try await c.cliCredential(engine:"opencode",tool:"exa",operation:.save(c.key),verify:c.verify)
        precondition(saved && c.writes.count == 1 && c.shellCalls.count == 3)
        let deleted = try await c.cliCredential(engine:"opencode",tool:"exa",operation:.delete,verify:c.verify)
        precondition(!deleted)
        c.foreignStage = true
        do {
            _ = try await c.cliCredential(engine:"opencode",tool:"exa",operation:.save(c.key),verify:c.verify)
            fatalError("Accepted foreign stage")
        } catch OpenCodeError.decoding {}
        precondition(c.writes.count == 1)
        c.foreignStage = false
        c.expireAfterWrite = true
        do {
            _ = try await c.cliCredential(engine:"opencode",tool:"exa",operation:.save(c.key),verify:c.verify)
            fatalError("Accepted stale route")
        } catch is CancellationError {}
        precondition(c.shellCalls.last?.contains("credential-prepare") == true)
        c.expireAfterWrite = false; c.active = true; c.failWrite = true
        do {
            _ = try await c.cliCredential(engine:"opencode",tool:"exa",operation:.save(c.key),verify:c.verify)
            fatalError("Accepted failed upload")
        } catch OpenCodeError.decoding {}
        precondition(c.shellCalls.last?.contains("credential-cancel") == true)
        c.wrongVariable = true
        do {
            _ = try await c.cliCredential(engine:"opencode",tool:"exa",operation:.status,verify:c.verify)
            fatalError("Accepted wrong variable")
        } catch OpenCodeError.decoding {}
        precondition(!CLICredentialPolicy.validKey("abc"))
        precondition(!CLICredentialPolicy.validKey("key é"))
        precondition(CLICredentialPolicy.validKey(c.key))
        precondition(CLICredentialPolicy.configured("OPENED_CLI_CREDENTIAL_VARIABLE=EXA_API_KEY\nOPENED_CLI_CREDENTIAL_CONFIGURED=1\nOPENED_CLI_CREDENTIAL_CONFIGURED=0",tool:"exa") == nil)
        precondition(CLICredentialPolicy.stagingPath("OPENED_CLI_CREDENTIAL_STAGING=/home/../home"+c.stage,engine:"opencode",tool:"exa") == nil)
        precondition(CLICredentialPolicy.stagingPath("OPENED_CLI_CREDENTIAL_STAGING="+c.stage+"/x",engine:"opencode",tool:"exa") == nil)
        print("CLI credential wire: status, owner staged upload, delete, foreign path, stale scope, cleanup, strict receipt and key validation")
    }
}
'''
compiler=os.environ.get("SWIFTC") or shutil.which("swiftc")
if not compiler:
    print("SKIP CLI credential wire: swiftc unavailable")
    raise SystemExit(0)
with tempfile.TemporaryDirectory() as tmp:
    tmp=Path(tmp)
    source=tmp/'fixture.swift'; source.write_text(fixture)
    binary=tmp/'test'
    subprocess.run([compiler,"-parse-as-library","-module-cache-path",str(tmp/'modules'),
                    str(r/'Sources/Models/CLICredentials.swift'),
                    str(r/'Sources/Models/OpenCodeTransportPolicy.swift'),
                    str(source),"-o",str(binary)],check=True)
    subprocess.run([str(binary)],check=True)
