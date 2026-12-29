// Run on any Swift 5.9+ host:
// swiftc Sources/Models/CLIHubCatalog.swift Sources/Models/TelegramAccount.swift Sources/Models/OpenedMenuRequest.swift Support/opened-menu-parser.test.swift -o /tmp/opened-menu-test && /tmp/opened-menu-test
import Foundation

@main struct OpenedMenuParserTests {
    static func main() {
        let list = #"[[opened-menu: {"action":"list"}]]"#
        let connect = #"[[opened-menu: {"action":"connect","service":"exa"}]]"#
        let settings = #"[[opened-menu: {"action":"settings","service":"models"}]]"#
        let bind = #"[[opened-menu: {"action":"github-bind","repo":"https://github.com/acme/app-ios"}]]"#
        precondition(OpenedMenuRequest.parse(line: list)?.action == "list")
        precondition(OpenedMenuRequest.parse(line: connect)?.service == "exa")
        precondition(OpenedMenuRequest.parse(line: settings)?.service == "models")
        precondition(OpenedMenuRequest.parse(line: bind)?.repo == "acme/app-ios")
        precondition(OpenedMenuRequest.parse(line: #"[[opened-menu: {"action":"codemagic-bind"}]]"#) != nil)
        precondition(OpenedMenuRequest.parse(line: #"[[opened-menu: {"action":"connect","service":"plugins","plugin":"public-plugin"}]]"#)?.plugin == "public-plugin")
        precondition(OpenedMenuRequest.parse(line: #"[[opened-menu: {"action":"connect","service":"plugins"}]]"#) != nil)
        precondition(OpenedMenuRequest.parse(line: #"[[opened-menu: {"action":"connect","service":"telegram"}]]"#)?.service == "telegram")
        precondition(OpenedMenuRequest.parse(line: #"[[opened-menu: {"action":"settings","service":"accounts"}]]"#)?.service == "accounts")
        precondition(OpenedMenuRequest.parse(line: #"[[opened-menu: {"action":"connect","service":"accounts"}]]"#) == nil)
        precondition(OpenedMenuRequest.parse(line: #"[[opened-menu: {"action":"connect","service":"graphify"}]]"#)?.service == "graphify")
        precondition(OpenedMenuRequest.parse(line: #"[[opened-menu: {"action":"settings","service":"builds"}]]"#)?.service == "builds")
        precondition(OpenedMenuRequest.parse(line: #"[[opened-menu: {"action":"connect","service":"builds"}]]"#) == nil)
        precondition(OpenedMenuRequest.catalog(engine: "opencode").contains("extract . --code-only"))
        precondition(TelegramAccount.engines.count == 6)
        precondition(Set(TelegramAccount.engines.compactMap(TelegramAccount.base)).count == 6)
        precondition(TelegramAccount.command("../other", install: true) == nil)
        precondition(TelegramAccount.loginCommand("opencode-free")?.contains("/opencode-free/telegram") == true)
        precondition(OpenedMenuRequest.catalog(engine: "codex").contains("/accounts/codex/telegram"))
        let cli = #"[[opened-menu: {"action":"connect","service":"cli-hub","plugin":"shotcut"}]]"#
        precondition(OpenedMenuRequest.parse(line: cli)?.plugin == "shotcut")
        precondition(CLIHubCatalog.tools.count == 80)
        let reverseAPI = CLIHubCatalog.tool("reverse-api-engineer")!
        precondition(reverseAPI.isReverseAPIEngineer && reverseAPI.canInstall && reverseAPI.executable == "reverse-api-engineer")
        let shotcut = CLIHubCatalog.tool("shotcut")!
        precondition(shotcut.canInstall && shotcut.relativeExecutable.hasSuffix("/shotcut/bin/cli-anything-shotcut"))
        precondition(CLIHubCatalog.install(shotcut)?.contains(CLIHubCatalog.revision) == true)
        precondition(CLIHubCatalog.install(shotcut)?.contains("apt-get install") == false)
        precondition(CLIHubCatalog.plan(shotcut, packages: ["ffmpeg"])?.contains("--print-uris") == true)
        precondition(CLIHubCatalog.install(shotcut, packages: ["ffmpeg"]) == nil)
        precondition(CLIHubCatalog.install(shotcut, packages: ["ffmpeg"], approvedPlanHash: String(repeating: "a", count: 64))?.contains("apt-get install") == true)
        precondition(CLIHubCatalog.plan(shotcut, packages: ["unreviewed"]) == nil)
        precondition(CLIHubCatalog.install(CLIHubCatalog.tool("safari")!) == nil)
        for invalid in [
            #"[[opened-menu: {"action":"connect","service":"cli-hub","plugin":"unknown"}]]"#,
            #"[[opened-menu: {"action":"connect","service":"cli-hub","plugin":"safari"}]]"#,
            #"[[opened-menu: {"action":"connect","service":"cli-hub","plugin":"../shotcut"}]]"#,
            #"[[opened-menu: {"action":"connect","service":"exa","plugin":"public-plugin"}]]"#,
            #"[[opened-menu: {"action":"settings","service":"plugins","plugin":"bad/url"}]]"#,
            #"[[opened-menu: {"action":"settings","service":"plugins","plugin":"https://example.test"}]]"#,
            #"[[opened-menu: {"action":"connect","service":"https://evil.test"}]]"#,
            #"[[opened-menu: {"action":"connect","service":"models"}]]"#,
            #"[[opened-menu: {"action":"connect","service":"exa","command":"rm -rf /"}]]"#,
            #"[[opened-menu: {"action":"github-bind","repo":"https://evil.test/acme/app-ios"}]]"#,
            #"[[opened-menu: {"action":"github-bind","repo":"acme/app?token=x"}]]"#,
            #"[[opened-menu: {"action":"github-bind","repo":"acme/.."}]]"#,
            #"[[opened-menu: {"action":"github-bind","repo":"acme/repo/issue/1"}]]"#,
            "prefix " + list, list + " suffix", "> " + list
        ] {
            precondition(OpenedMenuRequest.parse(line: invalid) == nil, invalid)
        }
        let sample = ["heading", list, list, "> " + connect, "`" + "``", connect, "```", "    " + bind, settings].joined(separator: "\n")
        let result = OpenedMenuRequest.extract(sample)
        precondition(result.requests.map(\.action) == ["list", "settings"])
        precondition(result.text.contains(connect))
        precondition(result.text.contains(bind))
        let longFence = ["````", "```", list, "````", connect].joined(separator: "\n")
        precondition(OpenedMenuRequest.extract(longFence).requests.map(\.service) == ["exa"])
        let candidates: [(name: String, title: String?)] = [("private-runtime-one", "public-tool"), ("other-tool", nil)]
        precondition(OpenedMenuRequest.exactPluginMatchIndex("public-tool", candidates: candidates) == 0)
        precondition(OpenedMenuRequest.exactPluginMatchIndex("other-tool", candidates: candidates) == 1)
        precondition(OpenedMenuRequest.exactPluginMatchIndex("public", candidates: candidates) == nil)
        precondition(OpenedMenuRequest.exactPluginMatchIndex("public-tool", candidates: candidates + [("public-tool", nil)]) == nil)
        precondition(OpenedMenuRequest.exactPluginMatchIndex("bad/url", candidates: [("bad/url", nil)]) == nil)
        precondition(Set(OpenedMenuRequest.descriptions.keys) == Set(OpenedMenuRequest.services))
        precondition(OpenedMenuRequest.services.allSatisfy { OpenedMenuRequest.descriptions[$0]?.count ?? 0 > 20 })
        precondition(OpenedMenuRequest.catalog(engine: "codex").contains("Installed GPT plugins"))
        precondition(OpenedMenuRequest.catalog(engine: "opencode").contains("Existing OpenCode MCP tools"))
        precondition(!OpenedMenuRequest.catalog(engine: "opencode").contains("GPT plugins"))
        precondition(!OpenedMenuRequest.catalog(engine: "hermes").contains("plugins:"))
        print("OpenedMenuRequest tests passed")
    }
}
