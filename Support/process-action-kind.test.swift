import Foundation

@main struct ProcessActionKindTests {
    static func main() {
        func check(_ command: String, _ expected: ProcessActionKind) {
            precondition(ProcessActionKind.command(command) == expected, "Unexpected classification: \(command)")
        }
        check("/bin/bash -lc 'rg --files --hidden Tor | head -30'", .list)
        check("ls -la", .list)
        check("rg 'Calculator' Sources", .search)
        check("cat Sources/ContentView.swift", .read)
        check("sed -n '1,50p' Sources/ContentView.swift", .read)
        check("sed -i 's/a/b/' README.md", .edit)
        check("git diff --stat", .git)
        check("swift test", .test)
        check("npm run build", .build)
        check("npm ci", .install)
        check("python3 custom.py", .terminal)
        check("rg hello | bash", .terminal)
        check("cat README.md; swift test", .terminal)
        check("find . -delete", .terminal)
        check("cat A > B", .terminal)
        precondition(ProcessActionKind.command(nil, nativeActions: [["type": "read"]]) == .read)
        precondition(ProcessActionKind.command(nil, nativeActions: [["type": "listFiles"]]) == .list)
        precondition(ProcessActionKind.command(nil, nativeActions: [["type": "read"], ["type": "unknown"]]) == .terminal)
        precondition(ProcessActionKind.named("mcp__steel__opened_browser") == .browser)
        precondition(ProcessActionKind.named("opened_open_ui") == .openUI)
        precondition(ProcessActionKind.named("Read") == .read)
        precondition(ProcessActionKind.named("Grep") == .search)
        precondition(ProcessActionKind.named("mcp__context7__query-docs") == .mcp)
        print("Process action kinds passed")
    }
}
