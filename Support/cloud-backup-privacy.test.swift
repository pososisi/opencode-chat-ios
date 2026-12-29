import Foundation

typealias CodexJSON = [String: Any]
enum KeychainStore {
    static func backupRedactionValues() -> Set<String> { ["fixture-only-local-key"] }
}

@main struct CloudBackupPrivacyTest {
    @MainActor static func main() {
        CloudBackupPrivacy.begin()
        defer { CloudBackupPrivacy.end() }

        func bytes(_ text: String) -> Data { Data(text.utf8) }
        let fixtures = [
            "GROQ_API_KEY=unrecognizedFixtureKey123",
            "export CRAZYROUTER_API_KEY=fixture_abcdefgh123",
            "SECRET_ACCESS_KEY=\"a fixture secret with spaces\"",
            "{\"TELEGRAM_BOT_TOKEN\":\"123456789:abcdefghijklmnopqrstuvwxyzABCDEF\"}",
            "api_hash: fixturehash0123456",
            "some comment gsk_abcdefghijklmnopqrst",
            "use this fixture hf_abcdefghijklmnopqrst",
            "token = fixtureOnlyValue",
            "-----BEGIN OPENSSH PRIVATE KEY-----",
            "fixture-only-local-key"
        ]
        for fixture in fixtures {
            precondition(!CloudBackupPrivacy.safeChunk(bytes(fixture)), "Missed a dummy credential")
            precondition(!CloudBackupPrivacy.safeFile(bytes(fixture)), "Missed a complete dummy credential")
            var binary = Data([0xff, 0xfe, 0])
            binary.append(bytes(fixture))
            precondition(!CloudBackupPrivacy.safeFile(binary), "Missed a mixed binary credential")
        }
        for fixture in ["GROQ_API_KEY=YOUR_API_KEY_HERE", "GROQ_API_KEY=${GROQ_API_KEY}",
                        "GROQ_API_KEY=process.env.GROQ_API_KEY", "PORT=8080", "token == other", "password: String", "hello, world"] {
            precondition(CloudBackupPrivacy.safeChunk(bytes(fixture)), "Unexpectedly rejected placeholder or source declaration")
        }
        for name in ["telegram.session", "foo.session-wal", "gotd.session.default.user.demo.json", "tdata", ".git-credentials", ".env", ".reverse-api", "capture.HAR", "test.har.gz", "foo.har.zip"] {
            precondition(CloudBackupPrivacy.excluded(name))
        }
        precondition(!CloudBackupPrivacy.excluded(".env.example"))
        precondition(!CloudBackupPrivacy.safeChunk(bytes("PK\u{0}tdata/key_data"), path: "archive.zip"))
        precondition(!CloudBackupPrivacy.safeChunk(bytes("PK\u{0}.reverse-api/runs/config.json"), path: "archive.zip"))
        precondition(!CloudBackupPrivacy.safeChunk(bytes("PK\u{0}capture.har"), path: "archive.zip"))
        precondition(CloudBackupPrivacy.safeChunk(bytes("PK\u{0}assets/logo.png"), path: "archive.zip"))
        let metadata = CloudBackupPrivacy.metadata(["CUSTOM_API_KEY": "fixture", "name": "test"])
        precondition(metadata["CUSTOM_API_KEY"] == nil && metadata["name"] as? String == "test")
        let history = CloudBackupPrivacy.history(["CUSTOM_API_KEY": "fixture", "name": "test"]) as? CodexJSON
        precondition(history?["CUSTOM_API_KEY"] as? String == "[REDACTED]")
        print("Cloud backup privacy: dummy secrets, placeholders, session names and archive windows passed")
    }
}
