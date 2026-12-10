import Combine
import Foundation

@MainActor
final class MegaCloudController: ObservableObject {
    struct Account: Equatable {
        let email: String
        let name: String
        let spaceUsed: Int64
        let spaceTotal: Int64
    }

    @Published private(set) var account: Account?
    @Published var isBusy = false
    @Published var errorMessage: String?
    @Published var statusText: String?

    private let bridge = MegaWebBridge()
    private let fileName = "opened-chat-memory.json"
    private let legacyFileName = "opencode-chat-memory.json"
    private let defaults = UserDefaults.standard
    private let emailKey = "mega.account.email"

    var rememberedEmail: String {
        defaults.string(forKey: emailKey) ?? ""
    }

    func login(email: String, password: String, secondFactorCode: String) async -> Bool {
        isBusy = true
        errorMessage = nil
        statusText = nil
        defer { isBusy = false }

        do {
            let result = try await bridge.call(
                method: "login",
                arguments: [email, password, secondFactorCode]
            )

            let name = result["name"] as? String ?? ""
            let spaceUsed = (result["spaceUsed"] as? NSNumber)?.int64Value ?? 0
            let spaceTotal = (result["spaceTotal"] as? NSNumber)?.int64Value ?? 0

            account = Account(
                email: email,
                name: name,
                spaceUsed: spaceUsed,
                spaceTotal: spaceTotal
            )
            defaults.set(email, forKey: emailKey)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func logout() async {
        _ = try? await bridge.call(method: "logout")
        account = nil
        statusText = nil
        errorMessage = nil
    }

    func upload(_ text: String) async -> Bool {
        guard account != nil else {
            errorMessage = "Сначала войдите в MEGA."
            return false
        }

        isBusy = true
        errorMessage = nil
        statusText = nil
        defer { isBusy = false }

        do {
            let result = try await bridge.call(method: "save", arguments: [fileName, text])
            let size = (result["size"] as? NSNumber)?.int64Value ?? Int64(text.utf8.count)
            statusText = "Сохранено в MEGA: \(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))"
            await refreshAccount()
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    func download() async -> String? {
        guard account != nil else {
            errorMessage = "Сначала войдите в MEGA."
            return nil
        }

        isBusy = true
        errorMessage = nil
        statusText = nil
        defer { isBusy = false }

        do {
            let result = try await bridge.call(method: "load", arguments: [fileName])
            guard let text = result["text"] as? String else {
                errorMessage = "MEGA вернула пустой файл памяти."
                return nil
            }
            await refreshAccount()
            return text
        } catch {
            if let legacy = try? await bridge.call(method: "load", arguments: [legacyFileName]),
               let text = legacy["text"] as? String {
                await refreshAccount()
                return text
            }
            errorMessage = error.localizedDescription
            return nil
        }
    }

    private func refreshAccount() async {
        guard let account else { return }
        if let result = try? await bridge.call(method: "account", arguments: []),
           let spaceUsed = result["spaceUsed"] as? NSNumber,
           let spaceTotal = result["spaceTotal"] as? NSNumber {
            self.account = Account(
                email: account.email,
                name: account.name,
                spaceUsed: spaceUsed.int64Value,
                spaceTotal: spaceTotal.int64Value
            )
        }
    }
}
