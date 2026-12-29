// swiftc Sources/Models/CLIHubCatalog.swift Sources/Models/BrowserDevelopmentCLI.swift Sources/Models/TelegramAccount.swift Sources/Models/OpenedMenuRequest.swift Sources/Models/OpenedMenuReceipt.swift Support/opened-menu-receipt.test.swift -o /tmp/receipt-test && /tmp/receipt-test
import Foundation

@main struct OpenedMenuReceiptTests {
    @MainActor static func main() {
        precondition(OpenedMenuReceipt.afterDismissal(before: .notConfigured, after: .notConfigured) == .canceled)
        precondition(OpenedMenuReceipt.afterDismissal(before: .configured, after: .notConfigured) == .notConfigured)
        precondition(OpenedMenuReceipt.afterDismissal(before: .enabled, after: .enabled) == .enabled)
        precondition(OpenedMenuReceipt(service: "exa", state: .verified).payload == ["service": "exa", "state": "verified"])
        precondition(!OpenedMenuReceipt(service: "arbitrary", state: .verified).valid)
        precondition(!OpenedMenuReceipt(service: "exa", state: .verified, plugin: "test").valid)
        precondition(!OpenedMenuReceipt(service: "plugins", state: .verified, plugin: "opaque/key").valid)
        precondition(OpenedMenuReceipt(service: "cli-hub", state: .installed, plugin: "shotcut").valid)
        precondition(OpenedMenuReceipt(service: "cli-hub", state: .installed, plugin: "reverse-api-engineer").valid)
        let rae = CLIHubCatalog.tool("reverse-api-engineer")!
        precondition(rae.canInstall && rae.isReverseAPIEngineer && rae.version == "0.20.0" && rae.sourcePath.isEmpty)
        precondition(CLIHubCatalog.plan(rae, packages: ["git"]) == nil)
        precondition(CLIHubCatalog.install(rae, packages: ["python3"]) == nil)
        precondition(CLIHubCatalog.install(rae)?.contains("reverse_api_engineer-0.20.0-py3-none-any.whl#sha256=") == true)
        precondition(!OpenedMenuReceipt(service: "cli-hub", state: .installed, plugin: "unlisted").valid)
        for tool in BrowserDevelopmentCLI.allCases {
            precondition(OpenedMenuReceipt(service: tool.rawValue, state: .installed).valid)
            precondition(tool.installScript.contains("--ignore-scripts"))
            precondition(tool.installScript.contains(tool.integrity))
            precondition(tool.installScript.contains(tool.tarball))
            precondition(!tool.installScript.contains("playwright install"))
            precondition(tool.executablePath.contains("/node_modules/.bin/"))
        }
        precondition(OpenedMenuReceipt(service: "context7", state: .configured).valid)
        precondition(OpenedMenuReceipt(service: "egm-review", state: .unverified).valid)
        precondition(BrowserDevelopmentCLI.chrome.entry == "./out/Default/gen/src/bin/chrome-devtools.js")
        precondition(OpenedMenuReceipt(service: "telegram", state: .verified).valid)
        precondition(!OpenedMenuReceipt(service: "telegram", state: .verified, plugin: "other").valid)
        let scope = UUID().uuidString
        let session = UUID().uuidString
        OpenedMenuReceiptStore.record(.init(service: "exa", state: .configured), scope: scope, session: session)
        OpenedMenuReceiptStore.record(.init(service: "exa", state: .disabled), scope: scope, session: session)
        OpenedMenuReceiptStore.record(.init(service: "plugins", state: .enabled, plugin: "public-name"), scope: scope, session: session)
        OpenedMenuReceiptStore.record(.init(service: "invalid", state: .verified), scope: scope, session: session)
        let records = OpenedMenuReceiptStore.receipts(scope: scope, session: session)
        precondition(records.count == 2 && records.first?.state == .disabled)
        precondition(records.last?.payload["plugin"] == "public-name")
        precondition(OpenedMenuReceiptStore.receipts(scope: "other", session: session).isEmpty)
        precondition(OpenedMenuReceiptStore.receipts(scope: scope, session: "other").isEmpty)
        precondition(OpenedMenuReceiptStore.instruction(scope: scope, session: session)?.contains("exa: disabled") == true)
        print("OpenedMenuReceipt tests passed")
    }
}
