// swiftc Sources/Models/CLIHubCatalog.swift Sources/Models/TelegramAccount.swift Sources/Models/OpenedMenuRequest.swift Sources/Models/OpenedMenuReceipt.swift Support/opened-menu-receipt.test.swift -o /tmp/receipt-test && /tmp/receipt-test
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
        precondition(!OpenedMenuReceipt(service: "cli-hub", state: .installed, plugin: "unlisted").valid)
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
