import Foundation
import DeviceCheck
import CryptoKit

typealias CodexJSON = [String: Any]

struct GatewayError: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor
final class CodexGateway: ObservableObject {
    @Published var ready = false
    @Published var error: String?
    @Published var code = ""
    @Published var busy = false
    @Published var models: [CodexJSON] = []
    @Published var model = ""
    @Published var effort = ""
    private(set) var cwd = ""
    private var base: URL?
    private var secret = ""
    private var key = ""
    private let attest = DCAppAttestService.shared
    private let session = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private var signing = false

    private func post(_ path: String, _ data: Data, signature: String? = nil) async throws -> CodexJSON {
        guard let base else { throw GatewayError("Нет адреса") }
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = "POST"
        request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer " + secret, forHTTPHeaderField: "Authorization")
        request.setValue(signature, forHTTPHeaderField: "X-Assertion")
        let (body, response) = try await session.data(for: request)
        let result = try JSONSerialization.jsonObject(with: body) as? CodexJSON ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw GatewayError(result["error"] as? String ?? "Ошибка шлюза")
        }
        return result
    }

    func call(_ method: String, _ params: CodexJSON = [:]) async throws -> CodexJSON {
        while signing { try await Task.sleep(nanoseconds: 50_000_000) }
        signing = true
        defer { signing = false }
        let nonce = try await post("challenge", Data())
        guard let challenge = nonce["challenge"] as? String else { throw GatewayError("Неверный ответ") }
        let data = try JSONSerialization.data(withJSONObject: [
            "keyId": key, "challenge": challenge, "method": method, "params": params
        ] as CodexJSON)
        let proof = try await attest.generateAssertion(key, clientDataHash: Data(SHA256.hash(data: data)))
        return try await post("rpc", data, signature: proof.base64EncodedString())
    }

    func connect(_ address: String, _ token: String) async throws {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme == "https", url.host != nil, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, token.count == 64 else {
            throw GatewayError("Введите HTTPS-адрес и 64-значный ключ шлюза")
        }
        guard attest.isSupported else { throw GatewayError("Устройство не поддерживает App Attest") }
        base = url
        secret = token
        let label = "codex.attest." + url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let info = try await post("challenge", Data())
        if info["enrolled"] as? Bool == false, let nonce = info["challenge"] as? String {
            key = try await attest.generateKey()
            let proof = try await attest.attestKey(key, clientDataHash: Data(SHA256.hash(data: Data(nonce.utf8))))
            let data = try JSONSerialization.data(withJSONObject: [
                "keyId": key, "challenge": nonce, "attestation": proof.base64EncodedString()
            ])
            KeychainStore.save(key, for: label)
            _ = try await post("pair", data)
        } else {
            guard let saved = KeychainStore.read(label) else {
                throw GatewayError("Шлюз уже привязан к другому устройству")
            }
            key = saved
        }
        if try await check() == false {
            let login = try await call("login")
            guard let value = login["userCode"] as? String else { throw GatewayError("Нет кода входа") }
            code = value
        }
    }

    func check() async throws -> Bool {
        let status = try await call("status")
        guard status["loggedIn"] as? Bool == true else { return false }
        cwd = status["cwd"] as? String ?? ""
        let result = try await call("model/list", ["limit": 100])
        models = (result["data"] as? [CodexJSON] ?? []).filter {
            ($0["model"] as? String)?.lowercased().hasPrefix("gpt-") == true
        }
        guard let first = models.first, let id = first["model"] as? String else {
            throw GatewayError("Сервер не вернул доступных GPT-моделей")
        }
        select(id)
        code = ""
        ready = true
        return true
    }

    var selected: CodexJSON { models.first { $0["model"] as? String == model } ?? [:] }
    var levels: [String] {
        (selected["supportedReasoningEfforts"] as? [CodexJSON] ?? []).compactMap { $0["reasoningEffort"] as? String }
    }
    func select(_ id: String) {
        model = id
        effort = selected["defaultReasoningEffort"] as? String ?? levels.first ?? ""
    }

    func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await action() }
            catch { self.error = error.localizedDescription }
        }
    }
}
