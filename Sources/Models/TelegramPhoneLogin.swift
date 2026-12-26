import Foundation
import Security

/// The terminal API carries only the public bootstrap and one-time ciphertext.
/// Raw phone number, api_hash, code and 2FA password never become shell args.
enum TelegramPhoneLogin {
    struct Reply: Decodable {
        let state: String
        let step: Int
        let reason: String?
        let publicKey: String?
        let needsConfig: Bool?
    }

    /// Accept display formatting from the system telephone keyboard or pasted contacts.
    /// Never infer a country code or discard arbitrary characters.
    static func normalizedPhone(_ input: String) -> String? {
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-()."))
        let phone = input.components(separatedBy: separators).joined()
        guard phone.range(of: "^\\+[1-9][0-9]{6,14}$", options: .regularExpression) != nil else { return nil }
        return phone
    }

    static func normalizedAPIID(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.range(of: "^[1-9][0-9]{0,9}$", options: .regularExpression) != nil ? value : nil
    }

    static func normalizedAPIHash(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.range(of: "^[a-fA-F0-9]{32}$", options: .regularExpression) != nil ? value : nil
    }

    static func attemptID() -> String {
        UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
    }

    static func isHTTPS(_ address: String) -> Bool {
        guard let url = URLComponents(string: address), url.scheme?.lowercased() == "https",
              url.host != nil, url.user == nil, url.password == nil else { return false }
        return true
    }

    static func command(engine: String, attempt: String, action: String, step: Int? = nil, ciphertext: String? = nil) -> String? {
        guard TelegramAccount.engines.contains(engine),
              attempt.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil,
              ["launch", "status", "submit", "cancel"].contains(action),
              let url = Bundle.main.url(forResource: "telegram-login", withExtension: "payload"),
              let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        let payload = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty, payload.count < 6400, Data(base64Encoded: payload) != nil else { return nil }
        let wrapper = "import sys,base64,zlib;src=zlib.decompress(base64.b64decode(sys.argv.pop(1))).decode();exec(src)"
        var args = [wrapper, payload, action, engine, attempt]
        if action == "submit" {
            guard let step, (1...100).contains(step), let ciphertext,
                  let bytes = Data(base64Encoded: ciphertext), bytes.count == 384,
                  bytes.base64EncodedString() == ciphertext else { return nil }
            args += [String(step), ciphertext]
        } else if step != nil || ciphertext != nil { return nil }
        let command = "python3 -c " + args.map(quote).joined(separator: " ")
        return command.utf8.count <= 8000 ? command : nil
    }

    static func seal(_ fields: [String: String], attempt: String, step: Int, key: Data) -> String? {
        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: 3072
        ]
        guard let publicKey = SecKeyCreateWithData(key as CFData, attributes as CFDictionary, nil),
              SecKeyGetBlockSize(publicKey) == 384,
              SecKeyIsAlgorithmSupported(publicKey, .encrypt, .rsaEncryptionOAEPSHA256) else { return nil }
        var body: [String: Any] = fields
        body["attempt"] = attempt
        body["step"] = step
        guard let clear = try? JSONSerialization.data(withJSONObject: body), clear.count <= 318,
              let sealed = SecKeyCreateEncryptedData(publicKey, .rsaEncryptionOAEPSHA256, clear as CFData, nil) else { return nil }
        return (sealed as Data).base64EncodedString()
    }

    static func parse(_ output: String) -> Reply? {
        let prefix = "OPENED_TG_LOGIN="
        guard let line = output.components(separatedBy: .newlines).last(where: { $0.hasPrefix(prefix) }),
              line.utf8.count < 2500,
              let data = String(line.dropFirst(prefix.count)).data(using: .utf8),
              let reply = try? JSONDecoder().decode(Reply.self, from: data),
              ["form", "working", "code", "password", "connected", "failed", "busy", "expired", "unsupported", "canceled"].contains(reply.state),
              (0...100).contains(reply.step) else { return nil }
        return reply
    }

    private static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
