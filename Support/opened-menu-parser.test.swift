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
        for engine in TelegramAccount.engines {
            let catalog = OpenedMenuRequest.catalog(engine: engine)
            precondition(catalog.contains("integration-isolator.py"))
            precondition(catalog.contains("run " + engine + " telegram --"))
            precondition(catalog.contains("Never invoke raw account CLI"))
            for other in TelegramAccount.engines where other != engine {
                precondition(!catalog.contains("run " + other + " telegram --"))
            }
        }
        let cli = #"[[opened-menu: {"action":"connect","service":"cli-hub","plugin":"shotcut"}]]"#
        precondition(OpenedMenuRequest.parse(line: cli)?.plugin == "shotcut")
        precondition(CLIHubCatalog.tools.count == 80)
        let installable = CLIHubCatalog.tools.filter(\.canInstall)
        let rows = installable.map { tool in
            "OPENED_CLI_STATE=" + tool.id + "=" + (tool.id == "shotcut" ? "disabled" : "not-installed")
        }
        let verified = (rows + ["OPENED_CLI_INVENTORY_OK"]).joined(separator: "\n")
        let parsed = ManagedCLIHubInventory.parse(verified)
        precondition(parsed?.count == installable.count && parsed?["shotcut"] == .disabled)
        precondition(parsed?["blender"] == .notInstalled)
        precondition(ManagedCLIHubInventory.parse(verified + "\n" + rows[0]) == nil)
        precondition(ManagedCLIHubInventory.parse(verified + "\nOPENED_CLI_STATE=unknown=installed") == nil)
        precondition(ManagedCLIHubInventory.parse(rows.dropFirst().joined(separator: "\n") + "\nOPENED_CLI_INVENTORY_OK") == nil)
        precondition(ManagedCLIHubInventory.parse(rows.joined(separator: "\n")) == nil)
        for engine in TelegramAccount.engines {
            precondition(CLIHubCatalog.inventory(engine: engine).contains("status " + engine + " "))
        }
        precondition(CLIHubCatalog.inventory(engine: "codex; unsafe") == CLIHubCatalog.shell("exit 1"))
        let reverseAPI = CLIHubCatalog.tool("reverse-api-engineer")!
        precondition(reverseAPI.isReverseAPIEngineer && reverseAPI.canInstall && reverseAPI.executable == "reverse-api-engineer")
        let shotcut = CLIHubCatalog.tool("shotcut")!
        precondition(shotcut.canInstall && shotcut.relativeExecutable.hasSuffix("/shotcut/bin/cli-anything-shotcut"))
        precondition(CLIHubCatalog.plan(shotcut, packages: ["ffmpeg"])?.contains("--print-uris") == true)
        precondition(CLIHubCatalog.plan(shotcut, packages: ["unreviewed"]) == nil)
        let approvedPlanHash = String(repeating: "a", count: 64)
        for engine in TelegramAccount.engines {
            let install = CLIHubCatalog.install(shotcut, engine: engine)
            precondition(install?.contains(CLIHubCatalog.revision) == true)
            precondition(install?.contains(" install -y --no-remove --no-upgrade") == false)
            // The generated shell quotes nested literals, so check the broker
            // command prefix together with the exact engine/tool identifiers.
            precondition(install?.contains("integration-isolator.py") == true)
            precondition(install?.contains("status " + engine + " ") == true)
            precondition(install?.contains("stage " + engine + " ") == true)
            precondition(install?.contains("cli-hub:shotcut") == true)
            precondition(CLIHubCatalog.install(shotcut, engine: engine, packages: ["ffmpeg"]) == nil)
            precondition(CLIHubCatalog.install(shotcut, engine: engine, packages: ["ffmpeg"], approvedPlanHash: "bad") == nil)
            let approved = CLIHubCatalog.install(shotcut, engine: engine, packages: ["ffmpeg"], approvedPlanHash: approvedPlanHash)
            precondition(approved?.contains("apt-get") == true)
            precondition(approved?.contains(" install -y --no-remove --no-upgrade") == true)
            precondition(approved?.contains("sha256sum") == true)
            precondition(approved?.contains("The planned packages changed") == true)
            precondition(approved?.contains(approvedPlanHash) == true)
            precondition(CLIHubCatalog.install(shotcut, engine: engine, packages: ["unreviewed"], approvedPlanHash: approvedPlanHash) == nil)
            precondition(CLIHubCatalog.install(CLIHubCatalog.tool("safari")!, engine: engine) == nil)
        }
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
